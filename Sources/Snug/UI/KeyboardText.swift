import SnugCore

/// 设置与只读菜单共用同一组状态名称。
enum KeyboardText {
    static let enable = "启用自动接管"
    static let policy = "启用后，键盘助手会跟随本次选择。下次连接时按控制端规则接管。"
    static let stop = "停用自动接管"
    static let stops = "停用后，键盘增强将保持关闭，直到你重新启用或手动选档。"
    static let waiting = "正在等待键盘助手确认"
    static let failed = "切换结果尚未确认，请检查键盘助手。"
    static let linked = "键盘助手已接入，正在等待连接"
    static let inactive = "键盘增强已关闭"
    static let update = "更新键盘助手后可启用自动接管。"
    static let controller = "控制端"
    static let current = "当前控制端"
    static let last = "上次确认"
    static let unconfirmed = "待确认"
    static let screen = "当前屏幕"
    static let touchScreen = "触屏工作区"
    static let desktop = "普通桌面"
    static let paused = "本次选档已暂停"
    static let pauseHint = "连接恢复并确认后，可重新选择键盘模式。"
    static let releaseHint = "请先松开按键，待连接确认后再选档。"
    static let handoffHint = "请松开整组按键，等待键盘助手确认。"
    static let automaticHint = "自动按控制端规则选档，手动选择仅本次有效。"
    static let plan = "键盘计划"
    static let planOnly = "仅记录本次选择。键盘助手接入后才能执行。"
    static let pendingPlan = "已选模式仅对本次有效，实际键位尚未确认。"
    static let bypass = "屏幕旁路"
    static let keyboard = "键盘"
    static let session = "本次键盘"
    static let automatic = "自动"
    static let windows = "Windows"
    static let mac = "Mac"
    static let off = "不接管"
    static let held = "沿用"
    static let manual = "手动"
    static let duration = "仅本次有效，结束后恢复自动"
    static let unknown = "自动识别暂不可用"
    static let missing = "键盘增强：未安装"
    static let disconnected = "键盘增强：尚未接入"
    static let unavailable = "键盘增强：暂不可用"
    static let applied = "已生效"
    static let releasing = "正在等待松键"
    static let releaseUnknown = "松键未确认，请松开按键"
    static let rules = "控制端规则"
    static let persistent = "长期设置"
    static let binding = "绑定屏幕"
    static let mode = "键盘模式"
    static let save = "保存长期规则"
    static let cancel = "取消"
    static let running = "运行中"

    static let lost = "控制端识别暂不可用"
    static let choose = "暂不接管，可在本次键盘中选择模式。"
    static let retry = "设置未保存"
    static let alwaysBypass = "始终旁路"
    static let remote = "远程中"
    static let reconnecting = "连接中断"

    static func label(_ mode: KeyboardMode?) -> String {
        switch mode {
        case nil: automatic
        case .windows: windows
        case .mac: mac
        case .off: off
        }
    }
}

extension AppState {
    var awaitingRelease: Bool { keyboardService == .releasing || keyboardService == .releaseUnknown }

    var selectionHint: String {
        if simulatesKeyboard {
            if awaitingRelease { return "点「模拟松键」完成交接，无需操作实体键盘。" }
            if keyboardLink == .manual && keyboardService == .disconnected {
                return "先点「启用自动接管」启动模拟助手，仅在本窗口有效。"
            }
        }
        if awaitingRelease { return keyboard.active ? KeyboardText.handoffHint : KeyboardText.releaseHint }
        if !keyboard.active {
            return KeyboardText.pauseHint
        }
        switch keyboardService {
        case .missing, .disconnected: return KeyboardText.planOnly
        case .unavailable: return KeyboardText.pendingPlan
        case .applied, .releasing, .releaseUnknown:
            return keyboard.selection == nil ? KeyboardText.automaticHint : KeyboardText.duration
        }
    }

    var keyboardPlan: String {
        if !keyboard.active && connection != .idle { return KeyboardText.paused }
        if keyboard.unknown { return KeyboardText.off }
        let source = keyboard.selection != nil ? KeyboardText.manual : keyboard.held ? KeyboardText.held : KeyboardText.automatic
        return source + " " + KeyboardText.label(keyboard.mode)
    }

    var keyboardResult: String {
        switch keyboardService {
        case .missing: KeyboardText.missing
        case .disconnected: simulatesKeyboard ? "模拟助手未启用" : helperClosed ? KeyboardText.inactive : KeyboardText.disconnected
        case .unavailable: KeyboardText.unavailable
        case .releasing: simulatesKeyboard ? "正在等待模拟松键" : KeyboardText.releasing
        case .releaseUnknown: simulatesKeyboard ? "模拟松键未确认" : KeyboardText.releaseUnknown
        case .applied: keyboard.mode == .off ? KeyboardText.off : simulatesKeyboard ? "模拟键盘已生效" : KeyboardText.applied
        }
    }

    var keyboardNotice: String? {
        if keyboard.active && !keyboard.observed && connection == .connected { return KeyboardText.lost }
        if keyboard.unknown || (keyboard.held && keyboard.observed) { return KeyboardText.unknown }
        return nil
    }

    var currentScreenName: String {
        if let watchedScreen, let screen = screen(watchedScreen) { return screen.name }
        if streamedDisplay != nil { return KeyboardText.bypass }
        return KeyboardText.unconfirmed
    }

    var currentScreenMode: String {
        guard let watchedScreen, let desk = desks.desks[watchedScreen] else { return KeyboardText.screen }
        return desk.behavior.touch && !desk.desktop ? KeyboardText.touchScreen : KeyboardText.desktop
    }
}
