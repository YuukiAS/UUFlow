import Foundation
import SnugCore
let out = URL(fileURLWithPath: CommandLine.arguments[2], isDirectory: true)
var k = SessionKeyboard()
let rules = [ControllerBinding(name:"A",screen:nil,keyboardMode:.windows),ControllerBinding(name:"B",screen:nil,keyboardMode:.mac),
             ControllerBinding(name:"C",screen:nil,keyboardMode:.windows), ControllerBinding(name:"D",screen:nil,keyboardMode:.off),
             ControllerBinding(name:"E",screen:nil,keyboardMode:.off)]
var writer = KeyboardPublisher(url:out.appendingPathComponent("state.json"))
let cases: [(String, Double, [String], Bool)] = [
 ("windows",0,["A"],true), ("held",1,[],true), ("again",2,["A"],true),
 ("heartbeat",7,["A"],true), ("newWindows",8,["C"],true), ("mac",9,["B"],true),
 ("return",10,["A"],true), ("sameMac",10,["B"],true), ("samePC",10,["A"],true),
 ("backClock",8,["B"],true), ("afterClock",9,["A"],true), ("ended",11,[],false), ("mobile",12,["D"],true),
 ("online",13,["A"],true), ("expired",33,["A"],true), ("resumed",34,["A"],true),
 ("tablet",35,["D"],true), ("phone",36,["E"],true), ("back",37,["A"],true), ("closed",38,[],false)]
var previous: Data?
var failures=0
for (tag, offset, names, active) in cases {
    let when = Date(timeIntervalSince1970: 1800000000.1234567 + offset)
    k.observe(active: active, names: names, bindings: rules)
    if tag != "expired" { _ = try writer.publish(k, now:when) }
    if CommandLine.arguments[1] == "emit" {
        let data = try Data(contentsOf:out.appendingPathComponent("state.json"))
        try data.write(to:out.appendingPathComponent(tag+".json"),options:.withoutOverwriting)
        print(tag, k.mode.rawValue, k.held, when.timeIntervalSince1970)
    } else {
        let data = try Data(contentsOf: out.appendingPathComponent(tag+".report.json"))
        let issued = try JSONSerialization.jsonObject(with: Data(contentsOf: out.appendingPathComponent(tag+".json"))) as? [String: Any]
        guard let raw = issued?["request_id"] as? String, let request = UUID(uuidString: raw) else { exit(1) }
        func check(_ data:Data,_ delta:Double)->KeyboardService {
            KeyboardService.read(data, installed:true,mode:k.mode,changedAt:writer.changedAt,now:when.addingTimeInterval(delta),requestID:request)
        }
        let expected:KeyboardService = tag == "expired" ? .unavailable : .applied
        let current = check(data,0)
        if current != expected || check(data,5) != expected || check(data,5.01) != .unavailable || check(data,-0.01) != .unavailable {failures+=1}
        if tag == "newWindows" || tag == "phone", let previous, check(previous,0) != .unavailable { failures+=1 }
        if tag == "phone" {
            let stale = try Data(contentsOf: out.appendingPathComponent("stale.report.json"))
            if check(stale, 0) != .unavailable { failures += 1 }
        }
        previous = data
        print(tag, "swift", current, "expected", expected)
    }
}
if failures != 0 { print("unmatched", failures); exit(1) }
