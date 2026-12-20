// 菜单栏：顶上一行说清此刻的状态（远程中　设备　正在看哪块屏）；「App 资源库」给电脑屏用，在哪块屏的菜单栏点就在哪块屏打开；
// 设置、关于（同样摆到点的那块屏）、退出。手机、平板屏上的操作都在屏上的面板里。每次展开都按 AppState 现做，和设置窗口永远一致
import AppKit
import Observation
import SnugCore
import SwiftUI

@MainActor
final class StatusBarController: NSObject, NSMenuDelegate {
    private let item = NSStatusBar.system.statusItem(withLength: NSStatusItem.squareLength)
    private let state: AppState
    private let intents: any AppIntents
    private let navigation: any Navigation

    init(state: AppState, intents: any AppIntents, navigation: any Navigation) {
        self.state = state
        self.intents = intents
        self.navigation = navigation
        super.init()
        let menu = NSMenu()
        menu.delegate = self
        menu.autoenablesItems = false
        item.menu = menu
        item.button?.image = Self.icon
        refreshButton()
    }

    /// 单色矢量作为系统模板，在深色菜单栏中自动反白。
    private static let icon: NSImage? = {
        guard let url = Bundle.main.url(forResource: "I1-light", withExtension: "svg"),
              let image = NSImage(contentsOf: url) else {
            Log.warn("菜单栏图标不可用，改用系统图标")
            return NSImage(systemSymbolName: "iphone.radiowaves.left.and.right", accessibilityDescription: "UUFlow")
        }
        image.size = NSSize(width: 20, height: 20)
        image.isTemplate = true
        image.accessibilityDescription = "UUFlow"
        return image
    }()

    /// 屏都关着、没有权限时图标变灰；提示文字随状态变
    private func refreshButton() {
        withObservationTracking {
            item.button?.appearsDisabled = !state.config.screens.contains(where: \.enabled) || !state.accessibilityTrusted
            item.button?.toolTip = "UUFlow：\(StatusText(state).headline)"
        } onChange: { [weak self] in
            DispatchQueue.main.async { MainActor.assumeIsolated { self?.refreshButton() } }
        }
    }

    func menuNeedsUpdate(_ menu: NSMenu) {
        menu.removeAllItems()
        menu.addItem(status())
        if state.desks.desks.values.contains(where: { $0.desktop }) {
            menu.addItem(action(WorkspaceText.touch, #selector(returnToTouch), symbol: "hand.tap"))
        }
        // 断开了还在等重连的 15 秒里给个出口，不用干等（issue #29）
        if state.connection == .reconnecting { menu.addItem(action("立即结束本次远程", #selector(endSessionNow), symbol: "xmark.circle")) }
        if state.legacyAppRunning { menu.addItem(action("退出旧版 UU远程伴侣", #selector(quitLegacy), symbol: "xmark.circle")) }
        // 主屏常驻、本机看不到时，菜单栏是回到 Mac 前最好找的出口
        if state.config.mainScreen != nil { menu.addItem(action("取消设为主屏", #selector(cancelMain), symbol: "menubar.rectangle")) }
        menu.addItem(.separator())
        let library = action("App 资源库", #selector(openLibrary), symbol: "square.grid.2x2")
        // 电脑屏都不在时没有地方放
        library.isEnabled = !state.libraryScreens.isEmpty
        menu.addItem(library)
        menu.addItem(.separator())
        let settings = action("设置…", #selector(openSettings), key: ",", symbol: "gearshape")
        menu.addItem(settings)
        menu.addItem(action("关于 UUFlow", #selector(openAbout), symbol: "info.circle"))
        menu.addItem(.separator())
        menu.addItem(action("退出 UUFlow", #selector(quit), key: "q", symbol: "power"))
    }

    /// 最上面一行：状态图标块 + 此刻的状态和一行说明。只看不点，所以用自定义视图（不会高亮）
    private func status() -> NSMenuItem {
        let view = NSHostingView(rootView: MenuStatusView(state: state))
        view.frame.size = view.fittingSize
        view.autoresizingMask = [.width]
        let it = NSMenuItem()
        it.view = view
        return it
    }

    private func action(_ title: String, _ sel: Selector, key: String = "", symbol: String) -> NSMenuItem {
        let it = NSMenuItem(title: title, action: sel, keyEquivalent: key)
        it.target = self
        it.image = NSImage(systemSymbolName: symbol, accessibilityDescription: nil)
        return it
    }

    @objc private func returnToTouch() {
        if let id = state.desks.desks.first(where: { $0.value.desktop })?.key { intents.returnToTouch(id) }
    }
    @objc private func quitLegacy() { intents.quitLegacyApp() }
    @objc private func cancelMain() { intents.setMainScreen(nil) }
    @objc private func endSessionNow() { intents.endSessionNow() }
    @objc private func openSettings() { navigation.openSettings(on: clickedScreen?.displayID) }
    @objc private func openAbout() { navigation.openAbout(on: clickedScreen?.displayID) }
    /// 在哪块屏的菜单栏点，就在哪块屏打开
    @objc private func openLibrary() {
        let screen = clickedScreen
        let display = screen?.displayID
        // 认不出是哪块屏的菜单栏时，资源库按 UU 在推的电脑屏选，开错屏时从这里查
        Log.info("菜单栏：点了「App 资源库」，在\(screen.map { "「\($0.localizedName)」（display \(display.map { "\($0)" } ?? "?")）" } ?? "认不出的屏")的菜单栏")
        navigation.openLibrary(on: display)
    }
    @objc private func quit() { intents.quit() }

    /// 点的是哪块屏的菜单栏：菜单栏图标跟着活动的那块屏走
    private var clickedScreen: NSScreen? { item.button?.window?.screen }
}

struct MenuStatusView: View {
    let state: AppState
    private var text: StatusText { StatusText(state) }
    private var status: StatusToken { state.status }

    var body: some View {
        HStack(spacing: MacTokens.Space.s) {
            Image(systemName: status.symbol)
                .font(.system(size: 12, weight: .semibold))
                .foregroundStyle(.white)
                .frame(width: MacTokens.Size.iconTile, height: MacTokens.Size.iconTile)
                .background(status.color.gradient, in: RoundedRectangle(cornerRadius: MacTokens.Radius.iconTile, style: .continuous))
            VStack(alignment: .leading, spacing: MacTokens.Space.xxs) {
                Text(text.headline).font(.system(size: MacTokens.Font.body.size, weight: .medium))
                if let detail = text.detail, !state.keyboard.active || state.watchedScreen == nil || state.gesturesFailed || !state.accessibilityTrusted { Text(detail).font(.callout) }
                if state.keyboard.active {
                    if let notice = state.keyboardNotice { Text(notice) }
                    Text((state.keyboard.observed || state.keyboard.name == nil ? KeyboardText.controller : KeyboardText.last) + "　" +
                         (state.keyboard.name ?? KeyboardText.unconfirmed))
                    Text(KeyboardText.screen + "　" + state.currentScreenName)
                    Text(KeyboardText.keyboard + "　" + state.keyboardPlan)
                    Text(state.keyboardResult).font(.callout)
                    if let feedback = state.controllerFeedback { Text(feedback).font(.callout) }
                }
            }
        }
        .frame(width: 300, alignment: .leading)
        .fixedSize(horizontal: false, vertical: true)
        .padding(.horizontal, 14)
        .padding(.vertical, MacTokens.Space.xs)
        .frame(maxWidth: .infinity, alignment: .leading)
        .accessibilityElement(children: .combine)
    }
}
