// 手机、平板屏上的「App 资源库」：盖住整块屏（连这块屏上的菜单栏一起），看起来像手机上的原生 App。每块屏一份，只管这块屏。
// 竖屏（宽 < 高）一栏：
//   顶部固定一行：左边返回键（放着窗口时才有，那一行一直留着，有没有返回键内容都不跳），右边「退出这块屏」「型号」；
//   标题和搜索框跟着列表滚走，分段控件「运行中 / 全部」滚到顶就停住、一直看得见，滚回顶部时页眉完整恢复。
//   - 运行中：在跑的 App，窗口挂在各自的 App 下（见 TouchAppCard）。放着窗口时它的 App 单列在最上面「当前 App」，其余在「其他 App」
//   - 全部：本机所有 App 的图标网格，按字典序，正在运行的下方有圆点
// 横屏（手机横拿、平板横屏）两栏：高度只有五六百点，左边 App 列表（小标题、搜索、分段控件），右边选中 App 的窗口，不用上下来回翻。
// 平板屏右上角约 45 点压着 UU 的圆形菜单按钮（V6），右上角的按钮往左让开（读环境值 topTrailingClear，搜索页、型号页同样）。
// - 搜索：见 TouchSearchPage；型号：见 TouchModelPage
// - 退出这块屏：页眉里再问一次，讲明窗口会还原、下次远程恢复
// - 取消主屏：只在设为主屏的那块屏上有（主屏常驻，手机上要能一键改回），同样在页眉里再问一次
// - 正在打开、正在放、正在调整比例、正在退出：整屏讲明是哪个 App、哪个窗口、哪台设备；出了问题：顶部写明出了什么事、怎么办
// 每次回到列表、每次出了问题都从最上面看起。文字只用短词，图标全用 SF Symbols
import AppKit
import SnugCore
import SwiftUI

/// 目录里有记录不等于能点。只统计滚动区内有足够点击面积的可用窗口行。
private struct VisibleTarget: PreferenceKey {
    static let defaultValue = false
    static func reduce(value: inout Bool, nextValue: () -> Bool) {
        let visible = nextValue()
        value = value || visible
    }
}

struct WindowTarget: ViewModifier {
    @Environment(\.isEnabled) private var enabled
    @State private var visible = false

    func body(content: Content) -> some View {
        content.onGeometryChange(for: Bool.self) { proxy in
            guard let viewport = proxy.bounds(of: .scrollView) else { return false }
            let hit = viewport.intersection(CGRect(origin: .zero, size: proxy.size))
            return hit.height >= 44 && hit.width >= 44
        } action: { visible = $0 }
        .preference(key: VisibleTarget.self, value: enabled && visible)
    }
}

struct TouchHomeView: View {
    let screen: ScreenID
    let state: AppState
    let catalog: AppCatalog
    let pages: TouchPages
    let intents: any TouchIntents

    @State private var choosingMode = false
    @State private var tab: Tab
    @State private var confirming: Confirm?
    /// 横屏时左栏选中的 App；没选过就跟着放着的窗口、再不然第一个
    @State private var selected: Int32?
    @Environment(\.topTrailingClear) private var topTrailingClear

    /// tab、confirming、selected：渲染样例用
    init(screen: ScreenID, state: AppState, catalog: AppCatalog, pages: TouchPages, intents: any TouchIntents,
         tab: Tab? = nil, confirming: Confirm? = nil, selected: Int32? = nil) {
        self.screen = screen
        self.state = state
        self.catalog = catalog
        self.pages = pages
        self.intents = intents
        _tab = State(initialValue: tab ?? (state.panel(screen).pickerWindows.isEmpty ? .running : .recent))
        _confirming = State(initialValue: confirming)
        _selected = State(initialValue: selected)
    }

    enum Tab: CaseIterable, Identifiable {
        case recent, running, all
        var id: Self { self }
        var title: String {
            switch self {
            case .recent: WorkspaceText.recent
            case .running: WorkspaceText.running
            case .all: WorkspaceText.all
            }
        }
    }

