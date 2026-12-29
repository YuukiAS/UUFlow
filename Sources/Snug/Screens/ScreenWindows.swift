// 手机、平板屏上 Snug 自己的面板，每块屏一组（ScreenPanels 跟着屏幕列表建、拆；电脑屏没有面板，资源库从菜单栏打开）：
// 盖满整块屏的 App 资源库，窗口放上来后底部的小横条；开着截图键时还有截图后浮在小横条上方的缩略图或提示，
// 以及裁剪时盖满整块屏的裁剪界面。
// 跟着这块屏的 Desk 状态走：屏在才建，列表该露就露、该收就收，屏幕一变（含换档）就重新摆位置。
// 面板不抢焦点（点它不会激活 Snug），所有桌面都在，盖在这块屏的菜单栏之上；
// 只在搜索、选型号时临时接收键盘，用完就还回去，手机上的键盘输入平时留给放上来的窗口
import AppKit
import SnugCore
import SnugSystem
import SwiftUI

/// 各块手机、平板屏的面板：屏就绪（有 Desk、是触屏）就建一组，屏没了就拆。一块屏都没有时清空资源库，下次从头读
@MainActor
final class ScreenPanels {
    private let state: AppState
    private let catalog: AppCatalog
    private let intents: (ScreenID) -> any TouchIntents
    private var panels: [ScreenID: ScreenWindows] = [:]
    private var pages: [ScreenID: TouchPages] = [:]

    init(state: AppState, catalog: AppCatalog, intents: @escaping (ScreenID) -> any TouchIntents) {
        self.state = state
        self.catalog = catalog
        self.intents = intents
        follow()
    }

    private func follow() {
        withObservationTracking {
            update()
        } onChange: { [weak self] in
            DispatchQueue.main.async { MainActor.assumeIsolated { self?.follow() } }
        }
    }

    func cover() {
        for panel in panels.values { panel.cover() }
    }

    private func update() {
        let touch = Set(state.desks.desks.filter { $0.value.behavior.touch }.keys)
        for page in pages.values { page.bind(state.desks.pickerGeneration) }
        for id in panels.keys where !touch.contains(id) {
            panels.removeValue(forKey: id)?.close()
        }
        if !state.desks.suspended { pages = pages.filter { touch.contains($0.key) } }
        for id in touch where panels[id] == nil {
            let page = pages[id] ?? TouchPages()
            pages[id] = page
            panels[id] = ScreenWindows(id: id, state: state, catalog: catalog, intents: intents(id), pages: page)
        }
        if state.desks.desks.isEmpty { catalog.reset() }
    }
}

@MainActor
final class ScreenWindows {
    let id: ScreenID
    private let state: AppState
    private let catalog: AppCatalog
    private let pages: TouchPages
    private let intents: any TouchIntents
    private var display: DisplayID?
    private var list: TouchPanel?
    private var homeBar: TouchPanel?
    private var rail: TouchPanel?
    private var header: TouchPanel?
    private var mask: TouchPanel?
    private var actionPanel: TouchPanel?
    private var shownAction: UUID?
    private var railScale: CGFloat = 0
    private var revision = -1
    /// 截图后浮在小横条上方的那一块（缩略图或提示），和它此刻显示的是什么
    private var overlay: TouchPanel?
    private var overlayShown: OverlayShown?
    private var cropPanel: TouchPanel?
    private var screenObserver: (any NSObjectProtocol)?
    private var closed = false

    init(id: ScreenID, state: AppState, catalog: AppCatalog, intents: any TouchIntents, pages: TouchPages) {
        self.pages = pages
        self.id = id
        self.state = state
        self.catalog = catalog
        self.intents = intents
        screenObserver = NotificationCenter.default.addObserver(
            forName: NSApplication.didChangeScreenParametersNotification, object: nil, queue: .main) { [weak self] _ in
            MainActor.assumeIsolated { self?.update() }
        }
        // 先按此刻的状态铺一遍：屏可能在面板建出来之前就绪了，不能只等下一次变化
        update()
        follow()
    }

    /// 屏没了：拆掉面板，不再跟
    func close() {
        closed = true
        if let screenObserver { NotificationCenter.default.removeObserver(screenObserver) }
        tearDown(because: "这块屏不在列表里了，或不再是手机、平板屏")
    }

