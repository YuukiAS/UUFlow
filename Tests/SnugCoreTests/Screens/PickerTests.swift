import Testing
@testable import SnugCore

@MainActor
struct PickerTests {
    @Test func scrollDuringPartialRead() {
        let pages = TouchPages()
        pages.open(.search)
        pages.query = "editor"
        pages.position = .app("K")
        pages.suspend()
        pages.resume()
        let visible: Set<TouchPages.Row> = [.app("M")]
        pages.scrolled(to: .app("M"), available: visible, reading: true, user: false)
        #expect(pages.position == .app("K"))
        pages.scrolled(to: .app("M"), available: visible, reading: true, user: true)
        pages.suspend()
        pages.resume()
        #expect(pages.position == .app("M"))
    }

    @Test(arguments: [59.999, 60.0, 60.001])
    func shortBreak(_ seconds: Double) async throws {
        let rig = try Rig()
        let pages = TouchPages()
        func send(_ names: [String]) async {
            rig.set.setSessionWishes(names.isEmpty ? [] : [rig.desk.wish], owner: "test", controllers: names)
            await rig.set.idle()
            pages.bind(rig.set.state.pickerGeneration)
        }
        await send(["A"])
        pages.open(.search)
        pages.query = "项目"
        pages.position = .window(finder.key)
        let start = rig.timeline.now
        await send([])
        pages.suspend()
        pages.suspend()
        #expect(!pages.active && pages.query.isEmpty)
        rig.timeline.advance(start + seconds - rig.timeline.now)
        await send(["A"])
        pages.resume()
        #expect(pages.active == (seconds <= 60))
        #expect(pages.query == (seconds <= 60 ? "项目" : ""))
        #expect(pages.position == (seconds <= 60 ? .window(finder.key) : nil))
        pages.open(.search)
        pages.query = "draft"
        pages.suspend()
        await send(["B"])
        pages.resume()
        #expect(pages.query.isEmpty && !pages.active && pages.position == nil)
    }

    @Test func freshSearch() {
        let pages = TouchPages()
        pages.open(.search)
        pages.query = "terminal"
        pages.position = .app("test")
        pages.query = "editor"
        #expect(pages.position == nil)
        pages.position = .window(finder.key)
        pages.close()
        pages.resume()
        #expect(!pages.active && pages.query.isEmpty && pages.position == nil)
        pages.open(.model)
        pages.query = "iPad"
        pages.suspend()
        pages.resume()
        #expect(!pages.active && pages.query.isEmpty)
    }

    @Test func currentFirstOnlyInPicker() async throws {
        let rig = try Rig()
        await rig.ready()
        await rig.pull(ghostty)
        await rig.pull(finder)
        let desk = try #require(rig.set.state.desks[.phone])
        #expect(desk.pickerWindows == [finder, ghostty])
        #expect(desk.railWindows(limit: 3) == [ghostty, finder])
    }

    @Test func partialCatalog() {
        var status = CatalogProgress()
        let x = AppInfo(bundleID: "x", name: "X", path: nil)
        let y = AppInfo(bundleID: "y", name: "Y", path: nil)
        let task = RunningApp(pid: 8, app: x, windows: [])
        status.recheck(x)
        status.checked(missing: [task])
        #expect(!status.canOpen(x) && status.canOpen(y))
        #expect(!status.canReturn(x) && !status.canReturn(y))
        status.windows = .partial
        #expect(!status.canReturn(x) && status.canReturn(y))
        status.failedReading(y)
        #expect(!status.canReturn(y))
        status.checked(missing: [task])
        #expect(status.canReturn(y))
        status.windows = .reading
        status.checked(missing: [])
        #expect(status.canOpen(x))
        #expect(!status.ready && !status.partial)
        status.apps = .ready
        #expect(!status.ready && !status.partial)
        status.windows = .partial
        #expect(!status.ready && status.partial)
        status.apps = .partial
        status.windows = .ready
        #expect(!status.ready && status.partial)
        status.apps = .ready
        #expect(status.ready && !status.partial)
    }
}