    /// 在等再点一下确认的：退出哪个 App、关哪个窗口、退出这块屏。同一时刻只有一个；
    /// 有了别的动作、换了页、收起了列表就作废，防误触要的是连着按两下
    enum Confirm: Equatable {
        case dismissScreen
        case cancelMain
    }

    /// 退出这块屏的图标：右上角的按钮、确认卡和「正在退出」共用
    static let dismissSymbol = "rectangle.portrait.and.arrow.forward"
    /// 取消主屏的图标：和设置里「设为主屏」同一个
    static let mainSymbol = "menubar.rectangle"
    private static let top = "top"
    private var panel: PanelState { state.panel(screen) }
    private var config: ScreenConfig? { state.screen(screen) }
    private struct Visit: Equatable {
        let visible: Bool
        let request: UUID?
    }

    var body: some View {
        GeometryReader { geo in
            ZStack {
                switch pages.page {
                case .search:
                    VStack(spacing: 0) {
                        if let notice = panel.notice { searchNotice(notice) }
                        SearchPage(catalog: catalog, search: pages, panel: panel, intents: intents)
                        if panel.pendingPick != nil { footer.frame(height: 56) }
                    }
                case .model: TouchModelPage(screen: screen, state: state, pages: pages, intents: intents)
                case nil:
                    if panel.waitingForReplacement {
                        VStack(spacing: 18) {
                            ProgressView()
                            Text(WorkspaceText.waiting)
                            Button { intents.showList() } label: {
                                Text(WorkspaceText.missing).frame(minWidth: 48, minHeight: 48).contentShape(Rectangle())
                            }.buttonStyle(PressableStyle())
                        }
                    } else {
                        VStack(spacing: 0) {
                            if config?.device.kind == .tablet && geo.size.width >= 640 { split(width: geo.size.width) }
                            else if geo.size.width > geo.size.height { compactHome(narrow: geo.size.width < 600) }
                            else { home }
                            Divider()
                            footer.frame(height: 56)
                        }
                    }
                }
                if let busy = BusyView.Content(panel.work, catalog: catalog, screen: config) {
                    BusyView(content: busy).transition(.opacity)
                }
            }
        }
        .animation(.easeOut(duration: MotionTokens.standard), value: panel.work)
        .background(TouchTokens.Color.background)
        .disabled((panel.preparing && !state.canPick(on: screen)) || !state.desks.matchesStream(panel.surface))
        .onPreferenceChange(VisibleTarget.self) { [pages] value in
            MainActor.assumeIsolated { pages.hasVisibleTarget = value }
        }
        // 同一拍进入选窗并指定应用时，只执行一次导航，不能再被默认的最近页覆盖。
        .onChange(of: Visit(visible: panel.listVisible, request: state.requestedApp?.id), initial: true) { before, after in
            if before.visible != after.visible { confirming = nil }
            guard after.visible else { return }
            if let request = state.requestedApp, request.screen == screen {
                tab = .running
                selected = request.app.pid
                state.requestedApp = nil
            } else if !before.visible {
                tab = panel.pickerWindows.isEmpty ? .running : .recent
            }
        }
        .onChange(of: panel.work) { confirming = nil }
        .onChange(of: panel.retryApp) { _, app in
            if let app { catalog.refreshAfterFailure(app) }
        }
        .confirmationDialog(WorkspaceText.mode, isPresented: $choosingMode) {
            Button(WorkspaceText.desktop) { intents.useDesktop() }
            Button(WorkspaceText.keep) { choosingMode = false }
            Button(WorkspaceText.cancel, role: .cancel) {}
        }
        .onChange(of: tab) { confirming = nil }
        .onChange(of: pages.active) { _, active in
            confirming = nil
            if !active && !panel.pickerWindows.isEmpty { tab = .recent }
        }
    }

    private var recovery: AppList.Action? {
        guard let app = panel.retryApp, catalog.progress.canReturn(app), panel.work == nil,
              let retry = AppList.recovery(app, installed: catalog.installed, running: catalog.running) else { return nil }
        if case .open = retry, !catalog.progress.ready { return nil }
        if case .pull(let window) = retry,
           panel.closing.contains(window.key) || panel.quitting.contains(window.key.pid) { return nil }
        return retry
    }

