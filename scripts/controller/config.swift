import Foundation
import SnugCore

@main struct SnapshotTest {
    @MainActor static func main() throws {
        let directory = URL(fileURLWithPath: CommandLine.arguments[1])
        let url = directory.appendingPathComponent("test.json")
        let file = JSONFile<AppConfig>(url: url)
        precondition(ConfigStore(trialSnapshot: url) == nil)
        try Data("{".utf8).write(to: url)
        precondition(ConfigStore(trialSnapshot: url) == nil)
        guard case .corrupt = file.load() else { fatalError("quarantined") }
        let original = AppConfig()
        try file.save(original)
        guard let snapshot = ConfigStore(trialSnapshot: url) else { fatalError("read") }
        try snapshot.update { $0.gestures.toggle() }
        precondition(snapshot.config.gestures != original.gestures)
        guard case .loaded(let disk) = file.load(), disk.gestures == original.gestures else { fatalError("write") }
        let regular = ConfigStore(url: url)
        try regular.update { $0.gestures.toggle() }
        guard case .loaded(let saved) = file.load(), saved.gestures != original.gestures else { fatalError("persistence") }
        print("receiver config: missing, corrupt, snapshot, persistent controls passed")
    }
}
