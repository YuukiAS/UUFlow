// 屏幕排布：各屏的原点、设主屏、按记下的原点摆回去。主屏就是原点在 (0, 0) 的那块屏，
// 设主屏 = 把它挪到 (0, 0)、别的屏跟着平移，相对位置不变。只对本次登录生效。
// 会卡住：不在主线程上调（原作者实测），放到后台线程做完再回来
import CoreGraphics
import SnugCore

@MainActor
public final class DisplayArrangementService: DisplayArrangement {
    private let rules: [RemoteDisplayRule]
    private struct Screen: Equatable, Sendable {
        var bounds: CGRect
        let hardware: OtherDisplay.Hardware
    }
    private var expected: [DisplayID: Screen]?

    public init(excluding rules: [RemoteDisplayRule]) { self.rules = rules }

    public func origins() -> [DisplayID: CGPoint] {
        Dictionary(uniqueKeysWithValues: (Screens.standalone() ?? []).map { ($0, CGDisplayBounds($0).origin) })
    }

    public var matchesClaim: Bool {
        guard let expected else { return false }
        return Self.snapshot(rules) == expected
    }

    public func remoteDisplayCount() -> Int? {
        guard let ids = Screens.online() else { return nil }
        return ids.filter { id in
            let h = OtherDisplay.Hardware.current(id)
            return rules.contains { $0.matches(vendor: h.vendor, product: h.product, name: Screens.name(of: id)) }
        }.count
    }

    public func makeMain(_ id: DisplayID) async -> Bool {
        guard remoteDisplayCount() == 0, let now = Self.snapshot(rules), let shift = now[id]?.bounds.origin else { return false }
        let targets = now.mapValues { $0.bounds.offsetBy(dx: -shift.x, dy: -shift.y).origin }
        guard await apply(targets, to: now) else { return false }
        expected = now.mapValues { screen in
            var translated = screen
            translated.bounds = screen.bounds.offsetBy(dx: -shift.x, dy: -shift.y)
            return translated
        }
        return true
    }

    public func restore(_ saved: [DisplayID: CGPoint]) async -> Bool {
        guard let expected, remoteDisplayCount() == 0, await apply(saved, to: expected) else { return false }
        self.expected = nil
        return true
    }

    // 不应用旧屏号的交集。加入、换号、镜像和用户手动移动后，保留系统的新排布。
    private func apply(_ targets: [DisplayID: CGPoint], to layout: [DisplayID: Screen]) async -> Bool {
        guard Set(targets.keys) == Set(layout.keys), targets.values.filter({ $0 == .zero }).count == 1 else { return false }
        let error = await Task.detached { [rules] in
            Self.configure(targets, expected: layout, rules: rules)
        }.value
        if error != .success { Log.error("保留系统屏幕排布，CGError=\(error.rawValue)") }
        return error == .success
    }

    private nonisolated static func snapshot(_ rules: [RemoteDisplayRule]) -> [DisplayID: Screen]? {
        guard let ids = Screens.online(), !ids.isEmpty else { return nil }
        var result: [DisplayID: Screen] = [:]
        for id in ids {
            let h = OtherDisplay.Hardware.current(id)
            let bounds = CGDisplayBounds(id)
            guard h.vendor != 0, h.product != 0, CGDisplayIsInMirrorSet(id) == 0,
                  CGDisplayIsActive(id) != 0, !bounds.isEmpty, result[id] == nil,
                  !rules.contains(where: { $0.matches(vendor: h.vendor, product: h.product) }) else { return nil }
            result[id] = Screen(bounds: bounds, hardware: h)
        }
        return result
    }

    private nonisolated static func configure(_ targets: [DisplayID: CGPoint], expected: [DisplayID: Screen],
                                              rules: [RemoteDisplayRule]) -> CGError {
        guard snapshot(rules) == expected else { return .illegalArgument }
        var config: CGDisplayConfigRef?
        let begin = CGBeginDisplayConfiguration(&config)
        guard begin == .success else { return begin }
        for (id, origin) in targets {
            let staged = CGConfigureDisplayOrigin(config, id, Int32(origin.x.rounded()), Int32(origin.y.rounded()))
            guard staged == .success else {
                CGCancelDisplayConfiguration(config)
                return staged
            }
        }
        guard snapshot(rules) == expected else {
            CGCancelDisplayConfiguration(config)
            return .illegalArgument
        }
        let done = CGCompleteDisplayConfiguration(config, .forSession)
        if done != .success { CGCancelDisplayConfiguration(config) }
        return done
    }
}