    @ViewBuilder private func searchNotice(_ notice: Desk.Notice) -> some View {
        if let action = recovery {
            HStack {
                Text(notice.text.headline).lineLimit(2).truncationMode(.middle)
                Spacer()
                let title = if case .pull = action { WorkspaceText.returnWindow } else { WorkspaceText.retryOpen }
                BarButton(title: title) {
                    guard recovery == action, state.canPick(on: screen) else { return }
                    switch action {
                    case .open(let app): intents.open(app)
                    case .pull(let window): intents.pull(window)
                    }
                }.fixedSize()
            }.frame(minHeight: 48).padding(.horizontal, TouchTokens.Space.margin)
                .padding(.trailing, topTrailingClear)
        } else {
            NoticeBanner(notice: notice, intents: intents)
        }
    }

    /// 等待时复用首页底栏。点选前后窗口行的高度和命中位置保持一致。
    @ViewBuilder private var footer: some View {
        if let pending = panel.pendingPick {
            HStack(spacing: 10) {
                Text(WorkspaceText.preparing).fixedSize()
                Group {
                    switch pending {
                    case .window(let window): Text(window.displayTitle)
                    case .app(let app): Text(app.name)
                    }
                }
                .lineLimit(1).truncationMode(.middle)
                Spacer(minLength: 0)
                BarButton(title: WorkspaceText.cancel) { intents.cancelPick() }
                    .frame(minWidth: 48, minHeight: 48).fixedSize()
            }
            .padding(.horizontal, 12)
            .background(Color(nsColor: .windowBackgroundColor))
        } else {
            WorkspaceNavigation(screen: screen, state: state, intents: intents, side: false, catalog: catalog, home: true)
        }
    }

    private var needsStatus: Bool {
        tab == .all ? catalog.progress.apps != .ready : !catalog.loaded
    }

    private var loading: some View {
        HStack {
            Text(catalog.progress.partial ? WorkspaceText.partial :
                    tab == .all ? WorkspaceText.readingApps : WorkspaceText.loading).font(.body)
            Button { catalog.retryMissing() } label: {
                Text(WorkspaceText.retry).frame(minWidth: 56, minHeight: 48).contentShape(Rectangle())
            }.buttonStyle(PressableStyle())
        }
    }

    /// 矮屏把搜索和分类放在同一行，首屏保留窗口与重试入口。
    private func compactHome(narrow: Bool) -> some View {
        VStack(spacing: 4) {
            HStack(spacing: 4) {
                navButton("magnifyingglass", label: WorkspaceText.search, availableEarly: true) { pages.open(.search) }
                TabPicker(selection: $tab)
                if needsStatus && !narrow { loading }
                if config?.device.kind == .tablet { navButton("keyboard", label: WorkspaceText.mode) { choosingMode = true } }
                if state.config.mainScreen == screen {
                    navButton(Self.mainSymbol, label: "取消主屏") { confirming = .cancelMain }
                }
                navButton(Self.dismissSymbol, label: "退出这块屏") { confirming = .dismissScreen }
                navButton(config?.symbol ?? "iphone", label: "型号") { pages.open(.model) }
            }
            banners
            ScrollView {
                LazyVStack(alignment: .leading, spacing: 8) {
                    if needsStatus && narrow { loading }
                    if tab == .running {
                        if let placed = panel.placed { appCard(catalog.app(of: placed.window)) }
                        appCards(catalog.running.filter { $0.pid != panel.placed?.window.key.pid })
                        if panel.placed == nil && catalog.loaded && catalog.running.isEmpty {
                            EmptyState(symbol: "square.grid.2x2", text: "没有正在运行的 App")
                        }
                    } else { page }
                }
            }.id(panel.listVisible)
        }
        .padding(.horizontal, 12)
        .padding(.top, 4)
        .disabled(panel.work != nil)
    }

