import Foundation
import Observation

/// 搜索只保留文字和定位行。旧窗口的焦点、操作和点击目标都不带进新面板。
@MainActor
@Observable
package final class TouchPages {
    package enum Page { case search, model }
    package enum Row: Hashable { case app(String), window(WindowKey) }
    package private(set) var page: Page?
    package var query = "" {
        didSet { if oldValue != query { position = nil } }
    }
    package var position: Row?
    package var hasVisibleTarget = false
    package var active: Bool { page != nil }
    package var trimmedQuery: String { query.trimmingCharacters(in: .whitespaces) }
    package private(set) var requestFocus = false
    private var generation: Int?
    private var saved: (String, Row?)?

    package init() {}

    package func scrolled(to row: Row?, available: Set<Row>, reading: Bool, user: Bool) {
        guard page == .search, let row, available.contains(row) else { return }
        // 回填时布局可能先报告首行。手动滚动始终覆盖上一次的定位。
        if reading, !user, let position, !available.contains(position) { return }
        position = row
    }

    package func bind(_ generation: Int) {
        guard self.generation != generation else { return }
        close()
        self.generation = generation
    }

    package func open(_ page: Page) {
        close()
        self.page = page
        requestFocus = true
    }

    package func close() {
        saved = nil
        page = nil
        query = ""
        position = nil
        requestFocus = false
    }

    package func suspend() {
        hasVisibleTarget = false
        guard active else { return }
        let draft = page == .search ? (query, position) : nil
        close()
        saved = draft
    }

    package func resume() {
        guard let saved else { return }
        self.saved = nil
        page = .search
        query = saved.0
        position = saved.1
    }
}

package struct CatalogProgress: Equatable {
    package enum Stage { case reading, partial, ready }
    package var windows = Stage.reading
    package var apps = Stage.reading
    package var ready: Bool { windows == .ready && apps == .ready }
    package var partial: Bool { windows == .partial || apps == .partial }
    private var rechecking = Set<String>()
    private var unread = Set<String>()
    package mutating func recheck(_ app: AppInfo) {
        windows = .reading
        rechecking.insert(app.bundleID)
    }
    package mutating func checked(missing: [RunningApp]) {
        unread = Set(missing.map(\.app.bundleID))
        rechecking.formIntersection(unread)
    }
    /// 不等其余应用的异步读取完成，先撤回此应用的旧恢复入口。
    package mutating func failedReading(_ app: AppInfo) {
        unread.insert(app.bundleID)
    }
    package func canReturn(_ app: AppInfo) -> Bool {
        windows != .reading && canUseWindows(of: app)
    }
    package func canUseWindows(of app: AppInfo) -> Bool { !unread.contains(app.bundleID) && canOpen(app) }
    package func canOpen(_ app: AppInfo) -> Bool { !rechecking.contains(app.bundleID) }
    package init() {}
}
