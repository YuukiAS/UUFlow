import Foundation
import Testing
import SnugCore
@testable import SnugSystem

struct ApplicationReadTests {
    @MainActor @Test func partialBatchRevokesBeforeNextRead() async {
        let apps = (1...3).map { RunningApp(pid: Int32($0), app: AppInfo(bundleID: "test.\($0)", name: "A", path: nil), windows: []) }
        var missing = [String]()
        let rows = await WindowService.collect(apps, read: { app in
            if app.pid == 1 { return nil }
            if app.pid == 2 {
                #expect(missing == ["test.1"])
                var item = app
                item.complete = false
                return item
            }
            #expect(missing == ["test.1", "test.2"])
            return app
        }, unavailable: { missing.append($0.app.bundleID) })
        #expect(rows.map(\.pid) == [2, 3])
        #expect(missing == ["test.1", "test.2"])
    }

    @MainActor @Test func failedSiblingIsIdentifiedByProcess() async {
        let app = AppInfo(bundleID: "example", name: "A", path: nil)
        let apps = [1, 2].map { RunningApp(pid: Int32($0), app: app, windows: []) }
        var failed = [Int32]()
        let rows = await WindowService.collect(apps, read: { $0.pid == 2 ? nil : $0 },
                                               unavailable: { failed.append($0.pid) })
        #expect(rows.map(\.pid) == [1])
        #expect(failed == [2])
    }

    @Test func unreadableMetadata() throws {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        let url = root.appendingPathComponent("Test.app")
        let contents = url.appendingPathComponent("Contents")
        try FileManager.default.createDirectory(at: contents, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: root) }
        let plist = contents.appendingPathComponent("Info.plist")
        try FileManager.default.createDirectory(at: plist, withIntermediateDirectories: false)
        let first = AppService.read(roots: [root.path], extras: [])
        #expect(first.items.isEmpty && first.failed == [root.path] && first.unread == [url.path])
        try FileManager.default.removeItem(at: plist)
        let data = try PropertyListSerialization.data(fromPropertyList: ["CFBundleIdentifier": "example.a"], format: .binary, options: 0)
        try data.write(to: plist)
        let second = AppService.read(roots: first.failed, extras: [])
        #expect(second.items.first?.app.path == url.path && second.failed.isEmpty)
    }

    @Test func replacedAtSamePath() throws {
        let url = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString + ".app")
        let contents = url.appendingPathComponent("Contents")
        try FileManager.default.createDirectory(at: contents, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: url) }
        let target = AppInfo(bundleID: "example.a", name: "A", path: url.path)
        #expect(!AppService.matches(target, at: url))
        for bundle in ["example.a", "example.b", ""] {
            let data = try PropertyListSerialization.data(fromPropertyList: ["CFBundleIdentifier": bundle], format: .binary, options: 0)
            try data.write(to: contents.appendingPathComponent("Info.plist"), options: .atomic)
            #expect(AppService.matches(target, at: url) == (bundle == "example.a"))
        }
    }
}
