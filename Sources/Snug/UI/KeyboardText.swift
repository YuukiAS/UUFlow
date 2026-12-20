import SnugCore

/// 设置与只读菜单共用同一组状态名称。
enum KeyboardText {
    static let controller = "控制端"
    static let current = "当前控制端"
    static let last = "上次确认"
    static let unconfirmed = "待确认"
    static let screen = "当前屏幕"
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
    var keyboardPlan: String {
        if keyboard.unknown { return KeyboardText.off }
        let source = keyboard.selection != nil ? KeyboardText.manual : keyboard.held ? KeyboardText.held : KeyboardText.automatic
        return source + " " + KeyboardText.label(keyboard.mode)
    }

    var keyboardResult: String {
        switch keyboardService {
        case .missing: KeyboardText.missing
        case .disconnected: KeyboardText.disconnected
        case .unavailable: KeyboardText.unavailable
        case .applied: keyboard.mode == .off ? KeyboardText.off : KeyboardText.applied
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
}