    /// 截图浮层只在截图的那块屏上
    private var screenshot: ScreenshotOverlay? { state.screenshotScreen == id ? state.screenshotOverlay : nil }

    private func follow() {
        withObservationTracking {
            _ = state.desks.desks[id]
            _ = state.desks.quitting
            _ = state.desks.action
            _ = state.workspaceRevision
            _ = state.desks.clearing
            _ = state.desks.suspended
            _ = state.accessibilityTrusted
            _ = state.quitting
            _ = state.streamedDisplay
            _ = state.screensInUse
            _ = pages.hasVisibleTarget
            _ = state.screenshotOverlay
            _ = state.screenshotScreen
            _ = state.config.screenshot
            _ = pages.active
        } onChange: { [weak self] in
            DispatchQueue.main.async {
                MainActor.assumeIsolated {
                    guard let self, !self.closed else { return }
                    self.update()
                    self.follow()
                }
            }
        }
    }

    /// 换手同步盖住旧内容。下一次视图刷新完成前，不因拆换导航撤下遮挡。
    func cover() {
        guard !closed, let id = state.panel(id).display ?? state.desks.desks[id]?.surface, let screen = Screens.screen(for: id) else { return }
        dismissAction()
        if mask == nil {
            let shield = TouchPanel(content: NSHostingView(rootView: Text(WorkspaceText.confirming)
                .frame(maxWidth: .infinity, maxHeight: .infinity).background(TouchTokens.Color.background)))
            shield.level = NSWindow.Level(rawValue: shield.level.rawValue + 1)
            shield.acceptsKeys = true
            mask = shield
        }
        mask?.setFrame(screen.frame, display: true)
        mask?.orderFrontRegardless()
        mask?.makeKey()
    }

    private func update() {
        guard !closed else { return }
        pages.bind(state.desks.pickerGeneration)
        let panel = state.panel(id)
        if revision != state.workspaceRevision {
            revision = state.workspaceRevision
            tearDown(because: "工作区身份变化", keepingMask: true)
        }

        let desk = state.desks.desks[id]
        guard let display = panel.display ?? desk?.surface else { return tearDown(because: "屏撤掉了") }
        guard let screen = Screens.screen(for: display) else { return tearDown(because: "系统里还没有 #\(display) 这块屏") }
        if state.desks.clearing || state.desks.suspended {
            cover()
            catalog.release(id.rawValue)
            pages.suspend()
            list?.acceptsKeys = false
            return
        }
        defer {
            mask?.orderOut(nil)
            mask = nil
        }
        guard !panel.desktop else { return tearDown(because: "触屏导航已收起") }
        WorkspaceClock.mark("系统枚举到屏幕")
        if display != self.display {
            tearDown(because: "换到 #\(display)", keepingMask: true)
            build(on: display)
        }
        guard let list, let homeBar else { return }
        list.setFrame(screen.frame, display: true)
        homeBar.setFrame(homeBarFrame(on: screen), display: true)
        if let bar = homeBar.contentView as? HomeBarView {
            bar.scale = ScreenFit.scale(screen: screen.frame.size)
            bar.showsCamera = state.config.screenshot
        }
        let layout = (state.desks.desks[id]?.actualFit ?? state.screen(id).map(ScreenPlan.fit(of:)) ?? .standard).navigation(screen: screen.frame.size, folded: panel.folded)
        let width = layout.width
        if layout.scale != railScale {
            railScale = layout.scale
            header?.contentView = Self.headerView(id: id, state: state, intents: intents, scale: layout.scale)
            rail?.contentView = Self.railView(id: id, state: state, catalog: catalog, intents: intents, scale: layout.scale)
        }
        if width > 0 {
            let panes = screen.visibleFrame.divided(atDistance: width, from: .minXEdge)
            rail?.setFrame(panes.slice, display: true)
            header?.setFrame(panes.remainder.divided(atDistance: layout.header, from: .maxYEdge).slice, display: true)
        }

        let showList = state.desks.showsLibrary(on: id)
        let watching = state.watching(id) || (panel.display == nil && state.screensInUse && state.streamedDisplay == display)
        if showList {
            list.orderFrontRegardless()
            if list.isVisible { WorkspaceClock.mark("本机面板可见") }
            if state.streamedDisplay == display { WorkspaceClock.mark("串流屏幕匹配") }
        } else { list.orderOut(nil) }
        // 手机离开了就关掉搜索、型号页，交还键盘：不然在主屏上打的字会进到看不见的输入框
        if !showList && panel.listVisible { pages.suspend() }
        else if showList && watching && state.desks.matchesStream(display) { pages.resume() }
        else { pages.close() }
        // 手机离开了还在裁剪：取消回到缩略图，不然这块屏的手势翻译一直停着，手机上又看不到裁剪界面
        if !watching, screenshot?.isCropping == true {
            Log.info("手机离开了屏（\(id)），取消这块屏上的截图裁剪")
            intents.cancelCrop()
        }
        // 只在打开页面那一下拿键盘：之后用户点了别的窗口，不能每次状态一变就抢回来
        let entering = pages.active && !list.acceptsKeys
        list.acceptsKeys = pages.active
        if entering && pages.requestFocus { list.makeKey() }
        // 列表每轮要把所有 App 的窗口读一遍，还和搬窗口共用一条队：手机没在看这块屏就不为它刷
        if showList, watching {
            WorkspaceClock.mark("首页面板已显示")
            if list.isVisible && state.canPick(on: id) {
                WorkspaceClock.mark("首页控件已启用")
                if pages.hasVisibleTarget { WorkspaceClock.mark("首个窗口可选") }
            }
            catalog.want(id.rawValue, busy: panel.work != nil)
        } else {
            catalog.release(id.rawValue)
        }
        let cropping = screenshot?.isCropping == true
        if !showList, !cropping {
            if width > 0 {
                homeBar.orderOut(nil)
                rail?.orderFrontRegardless()
            } else {
                rail?.orderOut(nil)
                homeBar.orderFrontRegardless()
            }
        } else {
            homeBar.orderOut(nil)
            rail?.orderOut(nil)
        }
        if !showList, !cropping, width > 0 { header?.orderFrontRegardless() }
        else { header?.orderOut(nil) }
        updateOverlay(on: screen, hidden: showList)
        updateCrop(on: screen)
        updateAction(on: screen, hasHeader: width > 0 && !showList)
    }

