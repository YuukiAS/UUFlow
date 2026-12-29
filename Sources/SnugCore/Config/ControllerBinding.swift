// UU 读到的控制端名称绑定到一块已配置屏幕；screen 为 nil 时显式旁路。
// 名称保持 UU 实际给出的原文，匹配也按原文精确匹配，避免把相似设备误认成另一台。
import Foundation

public struct ControllerBinding: Codable, Equatable, Hashable, Sendable, Identifiable {
    public let name: String
    public var screen: ScreenID?
    /// 只在这条控制端路由生效的远程会话里，把目标屏临时设为主屏；不写入 AppConfig.mainScreen
    public var mainDuringSession: Bool

    /// nil 保留旧设置，明确关闭时即使平台可识别也不启用。
    public var keyboardMode: KeyboardMode?
    public var touchSize: TouchSize?

    public var id: String { name }

    public init(name: String, screen: ScreenID?, mainDuringSession: Bool = false, keyboardMode: KeyboardMode? = nil, touchSize: TouchSize? = nil) {
        self.name = name
        self.keyboardMode = keyboardMode
        self.touchSize = screen == nil ? nil : touchSize
        self.screen = screen
        self.mainDuringSession = screen != nil && mainDuringSession
    }

    private enum CodingKeys: String, CodingKey {
        case name, screen, mainDuringSession, keyboardMode, touchSize
    }

    public init(from decoder: any Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        name = try c.decode(String.self, forKey: .name)
        screen = try c.decodeIfPresent(ScreenID.self, forKey: .screen)
        if screen != nil, c.contains(.touchSize) {
            do { touchSize = try c.decodeIfPresent(TouchSize.self, forKey: .touchSize) }
            catch { Log.warn("触屏显示大小无效，沿用自动设置") }
        }
        if c.contains(.keyboardMode) {
            do { keyboardMode = try c.decode(KeyboardMode.self, forKey: .keyboardMode) }
            catch {
                Log.warn("控制端键盘模式无效，保留屏幕规则并关闭增强")
                keyboardMode = .off
            }
        }
        let requestedMain = try c.decodeIfPresent(Bool.self, forKey: .mainDuringSession) ?? false
        mainDuringSession = screen != nil && requestedMain
    }

    public func encode(to encoder: any Encoder) throws {
        var c = encoder.container(keyedBy: CodingKeys.self)
        try c.encode(name, forKey: .name)
        try c.encode(screen, forKey: .screen)
        try c.encodeIfPresent(keyboardMode, forKey: .keyboardMode)
        if screen != nil { try c.encodeIfPresent(touchSize, forKey: .touchSize) }
        if mainDuringSession { try c.encode(true, forKey: .mainDuringSession) }
    }
}
