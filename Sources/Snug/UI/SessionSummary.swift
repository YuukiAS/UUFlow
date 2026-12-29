import SwiftUI
import SnugCore

struct KeyboardPolicyRow: View {
    let state: AppState
    let intents: any AppIntents

    var body: some View {
        if state.keyboardLink == .legacy {
            Text(KeyboardText.update)
        } else if let action = state.policy.action {
            let linked = !action.enabling
            HStack(spacing: 12) {
                VStack(alignment: .leading, spacing: 3) {
                    if state.connection == .idle {
                        let ready = state.simulatesKeyboard ? "模拟助手已接入，正在等待连接" : KeyboardText.linked
                        Text(linked && state.helperClosed ? ready : state.keyboardResult)
                    }
                    if state.simulatesKeyboard {
                        Text(linked ? "停用后可重新启用，关闭窗口即结束试用。" : "只模拟键盘接管，不会安装或启动真实助手。")
                            .font(.callout).fixedSize(horizontal: false, vertical: true)
                    } else {
                        Text(state.policyPending ? KeyboardText.waiting : linked ? KeyboardText.stops : KeyboardText.policy)
                            .font(.callout).fixedSize(horizontal: false, vertical: true)
                    }
                }
                Spacer()
                Button(linked ? KeyboardText.stop : KeyboardText.enable) { intents.setKeyboardLink(action) }
                    .disabled(state.receivingTrial)
                    .fixedSize()
            }
        } else {
            if state.connection == .idle { Text(state.keyboardResult) }
            if state.policyPending { Text(KeyboardText.waiting) }
            else if state.awaitingRelease && state.keyboardLink == .manual {
                Text(state.simulatesKeyboard ? "已停用自动接管，完成交接后可重新启用。" : "确认按键已松开后，可重新启用自动接管。").font(.callout)
            }
        }
        if state.policyFailed && !state.awaitingRelease { Text(KeyboardText.failed) }
    }
}

struct SessionSummary: View {
    let state: AppState
    let intents: any AppIntents

    @Environment(\.dynamicTypeSize) private var textSize

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack {
                Text(state.connection == .reconnecting ? KeyboardText.reconnecting : KeyboardText.remote).font(textSize.isAccessibilitySize ? .title2 : .headline)
                if let notice = state.keyboardNotice { Text(notice).font(.callout) }
                Spacer()
                Text(state.keyboardResult).font(textSize.isAccessibilitySize ? .body : .callout)
            }
            HStack(spacing: 12) {
                StatusTile(TileToken(color: .blue, symbol: state.controllerSymbol))
                column(state.keyboard.name ?? KeyboardText.unconfirmed,
                       state.keyboard.name == nil ? KeyboardText.controller : state.keyboard.observed ? KeyboardText.current : KeyboardText.last)
                Divider()
                column(state.currentScreenName, state.currentScreenMode)
                column(KeyboardText.plan, state.keyboardPlan)
            }
            .fixedSize(horizontal: false, vertical: true)
            if state.accessibilityTrusted, state.watchedScreen == nil || state.gesturesFailed,
               let detail = StatusText(state).detail {
                Text(detail)
            }
            Divider()
            Picker(KeyboardText.session, selection: Binding(get: { state.keyboard.selection }, set: intents.selectKeyboard)) {
                Text(KeyboardText.automatic).tag(KeyboardMode?.none)
                ForEach(KeyboardMode.allCases, id: \.self) { mode in
                    Text(KeyboardText.label(mode)).tag(Optional(mode))
                }
            }
            .pickerStyle(.segmented)
            .disabled(!state.keyboard.active || state.awaitingRelease && state.keyboardLink == .manual)
            .controlSize(textSize.isAccessibilitySize ? .large : .regular)
            .frame(minHeight: 26)
            if state.keyboard.unknown { Text(KeyboardText.choose) }
            Text(state.selectionHint)
                .font(textSize.isAccessibilitySize ? .title3 : .callout).foregroundStyle(.primary)
        }
        .padding(.vertical, 4)
    }

    private func column(_ title: String, _ detail: String) -> some View {
        VStack(alignment: .leading, spacing: 4) {
            Text(title).font(textSize.isAccessibilitySize ? .title3 : .body).fontWeight(.medium).fixedSize(horizontal: false, vertical: true).help(title)
            Text(detail).font(textSize.isAccessibilitySize ? .body : .callout)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .accessibilityElement(children: .combine)
    }
}

struct RuleRow: View {
    @Environment(\.dynamicTypeSize) private var textSize
    let rule: ControllerBinding
    let state: AppState

    var body: some View {
        HStack {
            Image(systemName: "network").accessibilityHidden(true)
            Text(rule.name).lineLimit(2).truncationMode(.middle).help(rule.name)
            Spacer()
            Text(rule.screen.flatMap { state.screen($0)?.name } ?? KeyboardText.bypass)
                .frame(width: 130, alignment: .leading)
            Text(KeyboardText.label(rule.keyboardMode)).frame(width: 72, alignment: .leading)
            Image(systemName: "chevron.right").accessibilityHidden(true)
        }
        .font(textSize.isAccessibilitySize ? .title3 : .body)
        .frame(minHeight: 40)
        .contentShape(Rectangle())
    }
}

struct RuleEditor: View {
    @State var rule: ControllerBinding
    let state: AppState
    let intents: any AppIntents
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        VStack(alignment: .leading, spacing: 16) {
            Text(rule.name).font(.title2).textSelection(.enabled)
            Picker(KeyboardText.binding, selection: $rule.screen) {
                Text(KeyboardText.alwaysBypass).tag(ScreenID?.none)
                ForEach(state.config.screens) { screen in
                    Text(screen.name).tag(Optional(screen.id))
                }
            }
            Picker(KeyboardText.mode, selection: $rule.keyboardMode) {
                Text(KeyboardText.automatic).tag(KeyboardMode?.none)
                ForEach(KeyboardMode.allCases, id: \.self) { mode in
                    Text(KeyboardText.label(mode)).tag(Optional(mode))
                }
            }
            .pickerStyle(.segmented)
            if state.configSaveFailed { Text(KeyboardText.retry) }
            HStack {
                Spacer()
                Button(KeyboardText.cancel) { dismiss() }.keyboardShortcut(.cancelAction)
                Button(KeyboardText.save) {
                    let saved = ControllerBinding(name: rule.name, screen: rule.screen,
                                                  mainDuringSession: rule.screen == state.config.binding(for: rule.name)?.screen && rule.mainDuringSession,
                                                  keyboardMode: rule.keyboardMode,
                                                  touchSize: rule.screen == state.config.binding(for: rule.name)?.screen ? rule.touchSize : nil)
                    if intents.saveRule(saved) { dismiss() }
                }
                .keyboardShortcut(.defaultAction)
            }
        }
        .padding(20)
        .frame(width: 480)
    }
}

private extension AppState {
    var controllerSymbol: String {
        switch keyboard.automatic {
        case .mac, .windows: "laptopcomputer"
        case .off, nil: "network"
        }
    }
}
