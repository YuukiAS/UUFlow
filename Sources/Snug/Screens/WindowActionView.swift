import SnugCore
import SwiftUI

/// R3.1.2 的确认文本不推断标签数。系统只给出了窗口身份时，保留影响范围。
enum WindowActionText {
    static let menu = "窗口操作"
    static let pending = "前台窗口待确认"
    static let close = "关闭当前窗口"
    static let closeSelected = "关闭所选窗口"
    static let font = "应用字号"
    static let restoreFont = "还原字号"
    static let siblings = "此应用的窗口"
    static let newWindow = "新建窗口"
    static let size = "显示大小"
    static let awaiting = "等待应用处理"
    static let force = "强制退出"
    static let retry = "确认前台窗口后，请重新发起操作。"
    static let forceDetail = "将关闭所有屏幕上的窗口。未保存的更改会丢失。"

    static func title(_ action: WindowAction) -> String {
        let name = action.app.app.name
        switch action.stage {
        case .menu: return action.window?.displayTitle ?? name
        case .sizes, .preview, .adjusting: return size
        case .sizeFailed: return "未能调整显示大小"
        case .checking: return "正在确认窗口"
        case .unavailable: return pending
        case .close: return "关闭「\(action.window?.displayTitle ?? name)」？"
        case .quit: return "退出 \(name)？"
        case .force: return "强制退出 \(name)？"
        case .waitingForSave: return "有未保存的更改"
        case .editing: return action.operation == .quit ? "保存后将继续退出应用" : "保存后将继续关闭窗口"
        case .sending, .waiting: return awaiting
        }
    }

    static func detail(_ action: WindowAction) -> String {
        let name = action.app.app.name
        switch action.stage {
        case .quit: return "将关闭 \(name) 的所有窗口。\n其他屏幕上的窗口也可能关闭。"
        case .close:
            let tabs = action.tabCount.map { "其中的 \($0) 个标签页" } ?? "其中的标签页"
            return "只关闭 \(name) 的这个窗口及\(tabs)。\n其他窗口保持打开。"
        case .waitingForSave:
            let result = action.operation == .quit ? "退出 \(name)" : "关闭所选窗口"
            let instruction = action.canEditHere ? "取消可保留当前窗口。" : "如需切换窗口处理更改，请先取消。"
            return "确认更改已保存后，将继续\(result)。\n\(instruction)"
        case .force: return forceDetail
        case .unavailable: return retry
        case .waiting: return "请在 \(name) 中处理提示。"
        default: return ""
        }
    }

    static func quit(_ name: String) -> String { "退出 \(name)" }
}

struct WindowActionView: View {
    let action: WindowAction
    let state: AppState
    let intents: any TouchIntents
    var hasHeader = false
    @Environment(\.colorScheme) private var scheme
    @State private var adjustingFont = false
    @State private var remember = false

    private var dark: Bool { scheme == .dark }
    private var paper: Color { dark ? Color(red: 0.17, green: 0.18, blue: 0.21) : .white }
    private var surface: Color { dark ? Color(red: 0.12, green: 0.13, blue: 0.16) : Color(white: 0.96) }
    private var accent: Color {
        dark ? Color(red: 0.55, green: 0.77, blue: 1) : Color(red: 0.03, green: 0.37, blue: 0.76)
    }
    private var danger: Color { Color(red: 0.733, green: 0.196, blue: 0.149) }
    private var placed: Desk.Placed? { state.panel(action.screen).placed }
    private var name: String { action.app.app.name }
    private var destructive: String? {
        switch action.stage {
        case .quit: WindowActionText.quit(name)
        case .close: placed?.window.key == action.window?.key ? WindowActionText.close : WindowActionText.closeSelected
        case .force: WindowActionText.force
        default: nil
        }
    }

    var body: some View {
        if action.stage == .editing {
            HStack(spacing: 4) {
                title.lineLimit(1)
                Spacer(minLength: 0)
                cancel
            }
            .padding(.horizontal, 12).frame(maxWidth: .infinity, maxHeight: .infinity)
            .background(paper)
        } else if case .preview(let size, let deadline) = action.stage {
            GeometryReader { proxy in
                ZStack(alignment: .top) {
                    Color.clear.contentShape(Rectangle())
                    preview(size, until: deadline).frame(height: proxy.size.width < 500 ? 94 : 50)
                }
            }
        } else if action.stage == .unavailable {
            ZStack(alignment: .topLeading) {
                Color.clear.contentShape(Rectangle())
                if !hasHeader {
                    Text(WindowActionText.pending)
                    .font(.system(size: 14, weight: .semibold))
                    .padding(.horizontal, 16).frame(minHeight: 48)
                    .background(surface, in: RoundedRectangle(cornerRadius: 9))
                    .padding(.leading, 8)
                    .accessibilityHint(WindowActionText.retry)
                }
            }
            .accessibilityElement(children: .contain)
            .accessibilityAddTraits(.isModal)
        } else { modal }
    }

