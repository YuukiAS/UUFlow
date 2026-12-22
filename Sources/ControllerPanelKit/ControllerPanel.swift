import AppKit
import SwiftUI
import ControllerCore

package enum ControllerText {
    package static let trial = "隔离试用"
    package static let preview = "隔离试用，只模拟快捷键去向"
    package static let start = "开始隔离试用"
    package static let stop = "结束隔离试用"
    package static let quit = "退出 UUFlow"
    package static let idle = "尚未指定远控窗口，快捷键留在本机"
    package static let denied = "未获得辅助功能权限，快捷键留在本机"
    package static let unavailable = "无法读取快捷键，已回本机"
    package static let done = "试用已结束，已回本机"
    package static let lastRequest = "已回本机，上次远端操作待确认"
    package static let receipt = "远端操作待确认"
    package static let macDevice = "Mac"
    package static let retainedWindows = "沿用 Windows 布局"
    package static let source = "远端输入源"
    package static let uppercase = "本机大写"
    package static let enabled = "开启"
    package static let disabled = "关闭"
    package static let pc = "ThinkPad"
    package static let windows = "Windows 布局"
    package static let title = "UUFlow"
    package static let route = "系统快捷键去向"
    package static let local = "本机"
    package static let remote = "远端"
    package static let ready = "单击 Control 切换，组合键保持原去向"
    package static let lost = "远控窗口已失焦，已回本机"
    package static let untrusted = "无法确认远端，已回本机"
    package static let ended = "会话已结束，已回本机"
    package static let error = "转发异常，已回本机"
    package static let display = "画面来源"
    package static let mapping = "远端 Mac 按键映射"
    package static let toRemote = "切到远端 Mac"
    package static let toLocal = "回到本机"
    package static let check = "重新确认，保持本机"
    package static let restart = "请退出后重新打开"
    package static let unknown = "待确认"
    package static let mac = "Mac 布局"
    package static let key = "Control"
    package static let sample = "书桌 Mac"
    package static let screen = "书桌 Mac 专属屏"
    package static let neo = "MacBook Neo"
    package static let pending = "按键转发待验"
    package static let focused = "只在远控窗口聚焦时生效"
    package static let original = "书桌 Mac 原屏"
    package static let retained = "沿用 Mac 布局"
    package static let disabledMapping = "不接管"
    package static let winLayout = "Windows 布局"
    package static let recheckFailed = "仍无法确认远端，保持本机"
    package static let chord = "Control + C　保持远端 Mac，未切换"
}