    private var home: some View {
        ScrollViewReader { proxy in
            VStack(spacing: 0) {
                backRow(proxy)
                ScrollView {
                    LazyVStack(alignment: .leading, spacing: 0, pinnedViews: [.sectionHeaders]) {
                        header.id(Self.top)
                        SwiftUI.Section {
                            if tab == .all && needsStatus { loading }
                            page
                                .padding(.horizontal, TouchTokens.Space.margin)
                                .padding(.top, TouchTokens.Space.xs)
                                .padding(.bottom, TouchTokens.Space.xxl)
                        } header: {
                            TabPicker(selection: $tab)
                                .padding(.horizontal, TouchTokens.Space.margin)
                                .padding(.vertical, TouchTokens.Space.m)
                                .background(TouchTokens.Color.background)
                        }
                    }
                }
                .scrollIndicators(.never)
                .onChange(of: panel.listVisible) { _, visible in
                    if visible { proxy.scrollTo(Self.top, anchor: .top) }
                }
                // 提示在页眉里：翻到下面时出了问题，滚回去让人看见
                .onChange(of: panel.notice) { _, notice in
                    if notice != nil { withAnimation { proxy.scrollTo(Self.top, anchor: .top) } }
                }
            }
        }
        .disabled(panel.work != nil)
    }

    /// 返回键那一行一直留着：有没有返回键，下面的内容都不跳。右边距由最右的图标按钮自己留（见 navButton）
    private func backRow(_ proxy: ScrollViewProxy?) -> some View {
        HStack {
            if let placed = panel.placed {
                BackButton(app: placed.window.app) { intents.returnToPlaced() }
            }
            Spacer(minLength: TouchTokens.Space.m)
            HStack(spacing: 0) {
                // 确认卡在页眉里：每次点都滚回去，翻到下面时再点也看得见
                if config?.device.kind == .tablet {
                    navButton("keyboard", label: WorkspaceText.mode) { choosingMode = true }
                }
                if state.config.mainScreen == screen {
                    navButton(Self.mainSymbol, label: "取消主屏") {
                        confirming = .cancelMain
                        withAnimation { proxy?.scrollTo(Self.top, anchor: .top) }
                    }
                }
                navButton(Self.dismissSymbol, label: "退出这块屏") {
                    confirming = .dismissScreen
                    withAnimation { proxy?.scrollTo(Self.top, anchor: .top) }
                }
                navButton(config?.symbol ?? "iphone", label: "型号", atEdge: true) { pages.open(.model) }
            }
            .padding(.trailing, topTrailingClear)
        }
        .frame(height: TouchTokens.Size.touchTarget)
        .padding(.leading, TouchTokens.Space.margin)
        .padding(.top, TouchTokens.Space.m)
    }

    /// 顶部那一行右边的图标按钮：点按范围 touchTarget 见方，图标居中。
    /// 最右那个（atEdge）把这一行的右边距算进点按范围：图标贴着边距，和型号页的「完成」、搜索页的「取消」对齐，
    /// 点按范围伸到屏幕边上，图标左边不用留一大块空，两个图标才不会隔得太开
    private func navButton(_ symbol: String, label: String, atEdge: Bool = false,
                           availableEarly: Bool = false, action: @escaping () -> Void) -> some View {
        let margin = atEdge ? TouchTokens.Space.margin : 0
        return Button(action: action) {
            Image(systemName: symbol)
                .font(TouchTokens.Font.headline.font.weight(.regular))
                .foregroundStyle(TouchTokens.Color.tint)
                .frame(width: TouchTokens.Size.touchTarget - margin, height: TouchTokens.Size.touchTarget, alignment: atEdge ? .trailing : .center)
                .padding(.trailing, margin)
        }
        .buttonStyle(PressableStyle())
        .accessibilityLabel(label)
        .disabled(panel.preparing && !availableEarly)
    }

    private var header: some View {
        VStack(alignment: .leading, spacing: TouchTokens.Space.m) {
            Text("App").font(TouchTokens.Font.largeTitle.font)
            Button { pages.open(.search) } label: {
                SearchBar { Text("搜索 App").foregroundStyle(.primary.opacity(0.78)) }
            }
            .buttonStyle(PressableStyle())
            banners
        }
        .padding(.horizontal, TouchTokens.Space.margin)
        .padding(.top, TouchTokens.Space.xs)
    }

