// 用户设置（config.json）。App 层的 AppController 是唯一写入者
import Foundation

public struct AppConfig: Codable, Equatable, Sendable {
    /// 屏幕列表：控制端只建它绑定的那一块；新装只有一块竖屏手机屏
    public var screens = [ScreenConfig.legacyPhone(.standard, enabled: true)]
    /// 控制端名称 → 屏幕；screen 为 nil 表示显式旁路。没有规则的名称也旁路
    public var controllerBindings: [ControllerBinding] = []
    /// 旧版设为主屏配置；真实远程中停用，只供旧配置清理和显式预览使用。nil 表示不改主屏（默认）
    public var mainScreen: ScreenID?
    /// 下一块新加的屏至少用哪一段序列号（只增不减：删掉的屏的号也不回收，免得系统把旧屏的记忆套到新屏上）
    public var nextSerialBlock = 0
    /// 手机、平板屏上把远控发来的单指操作翻译成 iPhone 的手势
    public var gestures = true
    /// 手机、平板屏底部小横条左边放相机键：截当前窗口到剪贴板。要另授「录屏与系统录音」权限，默认关
    public var screenshot = false
    /// 窗口放上手机、平板屏时，字号默认放大几级（每个 App 改过之后按它自己记住的级数）
    public var zoomSteps = 2
    /// 是否已看过首次启动的欢迎页
    public var welcomed = false
    /// 上次运行的版本：用于配置迁移，不参与运行时更新
    public var lastVersion: Version?

    public static let zoomStepsRange = 0...4
    /// 新加的屏的序列号从这里起，每块一段（主号加两个备用）。和 2.5 以前手机屏的 200_000_108 起的那组、实验用的 999_000_xxx 都不重
    static let serialBase: UInt32 = 200_100_000
    /// 段号的下限按分钟数（从这一刻起）往后走：降级到 2.5 跑过一次，2.5 写盘时丢掉它不认的屏幕列表和计数器，
    /// 再升级回来计数器从 0 数，单靠它就会把以前那块屏的身份分给新屏
    static let serialEpoch = Date(timeIntervalSince1970: 1_767_225_600)   // 2026-01-01 00:00 UTC
    /// 段号的上限：再大序列号就装不下 UInt32 了（按分钟数要七百多年才到，只有手改配置会碰上）
    static let maxSerialBlock = Int((UInt32.max - serialBase - 2) / 10)

    public init() {}

    public enum OtherOrientation: Equatable, Sendable {
        case add(Orientation)
        case existing(ScreenConfig)
        case limitReached
    }

    /// 转向时在 UU 中选另一块屏。已有同型号同方向的屏就复用，优先选开着的。
    public func otherOrientation(for screen: ScreenConfig) -> OtherOrientation? {
        guard screen.device.kind.isTouch else { return nil }
        let direction: Orientation = screen.orientation == .portrait ? .landscape : .portrait
        let matches = screens.filter { $0.device == screen.device && $0.orientation == direction }
        if let existing = matches.first(where: \.enabled) ?? matches.first { return .existing(existing) }
        return screens.count < ScreenConfig.limit ? .add(direction) : .limitReached
    }

    /// 加一块屏：分配一段没用过的序列号，名字按型号起。已经有 ScreenConfig.limit 块就不加，返回 nil
    @discardableResult
    public mutating func addScreen(orientation: Orientation, device: DeviceChoice, name: String? = nil, now: Date = Date()) -> ScreenConfig? {
        guard screens.count < ScreenConfig.limit else { return nil }
        let block = min(max(nextSerialBlock, Int(max(0, now.timeIntervalSince(Self.serialEpoch)) / 60)), Self.maxSerialBlock)
        let base = Self.serialBase + UInt32(block) * 10
        nextSerialBlock = block + 1
        let screen = ScreenConfig(id: .make(), orientation: orientation, device: device, enabled: true,
                                  name: name ?? ScreenConfig.suggestedName(for: device, orientation: orientation),
                                  serials: [base, base + 1, base + 2])
        screens.append(screen)
        return screen
    }

