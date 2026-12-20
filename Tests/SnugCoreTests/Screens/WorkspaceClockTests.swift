import Foundation
import Testing
@testable import SnugCore

@MainActor
struct WorkspaceClockTests {
    @Test func badBindingDoesNotEraseOtherModes() throws {
        let json = #"{"controllerBindings":[{"name":"A","keyboardMode":"off"},{"screen":null},{"name":"B","mainDuringSession":"invalid"}]}"#
        let config = try JSONDecoder().decode(AppConfig.self, from: Data(json.utf8))
        #expect(config.binding(for: "A")?.keyboardMode == .off)
        #expect(config.controllerBindings.count == 1)
    }

    @Test func wrongBindingContainerPreservesOtherSettings() throws {
        let json = #"{"gestures":false,"controllerBindings":{}}"#
        let config = try JSONDecoder().decode(AppConfig.self, from: Data(json.utf8))
        #expect(!config.gestures)
        #expect(config.controllerBindings.isEmpty)
    }

    @Test func delayedIdentity() {
        WorkspaceClock.observe([.began(controllers: [])], controllers: [], now: 0)
        let start = WorkspaceClock.origin
        WorkspaceClock.observe([.controllersChanged(["A"])], controllers: ["A"], now: 8)
        #expect(WorkspaceClock.origin == start)
        WorkspaceClock.observe([.controllersChanged([])], controllers: [], now: 10)
        WorkspaceClock.observe([.controllersChanged(["A"])], controllers: ["A"], now: 11)
        #expect(WorkspaceClock.origin == start)
        WorkspaceClock.observe([.controllersChanged(["B"])], controllers: ["B"], now: 12)
        #expect(WorkspaceClock.origin == 12)
        WorkspaceClock.observe([.resumed(controllers: [])], controllers: [], now: 17)
        WorkspaceClock.observe([.controllersChanged(["B"])], controllers: ["B"], now: 25)
        #expect(WorkspaceClock.origin == 17)
        WorkspaceClock.observe([.ended], controllers: [], now: 30)
        #expect(WorkspaceClock.origin == nil)
    }
}
