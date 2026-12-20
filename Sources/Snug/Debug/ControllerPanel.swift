import AppKit
import SwiftUI
import ControllerCore

enum ControllerText {
    static let retainedWindows = "沿用 Windows 布局"
    static let source = "远端输入源"
    static let uppercase = "本机大写"
    static let enabled = "开启"
    static let disabled = "关闭"
    static let pc = "ThinkPad"
    static let windows = "Windows 布局"
    static let title = "UUFlow Controller"
    static let route = "系统快捷键去向"
    static let local = "本机"
    static let remote = "远端"
    static let ready = "单击 Control 切换，组合键保持原去向"
    static let lost = "远控窗口已失焦，已回本机"
    static let untrusted = "无法确认远端，已回本机"
    static let ended = "会话已结束，已回本机"
    static let error = "转发异常，已回本机"
    static let display = "画面来源"
    static let mapping = "远端 Mac 按键映射"
    static let toRemote = "切到远端 Mac"
    static let toLocal = "回到本机"
    static let check = "重新确认，保持本机"
    static let unknown = "待确认"
    static let mac = "Mac 布局"
    static let key = "Control"
    static let sample = "书桌 Mac"
    static let screen = "书桌 Mac 专属屏"
    static let neo = "MacBook Neo"
    static let pending = "按键转发待验"
    static let focused = "只在远控窗口聚焦时生效"
    static let original = "书桌 Mac 原屏"
    static let retained = "沿用 Mac 布局"
    static let disabledMapping = "不接管"
    static let winLayout = "Windows 布局"
    static let recheckFailed = "仍无法确认远端，保持本机"
    static let chord = "Control + C　保持远端 Mac，未切换"
}

/// 仅 --render-controller 使用，所有交互只改变内存中的合成会话。
struct ControllerPanel: View {
    typealias TextKey = ControllerText
    @State var router: ShortcutRouter
    let device: String
    let display: String?
    let mapping: String?
    let recheck: () -> String?
    var sizeFactor: CGFloat = 1
    var sampleTick: UInt64 = 0
    @State var failed = false
    @State var chord = false

    private var remote: Bool { router.destination == .remote }
    private var label: String { remote ? TextKey.remote : TextKey.local }
    private var name: String { remote ? router.target ?? TextKey.unknown : device }

    private var explanation: String {
        if failed { return TextKey.recheckFailed }
        return switch router.reason {
        case nil: remote ? TextKey.focused : TextKey.ready
        case .lostFocus: TextKey.lost
        case .untrusted: TextKey.untrusted
        case .failure: TextKey.error
        case .ended: TextKey.ended
        }
    }

    private var action: String {
        router.ready ? (remote ? TextKey.toLocal : TextKey.toRemote) : TextKey.check
    }

