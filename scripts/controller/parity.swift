import Foundation
import ControllerCore

typealias Router = ShortcutRouter
let root = URL(fileURLWithPath: CommandLine.arguments[1], isDirectory: true)
func lines(_ file: String) throws -> [String] {
    try String(contentsOf: root.appendingPathComponent(file), encoding: .utf8)
        .split(whereSeparator: \.isNewline).map(String.init).filter { !$0.hasPrefix("#") }
}

let definitions = try lines("actions.def")
precondition(definitions == Router.Intent.allCases.map { "UF_ACTION(\($0), \($0.rawValue))" })
let cases = try lines("routes.txt")
precondition(cases.count == 39)
for line in cases {
    let fields = line.split(separator: " ")
    var router = Router(platform: .windows)
    router.confirm("test")
    if fields[1] == "R" { router.select(.remote) }
    var tick: UInt64 = 0
    var mouse = false
    var steps = ""
    for e in fields.dropFirst(4) {
        tick += 10
        switch e {
        case "wait": tick += 500
        case "short": tick += 479
        case "boundary": tick += 480
        case "mouse": mouse = true
        case "cancel": router.cancelTap()
        case "blur": router.reset(.lostFocus)
        case "focus": router.confirm("test")
        default:
            let code = UInt16(e.dropFirst())!
            let d = router.handle(Router.windowsKey(code), down: e.first != "-", at: tick,
                                  repeating: e.first == "r", pointerHeld: mouse)
            switch d {
            case .pass: steps += "p"
            case .consume: steps += "c"
            case .send(let request):
                precondition(router.acceptOnce(request) && !router.acceptOnce(request))
                steps += String(request.intent.rawValue)
            }
        }
    }
    precondition(steps == fields[3] && (router.destination == .remote) == (fields[2] == "R") && !router.draining, String(fields[0]))
}

var frames: [String] = []
for number in 1234...4321 {
    guard let tx = PilotPair(String(number)) else { continue }
    for intent in Router.Intent.allCases {
        var rx = tx
        for slot in 0..<4 {
            let keys = tx.keys(13 + slot * 5 + intent.rawValue)
            let result = keys.compactMap { rx.accept($0, at: 33) }
            precondition(result == [intent])
            frames.append("\(number) \(slot) \(intent.rawValue) " + keys.map(String.init).joined(separator: " "))
        }
    }
}
precondition(frames.count == 480 && Set(frames.map { $0.split(separator: " ").dropFirst(3) }).count == 480)
if CommandLine.arguments.dropFirst(2) == ["--emit"] {
    print(frames.joined(separator: "\n"))
} else {
    let expected = try lines("frames.txt")
    precondition(frames == expected)
    print("Swift: \(cases.count) routes, \(frames.count) frames")
}