    /// 截图后的浮层：缩略图靠左、正在相机键上方（点它进裁剪），提示居中（不拦点击）。
    /// 面板只有内容那么大，不挡窗口底部别的地方；回到 App 资源库、裁剪时不显示。
    /// 不显示时连面板一起拆掉：缩略图拿着解码后的整张截图，不留着占内存
    private func updateOverlay(on screen: NSScreen, hidden: Bool) {
        guard !hidden, let shot = screenshot, !shot.isCropping else {
            overlay?.orderOut(nil)
            overlay = nil
            overlayShown = nil
            return
        }
        let scale = ScreenFit.scale(screen: screen.frame.size)
        let panel = overlay ?? TouchPanel(content: NSView(), opaque: false)
        overlay = panel
        let preview = if case .preview = shot { true } else { false }
        let shown = OverlayShown(overlay: shot, scale: scale)
        if shown != overlayShown {
            overlayShown = shown
            if case .preview(let image) = shot {
                panel.contentView = FirstMouseHostingView(rootView: ScreenshotThumbnail(
                    image: NSImage(data: image.png) ?? NSImage(), scale: scale) { [weak self] in self?.intents.openCrop() })
            } else if case .notice(let notice) = shot {
                panel.contentView = NSHostingView(rootView: ScreenshotNoticeView(notice: notice, scale: scale))
            }
            panel.ignoresMouseEvents = !preview
        }
        let size = panel.contentView?.fittingSize ?? .zero
        let bar = homeBarFrame(on: screen)
        let left = (state.desks.desks[id]?.actualFit ?? state.screen(id).map(ScreenPlan.fit(of:)) ?? .standard)
            .navigation(screen: screen.frame.size, folded: state.panel(id).folded).width
        let x = preview ? bar.minX + left + 12 * scale : bar.midX - size.width / 2
        panel.setFrame(NSRect(origin: CGPoint(x: x, y: bar.maxY + 8 * scale), size: size), display: true)
        panel.orderFrontRegardless()
    }

