import Foundation
import Testing
@testable import RemoteUU

struct ContinuityTests {
    @Test func onlyServerDisplayAssertionCanExtendTheLease() {
        let row: [String: Any] = ["AssertType": "PreventUserIdleDisplaySleep",
                                  "AssertName": "UURemote Disable Display Sleep", "AssertLevel": 255,
                                  "GlobalUniqueID": UInt64(21474870480)]
        #expect(DisplayAssertion.read([row]) == .held(21474870480))
        #expect(DisplayAssertion.read([row, row]) == .unknown)
        for (key, value) in [("AssertType", "UserIsActive" as Any), ("AssertName", "other"), ("AssertLevel", 0)] {
            var other = row
            other[key] = value
            #expect(DisplayAssertion.read([other]) == .absent)
        }
    }

    @Test func lateJoinAndMissingEnd() {
        for lost in [true, false] {
            var link = CaptureContinuity()
            #expect(link.sample(capture: false, live: false, power: .held(42), now: 0) == false)
            #expect(link.sample(capture: true, live: true, power: .held(42), now: 1) == true)
            let initial = link.generation
            #expect(link.sample(capture: lost, live: false, power: .held(42), now: 1800) == true)
            #expect(link.sample(capture: nil, live: false, power: .held(42), now: 4400) == true)
            #expect(link.generation == initial)
            _ = link.sample(capture: lost, live: false, power: .absent, now: 4401)
            #expect(link.sample(capture: lost, live: false, power: .absent, now: 4405) == false)
            #expect(link.generation != initial)
            #expect(link.sample(capture: true, live: false, power: .unknown, now: 4450) == false)
            #expect(link.sample(capture: true, live: true, power: .held(50), now: 4451) == false)
            #expect(link.sample(capture: true, live: true, power: .held(50), now: 4452) == true)
        }
    }

    @Test func lostAllEvidenceIsBoundedAndDoesNotRenew() {
        var link = CaptureContinuity()
        #expect(link.sample(capture: true, live: true, power: .unknown, now: 0) == true)
        #expect(link.sample(capture: true, live: false, power: .unknown, now: 2) == true)
        #expect(link.sample(capture: true, live: false, power: .unknown, now: 30) == false)
        #expect(link.sample(capture: true, live: false, power: .unknown, now: 60) == false)
    }

    @Test func replacedAssertionIsNotProofOfSameDevice() {
        var link = CaptureContinuity()
        _ = link.sample(capture: true, live: true, power: .held(7), now: 0)
        let before = link.generation
        _ = link.sample(capture: true, live: false, power: .held(8), now: 1)
        #expect(link.generation != before)
    }

    @Test func rotationWithoutCaptureDoesNotStarveAX() {
        var link = CaptureContinuity()
        _ = link.sample(capture: true, live: true, power: .held(7), now: 0)
        let initial = link.generation
        _ = link.sample(capture: false, live: false, power: .held(8), now: 1)
        let replacement = link.generation
        #expect(replacement != initial)
        #expect(link.sample(capture: false, live: false, power: .held(8), now: 2) == false)
        #expect(link.generation == replacement)
    }

    @Test func missingOneReadAndOldOverlayAfterRelease() {
        var link = CaptureContinuity()
        _ = link.sample(capture: false, live: true, power: .unknown, now: 0)
        let initial = link.generation
        _ = link.sample(capture: false, live: false, power: .unknown, now: 0.5)
        #expect(link.generation == initial)
        _ = link.sample(capture: true, live: true, power: .held(42), now: 1)
        _ = link.sample(capture: true, live: true, power: .absent, now: 2)
        #expect(link.sample(capture: true, live: true, power: .absent, now: 5) == false)
        #expect(link.generation != initial)
        #expect(link.sample(capture: true, live: true, power: .absent, now: 6) == false)
    }

    @Test func newCaptureAfterUnprovenTimeout() {
        for first in [DisplayAssertion.unknown, .held(7)] {
            var link = CaptureContinuity()
            _ = link.sample(capture: true, live: true, power: first, now: 0)
            _ = link.sample(capture: true, live: false, power: .unknown, now: 11)
            let expired = link.generation
            #expect(link.retired)
            #expect(link.sample(capture: true, live: false, power: .held(8), now: 12) == false)
            #expect(link.generation != expired)
            #expect(link.sample(capture: true, live: false, power: .held(8), now: 13) == true)
        }
    }