    private var modal: some View {
        ZStack {
            Color.black.opacity(0.4).contentShape(Rectangle())
            Group {
                if action.stage == .menu { menu }
                else if action.stage == .sizes { sizes }
                else { confirmation }
            }
            .background(paper, in: RoundedRectangle(cornerRadius: 16))
            .padding(.horizontal, 12)
            .accessibilityElement(children: .contain)
            .accessibilityAddTraits(.isModal)
        }
        .id(action.id)
    }

    private var title: some View {
        Text(WindowActionText.title(action))
            .font(.system(size: 19, weight: .bold)).lineLimit(2).truncationMode(.middle)
            .accessibilityAddTraits(.isHeader)
    }

    private var fontLabel: String {
        guard let placed, placed.zoomable else { return WindowActionText.font }
        let steps = placed.zoom
        return WindowActionText.font + (steps == 0 ? " 原始" : " \(steps > 0 ? "+" : "")\(steps) 级")
    }

    private var cancel: some View {
        Button { intents.respond(action, nil) } label: {
            Text(WorkspaceText.cancel)
                .frame(minWidth: action.stage == .menu ? 54 : 94, minHeight: 48)
                .foregroundStyle(accent)
                .background(action.stage == .menu ? Color.clear : surface, in: RoundedRectangle(cornerRadius: 9))
                .contentShape(Rectangle())
        }
        .buttonStyle(PressableStyle())
        .disabled(action.stage == .sending)
        .accessibilitySortPriority(1)
        .accessibilityHint(action.stage == .editing ? "取消本次请求" : "按回车取消")
    }

    private var confirmation: some View {
        VStack(alignment: .leading, spacing: 0) {
            title
            let detail = WindowActionText.detail(action)
            if !detail.isEmpty {
                Text(detail).font(.system(size: 15)).lineSpacing(4)
                    .foregroundStyle(Color.primary.opacity(0.8))
                    .fixedSize(horizontal: false, vertical: true).padding(.top, 10)
            }
            HStack(spacing: 12) {
                Spacer(minLength: 0)
                if action.stage == .checking || action.stage == .sending { ProgressView().controlSize(.small) }
                cancel
                if action.stage == .waitingForSave, action.canEditHere, !state.panel(action.screen).listVisible,
                   let key = action.window?.key, key == placed?.window.key {
                    Button { intents.respond(action, .editing) } label: {
                        Text("在原窗口处理").padding(.horizontal, 8).frame(minHeight: 48)
                            .foregroundStyle(accent).contentShape(Rectangle())
                    }.buttonStyle(PressableStyle())
                }
                if let destructive {
                    Button(role: .destructive) { intents.respond(action, .sending) } label: {
                        Text(destructive).lineLimit(2).truncationMode(.middle)
                            .padding(.horizontal, 18).frame(minHeight: 48)
                            .foregroundStyle(.white).background(danger, in: RoundedRectangle(cornerRadius: 9))
                    }.buttonStyle(PressableStyle())
                }
            }
            .font(.system(size: 15, weight: .semibold)).padding(.top, 22)
        }
        .padding(20).frame(maxWidth: 418)
    }

    private func sizeLabel(_ size: TouchSize) -> String {
        switch size {
        case .larger: "文字更大"
        case .standard: "默认"
        case .room: "更多空间"
        }
    }

    private var sizes: some View {
        let fit = state.panel(action.screen).actualFit ?? state.screen(action.screen).map(ScreenPlan.fit(of:)) ?? .standard
        return VStack(alignment: .leading, spacing: 10) {
            HStack {
                title
                if let actual = action.currentWidth, !TouchSize.allCases.contains(where: { $0.width(in: fit) == actual }) {
                    Text("当前 \(actual) × \(Int(fit.size(width: actual).height))").font(.callout)
                }
                Spacer()
                cancel
            }
            HStack(spacing: 8) {
                ForEach(TouchSize.allCases, id: \.self) { choice in
                    let width = choice.width(in: fit)
                    let selected = width != nil && action.currentWidth == width
                    Button { intents.tool(action, .trySize(choice)) } label: {
                        VStack(alignment: .leading, spacing: 6) {
                            HStack(spacing: 4) {
                                Text(sizeLabel(choice)).font(.system(size: 15, weight: .bold))
                                if selected {
                                    Image(systemName: "checkmark").font(.system(size: 13, weight: .bold))
                                        .foregroundStyle(accent).accessibilityHidden(true)
                                }
                            }
                            if let width {
                                Text("\(width) × \(Int(fit.size(width: width).height))")
                                    .font(.system(size: 13)).foregroundStyle(Color.primary.opacity(0.8))
                            }
                        }
                        .frame(maxWidth: .infinity, minHeight: 82, alignment: .leading)
                        .padding(.horizontal, 12)
                        .background(selected ? accent.opacity(0.12) : surface, in: RoundedRectangle(cornerRadius: 9))
                    }
                    .buttonStyle(PressableStyle()).disabled(width == nil)
                    .accessibilityAddTraits(selected ? .isSelected : [])
                }
            }
            Text("只调整当前远程桌面，预览 12 秒后自动还原。")
                .font(.system(size: 14)).foregroundStyle(Color.primary.opacity(0.8))
            HStack {
                Button(WindowActionText.font) { intents.respond(action, .menu) }
                Spacer()
                Button("恢复自动") { intents.tool(action, .automatic) }
            }
            .buttonStyle(PressableStyle()).foregroundStyle(accent)
            .frame(minHeight: 48)
        }
        .padding(.horizontal, 20).padding(.vertical, 10).frame(maxWidth: 560)
    }

