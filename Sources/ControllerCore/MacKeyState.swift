/// 发送端按事件当刻的左右位判断边沿。接收端独立检查 HID 和会话层，任何一层按住都要等待。
public enum MacKeyState {
    private static let modifiers: [(left: UInt16, right: UInt16, lhs: UInt64, rhs: UInt64, mask: UInt64)] = [
        (59, 62, 1, 8192, 1 << 18), (58, 61, 32, 64, 1 << 19),
        (55, 54, 8, 16, 1 << 20), (56, 60, 2, 4, 1 << 17)
    ]

    public static func edge(_ key: UInt16, flags: UInt64) -> Bool? {
        if key == 63 { return flags & (1 << 23) != 0 }
        guard let m = modifiers.first(where: { key == $0.left || key == $0.right }),
              (flags & m.mask != 0) == (flags & (m.lhs | m.rhs) != 0) else { return nil }
        return flags & (key == m.left ? m.lhs : m.rhs) != 0
    }

    public static func controlAlone(_ key: UInt16, flags: UInt64) -> Bool {
        guard key == 59 || key == 62, flags & (1 << 23) == 0 else { return false }
        // 漏掉另一侧按下时，仍以本次边沿携带的左右位阻止误切。
        for m in modifiers {
            if key == m.left {
                if flags & m.rhs != 0 { return false }
            } else if key == m.right {
                if flags & m.lhs != 0 { return false }
            } else if flags & (m.mask | m.lhs | m.rhs) != 0 { return false }
        }
        return true
    }

    public static func clear(action: UInt16?, flags: (Int) -> UInt64, key: (Int, UInt16) -> Bool) -> Bool {
        for source in 0...1 {
            let current = flags(source)
            if current & (1 << 23) != 0 { return false }
            for m in modifiers {
                if current & (m.mask | m.lhs | m.rhs) != 0 || key(source, m.left) || key(source, m.right) {
                    return false
                }
            }
            if let action, key(source, action) { return false }
        }
        return true
    }
}
