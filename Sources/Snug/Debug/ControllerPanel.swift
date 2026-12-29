import AppKit
import SwiftUI
import ControllerCore
import ControllerPanelKit

extension RenderSamples {
    static var controller: [RenderSample] {
        controllerSamples(windows: false) + controllerSamples(windows: true)
    }

    private static func controllerSamples(windows: Bool) -> [RenderSample] {
        typealias T = ControllerText
        var states: [(String, ShortcutRouter.Reason?, Bool)] = [
            ("idle", .untrusted, false), ("trial", nil, true), ("disconnected", .ended, false),
            ("local", nil, false), ("remote", nil, true), ("lost", .lostFocus, false),
            ("unknown", .untrusted, false), ("ended", .ended, false), ("failed", .failure, false),
            ("long", nil, true), ("bypass", nil, true), ("held", nil, true), ("other", nil, true),
            ("off", nil, false), ("chord", nil, true), ("large", nil, true), ("retry", .untrusted, false),
        ]
        if windows {
            states += [("caps-on", nil, true), ("caps-unknown", nil, true), ("lost-on", .lostFocus, false)]
        }
        let height: CGFloat = windows ? 430 : 394
        return states.flatMap { tag, reason, remote in
            [false, true].map { dark in
                let name = (windows ? "thinkpad-" : "neo-") + tag + (dark ? "-dark" : "")
                return RenderSample(name: name, dark: dark, size: CGSize(width: 344, height: height)) {
                    var example = ShortcutRouter(platform: windows ? .windows : .mac)
                    if windows && tag != "caps-unknown" { example.observeLocalCaps(tag.hasSuffix("-on")) }
                    let target = tag == "long" ? String(repeating: T.sample, count: 6) : T.sample
                    example.confirm(target)
                    if remote { example.select(.remote) }
                    if let reason { example.reset(reason) }
                    // 只有指定映射对照图模拟提供额外回报，普通入口没有证据就显示待确认。
                    let showDetails = ["held", "other", "off", "bypass"].contains(tag)
                    let isolated = tag == "idle" || tag == "trial"
                    let message: String? = switch tag {
                    case "trial": T.preview
                    case "idle": T.idle
                    case "disconnected": T.disconnected
                    default: nil
                    }
                    let layout = switch tag {
                    case "held": windows ? T.retainedWindows : T.retained
                    case "other": windows ? T.mac : T.winLayout
                    case "off": T.disabledMapping
                    default: windows ? T.windows : T.mac
                    }
                    return AnyView(ControllerPanel(router: example, device: windows ? "Windows" : isolated ? T.macDevice : T.neo,
                                                   display: showDetails ? (tag == "bypass" ? T.original : T.screen) : nil,
                                                   mapping: showDetails ? layout : nil,
                                                   sizeFactor: tag == "large" ? 1.2 : 1,
                                                   failed: tag == "retry", chord: tag == "chord", reasonText: message,
                                                   trial: tag == "trial", isolated: isolated,
                                                   needsRestart: reason == .ended || reason == .failure)
                        .withFooter(toggle: {}, quit: {}))
                }
            }
        }
    }
}