    private func preview(_ choice: TouchSize, until deadline: TimeInterval) -> some View {
        TimelineView(.periodic(from: .now, by: 0.25)) { _ in
            let seconds = max(0, Int(ceil(deadline - ProcessInfo.processInfo.systemUptime)))
            let countdown = Text("\(sizeLabel(choice))   \(seconds) 秒后还原").monospacedDigit().fixedSize()
            ViewThatFits(in: .horizontal) {
                HStack(spacing: 12) { countdown; Spacer(); keepSize }
                VStack(spacing: 0) { countdown; keepSize }
            }
            .disabled(seconds == 0)
            .opacity(seconds == 0 ? 0.6 : 1)
            .font(.system(size: 14, weight: .semibold))
            .padding(.horizontal, 12).frame(maxWidth: .infinity, maxHeight: .infinity)
            .background(paper)
        }
    }

    private var keepSize: some View {
        HStack(spacing: 10) {
            Toggle("记住这台设备", isOn: $remember).toggleStyle(.checkbox).fixedSize()
            Button { intents.respond(action, nil) } label: {
                Text("还原").foregroundStyle(accent).frame(minWidth: 48, minHeight: 48)
            }
            Button { intents.tool(action, .keep(remember: remember)) } label: {
                Text("保留").foregroundStyle(.white).frame(minWidth: 52, minHeight: 48)
                    .background(Color(red: 0.03, green: 0.37, blue: 0.76), in: RoundedRectangle(cornerRadius: 9))
            }
        }
        .buttonStyle(PressableStyle()).fixedSize()
    }

    private var menu: some View {
        VStack(spacing: 4) {
            HStack { title; Spacer(); cancel }
            Grid(horizontalSpacing: 4, verticalSpacing: 4) {
                GridRow {
                    item(WindowActionText.size, selected: true) { intents.tool(action, .size) }
                    item(WindowActionText.siblings) { intents.tool(action, .siblings) }
                }
                GridRow {
                    item(WindowActionText.newWindow) { intents.tool(action, .newWindow) }
                    if adjustingFont {
                        HStack(spacing: 4) {
                            item("−") { intents.tool(action, .zoom(-1)) }.accessibilityLabel("缩小字号")
                            item("+") { intents.tool(action, .zoom(1)) }.accessibilityLabel("放大字号")
                        }
                    } else {
                        item(fontLabel) { adjustingFont = true }.disabled(placed?.zoomable != true)
                    }
                }
                GridRow {
                    item(WindowActionText.restoreFont) { intents.tool(action, .zoom(-(placed?.zoom ?? 0))) }
                        .disabled(placed?.zoomable != true || placed?.zoom == 0)
                    item(WorkspaceText.camera) { intents.tool(action, .screenshot) }.disabled(!state.config.screenshot)
                }
                Divider().gridCellUnsizedAxes(.horizontal).padding(.vertical, 5)
                GridRow {
                    item(WindowActionText.close, ink: .primary) { intents.respond(action, .close) }
                    item(WindowActionText.quit(name), ink: dark ? Color(red: 1, green: 0.55, blue: 0.49) : danger, centered: true) {
                        intents.respond(action, .quit)
                    }
                    .overlay(alignment: .leading) { Rectangle().fill(.separator).frame(width: 1, height: 28) }
                    .disabled(!AppList.canQuit(action.app.app))
                }
            }
        }
        .font(.system(size: 14, weight: .semibold))
        .padding(.horizontal, 14).padding(.vertical, 10).frame(maxWidth: 460)
    }

    private func item(_ label: String, ink: Color? = nil, selected: Bool = false,
                      centered: Bool = false, perform: @escaping () -> Void) -> some View {
        Button(action: perform) {
            Text(label).lineLimit(2).truncationMode(.middle).foregroundStyle(ink ?? accent)
                .padding(.horizontal, 14).frame(maxWidth: .infinity, minHeight: 48, alignment: centered ? .center : .leading)
                .background(centered ? .clear : selected ? accent.opacity(0.18) : surface, in: RoundedRectangle(cornerRadius: 9))
                .contentShape(Rectangle())
        }.buttonStyle(PressableStyle())
    }
}