    public mutating func removeScreen(_ id: ScreenID) {
        screens.removeAll { $0.id == id }
        if mainScreen == id { mainScreen = nil }
        for i in controllerBindings.indices where controllerBindings[i].screen == id {
            controllerBindings[i].touchSize = nil
            controllerBindings[i].screen = nil
            controllerBindings[i].mainDuringSession = false
        }
    }

    /// 同名规则只有一条；空名称不收。nil 是显式旁路，不是删除规则。临时主屏只对有目标屏的规则有效。
    public mutating func bindController(_ name: String, to screen: ScreenID?, mainDuringSession: Bool = false) {
        guard !name.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else { return }
        let screen = screen.flatMap { id in screens.contains { $0.id == id } ? id : nil }
        if let i = controllerBindings.firstIndex(where: { $0.name == name }) {
            if controllerBindings[i].screen != screen { controllerBindings[i].touchSize = nil }
            controllerBindings[i].screen = screen
            controllerBindings[i].mainDuringSession = screen != nil && mainDuringSession
        } else {
            controllerBindings.append(ControllerBinding(name: name, screen: screen, mainDuringSession: mainDuringSession))
        }
    }

    public func binding(for controller: String) -> ControllerBinding? {
        controllerBindings.first { $0.name == controller }
    }

    /// 2.6.2 及以前「设为主屏」只在远程时生效，之后改为常驻、一启动就接管 Mac 主屏（#28）。从这些版本升上来的，
    /// 设过的主屏先撤掉：常驻的代价要在设置里看过确认框、重新选定才算数。running 还是 2.6.2 的（开发中没升版本号）不撤。
    /// 返回撤掉的那块
    public mutating func dropRemoteOnlyMain(running: Version) -> ScreenID? {
        let lastRemoteOnly = Version(major: 2, minor: 6, patch: 2)
        guard let main = mainScreen, let last = lastVersion, last <= lastRemoteOnly, running > lastRemoteOnly else { return nil }
        mainScreen = nil
        return main
    }

    /// 2.5.x 只读一块竖屏。优先取手机；原先的屏若纠正为 iPad，降级时也要读回它的开关和尺寸。
    var phoneForLegacyFields: ScreenConfig? {
        screens.first { $0.orientation == .portrait && $0.device.kind == .phone }
            ?? screens.first { $0.id == .phone && $0.orientation == .portrait && $0.device.kind == .tablet }
    }

    private enum CodingKeys: String, CodingKey {
        case screens, controllerBindings, mainScreen, nextSerialBlock, phoneScreen, gestures, screenshot, zoomSteps, phone, welcomed, updateSource, lastVersion
    }

