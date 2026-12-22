import ControllerCore
import Foundation

// 只对隔离动作计数。不接触窗口、键盘、输入源或真实会话。
typealias Router = ShortcutRouter
struct Source: Codable {
    let id: String
    let action: String
    let local: Int
    let sent: Int
    let before: Bool?
    let after: Bool?
    let replayRejected: Bool?
    let replyAccepted: Bool
}
struct Wire: Codable {
    let id:String
    let action:String
}
struct Reply: Codable {
    let id:String
    let value:String
}

let root = URL(fileURLWithPath: CommandLine.arguments[1], isDirectory: true)
let enc = JSONEncoder()
enc.outputFormatting = [.sortedKeys]
var outgoing = Data()


// 对照标识只在这次模拟中使用。未发送的操作只保留测试编号。
func logPair(_ name:String, kind:String, value:Router.Decision, router:inout Router, before:Bool?,
             interrupt:Bool = false, receiver: inout Bool, at tick:UInt64) throws {
    var sent=0, local=0
    var replay:Bool?
    var accepted=false
    var id=name
    switch value {
    case .pass: local=1
    case .consume: break
    case .send(let req):
        id += "-g\(req.generation)-n\(req.sequence)"
        precondition((req.intent == .switchApplication ? "switch" : "input") == kind)
        if interrupt { router.reset(.lostFocus); router.confirm("test"); router.select(.remote) }
        if router.acceptOnce(req) {
            sent+=1
            var packet = try enc.encode(Wire(id:id, action:kind))
            packet.append(10)
            try FileHandle.standardOutput.write(contentsOf:packet)
            guard let line = readLine() else { exit(10) }
            let answer = try JSONDecoder().decode(Reply.self, from:Data(line.utf8))
            guard answer.id == id else { exit(11) }
            switch req.intent {
            case .switchApplication: guard answer.value == "switched" else { exit(12) }
            case .previousSpace, .nextSpace, .region: exit(13)
            case .switchInputSource:
                let reply = answer.value
                guard reply == (receiver ? "A" : "B") else { exit(12) }
                receiver = reply == "B"
                precondition(router.inputSource(at:tick) == nil)
                accepted = router.recordSource(reply,for:req,at:tick)
                precondition(router.inputSource(at:tick) == reply)
            }
        }
        replay = !router.acceptOnce(req)
    }
    outgoing.append(try enc.encode(Source(id:id,action:kind,local:local,sent:sent,before:before,after:router.localCaps,replayRejected:replay,replyAccepted:accepted)))
    outgoing.append(10)

}

for platform in [Router.Platform.mac,.windows] {
    for path in ["local","remote","stale"] {
        var r = Router(platform:platform)
        var receiver=false
        r.confirm("test")
        if path != "local" {
            _ = r.handle(.leftControl,down:true,at:1)
            _ = r.handle(.leftControl,down:false,at:45)
            precondition(r.destination == .remote)
        }
        _ = r.handle(.alt,down:true,at:80)
        let value = r.handle(.tab,down:true,at:90)
        if path != "local" {
            precondition(r.handle(.tab,down:true,at:91,repeating:true) == .consume)
            precondition(r.handle(.tab,down:false,at:92) == .consume)
        } else { _ = r.handle(.tab,down:false,at:92) }
        _ = r.handle(.alt,down:false,at:96)
        try logPair("\(platform)-\(path)",kind:"switch",value:value,router:&r,before:nil,interrupt:path=="stale",receiver:&receiver,at:100)
    }
}
for initial in [false,true] {
    var r = Router(platform:.windows)
    var receiver=false
    r.observeLocalCaps(initial)
    r.confirm("test")
    r.select(.remote)
    for i in 1...2 {
        let tick=UInt64(i*160)
        precondition(r.handle(.capsLock,down:true,at:tick) == .consume)
        let value=r.handle(.capsLock,down:false,at:tick+70)
        try logPair("caps-\(initial)-\(i)",kind:"input",value:value,router:&r,before:initial,receiver:&receiver,at:tick+80)
    }
    precondition(!receiver && r.localCaps == initial)
    _ = r.handle(.capsLock,down:true,at:520)
    r.reset(.ended)
    let end=r.handle(.capsLock,down:false,at:570)
    try logPair("lost-\(initial)",kind:"input",value:end,router:&r,before:initial,receiver:&receiver,at:580)
}
try outgoing.write(to:root.appendingPathComponent("controller.jsonl"),options:.withoutOverwriting)