    var body: some View {
        VStack(spacing: 0) {
            HStack(spacing: 8) {
                if let logo = Self.logo {
                    Image(nsImage: logo).resizable().frame(width: 22, height: 22)
                        .scaleEffect(x: -1, y: 1).accessibilityHidden(true)
                }
                Text(TextKey.title).font(.system(size: 14, weight: .semibold))
                Spacer(minLength: 3)
                Text(TextKey.pending).font(.system(size: 12))
            }
            .padding(.horizontal, 18)
            .frame(height: 48)
            Divider()
            VStack(alignment: .leading, spacing: 6) {
                Text(TextKey.route).foregroundStyle(.primary.opacity(0.82))
                HStack(spacing: 12) {
                    Text(label).fixedSize()
                    Text(name).lineLimit(1).truncationMode(.middle).help(name)
                }
                .font(.system(size: 21 * sizeFactor, weight: .semibold))
                .accessibilityElement(children: .combine)
                Text(explanation).lineLimit(2).fixedSize(horizontal: false, vertical: true)
                if chord && remote { Text(TextKey.chord).font(.system(size: 13)) }
            }
            .frame(maxWidth: .infinity, minHeight: 104, alignment: .leading)
            .padding(.horizontal, 20)
            Divider()
            detail(TextKey.display, display)
            Divider().padding(.horizontal, 20)
            detail(TextKey.mapping, mapping)
            if router.platform == .windows {
                Divider().padding(.horizontal, 20)
                detail(TextKey.source, router.inputSource(at: sampleTick))
                Divider().padding(.horizontal, 20)
                detail(TextKey.uppercase, router.localCaps.map { $0 ? TextKey.enabled : TextKey.disabled })
            }
            Divider()
            Button {
                failed = false
                chord = false
                if router.ready {
                    router.select(remote ? .local : .remote)
                } else if let confirmed = recheck() {
                    router.confirm(confirmed)
                    failed = !router.ready
                } else {
                    failed = true
                }
            } label: {
                HStack(spacing: 9) {
                    if router.ready {
                        Text(TextKey.key).padding(.horizontal, 7).padding(.vertical, 3)
                            .background(.primary.opacity(0.07), in: RoundedRectangle(cornerRadius: 4))
                    }
                    Text(action).fontWeight(.semibold)
                }
                .frame(maxWidth: .infinity, minHeight: 36)
                .foregroundStyle(router.ready ? Color.primary : Color.white)
                .background(router.ready ? Color.clear : Color(red: 0.03, green: 0.33, blue: 0.68),
                            in: RoundedRectangle(cornerRadius: 8))
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .accessibilityLabel(action)
            .padding(.horizontal, 16)
            .frame(maxHeight: .infinity)
        }
        .font(.system(size: 14 * sizeFactor))
        .background(Color(nsColor: .controlBackgroundColor))
    }

    private func detail(_ key: String, _ value: String?) -> some View {
        HStack(spacing: 10) {
            Text(key).fixedSize().foregroundStyle(.primary.opacity(0.82))
            Spacer(minLength: 0)
            Text(value ?? TextKey.unknown).fontWeight(.medium).lineLimit(1)
                .truncationMode(.middle).help(value ?? TextKey.unknown)
        }
        .accessibilityElement(children: .combine)
        .padding(.horizontal, 20)
        .frame(height: 43)
    }

    private static let logo: NSImage? = {
        let file = Bundle.main.url(forResource: "I1-host", withExtension: "svg")
            ?? URL(fileURLWithPath: "Assets/AppIcon/I1-host.svg")
        return NSImage(contentsOf: file)
    }()
}

extension RenderSamples {
    static var controller: [RenderSample] {
        controllerSamples(windows: false) + controllerSamples(windows: true)
    }

    private static func controllerSamples(windows: Bool) -> [RenderSample] {
        typealias T = ControllerText
        var states: [(String, ShortcutRouter.Reason?, Bool)] = [
            ("local", nil, false), ("remote", nil, true), ("lost", .lostFocus, false),
            ("unknown", .untrusted, false), ("ended", .ended, false), ("failed", .failure, false),
            ("long", nil, true), ("bypass", nil, true), ("held", nil, true), ("other", nil, true),
            ("off", nil, false), ("chord", nil, true), ("large", nil, true), ("retry", .untrusted, false),
        ]
        if windows {
            states += [("caps-on", nil, true), ("caps-unknown", nil, true), ("lost-on", .lostFocus, false)]
        }
        let height: CGFloat = windows ? 386 : 306
        return states.flatMap { tag, reason, remote in
            [false, true].map { dark in
                let name = (windows ? "thinkpad-" : "neo-") + tag + (dark ? "-dark" : "")
                return RenderSample(name: name, dark: dark, size: CGSize(width: 344, height: height)) {
                    var example = ShortcutRouter(platform: windows ? .windows : .mac)
                    if windows && tag != "caps-unknown" { example.observeLocalCaps(tag.hasSuffix("-on")) }
                    let target = tag == "long" ? String(repeating: T.sample, count: 6) : T.sample
                    example.confirm(target)
                    if remote { example.select(.remote) }
                    if let reason { example.reset(reason) }
                    let showDetails = reason == nil || reason == .lostFocus
                    let layout = switch tag {
                    case "held": windows ? T.retainedWindows : T.retained
                    case "other": windows ? T.mac : T.winLayout
                    case "off": T.disabledMapping
                    default: windows ? T.windows : T.mac
                    }
                    return AnyView(ControllerPanel(router: example, device: windows ? T.pc : T.neo,
                                                   display: showDetails ? (tag == "bypass" ? T.original : T.screen) : nil,
                                                   mapping: showDetails ? layout : nil,
                                                   recheck: { tag == "retry" ? nil : target },
                                                   sizeFactor: tag == "large" ? 1.2 : 1,
                                                   failed: tag == "retry", chord: tag == "chord")
                        .frame(width: 344, height: height))
                }
            }
        }
    }
}