    /// 退出这块屏、取消主屏的确认，出了问题的提示
    @ViewBuilder private var banners: some View {
        if confirming == .cancelMain {
            Banner(symbol: Self.mainSymbol, tint: .indigo, headline: "取消主屏？", detail: "主屏改回 Mac，远程结束后撤掉此屏") {
                ConfirmButtons(title: "确定", confirming: $confirming, spacing: TouchTokens.Space.m) { intents.cancelMain() }
            }
        } else if confirming == .dismissScreen {
            Banner(symbol: Self.dismissSymbol, tint: .red, headline: "退出这块屏？", detail: "窗口还原，下次远程时恢复") {
                // 间距和提示卡里的「稍后 / 强制退出」一样
                ConfirmButtons(title: "退出", confirming: $confirming, spacing: TouchTokens.Space.m) { intents.dismissScreen() }
            }
        } else if let notice = panel.notice {
            NoticeBanner(notice: notice, intents: intents)
        }
    }

    @ViewBuilder private var page: some View {
        switch tab {
        case .recent:
            if panel.pickerWindows.isEmpty {
                EmptyState(symbol: "macwindow", text: WorkspaceText.empty)
            } else {
                ForEach(panel.pickerWindows) { recentRow($0) }
            }
        case .running: runningPage
        case .all: AllApps(catalog: catalog, quitting: panel.quitting, intents: intents)
        }
    }

    private func recentRow(_ window: WindowInfo) -> some View {
        Button { intents.pull(window) } label: {
            HStack {
                AppIcon(image: catalog.icon(for: window), size: 32)
                Text(window.displayTitle).lineLimit(2).truncationMode(.middle)
                Spacer(minLength: 4)
                if window.key == panel.placed?.window.key {
                    Text(WorkspaceText.active).font(TouchTokens.Font.label.font).foregroundStyle(.primary)
                }
            }.frame(minHeight: 48).contentShape(Rectangle())
        }.buttonStyle(PressableStyle()).modifier(WindowTarget())
        .disabled(panel.quitting.contains(window.key.pid) || panel.closing.contains(window.key))
    }

    private var runningPage: some View {
        VStack(alignment: .leading, spacing: TouchTokens.Space.xxl) {
            if let placed = panel.placed {
                TitledSection("当前 App") { appCard(catalog.app(of: placed.window)) }
            }
            let others = catalog.running.filter { $0.pid != panel.placed?.window.key.pid }
            if !catalog.loaded {
                loading
            }
            if others.isEmpty && catalog.loaded {
                if panel.placed == nil { EmptyState(symbol: "square.grid.2x2", text: "没有正在运行的 App") }
            } else if panel.placed != nil {
                TitledSection("其他 App") { appCards(others) }
            } else {
                appCards(others)
            }
        }
    }

    private func appCards(_ apps: [RunningApp]) -> some View {
        LazyVStack(spacing: TouchTokens.Space.m) {
            ForEach(apps) { appCard($0) }
        }
    }

    private func appCard(_ app: RunningApp) -> some View {
        AppCard(app: app, panel: panel, onScreen: OnScreen(config), confirming: $confirming,
                icon: catalog.icon(for: app.app), canOpen: catalog.progress.canOpen(app.app), intents: intents)
    }

    // MARK: 横屏两栏

    /// 左边 App 列表，右边选中 App 的窗口
    private func split(width: CGFloat) -> some View {
        let sidebar = (config?.device.kind ?? .phone).landscapeSidebar
        return HStack(spacing: 0) {
            sideColumn.frame(width: min(sidebar, width * 0.32))
            Divider()
            VStack(alignment: .leading, spacing: 0) {
                backRow(nil)
                banners.padding(.horizontal, TouchTokens.Space.margin)
                ScrollView {
                    detail
                    .padding(.horizontal, TouchTokens.Space.margin)
                    .padding(.vertical, TouchTokens.Space.m)
                }
                .scrollIndicators(.never)
            }
        }
        .disabled(panel.work != nil)
        .onChange(of: panel.placed?.window.key) { _, key in if let key { selected = key.pid } }
    }

