// App 资源库的搜索：点首页的搜索框进入，空着时按字母分组列出全部 App（同 iOS 的 App 资源库），
// 输入后搜 App 名（中文、英文、拼音、首字母）和窗口标题（见 AppList.search）。取消、或从结果里打开了东西就退出
import AppKit
import SnugCore
import SwiftUI

struct SearchPage: View {
    let catalog: AppCatalog
    @Bindable var search: TouchPages
    let panel: PanelState
    let intents: any TouchIntents
    @FocusState private var focused: Bool
    @State private var userScrolling = false
    @Environment(\.topTrailingClear) private var topTrailingClear

    private var query: String { search.trimmedQuery }

    var body: some View {
        VStack(spacing: 0) {
            HStack(spacing: TouchTokens.Space.m) {
                SearchBar {
                    TextField("搜索 App", text: $search.query)
                        .textFieldStyle(.plain)
                        .focused($focused)
                    ClearButton(text: $search.query)
                }
                BarButton(title: "取消") { search.close() }
            }
            .padding(.horizontal, TouchTokens.Space.margin)
            .padding(.trailing, topTrailingClear)
            .padding(.top, TouchTokens.Space.m)
            .padding(.bottom, TouchTokens.Space.l)
            results
        }
        // 面板在进入搜索时才成为键盘焦点，等它一拍再聚焦输入框
        .task {
            try? await Task.sleep(for: .milliseconds(50))
            guard !Task.isCancelled, search.page == .search, search.requestFocus else { return }
            focused = true
        }
    }

    private var results: some View {
        let groups = query.isEmpty ? AppList.grouped(catalog.installed) : []
        let result = AppList.search(query, installed: query.isEmpty ? [] : catalog.installed,
                                    running: query.isEmpty ? [] : catalog.running)
        let pending = query.isEmpty ? catalog.progress.apps != .ready : !catalog.progress.ready
        let available = Set((groups.flatMap(\.apps).map { TouchPages.Row.app($0.id) }
                            + result.apps.map { TouchPages.Row.app($0.id) }
                            + result.windows.map { TouchPages.Row.window($0.key) }))
        let position = Binding<TouchPages.Row?>(get: { search.position }, set: { row in
            let event = NSApp.currentEvent?.type
            search.scrolled(to: row, available: available, reading: pending,
                            user: userScrolling || event == .scrollWheel || event == .leftMouseDragged)
        })
        return ScrollView {
            LazyVStack(alignment: .leading, spacing: TouchTokens.Space.s) {
                if pending {
                    HStack {
                        Text(catalog.progress.partial ? WorkspaceText.partial :
                                catalog.progress.apps == .reading ? WorkspaceText.readingApps : WorkspaceText.loading)
                        if catalog.progress.partial {
                            BarButton(title: WorkspaceText.retry) { catalog.retryMissing() }
                        }
                    }.frame(minHeight: 48)
                }
                if query.isEmpty {
                    if groups.isEmpty && !pending { EmptyCatalog(catalog: catalog) }
                    ForEach(groups) { group in
                        sectionTitle(group.letter)
                        ForEach(group.apps) { item in
                            appRow(item.app).card().id(TouchPages.Row.app(item.id))
                        }
                    }
                } else if result.isEmpty && !pending {
                    EmptyState(symbol: "magnifyingglass", title: "无结果", text: "没有与「\(query)」相符的 App 或窗口")
                } else {
                    if !result.apps.isEmpty { sectionTitle("App") }
                    ForEach(result.apps) { app in
                        appRow(app).card().id(TouchPages.Row.app(app.id))
                    }
                    if !result.windows.isEmpty { sectionTitle("窗口") }
                    ForEach(result.windows) { window in
                        windowRow(window).card().id(TouchPages.Row.window(window.key))
                    }
                }
            }
            .scrollTargetLayout()
            .padding(.horizontal, TouchTokens.Space.margin)
            .padding(.bottom, TouchTokens.Space.xxl)
        }
        .scrollPosition(id: position, anchor: .top)
        .scrollIndicators(.never)
        .modifier(SearchScrolling(active: $userScrolling))
    }

    private func sectionTitle(_ title: String) -> some View {
        Text(title).font(TouchTokens.Font.label.font.weight(.semibold))
            .foregroundStyle(.secondary)
            .padding(.leading, TouchTokens.Space.xs)
            .padding(.top, TouchTokens.Space.s)
    }

    private func appRow(_ app: AppInfo) -> some View {
        let running = catalog.running(app)
        let quitting = running.map { panel.quitting.contains($0.pid) } ?? false
        let subtitle = quitting ? "正在退出" : running?.windowSummary ?? "未打开"
        return ResultRow(icon: catalog.icon(for: app), title: app.name, subtitle: subtitle) {
            intents.open(app)
        }
        .disabled(quitting || !catalog.progress.canOpen(app))
    }

    private func windowRow(_ window: WindowInfo) -> some View {
        ResultRow(icon: catalog.icon(for: window), title: window.displayTitle, subtitle: window.app) {
            intents.pull(window)
        }
        .modifier(WindowTarget())
        .disabled(panel.quitting.contains(window.key.pid) || panel.closing.contains(window.key))
    }
}

private struct SearchScrolling: ViewModifier {
    @Binding var active: Bool
    func body(content: Content) -> some View {
        if #available(macOS 15, *) {
            content.onScrollPhaseChange { _, phase in
                active = phase == .interacting || phase == .decelerating
            }
        } else {
            content
        }
    }
}

struct EmptyCatalog: View {
    let catalog: AppCatalog
    var body: some View {
        VStack(spacing: TouchTokens.Space.s) {
            Label(WorkspaceText.noApps, systemImage: "square.grid.2x2")
            BarButton(title: WorkspaceText.refresh) { catalog.reloadEmpty() }
        }.padding(.vertical, 16).frame(maxWidth: .infinity)
    }
}

private struct ResultRow: View {
    let icon: NSImage
    let title: String
    let subtitle: String
    let action: () -> Void

    var body: some View {
        Button(action: action) {
            AppRowLabel(icon: icon, title: title, subtitle: subtitle).padding(TouchTokens.Space.l)
        }
        .buttonStyle(PressableStyle())
    }
}
