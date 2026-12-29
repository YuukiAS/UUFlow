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
    static let readingApps = "正在读取应用"
    static let partial = "部分内容未能读取"
    static let noApps = "没有可打开的应用"
    static let refresh = "重新读取"
    static let returnWindow = "返回已有窗口"
    static let retryOpen = "重新打开"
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

/// 顶栏与应用共用同一块可用区域，窗口操作始终在右上角，不随侧栏收放而移动。
struct WorkspaceHeader: View {
    let screen: ScreenID
    let state: AppState
    let intents: any TouchIntents
    var scale: CGFloat = 1

    var body: some View {
        let panel = state.panel(screen)
        let stage = state.desks.action.flatMap { $0.screen == screen ? $0.stage : nil }
        HStack(spacing: 0) {
            Group {
                if stage == .unavailable {
                    Text(WindowActionText.pending)
                        .accessibilityHint(WindowActionText.retry)
                } else if stage == .waiting {
                    Text(WindowActionText.awaiting)
                } else if let window = panel.placed?.window {
                    Text(window.displayTitle)
                }
            }
            .font(.system(size: 14 * scale, weight: .medium))
            .lineLimit(1).truncationMode(.middle).padding(.leading, 16 * scale)
            Spacer(minLength: 4)
            if state.config.screenshot {
                tool(WorkspaceText.camera, "camera.viewfinder") { intents.takeScreenshot() }
            }
            tool(panel.folded ? WorkspaceText.expand : WorkspaceText.collapse,
                 panel.folded ? "sidebar.left" : "sidebar.leading") { intents.fold(!panel.folded) }
            if let window = panel.placed?.window {
                tool(WindowActionText.menu, "slider.horizontal.3") { intents.windowMenu(window) }
                    .disabled(!state.accessibilityTrusted || state.streamedDisplay != panel.display)
                    .opacity(stage == .unavailable || stage == .waiting ? 0 : 1)
                    .accessibilityHidden(stage == .unavailable || stage == .waiting)
            }
        }
        // 独立顶栏不经过 screenPanel，也需要给平板右上角的远控菜单留出空间。
        .padding(.trailing, (4 + (state.screen(screen)?.device.kind.topTrailingClear ?? 0)) * scale)
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .background(Color(nsColor: .windowBackgroundColor))
        .disabled(stage != nil || panel.work != nil)
    }

    private func tool(_ label: String, _ symbol: String, _ action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Image(systemName: symbol)
                .font(.system(size: 18 * scale, weight: .medium))
                .frame(width: 48 * scale, height: 48 * scale)
                .contentShape(Rectangle())
        }
        .buttonStyle(PressableStyle())
        .accessibilityLabel(label)
        .help(label)
    }
}

/// 常用窗口位置固定，只有新窗口进入时才挪出最早的项，完整还原记录留在 Desk。
struct WorkspaceNavigation: View {
    let screen: ScreenID
    let state: AppState
    let intents: any TouchIntents
    let side: Bool
    var catalog: AppCatalog?
    var home = false
    var scale: CGFloat = 1

    private var panel: PanelState { state.panel(screen) }
    private var folded: Bool { side && panel.folded }
    private var visible: [WindowInfo] {
        let limit = state.screen(screen).map(ScreenPlan.fit(of:))?.recentLimit ?? 4
        return panel.desk.railWindows(limit: limit)
    }