/// 正式菜单与隔离渲染共用一份视图。运行时由外部状态机决定去向。
package struct ControllerPanel: View {
    typealias TextKey = ControllerText
    @State private var router: ShortcutRouter
    let device: String
    let display: String?
    let mapping: String?
    let recheck: () -> String?
    var sizeFactor: CGFloat = 1
    var sampleTick: UInt64 = 0
    @State var failed = false
    @State var chord = false

    let reasonText: String?
    let actionHandler: (() -> Void)?
    let trial: Bool
    let needsRestart: Bool

    package init(router: ShortcutRouter, device: String, display: String?, mapping: String?,
                 recheck: @escaping () -> String? = { nil }, sizeFactor: CGFloat = 1,
                 failed: Bool = false, chord: Bool = false, reasonText: String? = nil,
                 trial: Bool = false, needsRestart: Bool = false, actionHandler: (() -> Void)? = nil) {
        _router = State(initialValue: router)
        self.device = device
        self.display = display
        self.mapping = mapping
        self.recheck = recheck
        self.sizeFactor = sizeFactor
        _failed = State(initialValue: failed)
        _chord = State(initialValue: chord)
        self.reasonText = reasonText
        self.trial = trial
        self.needsRestart = needsRestart
        self.actionHandler = actionHandler
    }

    private var remote: Bool { router.destination == .remote }
    private var label: String { remote ? TextKey.remote : TextKey.local }
    private var name: String { remote ? router.target ?? TextKey.unknown : device }

    private var explanation: String {
        if let reasonText { return reasonText }
        if failed { return TextKey.recheckFailed }
        return switch router.reason {
        case nil: remote ? TextKey.focused : TextKey.ready
        case .lostFocus: TextKey.lost
        case .untrusted: TextKey.untrusted
        case .failure: TextKey.error
        case .ended: TextKey.ended
        }
    }

    private var action: String {
        needsRestart ? TextKey.restart : router.ready ? (remote ? TextKey.toLocal : TextKey.toRemote) : TextKey.check
    }

    package var body: some View {
        VStack(spacing: 0) {
            HStack(spacing: 8) {
                if let logo = Self.logo {
                    Image(nsImage: logo).resizable().frame(width: 22, height: 22)
                        .scaleEffect(x: -1, y: 1).accessibilityHidden(true)
                }
                Text(TextKey.title).font(.system(size: 14, weight: .semibold))
                Spacer(minLength: 3)
                Text(trial ? TextKey.trial : TextKey.pending).font(.system(size: 12))
            }
            .padding(.horizontal, 18)
            .frame(height: 48)
            Divider()
            VStack(alignment: .leading, spacing: 6) {
                Text(TextKey.route).foregroundStyle(.primary.opacity(0.82))
                HStack(spacing: 12) {
                    Text(label).fixedSize()
                    Text(name).lineLimit(1).truncationMode(.middle).help(name)
                }
                .font(.system(size: 21 * sizeFactor, weight: .semibold))
                .accessibilityElement(children: .combine)
                Text(explanation).lineLimit(2).fixedSize(horizontal: false, vertical: true)
                if chord && remote { Text(TextKey.chord).font(.system(size: 13)) }
            }
            .frame(maxWidth: .infinity, minHeight: 104, alignment: .leading)
            .padding(.horizontal, 20)
            Divider()
            detail(TextKey.display, display)
            Divider().padding(.horizontal, 20)
            detail(TextKey.mapping, mapping)
            if router.platform == .windows {
                Divider().padding(.horizontal, 20)
                detail(TextKey.source, router.inputSource(at: sampleTick))
                Divider().padding(.horizontal, 20)
                detail(TextKey.uppercase, router.localCaps.map { $0 ? TextKey.enabled : TextKey.disabled })
            }
            Divider()
            Button {
                if let actionHandler { actionHandler(); return }
                failed = false
                chord = false
                if router.ready {
                    router.select(remote ? .local : .remote)
                } else if let confirmed = recheck() {
                    router.confirm(confirmed)
                    failed = !router.ready
                } else {
                    failed = true
                }
            } label: {
                HStack(spacing: 9) {
                    if router.ready {
                        Text(TextKey.key).padding(.horizontal, 7).padding(.vertical, 3)
                            .background(.primary.opacity(0.07), in: RoundedRectangle(cornerRadius: 4))
                    }
                    Text(action).fontWeight(.semibold)
                }
                .frame(maxWidth: .infinity, minHeight: 36)
                .foregroundStyle(router.ready ? Color.primary : Color.white)
                .background(router.ready ? Color.clear : Color(red: 0.03, green: 0.33, blue: 0.68),
                            in: RoundedRectangle(cornerRadius: 8))
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .disabled(needsRestart)
            .accessibilityLabel(action)
            .padding(.horizontal, 16)
            .frame(maxHeight: .infinity)
        }
        .font(.system(size: 14 * sizeFactor))
        .background(Color(nsColor: .controlBackgroundColor))
    }

    private func detail(_ key: String, _ value: String?) -> some View {
        HStack(spacing: 10) {
            Text(key).fixedSize().foregroundStyle(.primary.opacity(0.82))
            Spacer(minLength: 0)
            Text(value ?? TextKey.unknown).fontWeight(.medium).lineLimit(1)
                .truncationMode(.middle).help(value ?? TextKey.unknown)
        }
        .accessibilityElement(children: .combine)
        .padding(.horizontal, 20)
        .frame(height: 43)
    }

    private static let logo: NSImage? = {
        let file = Bundle.main.url(forResource: "I1-host", withExtension: "svg")
            ?? URL(fileURLWithPath: "Assets/AppIcon/I1-host.svg")
        return NSImage(contentsOf: file)
    }()
}
