// 「运行中」页的一张 App 卡片：头上是 App（点它同点 Dock 图标；右边新建窗口、退出），下面是它的各个窗口
// （点一下放上这块屏，右边关掉）。放在这块屏上的那个窗口排第一、写明在这块屏上，紧跟一行字号和还原。
// 退出、关窗口都要再点一下确认，同一时刻只有一处在等确认（见 TouchHomeView.Confirm）
import AppKit
import SnugCore
import SwiftUI

/// 放在这块屏上的那个窗口怎么标：图标跟着屏的类别和方向，字样竖屏手机沿用「在手机屏上」（和 2.5 一样）
struct OnScreen {
    let text: String
    let symbol: String

    init(_ screen: ScreenConfig?) {
        text = screen.map { $0.device.kind == .phone && $0.orientation == .portrait } == true ? "在手机屏上" : "在这块屏上"
        symbol = screen?.symbol ?? "iphone"
    }
}

struct AppCard: View {
    /// 窗口按要显示的顺序（放在这块屏上的排第一，见 AppCatalog.app(of:)）
    let app: RunningApp
    let panel: PanelState
    let onScreen: OnScreen
    @Binding var confirming: TouchHomeView.Confirm?
    let icon: NSImage
    let intents: any TouchIntents

    private var quitting: Bool { panel.quitting.contains(app.pid) }
    private var askingQuit: Bool { confirming == .quit(app.pid) }
    /// 这个 App 放在这块屏上的窗口
    private var placed: Desk.Placed? { panel.placed.flatMap { $0.window.key.pid == app.pid ? $0 : nil } }

    var body: some View {
        VStack(spacing: 0) {
            header
            ForEach(app.windows) { window in
                let isPlaced = window.key == placed?.window.key
                Divider().padding(.leading, AppRowLabel.textInset)
                WindowRow(window: window, isPlaced: isPlaced, onScreen: onScreen, closing: panel.closing.contains(window.key),
                          preparing: panel.preparing, pending: panel.pendingPick == .window(window), confirming: $confirming, intents: intents)
                if isPlaced, let placed {
                    PlacedControls(placed: placed, work: panel.work, intents: intents)
                }
            }
            .disabled(quitting)
        }
        .card()
    }

    private var header: some View {
        HStack(spacing: TouchTokens.Space.s) {
            Button { intents.open(app.app) } label: {
                AppRowLabel(icon: icon, title: app.app.name, subtitle: subtitle, subtitleColor: .primary.opacity(0.78))
            }
            .buttonStyle(PressableStyle())
            .disabled(quitting)
            actions.disabled(panel.preparing)
        }
        .padding(.leading, TouchTokens.Space.l)
        .padding(.trailing, TouchTokens.Space.m)
        .padding(.vertical, TouchTokens.Space.m)
    }

    private var subtitle: String {
        if askingQuit { return "退出 \(app.app.name)？" }
        if quitting { return "正在退出" }
        return app.windowSummary
    }

    @ViewBuilder private var actions: some View {
        if quitting {
            ProgressView().controlSize(.small).frame(width: TouchTokens.Size.touchTarget)
        } else if askingQuit {
            ConfirmButtons(title: "退出", confirming: $confirming) { intents.quit(app) }
        } else {
            HStack(spacing: TouchTokens.Space.s) {
                RoundButton(symbol: "macwindow.badge.plus", label: "新建窗口") { intents.newWindow(app) }
                if AppList.canQuit(app.app) {
                    RoundButton(symbol: "xmark.app", label: "退出") { confirming = .quit(app.pid) }
                }
            }
        }
    }
}

/// App 卡片里的一个窗口：点一下放上这块屏，已经在这块屏上的就回到它；右边关掉它
private struct WindowRow: View {
    let window: WindowInfo
    let isPlaced: Bool
    let onScreen: OnScreen
    let closing: Bool
    let preparing: Bool
    let pending: Bool
    @Binding var confirming: TouchHomeView.Confirm?
    let intents: any TouchIntents

    private var askingClose: Bool { confirming == .close(window.key) }

