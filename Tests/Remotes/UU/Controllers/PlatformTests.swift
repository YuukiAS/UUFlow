import Testing
@testable import RemoteUU
import SnugCore

@Suite("仅使用同一快照中唯一设备旁的图标")
struct PlatformTests {
    @Test func exact() {
        let header = UUElement(.text("全部设备"))
        let name = UUElement(.text("X"))
        let win = UUElement(.image("icon device win 20 on"))
        let mac = UUElement(.image("icon device macos 20 off"))
        func match(_ items: [UUElement]) -> KeyboardMode? {
            ControllerTable.platform(for: ["X"], in: [UUElement(.other, items)])
        }
        #expect(match([header, win, name]) == .windows)
        #expect(match([header, mac, name]) == .mac)
        #expect(match([win, name]) == nil)
        #expect(match([header, win, name, UUElement(.other), mac, name]) == nil)
        #expect(match([header, win, name, win, name]) == nil)
        #expect(match([header, win, name, mac, name]) == nil)
        #expect(match([header, win, name, UUElement(.image("unknown")), name]) == nil)
        #expect(match([header, UUElement(.image("icon device toolbar win")), name]) == nil)
        #expect(match([header, win, UUElement(.text("X2"))]) == nil)
        #expect(ControllerTable.platform(for: ["X","Y"], in: [UUElement(.other, [header, win, name])]) == nil)
    }

    @Test func duplicatesBeforeDeduplication() {
        let row = UUElement(.row, [.init(.text("X")), .init(.text("远程控制"))])
        func detect(_ rows: [UUElement]) -> KeyboardMode? {
            ControllerTable.platform(in: [.init(.other, [.init(.text("本机被控中")), .init(.table, rows),
                .init(.other, [.init(.text("全部设备")), .init(.image("icon device win 20 on")), .init(.text("X"))])])])
        }
        #expect(detect([row]) == .windows)
        #expect(detect([row, row]) == nil)
        let duplicate = ControllerTable(windows: [.init(.other, [.init(.text("本机被控中")), .init(.table, [row, row])])])
        #expect(duplicate.names.count != 1)
    }

    @Test func missingNameDoesNotMakeOtherRowUnique() {
        let a = UUElement(.row, [.init(.text("A")), .init(.text("远程控制"))])
        let b = UUElement(.row, [.init(.text("远程控制")), .init(.text("连接时长 02:00"))])
        let result = ControllerTable(windows: [.init(.other, [.init(.text("本机被控中")), .init(.table, [a, b])])])
        #expect(result.names.isEmpty)
    }
}