    @Test func reconnectAfterReleaseRequiresPostBoundaryIdentification() {
        var link = CaptureContinuity()
        _ = link.sample(capture: true, live: true, power: .held(7), now: 0)
        _ = link.sample(capture: true, live: true, power: .absent, now: 1)
        _ = link.sample(capture: false, live: true, power: .absent, now: 4)
        let closed = link.generation
        #expect(link.sample(capture: true, live: true, power: .held(7), now: 5) == false)
        #expect(link.sample(capture: true, live: true, power: .held(8), now: 6) == false)
        #expect(link.generation != closed)
        let opened = link.generation
        #expect(link.sample(capture: true, live: false, power: .held(8), now: 7) == true)
        #expect(link.generation == opened)
    }

    @Test func boundaryPreservesNewStartsAlreadyInFlight() {
        let start = Date(timeIntervalSince1970: 1700)
        var log = CaptureSessionState()
        log.apply(.init(date: start, event: .captureStarted, stream: 1))
        log.apply(.init(date: start.addingTimeInterval(2), event: .displayDescribed(79)))
        log.apply(.init(date: start.addingTimeInterval(3), event: .captureStarted, stream: 2))
        log.retire(before: start.addingTimeInterval(1))
        #expect(log.streamingDisplay(at: start.addingTimeInterval(5)) == 79)
        log.apply(.init(date: start.addingTimeInterval(6), event: .captureStopped, stream: 2))
        #expect(!log.isActive(at: start.addingTimeInterval(10)))
    }

    @Test(arguments: [false, true])
    func lockAndExpiryDoNotResurrectReleasedInput(_ duringAbsence: Bool) {
        var link = CaptureContinuity()
        _ = link.sample(capture: true, live: true, power: .held(7), now: 0)
        _ = link.sample(capture: true, live: true, power: .absent, now: 1)
        if !duringAbsence { _ = link.sample(capture: true, live: true, power: .absent, now: 4) }
        let previous = link.generation
        link.interrupt()
        #expect(previous != link.generation)
        _ = link.sample(capture: true, live: true, power: .unknown, now: 24)
        #expect(link.retired)
        #expect(link.sample(capture: true, live: true, power: .absent, now: 25) == false)
        #expect(link.sample(capture: true, live: true, power: .held(7), now: 26) == false)
        _ = link.sample(capture: true, live: true, power: .held(8), now: 27)
        #expect(link.sample(capture: true, live: true, power: .held(8), now: 28) == true)
    }

    @Test func reusingAnAssertionSampleIsNotCorroboration() {
        var link = CaptureContinuity()
        _ = link.sample(capture: true, live: true, power: .held(7), now: 0)
        _ = link.sample(capture: true, live: true, power: .absent, now: 1)
        _ = link.sample(capture: true, live: true, power: .absent, now: 4)
        _ = link.sample(capture: false, live: true, power: .held(8), now: 5, measuredAt: 4.9)
        _ = link.sample(capture: false, live: true, power: .held(8), now: 5.5, measuredAt: 4.9)
        #expect(link.retired)
        _ = link.sample(capture: false, live: true, power: .absent, now: 6)
        #expect(link.retired)
    }

    @Test func unprovenAssertionCannotRestoreOldOverlay() {
        var link = CaptureContinuity()
        _ = link.sample(capture: true, live: true, power: .held(7), now: 0)
        _ = link.sample(capture: true, live: true, power: .absent, now: 1)
        _ = link.sample(capture: false, live: true, power: .absent, now: 4)
        _ = link.sample(capture: false, live: false, power: .held(8), now: 5)
        _ = link.sample(capture: false, live: false, power: .held(8), now: 5.5)
        #expect(link.retired)
        _ = link.sample(capture: false, live: true, power: .absent, now: 6)
        #expect(link.retired)
        #expect(link.sample(capture: true, live: true, power: .held(7), now: 7) == false)
        #expect(link.retired)
    }

    @Test func unlockingActiveSessionNeedsNewProof() {
        var link = CaptureContinuity()
        _ = link.sample(capture: true, live: true, power: .held(7), now: 0)
        link.interrupt()
        #expect(link.sample(capture: true, live: true, power: .unknown, now: 20) == false)
        #expect(link.retired)
        #expect(link.sample(capture: true, live: false, power: .held(7), now: 21) == false)
        #expect(link.sample(capture: true, live: true, power: .held(7), now: 22) == true)
    }

    @Test func reusedServerPID() {
        let d = Date(timeIntervalSince1970: 1234)
        let stale = CaptureLogRecord(date: d, event: .captureStarted, processID: 8, stream: 1)
        let state = CaptureSessionState.resumed(history: [stale], live: [stale], server: 8, since: d.addingTimeInterval(1))
        #expect(!state.isActive(at: d.addingTimeInterval(5)))
    }
}