    var body: some View {
        HStack(spacing: TouchTokens.Space.s) {
            Button { isPlaced ? intents.returnToPlaced() : intents.pull(window) } label: {
                HStack(spacing: TouchTokens.Space.l) {
                    Image(systemName: pending ? "checkmark" : isPlaced ? onScreen.symbol : "macwindow")
                        .font(TouchTokens.Font.headline.font.weight(.regular))
                        .foregroundStyle(pending || isPlaced ? TouchTokens.Color.tint : .secondary)
                        .frame(width: TouchTokens.Size.listIcon)
                    Text(askingClose ? "关闭此窗口？" : window.displayTitle)
                        .font(TouchTokens.Font.body.font)
                        .foregroundStyle(Color.primary)
                        .lineLimit(1)
                    Spacer(minLength: 0)
                    if !askingClose {
                        if isPlaced { Tag(text: onScreen.text, color: TouchTokens.Color.tint) }
                        if window.minimized { Tag(text: "已最小化", color: .secondary) }
                    }
                }
                .frame(maxHeight: .infinity)
                .contentShape(Rectangle())
            }
            .buttonStyle(PressableStyle())
            .accessibilityAddTraits(pending ? .isSelected : [])
            .modifier(WindowTarget())
            trailing.disabled(preparing)
        }
        .padding(.leading, TouchTokens.Space.l)
        .padding(.trailing, TouchTokens.Space.m)
        .frame(height: TouchTokens.Size.touchTarget)
        .disabled(closing)
    }

    @ViewBuilder private var trailing: some View {
        if closing {
            HStack(spacing: TouchTokens.Space.s) {
                ProgressView().controlSize(.small)
                Text("正在关闭").font(TouchTokens.Font.label.font).foregroundStyle(.primary.opacity(0.78))
            }
        } else if askingClose {
            ConfirmButtons(title: "关闭", confirming: $confirming) { intents.close(window) }
        } else {
            Button { confirming = .close(window.key) } label: {
                Image(systemName: "xmark.circle.fill")
                    .font(TouchTokens.Font.headline.font.weight(.regular))
                    .foregroundStyle(.primary.opacity(0.7))
                    .frame(width: TouchTokens.Size.touchTarget, height: TouchTokens.Size.touchTarget)
            }
            .buttonStyle(PressableStyle())
            .accessibilityLabel("关闭窗口")
        }
    }
}

/// 窗口行右边的小标签：在这块屏上、已最小化
private struct Tag: View {
    let text: String
    let color: Color

    var body: some View {
        Text(text)
            .font(TouchTokens.Font.label.font)
            .foregroundStyle(.primary)
            .padding(.horizontal, TouchTokens.Space.s)
            .padding(.vertical, TouchTokens.Space.xxs)
            .background(color.opacity(0.12), in: Capsule())
    }
}

/// 放在这块屏上那个窗口的字号和还原，排在它下面一行、和标题对齐。这个 App 调不了字号时只有还原
private struct PlacedControls: View {
    let placed: Desk.Placed
    let work: Desk.Work?
    let intents: any TouchIntents

    var body: some View {
        HStack(spacing: TouchTokens.Space.m) {
            if placed.zoomable {
                RoundButton(symbol: "textformat.size.smaller", label: "缩小字号") { intents.zoom(by: -1) }
                    .disabled(placed.zoom <= ZoomBook.range.lowerBound)
                Text(zoomText)
                    .font(TouchTokens.Font.body.font.monospacedDigit())
                    .foregroundStyle(.primary.opacity(0.78))
                    .frame(minWidth: 72)
                    .contentTransition(.numericText())
                RoundButton(symbol: "textformat.size.larger", label: "放大字号") { intents.zoom(by: 1) }
                    .disabled(placed.zoom >= ZoomBook.range.upperBound)
            }
            Spacer(minLength: TouchTokens.Space.s)
            Button { intents.putBack() } label: {
                HStack(spacing: TouchTokens.Space.s) {
                    if work == .puttingBack {
                        ProgressView().controlSize(.small)
                    } else {
                        Image(systemName: "arrow.uturn.backward")
                    }
                    Text("还原").fixedSize()
                }
                .font(TouchTokens.Font.body.font.weight(.medium))
                .padding(.horizontal, TouchTokens.Space.margin)
                .frame(height: TouchTokens.Size.touchTarget)
                .background(TouchTokens.Color.background, in: Capsule())
            }
            .buttonStyle(PressableStyle())
        }
        .padding(.horizontal, TouchTokens.Space.m)
        .padding(.bottom, TouchTokens.Space.m)
    }

    private var zoomText: String {
        placed.zoom == 0 ? "默认字号" : "字号 \(placed.zoom > 0 ? "+" : "")\(placed.zoom)"
    }
}