    /// 裁剪界面：盖满这块屏。进裁剪时建（图片只解码这一次），出裁剪就拆
    private func updateCrop(on screen: NSScreen) {
        guard case .cropping(let image) = screenshot else {
            cropPanel?.orderOut(nil)
            cropPanel = nil
            return
        }
        let panel = cropPanel ?? TouchPanel(content: FirstMouseHostingView(rootView: CropView(
            image: NSImage(data: image.png) ?? NSImage(), pixelSize: image.size,
            onCancel: { [weak self] in self?.intents.cancelCrop() },
            onDone: { [weak self] selection in self?.intents.finishCrop(selection) }).screenPanel(id, state: state)))
        cropPanel = panel
        panel.setFrame(screen.frame, display: true)
        panel.orderFrontRegardless()
    }

    /// 使用独立窗口遮挡工作区。原应用显示自己的提示时立即让出键盘与鼠标。
    private func updateAction(on screen: NSScreen, hasHeader: Bool) {
        guard let action = state.desks.action, action.screen == id, action.stage != .waiting else {
            dismissAction()
            return
        }
        let panel = actionPanel ?? TouchPanel(content: NSView(), opaque: false)
        // 预览仍须覆盖整屏，不能让顶栏以外的点击落到原应用关闭按钮。
        let fit = state.panel(id).actualFit ?? state.screen(id).map(ScreenPlan.fit(of:)) ?? .standard
        let editing = action.stage == .editing
        let scale = fit.navigation(screen: screen.frame.size, folded: false).scale
        let frame = editing ? screen.visibleFrame.divided(atDistance: (48 * scale).rounded(), from: .maxYEdge).slice : screen.frame
        if shownAction != action.id || panel.frame.size != frame.size {
            let content = WindowActionView(action: action, state: state, intents: intents, hasHeader: hasHeader)
            let host = FirstMouseHostingView(rootView: content
                .frame(width: frame.width / scale, height: frame.height / scale)
                .scaleEffect(scale, anchor: .topLeading)
                .frame(width: frame.width, height: frame.height, alignment: .topLeading))
            host.sizingOptions = []
            panel.contentView = host
            panel.level = NSWindow.Level(rawValue: NSWindow.Level.statusBar.rawValue + 2)
            // 等待应用自身保存时，允许原窗口响应用户的保存键；不代用户发键。
            panel.acceptsKeys = !editing
            panel.cancelWindowAction = { [weak self] in self?.intents.respond(action, nil) }
            panel.actionIdentity = action.id
            shownAction = action.id
        }
        actionPanel = panel
        panel.setFrame(frame, display: true)
        if !panel.isVisible { panel.orderFrontRegardless() }
        if panel.acceptsKeys && !panel.isKeyWindow { panel.makeKey() }
    }

    private func dismissAction() {
        actionPanel?.orderOut(nil)
        actionPanel = nil
        shownAction = nil
    }

    private func build(on id: DisplayID) {
        Log.info("屏（\(self.id)）的列表、小横条建在 #\(id) 上")
        display = id
        list = TouchPanel(content: FirstMouseHostingView(rootView: TouchHomeView(screen: self.id, state: state, catalog: catalog, pages: pages,
                                                                                 intents: intents).screenPanel(self.id, state: state)
            .workspaceScale { [state, screen = self.id] in state.desks.desks[screen]?.actualFit ?? state.screen(screen).map(ScreenPlan.fit(of:)) ?? .standard }))
        rail = TouchPanel(content: Self.railView(id: self.id, state: state, catalog: catalog, intents: intents, scale: 1))
        header = TouchPanel(content: Self.headerView(id: self.id, state: state, intents: intents, scale: 1))
        railScale = 1
        let bar = HomeBarView()
        bar.onActivate = { [weak self] in self?.intents.showList() }
        bar.onCapture = { [weak self] in self?.intents.takeScreenshot() }
        homeBar = TouchPanel(content: bar)
        bar.scale = Screens.screen(for: id).map { ScreenFit.scale(screen: $0.frame.size) } ?? 1
        bar.showsCamera = state.config.screenshot
    }

    private static func headerView(id: ScreenID, state: AppState, intents: any TouchIntents, scale: CGFloat) -> NSView {
        let view = FirstMouseHostingView(rootView: WorkspaceHeader(screen: id, state: state, intents: intents, scale: scale))
        view.sizingOptions = []
        return view
    }

