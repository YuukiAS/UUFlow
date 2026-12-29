import SwiftUI
import SnugCore

enum WorkspaceText {
    static let confirming = "正在确认控制端"
    static let preparing = "屏幕就绪后打开"
    static let search = "搜索 App"
    static let home = "首页"
    static let chooseWindow = "选择窗口"
    static let recent = "最近"
    static let collapse = "收起侧栏"
    static let expand = "展开侧栏"
    static let desktop = "普通桌面"
    static let touch = "返回触屏"
    static let camera = "截图"
    static let loading = "正在读取其他窗口"
    static let retry = "重试"
    static let empty = "还没有最近使用的窗口"
    static let active = "当前窗口"
    static let waiting = "正在等待窗口"
    static let library = "应用资源库"
    static let running = "运行中"
    static let all = "全部"
    static let mode = "输入方式"
    static let cancel = "取消"
    static let keep = "继续使用触屏"
    static let missing = "选择其他窗口"
    static let more = "窗口"
}

/// 常用窗口位置固定，只有新窗口进入时才挪出最早的项，完整还原记录留在 Desk。
struct WorkspaceNavigation: View {
    let screen: ScreenID
    let state: AppState
    let intents: any TouchIntents
    let side: Bool
    var home = false
    var scale: CGFloat = 1

    private var panel: PanelState { state.panel(screen) }
    private var folded: Bool { side && panel.folded }
    private var visible: [WindowInfo] {
        let limit = state.screen(screen).map(ScreenPlan.fit(of:))?.recentLimit ?? 4
        var list = Array(panel.recent.suffix(limit))
        if let current = panel.placed?.window, !list.contains(where: { $0.key == current.key }) {
            if list.count == limit { list.removeFirst() }
            list.insert(current, at: 0)
        }
        return list
    }

    var body: some View {
        Group {
            if side {
                GeometryReader { geometry in
                    let gap = 4 * scale
                    let width = max(0, geometry.size.width - 2 * gap)
                    let columns = !folded && width >= 2 * 56 * scale + gap ? 2 : 1
                    let cell = max(0, (width - gap * CGFloat(columns - 1)) / CGFloat(columns))
                    VStack(spacing: gap) {
                        // 入口独占一行并固定在滚动区外。收起后也要能直接选窗口。
                        tile(WorkspaceText.chooseWindow, "house", primary: true) { intents.showList() }
                        Divider()
                        ScrollView {
                            VStack(spacing: gap) {
                                if let notice = panel.notice {
                                    Text(notice.text.headline).font(.caption).fixedSize(horizontal: false, vertical: true)
                                }
                                if !folded {
                                    LazyVGrid(columns: Array(repeating: GridItem(.fixed(cell), spacing: gap),
                                                             count: columns), spacing: gap) {
                                        recentWindows
                                    }
                                }
                                if state.config.screenshot {
                                    tile(WorkspaceText.camera, "camera.viewfinder") { intents.takeScreenshot() }
                                }
                            }
                            .frame(width: width)
                        }
                        Divider()
                        tile(folded ? WorkspaceText.expand : WorkspaceText.collapse,
                             folded ? "sidebar.left" : "arrow.left.to.line") { intents.fold(!folded) }
                    }
                    .frame(width: width)
                    .padding(gap)
                }
            } else {
                ScrollView(.horizontal) {
                    HStack(spacing: 6) {
                        tile(WorkspaceText.home, "house", chosen: home) { intents.showList() }
                        recentWindows
                        if !home && state.config.screenshot {
                            tile(WorkspaceText.camera, "camera.viewfinder") { intents.takeScreenshot() }
                        }
                    }.padding(.horizontal, 8)
                }
            }
        }
        .scrollIndicators(.hidden)
        .background(Color(nsColor: .windowBackgroundColor))
        .disabled(panel.work != nil)
    }

    private var recentWindows: some View {
        ForEach(visible, id: \.key) { window in
            let same = visible.filter { $0.key.pid == window.key.pid }
            let index = same.firstIndex { $0.key == window.key } ?? 0
            let label = same.count == 1 ? window.app : window.app + " " + String(index + 1)
            tile(label, "macwindow", chosen: !home && window.key == panel.placed?.window.key) {
                intents.pull(window)
            }
            .accessibilityHint(window.displayTitle)
            .help(window.displayTitle)
        }
    }

    private func tile(_ label: String, _ symbol: String, chosen: Bool = false, primary: Bool = false,
                      action: @escaping () -> Void) -> some View {
        Button(action: action) {
            let layout = side ? AnyLayout(VStackLayout(spacing: 3)) : AnyLayout(HStackLayout(spacing: 6))
            layout {
                Image(systemName: chosen ? "checkmark" : symbol).font(.system(size: 17 * scale, weight: .medium))
                Text(label).font(.system(size: (side && !primary ? 12 : 14) * scale, weight: chosen || primary ? .semibold : .medium))
                    .lineLimit(1).minimumScaleFactor(0.85)
            }
            .padding(.horizontal, side ? 1 : 10)
            .frame(minWidth: side ? 0 : 48 * scale, maxWidth: side ? .infinity : nil, minHeight: (side ? 54 : 48) * scale)
            .foregroundStyle(primary ? Color.accentColor : Color.primary)
            .background(chosen || primary ? Color.accentColor.opacity(0.16) : Color.clear, in: RoundedRectangle(cornerRadius: 9))
            .contentShape(Rectangle())
        }
        .buttonStyle(PressableStyle())
        .accessibilityLabel(label)
        .accessibilityAddTraits(chosen ? .isSelected : [])
    }
}