    // 每一项都有默认值：以后加字段、或者手改漏了某项，都不会让整份配置被判为损坏
    public init(from decoder: any Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        let d = AppConfig()
        if c.contains(.screens) {
            // 逐项解：手改坏了的那一项（取值不认识、缺字段、分辨率不对、重了号）丢掉并记一笔，不连累别的。
            // 键在却不是列表就整份按损坏处理（ConfigStore 隔离原文件）：当成 2.5 的配置迁移的话，下次写盘就把列表覆盖了
            var seen = Set<ScreenID>()
            var screens: [ScreenConfig] = []
            for (i, item) in try c.decode([Lossy<ScreenConfig>].self, forKey: .screens).enumerated() {
                switch item.result {
                case .success(let screen) where screen.device.screen.isValid && !screen.serials.isEmpty && !seen.contains(screen.id):
                    seen.insert(screen.id)
                    screens.append(screen)
                case .success(let screen):
                    Log.warn("配置里第 \(i + 1) 块屏「\(screen.name)」数值不合格（分辨率不对、没有序列号或重了号），丢掉这一项")
                case .failure(let error):
                    Log.warn("配置里第 \(i + 1) 块屏解不开，丢掉这一项：\(error)")
                }
            }
            self.screens = screens.map { screen in
                var screen = screen
                if screen.name.hasPrefix("Snug ") {
                    screen.name = "UUFlow " + screen.name.dropFirst("Snug ".count)
                }
                return screen
            }
        } else {
            // 2.5 及以前：一块竖屏手机屏，开关和型号沿用；手改坏了的型号（缺字段、横着写、不是正数）用默认值
            let enabled = try c.decodeIfPresent(Bool.self, forKey: .phoneScreen) ?? true
            let phone = (try? c.decodeIfPresent(DeviceChoice.self, forKey: .phone)).flatMap { $0.screen.isValid ? $0 : nil } ?? .standard
            screens = [.legacyPhone(phone, enabled: enabled)]
        }
        var seenControllers = Set<String>()
        let bindings: [Lossy<ControllerBinding>]
        do {
            bindings = try c.decodeIfPresent([Lossy<ControllerBinding>].self, forKey: .controllerBindings) ?? []
        } catch DecodingError.typeMismatch {
            // 控制端规则可缺省，保留其他设置，沿用旧版对此字段的容错。
            Log.warn("控制端规则应为列表，忽略此字段")
            bindings = []
        }
        controllerBindings = bindings.enumerated().compactMap { index, item in
            guard case .success(let binding) = item.result else {
                Log.warn("配置里第 \(index + 1) 条控制端规则无效，丢掉这一项")
                return nil
            }
            let name = binding.name
            guard !name.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty, seenControllers.insert(name).inserted else {
                Log.warn("配置里的控制端规则名称为空或重复，丢掉这一项")
                return nil
            }
            let screen = binding.screen.flatMap { id in screens.contains { $0.id == id } ? id : nil }
            if binding.screen != nil, screen == nil { Log.warn("控制端「\(name)」绑定的屏已不存在，改为旁路") }
            return ControllerBinding(name: name, screen: screen, mainDuringSession: screen != nil && binding.mainDuringSession,
                                     keyboardMode: binding.keyboardMode, touchSize: binding.touchSize)
        }
        mainScreen = (try? c.decodeIfPresent(ScreenID.self, forKey: .mainScreen)).flatMap { id in screens.contains { $0.id == id } ? id : nil }
        nextSerialBlock = ((try? c.decodeIfPresent(Int.self, forKey: .nextSerialBlock)) ?? 0).clamped(to: 0...Self.maxSerialBlock)
        gestures = try c.decodeIfPresent(Bool.self, forKey: .gestures) ?? d.gestures
        screenshot = try c.decodeIfPresent(Bool.self, forKey: .screenshot) ?? d.screenshot
        zoomSteps = try c.decodeIfPresent(Int.self, forKey: .zoomSteps).map { $0.clamped(to: Self.zoomStepsRange) } ?? d.zoomSteps
        welcomed = try c.decodeIfPresent(Bool.self, forKey: .welcomed) ?? d.welcomed
        // updateSource 是旧版运行时更新配置。保留 CodingKey 仅用于明确兼容旧文件；新版本忽略且不写回。
        lastVersion = try? c.decodeIfPresent(Version.self, forKey: .lastVersion)
    }
}

/// 解不开也不抛的一项：列表里坏了的那一项单独丢掉，不让整个列表解不开
private struct Lossy<Value: Decodable>: Decodable {
    let result: Result<Value, any Error>

    init(from decoder: any Decoder) throws {
        result = Result { try Value(from: decoder) }
    }
}

extension AppConfig {
    public func encode(to encoder: any Encoder) throws {
        var c = encoder.container(keyedBy: CodingKeys.self)
        try c.encode(screens, forKey: .screens)
        try c.encode(controllerBindings, forKey: .controllerBindings)
        try c.encodeIfPresent(mainScreen, forKey: .mainScreen)
        try c.encode(nextSerialBlock, forKey: .nextSerialBlock)
        // 2.5 按保存的型号和尺寸建屏。没有可沿用的屏时，写成关着的默认手机。
        let legacy = phoneForLegacyFields
        try c.encode(legacy?.enabled ?? false, forKey: .phoneScreen)
        try c.encode(legacy?.device ?? .standard, forKey: .phone)
        try c.encode(gestures, forKey: .gestures)
        try c.encode(screenshot, forKey: .screenshot)
        try c.encode(zoomSteps, forKey: .zoomSteps)
        try c.encode(welcomed, forKey: .welcomed)
        try c.encodeIfPresent(lastVersion, forKey: .lastVersion)
    }
}