    static func railView(id: ScreenID, state: AppState, catalog: AppCatalog, intents: any TouchIntents, scale: CGFloat) -> NSView {
        let view = FirstMouseHostingView(rootView: WorkspaceNavigation(
            screen: id, state: state, intents: intents, side: true, catalog: catalog, scale: scale))
        // 面板宽度由当前显示器决定，不能让内容的理想宽度反过来缩小窗口。
        view.sizingOptions = []
        return view
    }

    private func tearDown(because reason: String, keepingMask: Bool = false) {
        if let display { Log.info("屏（\(id)）在 #\(display) 上的列表、小横条拆掉：\(reason)") }
        catalog.release(id.rawValue)
        if state.desks.clearing || state.desks.desks[id]?.desktop == true { pages.close() }
        else { pages.suspend() }
        list?.acceptsKeys = false
        list?.orderOut(nil)
        homeBar?.orderOut(nil)
        overlay?.orderOut(nil)
        cropPanel?.orderOut(nil)
        list = nil
        homeBar = nil
        rail?.orderOut(nil)
        rail = nil
        header?.orderOut(nil)
        header = nil
        railScale = 0
        dismissAction()
        if !keepingMask {
            mask?.orderOut(nil)
            mask = nil
        }
        overlay = nil
        overlayShown = nil
        cropPanel = nil
        display = nil
    }

    /// 可见区底部那一条：放上来的窗口正好让出这一条（高度跟着档位缩放，见 ScreenFit.homeBarHeight）
    private func homeBarFrame(on screen: NSScreen) -> NSRect {
        let visible = screen.visibleFrame
        return NSRect(x: visible.minX, y: visible.minY, width: visible.width,
                      height: ScreenFit.homeBarHeight(screen: screen.frame.size))
    }

    /// 浮层上显示的截图结果和当时的倍率：换了才重建视图
    private struct OverlayShown: Equatable {
        let overlay: ScreenshotOverlay
        let scale: CGFloat
    }
}

extension View {
    /// 虚拟屏有最小尺寸。按同一客户视口缩放内容和命中区域，包括首页底栏。
    func workspaceScale(_ fit: @escaping () -> ScreenFit) -> some View {
        GeometryReader { proxy in
            let size = proxy.size
            let scale = fit().navigation(screen: size, folded: false).scale
            self.frame(width: size.width / scale, height: size.height / scale)
                .scaleEffect(scale, anchor: .topLeading)
        }
    }
}

/// 不抢焦点、所有桌面都在、盖住菜单栏的面板。截图的浮层是圆角卡片，面板透明（opaque 传 false）
final class TouchPanel: NSPanel {
    init(content: NSView, opaque: Bool = true) {
        super.init(contentRect: .zero, styleMask: [.borderless, .nonactivatingPanel], backing: .buffered, defer: false)
        // 菜单栏是 24，菜单栏右边的图标是 25：再高一级才盖得住
        level = NSWindow.Level(rawValue: NSWindow.Level.statusBar.rawValue + 1)
        collectionBehavior = [.canJoinAllSpaces, .stationary, .ignoresCycle, .fullScreenAuxiliary]
        hidesOnDeactivate = false
        isReleasedWhenClosed = false
        hasShadow = false
        isOpaque = opaque
        backgroundColor = opaque ? TouchTokens.Color.backgroundNSColor : .clear
        contentView = content
    }

    /// 平时点面板不让它变成键盘焦点：手机上的键盘输入要留给放上来的窗口；搜索、选型号时才打开
    var acceptsKeys = false {
        didSet {
            // 交还键盘：收起再摆回去才会让出焦点（resignKey 只是通知，调了也还是焦点）
            guard !acceptsKeys, isKeyWindow, isVisible else { return }
            orderOut(nil)
            orderFrontRegardless()
        }
    }

    var cancelWindowAction: (() -> Void)?
    var actionIdentity: UUID? { didSet { cancelKey = nil } }
    private var cancelKey: UInt16?