    private var sideColumn: some View {
        VStack(alignment: .leading, spacing: TouchTokens.Space.m) {
            Text(WorkspaceText.library).font(TouchTokens.Font.headline.font.weight(.bold))
            if needsStatus { loading }
            Button { pages.open(.search) } label: {
                SearchBar { Text("搜索 App").foregroundStyle(.primary.opacity(0.78)) }
            }
            .buttonStyle(PressableStyle())
            TabPicker(selection: $tab)
            ScrollView {
                LazyVStack(spacing: TouchTokens.Space.xs) {
                    switch tab {
                    case .recent:
                        ForEach(panel.pickerWindows) { recentRow($0) }
                    case .running: ForEach(catalog.running) { sideRow(running: $0) }
                    case .all: ForEach(catalog.installed) { sideRow(installed: $0.app) }
                    }
                }
            }
            .scrollIndicators(.never)
            .id(panel.listVisible)
            .overlay {
                if tab == .recent && panel.pickerWindows.isEmpty {
                    EmptyState(symbol: "macwindow", text: WorkspaceText.empty)
                } else if tab == .all, catalog.installed.isEmpty, catalog.progress.apps == .ready {
                    EmptyCatalog(catalog: catalog)
                } else if tab == .running, catalog.running.isEmpty, catalog.loaded {
                    EmptyState(symbol: "square.grid.2x2", text: "没有正在运行的 App")
                }
            }
        }
        .padding(.horizontal, TouchTokens.Space.margin)
        .padding(.top, TouchTokens.Space.margin)
    }

    /// 选中的 App：没选过就是放着的窗口的 App，再不然第一个
    private var shown: RunningApp? {
        if let placed = panel.placed, selected == nil || !catalog.running.contains(where: { $0.pid == selected }) {
            return catalog.app(of: placed.window)
        }
        return AppList.detail(catalog.running, selected: selected, quitting: panel.quitting, closing: panel.closing)
    }

    private func sideRow(running app: RunningApp) -> some View {
        Button { selected = app.pid } label: {
            sideLabel(icon: catalog.icon(for: app.app), title: app.app.name, subtitle: app.windowSummary, chosen: shown?.pid == app.pid)
        }
        .buttonStyle(PressableStyle())
        .disabled(panel.quitting.contains(app.pid))
    }

    /// 全部 App：在跑的选中看窗口，没在跑的点了就打开
    private func sideRow(installed app: AppInfo) -> some View {
        let running = catalog.running(app)
        return Button {
            if let running { selected = running.pid } else { intents.open(app) }
        } label: {
            sideLabel(icon: catalog.icon(for: app), title: app.name, subtitle: running.map { "运行中　\($0.windowSummary)" },
                      chosen: running != nil && shown?.pid == running?.pid)
        }
        .buttonStyle(PressableStyle())
        .disabled(running == nil && !catalog.progress.canOpen(app))
    }

    private func sideLabel(icon: NSImage, title: String, subtitle: String?, chosen: Bool) -> some View {
        HStack(spacing: TouchTokens.Space.m) {
            AppIcon(image: icon, size: TouchTokens.Size.listIcon * 0.75)
            VStack(alignment: .leading, spacing: TouchTokens.Space.xxs) {
                Text(title).font(TouchTokens.Font.label.font).lineLimit(1)
                if let subtitle { Text(subtitle).font(TouchTokens.Font.caption.font).foregroundStyle(.primary.opacity(0.78)).lineLimit(1) }
            }
            Spacer(minLength: 0)
            if chosen { Image(systemName: "checkmark").accessibilityLabel(WorkspaceText.active) }
        }
        .padding(.horizontal, TouchTokens.Space.m)
        .frame(minHeight: TouchTokens.Size.touchTarget)
        .background(chosen ? TouchTokens.Color.tintFill : .clear, in: RoundedRectangle(cornerRadius: TouchTokens.Radius.control, style: .continuous))
        .contentShape(Rectangle())
    }

