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
            ("local", nil, false), ("remote", nil, true), ("lost", .lostFocus, false),
            ("unknown", .untrusted, false), ("ended", .ended, false), ("failed", .failure, false),
            ("long", nil, true), ("bypass", nil, true), ("held", nil, true), ("other", nil, true),
            ("off", nil, false), ("chord", nil, true), ("large", nil, true), ("retry", .untrusted, false),
        ]
        if windows {
            states += [("caps-on", nil, true), ("caps-unknown", nil, true), ("lost-on", .lostFocus, false)]
        }
        let height: CGFloat = windows ? 386 : 306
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
                    let showDetails = reason == nil || reason == .lostFocus
                    let layout = switch tag {
                    case "held": windows ? T.retainedWindows : T.retained
                    case "other": windows ? T.mac : T.winLayout
                    case "off": T.disabledMapping
                    default: windows ? T.windows : T.mac
                    }
                    return AnyView(ControllerPanel(router: example, device: windows ? T.pc : T.neo,
                                                   display: showDetails ? (tag == "bypass" ? T.original : T.screen) : nil,
                                                   mapping: showDetails ? layout : nil,
                                                   recheck: { tag == "retry" ? nil : target },
                                                   sizeFactor: tag == "large" ? 1.2 : 1,
                                                   failed: tag == "retry", chord: tag == "chord")
                        .frame(width: 344, height: height))
                }
            }
        }
    }
}