    override func sendEvent(_ event: NSEvent) {
        if let cancelWindowAction, event.type == .keyDown || event.type == .keyUp {
            // 等当前面板收到整次按放才撤层，长按的重复事件不能落到下面的文稿。
            if event.type == .keyDown, !event.isARepeat {
                cancelKey = [36, 76, 53].contains(event.keyCode) ? event.keyCode : nil
            } else if event.type == .keyUp, cancelKey == event.keyCode {
                cancelKey = nil
                cancelWindowAction()
            }
            return
        }
        super.sendEvent(event)
    }

    override var canBecomeKey: Bool { acceptsKeys }
    override var canBecomeMain: Bool { false }
}

/// 面板不是键盘焦点，第一下点击也要直接生效
final class FirstMouseHostingView<Content: View>: NSHostingView<Content> {
    override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }
}

/// 底部小横条：点一下，或者往上滑，回到 App 资源库。中间是 SF Symbols 的 chevron.compact.up；
/// 开着截图键时左边多一个相机键（camera.viewfinder），点左边这一段是截图。
/// 屏换到更宽的一档时跟着放大（scale），在手机上看着、点着、滑着都和基准宽度一样
final class HomeBarView: NSView {
    /// 基准宽度下往上滑过这么多点算数
    static let swipeDistance: CGFloat = 12

    var onActivate: (() -> Void)?
    var onCapture: (() -> Void)?
    /// 这一档比基准宽度宽几倍（ScreenFit.scale）
    var scale: CGFloat = 1 {
        didSet { if scale != oldValue { updateIcons() } }
    }
    /// 设置里开着「截图」
    var showsCamera = false {
        didSet { camera.isHidden = !showsCamera }
    }
    private let grabber = NSImageView()
    private let camera = NSImageView()
    private var swipe: CGFloat = 0

    override init(frame: NSRect) {
        super.init(frame: frame)
        updateIcons()
        grabber.contentTintColor = .secondaryLabelColor
        camera.contentTintColor = .secondaryLabelColor
        camera.imageScaling = .scaleNone
        camera.isHidden = true
        addSubview(camera)
        grabber.translatesAutoresizingMaskIntoConstraints = false
        addSubview(grabber)
        NSLayoutConstraint.activate([
            grabber.centerXAnchor.constraint(equalTo: centerXAnchor),
            grabber.centerYAnchor.constraint(equalTo: centerYAnchor),
        ])
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError("不从 nib 加载") }

    private func updateIcons() {
        grabber.image = NSImage(systemSymbolName: "chevron.compact.up", accessibilityDescription: "App 资源库")?
            .withSymbolConfiguration(.init(pointSize: 22 * scale, weight: .semibold))
        camera.image = NSImage(systemSymbolName: "camera.viewfinder", accessibilityDescription: "截图")?
            .withSymbolConfiguration(.init(pointSize: 20 * scale, weight: .semibold))
        needsLayout = true
    }

    /// 相机键的点击范围：左边整条高、一个手指宽（图标只有二十几点）。图标摆在它正中
    private var cameraArea: NSRect { NSRect(x: 0, y: 0, width: TouchTokens.Size.touchTarget * scale, height: bounds.height) }

    override func layout() {
        super.layout()
        camera.frame = cameraArea
    }

    override var isOpaque: Bool { true }
    override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }

    /// 图标只是装饰，点哪儿都由横条自己接：子视图不接面板的第一下点击（acceptsFirstMouse 默认 false）
    override func hitTest(_ point: NSPoint) -> NSView? {
        super.hitTest(point) == nil ? nil : self
    }

    override func draw(_ dirtyRect: NSRect) {
        TouchTokens.Color.backgroundNSColor.setFill()
        bounds.fill()
    }

    /// 接住按下，抬起才会送到这里
    override func mouseDown(with event: NSEvent) {}

    override func mouseUp(with event: NSEvent) {
        let point = convert(event.locationInWindow, from: nil)
        guard bounds.contains(point) else { return }
        if showsCamera, cameraArea.contains(point) { onCapture?() } else { onActivate?() }
    }

    /// 手势翻译把单指上滑变成滚动：手指往上走，滚动量是负的
    override func scrollWheel(with event: NSEvent) {
        if event.phase == .began { swipe = 0 }
        swipe += event.scrollingDeltaY
        if swipe <= -Self.swipeDistance * scale {
            swipe = 0
            onActivate?()
        }
    }
}