    @ViewBuilder private var detail: some View {
        if let app = shown {
            // 放着窗口的 App：那个窗口排第一（见 AppCatalog.app(of:)）
            appCard(panel.placed.flatMap { $0.window.key.pid == app.pid ? catalog.app(of: $0.window) : nil } ?? app)
            Text("点窗口放到这块屏上，铺满并放大字号").font(TouchTokens.Font.caption.font).foregroundStyle(.primary.opacity(0.78))
                .padding(.horizontal, TouchTokens.Space.xs)
        } else if catalog.loaded {
            EmptyState(symbol: "square.grid.2x2", text: "没有正在运行的 App")
        }
    }
}


// MARK: 页眉

/// 分段控件：和 iOS 的一样，选中的那段浮起来
private struct TabPicker: View {
    @Binding var selection: TouchHomeView.Tab

    var body: some View {
        HStack(spacing: 0) {
            ForEach(TouchHomeView.Tab.allCases) { tab in
                Button { selection = tab } label: {
                    Text(tab.title)
                        .font(.system(size: 15, weight: selection == tab ? .semibold : .medium)).lineLimit(1).minimumScaleFactor(0.8)
                        .frame(maxWidth: .infinity)
                        .frame(height: 48)
                        .background {
                            if selection == tab {
                                RoundedRectangle(cornerRadius: 9, style: .continuous)
                                    .fill(TouchTokens.Color.segment)
                                    .shadow(color: .black.opacity(0.12), radius: 4, y: 2)
                            }
                        }
                        .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
            }
        }
        .padding(3)
        .background(TouchTokens.Color.fill, in: RoundedRectangle(cornerRadius: TouchTokens.Radius.card, style: .continuous))
        .animation(.easeOut(duration: MotionTokens.fast), value: selection)
    }
}

/// 回到屏上的窗口：和 iPhone 左上角「‹ App 名」回到上一个 App 一样
private struct BackButton: View {
    let app: String
    let action: () -> Void

    var body: some View {
        Button(action: action) {
            HStack(spacing: TouchTokens.Space.xs) {
                Image(systemName: "chevron.left").font(TouchTokens.Font.headline.font)
                Text(app).font(TouchTokens.Font.body.font.weight(.medium)).lineLimit(1)
            }
            .foregroundStyle(.primary)
            .padding(.leading, TouchTokens.Space.l)
            .padding(.trailing, TouchTokens.Space.margin)
            .frame(height: TouchTokens.Size.touchTarget)
            .background(TouchTokens.Color.tint.opacity(0.12), in: Capsule())
        }
        .buttonStyle(PressableStyle())
        .accessibilityLabel("返回 \(app)")
    }
}

/// 出了什么事、怎么办；没退出的 App 给「稍后 / 强制退出」
private struct NoticeBanner: View {
    let notice: Desk.Notice
    let intents: any TouchIntents

    var body: some View {
        let text = notice.text
        Banner(symbol: "exclamationmark.circle.fill", tint: .orange, headline: text.headline, detail: text.detail) {
            if case .quitStalled(let app, let pid) = notice {
                HStack(spacing: TouchTokens.Space.m) {
                    PillButton(title: "稍后") { intents.dismissNotice() }
                    PillButton(title: "强制退出", destructive: true) { intents.forceQuit(pid: pid, app: app) }
                }
            }
        }
    }
}

/// 页眉里的一张卡：图标、一句话、补充说明，下面可以带按钮（提示、退出这块屏的确认）
private struct Banner<Actions: View>: View {
    let symbol: String
    let tint: Color
    let headline: String
    let detail: String?
    @ViewBuilder let actions: Actions

    var body: some View {
        HStack(alignment: .firstTextBaseline, spacing: TouchTokens.Space.m) {
            Image(systemName: symbol).foregroundStyle(tint)
            VStack(alignment: .leading, spacing: TouchTokens.Space.xs) {
                Text(headline).font(TouchTokens.Font.body.font.weight(.semibold))
                if let detail {
                    Text(detail).font(TouchTokens.Font.body.font).foregroundStyle(.primary.opacity(0.78))
                }
                actions
            }
        }
        .font(TouchTokens.Font.body.font)
        .padding(TouchTokens.Space.l)
        .frame(maxWidth: .infinity, alignment: .leading)
        .card()
    }
}

// MARK: 全部

/// 本机所有 App：图标网格，4 列，按字典序；正在运行的下方有圆点，正在退出的点不了
private struct AllApps: View {
    let catalog: AppCatalog
    let quitting: Set<Int32>
    let intents: any TouchIntents