    var body: some View {
        Group {
            if side {
                GeometryReader { geometry in
                    let gap = 4 * scale
                    let width = max(0, geometry.size.width - 2 * gap)
                    VStack(spacing: gap) {
                        // 入口独占一行并固定在滚动区外。收起后也要能直接选窗口。
                        tile(WorkspaceText.chooseWindow, "macwindow.on.rectangle", primary: true) { intents.showList() }
                        Divider()
                        ScrollView {
                            VStack(spacing: gap) {
                                if let notice = panel.notice {
                                    Text(notice.text.headline).font(.caption).fixedSize(horizontal: false, vertical: true)
                                }
                                if !folded { recentWindows }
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
                        tile(WorkspaceText.chooseWindow, "macwindow.on.rectangle", chosen: home) { intents.showList() }
                        if let window = panel.placed?.window { actionButton(window) }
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
        .disabled(panel.work != nil || state.desks.action?.screen == screen)
    }

    @ViewBuilder private func actionButton(_ window: WindowInfo) -> some View {
        if let action = state.desks.action, action.screen == screen, action.stage == .waiting {
            Text(WindowActionText.awaiting).font(.caption).frame(minHeight: 48)
        } else {
            tile(WindowActionText.menu, "slider.horizontal.3") { intents.windowMenu(window) }
                .disabled(state.desks.action != nil || !state.accessibilityTrusted || state.streamedDisplay != panel.display)
        }
    }

    private var recentWindows: some View {
        ForEach(visible, id: \.key) { window in
            let same = visible.filter { $0.key.pid == window.key.pid && $0.displayTitle == window.displayTitle }
            let index = same.firstIndex { $0.key == window.key } ?? 0
            let label = same.count < 2 ? window.displayTitle : "\(window.displayTitle) \(index + 1)"
            let chosen = window.key == panel.placed?.window.key
            Button { intents.pull(window) } label: {
                HStack(spacing: 6 * scale) {
                    if let catalog {
                        Image(nsImage: catalog.icon(for: window)).resizable().frame(width: 26 * scale, height: 26 * scale)
                    } else {
                        Image(systemName: "macwindow").font(.system(size: 18 * scale))
                    }
                    VStack(alignment: .leading, spacing: 3 * scale) {
                        Text(label).font(.system(size: 13 * scale, weight: .semibold)).truncationMode(.middle)
                        Text(window.app).font(.system(size: 12 * scale)).foregroundStyle(.secondary)
                    }
                    .lineLimit(1)
                }
                .padding(.horizontal, 7 * scale)
                .frame(minWidth: side ? 0 : 80, maxWidth: side ? .infinity : 172, minHeight: (side ? 54 : 48) * scale, alignment: .leading)
                .background(chosen ? Color.accentColor.opacity(0.18) : .clear, in: RoundedRectangle(cornerRadius: 9))
                .overlay(alignment: .leading) {
                    if chosen { RoundedRectangle(cornerRadius: 2).fill(Color.accentColor).frame(width: 3 * scale).padding(.vertical, 5) }
                }
            }
            .buttonStyle(PressableStyle())
            .accessibilityLabel(label + " " + window.app)
            .accessibilityAddTraits(chosen ? .isSelected : [])
            .help(window.displayTitle)
        }
    }

    private func tile(_ label: String, _ symbol: String, chosen: Bool = false, primary: Bool = false,
                      action: @escaping () -> Void) -> some View {
        Button(action: action) {
            let layout = folded ? AnyLayout(VStackLayout(spacing: 3)) : AnyLayout(HStackLayout(spacing: 6))
            layout {
                Image(systemName: chosen ? "checkmark" : symbol).font(.system(size: 17 * scale, weight: .medium))
                Text(label).font(.system(size: (side && !primary ? 12 : 14) * scale, weight: chosen || primary ? .semibold : .medium))
                    .lineLimit(1).minimumScaleFactor(0.85)
            }
            .padding(.horizontal, side ? 1 : 10)
            .frame(minWidth: side ? 0 : 48 * scale, maxWidth: side ? .infinity : nil, minHeight: 48 * scale)
            .foregroundStyle(primary ? Color.accentColor : Color.primary)
            .background(chosen || primary ? Color.accentColor.opacity(0.16) : Color.clear, in: RoundedRectangle(cornerRadius: 9))
            .contentShape(Rectangle())
        }
        .buttonStyle(PressableStyle())
        .accessibilityLabel(label)
        .accessibilityAddTraits(chosen ? .isSelected : [])
    }
}