    private static let columns = Array(repeating: GridItem(.flexible(), spacing: 0), count: 4)

    var body: some View {
        if catalog.installed.isEmpty {
            if catalog.progress.apps == .ready { EmptyCatalog(catalog: catalog) }
        } else {
            let running = Dictionary(catalog.running.map { ($0.app.bundleID, $0.pid) }, uniquingKeysWith: { first, _ in first })
            LazyVGrid(columns: Self.columns, spacing: TouchTokens.Space.margin) {
                ForEach(catalog.installed) { item in
                    let pid = running[item.app.bundleID]
                    Button { intents.open(item.app) } label: {
                        VStack(spacing: TouchTokens.Space.s) {
                            AppIcon(image: catalog.icon(for: item.app), size: 72)
                            Text(item.app.name).font(TouchTokens.Font.label.font).lineLimit(1).frame(maxWidth: 116)
                            Text(pid == nil ? " " : KeyboardText.running).font(.caption)
                                .padding(.top, -TouchTokens.Space.xs)
                        }
                        .contentShape(Rectangle())
                    }
                    .buttonStyle(PressableStyle())
                    .disabled((pid.map(quitting.contains) ?? false) || !catalog.progress.canOpen(item.app))
                }
            }
        }
    }
}

// MARK: 正在打开、正在放、正在调整比例、正在退出

/// 整屏讲明正在打开哪个 App、放哪个窗口、按哪台设备调整比例、在退出这块屏。窗口挪好列表就收起，失败了回到列表、顶部写明原因
private struct BusyView: View {
    struct Content: Equatable {
        enum Art: Equatable {
            case icon(NSImage)
            case symbol(String)
        }

        let art: Art
        let title: String
        let subtitle: String?
        let status: String

        @MainActor
        init?(_ work: Desk.Work?, catalog: AppCatalog, screen: ScreenConfig?) {
            switch work {
            case .opening(let app):
                (art, title, subtitle, status) = (.icon(catalog.icon(for: app)), app.name, nil, "正在打开")
            case .placing(let window):
                (art, title, subtitle, status) = (.icon(catalog.icon(for: window)), window.app,
                                                  window.title.isEmpty ? nil : window.title, "正在打开")
            case .reshaping:
                (art, title, subtitle, status) = (.symbol(screen?.symbol ?? "iphone"), screen?.device.displayName ?? "",
                                                  screen?.sizeText, "正在调整屏幕比例")
            case .dismissing:
                (art, title, subtitle, status) = (.symbol(TouchHomeView.dismissSymbol), screen?.name ?? "", nil, "正在退出")
            default:
                return nil
            }
        }
    }

    let content: Content

    var body: some View {
        VStack(spacing: TouchTokens.Space.l) {
            switch content.art {
            case .icon(let image):
                AppIcon(image: image, size: TouchTokens.Size.listIcon * 2)
            case .symbol(let name):
                Image(systemName: name)
                    .font(.system(size: TouchTokens.Size.listIcon * 1.5, weight: .light))
                    .foregroundStyle(.primary.opacity(0.78))
                    .frame(width: TouchTokens.Size.listIcon * 2, height: TouchTokens.Size.listIcon * 2)
                    .accessibilityHidden(true)
            }
            VStack(spacing: TouchTokens.Space.xs) {
                Text(content.title).font(TouchTokens.Font.headline.font).lineLimit(1)
                if let subtitle = content.subtitle {
                    Text(subtitle).font(TouchTokens.Font.body.font).foregroundStyle(.primary.opacity(0.78)).lineLimit(1)
                }
            }
            VStack(spacing: TouchTokens.Space.s) {
                ProgressView()
                Text(content.status).font(TouchTokens.Font.label.font).foregroundStyle(.primary.opacity(0.78))
            }
            .padding(.top, TouchTokens.Space.l)
        }
        .padding(.horizontal, TouchTokens.Space.section)
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .background(TouchTokens.Color.background)
    }
}
