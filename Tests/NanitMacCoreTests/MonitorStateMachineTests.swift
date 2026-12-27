import Foundation
import XCTest
@testable import NanitMacCore

final class MonitorStateMachineTests: XCTestCase {
    private func makeBaby(
        napActive: Bool = true,
        asleep: Bool = true,
        startedAt: Date? = Date(timeIntervalSince1970: 1_700_000_000),
        cribState: String? = "in_crib",
        breathingState: String? = "monitoring",
        cameraSleepMode: Bool? = false
    ) -> BabyMonitorStatus {
        BabyMonitorStatus(
            babyUID: "b1",
            childID: "c1",
            name: "Maya",
            asleep: asleep,
            settling: false,
            napActive: napActive,
            sleepStartedAt: startedAt,
            cribState: cribState,
            roomTempC: 21.4,
            humidity: 46,
            nightVision: true,
            cameraSleepMode: cameraSleepMode,
            breathingState: breathingState,
            breathingBPM: 26,
            videoCapable: true,
            streamWarm: true
        )
    }

    func testAutoOpensCalmOnActiveNapAndHidesWhenAwake() {
        var sm = MonitorStateMachine()
        let now = Date(timeIntervalSince1970: 1_700_003_600)

        XCTAssertEqual(sm.presentationMode, .hidden)

        sm.applyBridgeStatus(BridgeStatusResponse(ok: true, babies: [makeBaby(napActive: true)]), now: now)
        XCTAssertEqual(sm.presentationMode, .calm)
        XCTAssertTrue(sm.shouldConnectStream)

        sm.applyBridgeStatus(
            BridgeStatusResponse(ok: true, babies: [makeBaby(napActive: false, asleep: false, cribState: "empty", breathingState: "off")]),
            now: now
        )
        XCTAssertEqual(sm.presentationMode, .hidden)
        XCTAssertFalse(sm.shouldConnectStream)
    }

    func testNonMiaraFallbackUsesNanitCribAndSleepDetection() {
        var sm = MonitorStateMachine()
        let t0 = Date(timeIntervalSince1970: 1_700_003_600)
        let cribAt = Date(timeIntervalSince1970: 1_700_001_800) // 30m before t0

        // Empty crib with no Miara nap stays hidden
        let empty = BabyMonitorStatus(
            babyUID: "b2",
            childID: nil,
            name: "Leo",
            asleep: false,
            settling: false,
            napActive: false,
            sleepStartedAt: nil,
            cribState: "empty",
            cribActivityAt: cribAt,
            breathingState: "off"
        )
        sm.applyBridgeStatus(BridgeStatusResponse(ok: true, babies: [empty]), now: t0)
        XCTAssertEqual(sm.presentationMode, .hidden)
        XCTAssertNil(empty.effectiveSleepStartedAt)

        // Nanit reports baby in crib / asleep with no Miara nap_active -> auto-opens with Nanit cribActivityAt timer
        let nanitAsleep = BabyMonitorStatus(
            babyUID: "b2",
            childID: nil,
            name: "Leo",
            asleep: true,
            settling: false,
            napActive: false,
            sleepStartedAt: nil,
            cribState: "asleep",
            cribActivityAt: cribAt,
            breathingState: "monitoring"
        )
        sm.applyBridgeStatus(BridgeStatusResponse(ok: true, babies: [nanitAsleep]), now: t0)
        XCTAssertEqual(sm.presentationMode, .calm)
        XCTAssertTrue(sm.canTriggerMotionAlert)
        XCTAssertEqual(nanitAsleep.effectiveSleepStartedAt, cribAt)
        XCTAssertEqual(MonitorFormatters.napDuration(since: nanitAsleep.effectiveSleepStartedAt, now: t0), "30m")

        // Dismissing stays dismissed even if Miara syncs a slightly refined start time 2m later
        sm.dismissMonitor()
        XCTAssertEqual(sm.presentationMode, .hidden)
        let miaraRefined = BabyMonitorStatus(
            babyUID: "b2",
            childID: "c2",
            name: "Leo",
            asleep: true,
            settling: false,
            napActive: true,
            sleepStartedAt: cribAt.addingTimeInterval(120),
            cribState: "asleep",
            cribActivityAt: cribAt,
            breathingState: "monitoring"
        )
        sm.applyBridgeStatus(BridgeStatusResponse(ok: true, babies: [miaraRefined]), now: t0.addingTimeInterval(120))
        XCTAssertEqual(sm.presentationMode, .hidden)
    }

    func testGentleMotionGrowsAndSettlesAfterTwelveSecondsWithoutUnmuting() {
        var sm = MonitorStateMachine()
        let t0 = Date(timeIntervalSince1970: 1_700_003_600)
        sm.applyBridgeStatus(BridgeStatusResponse(ok: true, babies: [makeBaby()]), now: t0)

        sm.recordMotion(at: t0)
        XCTAssertEqual(sm.presentationMode, .alert(.motion))
        XCTAssertTrue(sm.isMuted)
        XCTAssertNil(sm.autoUnmuteDeadline)

        sm.tick(now: t0.addingTimeInterval(11.0))
        XCTAssertEqual(sm.presentationMode, .alert(.motion))

        sm.tick(now: t0.addingTimeInterval(12.1))
        XCTAssertEqual(sm.presentationMode, .calm)
        XCTAssertTrue(sm.isMuted)
    }

    func testAutoUnmuteDefaultsOffAndCanBeToggledGlobally() {
        var sm = MonitorStateMachine()
        XCTAssertFalse(sm.autoUnmuteEnabled)

        let t0 = Date(timeIntervalSince1970: 1_700_003_600)
        sm.applyBridgeStatus(BridgeStatusResponse(ok: true, babies: [makeBaby()]), now: t0)

        let loud = AudioSample(rms: 0.42, bands: [0.6, 0.8, 0.7, 0.5, 0.4])
        sm.recordAudioSample(loud, at: t0)
        sm.recordAudioSample(loud, at: t0.addingTimeInterval(3.0))
        sm.recordSoundAlert(at: t0.addingTimeInterval(3.5))
        sm.tick(now: t0.addingTimeInterval(10.0))

        // Still expands visually for crying, but never starts countdown or unmutes when disabled.
        XCTAssertEqual(sm.presentationMode, .alert(.crying))
        XCTAssertNil(sm.autoUnmuteDeadline)
        XCTAssertTrue(sm.isMuted)

        // Enabling globally starts the 5s countdown on sustained crying; disabling cancels it mid-flight.
        sm.setAutoUnmuteEnabled(true)
        sm.recordSoundAlert(at: t0.addingTimeInterval(12.0))
        XCTAssertEqual(sm.autoUnmuteSecondsRemaining(now: t0.addingTimeInterval(12.0)), 5)

        sm.setAutoUnmuteEnabled(false)
        XCTAssertNil(sm.autoUnmuteDeadline)
        sm.tick(now: t0.addingTimeInterval(18.0))
        XCTAssertTrue(sm.isMuted)
    }

    func testSustainedCryingStartsCountdownAndAutoUnmutesUnlessStayMutedClicked() {
        var sm = MonitorStateMachine(autoUnmuteEnabled: true)
        let t0 = Date(timeIntervalSince1970: 1_700_003_600)
        sm.applyBridgeStatus(BridgeStatusResponse(ok: true, babies: [makeBaby()]), now: t0)

        let loud = AudioSample(rms: 0.42, bands: [0.6, 0.8, 0.7, 0.5, 0.4])
        sm.recordAudioSample(loud, at: t0)
        XCTAssertEqual(sm.presentationMode, .alert(.crying))
        XCTAssertNil(sm.autoUnmuteDeadline)

        // Sustained crying past 2.5s triggers 5s countdown
        sm.recordAudioSample(loud, at: t0.addingTimeInterval(2.6))
        XCTAssertEqual(sm.autoUnmuteSecondsRemaining(now: t0.addingTimeInterval(2.6)), 5)
        XCTAssertTrue(sm.isMuted)

        // Clicking "Stay muted" cancels countdown and suppresses auto-unmute
        sm.stayMuted(now: t0.addingTimeInterval(3.5))
        XCTAssertNil(sm.autoUnmuteDeadline)
        XCTAssertTrue(sm.isMuted)

        // Further crying during suppression keeps video alert active without unmuting
        sm.recordAudioSample(loud, at: t0.addingTimeInterval(10.0))
        XCTAssertEqual(sm.presentationMode, .alert(.crying))
        XCTAssertNil(sm.autoUnmuteDeadline)
        XCTAssertTrue(sm.isMuted)

        // After suppression expires, sustained crying auto-unmutes after 5s countdown
        let tLater = t0.addingTimeInterval(320.0)
        sm.recordAudioSample(loud, at: tLater)
        sm.recordAudioSample(loud, at: tLater.addingTimeInterval(2.6))
        XCTAssertEqual(sm.autoUnmuteSecondsRemaining(now: tLater.addingTimeInterval(2.6)), 5)
        // Still muted at 4.5s into countdown
        sm.tick(now: tLater.addingTimeInterval(7.1))
        XCTAssertTrue(sm.isMuted)
        // Unmuted after 5s countdown completes (2.6 + 5.0 = 7.6)
        sm.tick(now: tLater.addingTimeInterval(7.7))
        XCTAssertFalse(sm.isMuted)
    }

    func testDismissStirAlertCollapsesToCalmWithSnoozeWhileCryingBreaksThrough() {
        var sm = MonitorStateMachine()
        let t0 = Date(timeIntervalSince1970: 1_700_003_600)
        sm.applyBridgeStatus(BridgeStatusResponse(ok: true, babies: [makeBaby()]), now: t0)

        sm.recordMotion(at: t0)
        XCTAssertEqual(sm.presentationMode, .alert(.motion))

        // Dismissing stir collapses to calm without hiding monitor for the nap
        sm.dismissStirAlert(now: t0.addingTimeInterval(2.0))
        XCTAssertEqual(sm.presentationMode, .calm)
        XCTAssertTrue(sm.shouldShowMonitor)
        XCTAssertFalse(sm.isDismissedForCurrentNap)

        // Motion during the 3-minute snooze stays suppressed
        sm.recordMotion(at: t0.addingTimeInterval(60.0))
        XCTAssertEqual(sm.presentationMode, .calm)

        // Sustained video motion during snooze also stays suppressed
        sm.recordVideoMotionScore(0.15, at: t0.addingTimeInterval(61.0))
        sm.recordVideoMotionScore(0.15, at: t0.addingTimeInterval(61.5))
        sm.recordVideoMotionScore(0.15, at: t0.addingTimeInterval(62.0))
        XCTAssertEqual(sm.presentationMode, .calm)

        // Crying breaks through motion snooze immediately
        sm.recordSoundAlert(at: t0.addingTimeInterval(65.0))
        XCTAssertEqual(sm.presentationMode, .alert(.crying))

        // After snooze expires (> 182s), motion expands again cleanly
        sm.tick(now: t0.addingTimeInterval(185.0))
        XCTAssertEqual(sm.presentationMode, .calm)
        sm.recordMotion(at: t0.addingTimeInterval(186.0))
        XCTAssertEqual(sm.presentationMode, .alert(.motion))
    }

    func testFalseStirringFilteredForNoiseSingleFramesAndEmptyCrib() {
        var sm = MonitorStateMachine()
        let t0 = Date(timeIntervalSince1970: 1_700_003_600)
        sm.applyBridgeStatus(BridgeStatusResponse(ok: true, babies: [makeBaby()]), now: t0)

        // Steady room/white noise (e.g. rms = 0.16) never triggers stirring
        let whiteNoise = AudioSample(rms: 0.16, bands: [0.3, 0.3, 0.3, 0.3, 0.3])
        for i in 0..<20 {
            sm.recordAudioSample(whiteNoise, at: t0.addingTimeInterval(Double(i) * 0.1))
        }
        XCTAssertEqual(sm.presentationMode, .calm)

        // Single-frame or two-frame video glitches and whole-frame exposure jumps don't trigger stirring
        sm.recordVideoMotionScore(0.14, at: t0.addingTimeInterval(5.0))
        sm.recordVideoMotionScore(0.14, at: t0.addingTimeInterval(5.5))
        sm.recordVideoMotionScore(0.01, at: t0.addingTimeInterval(6.0)) // quiet frame resets streak
        XCTAssertEqual(sm.presentationMode, .calm)

        // Whole-frame IR cut-filter jump (> 0.65) is ignored
        sm.recordVideoMotionScore(0.85, at: t0.addingTimeInterval(7.0))
        sm.recordVideoMotionScore(0.85, at: t0.addingTimeInterval(7.5))
        sm.recordVideoMotionScore(0.85, at: t0.addingTimeInterval(8.0))
        XCTAssertEqual(sm.presentationMode, .calm)

        // 3 consecutive real motion frames (~1.5s) during active nap DO trigger stirring
        sm.recordVideoMotionScore(0.14, at: t0.addingTimeInterval(10.0))
        sm.recordVideoMotionScore(0.15, at: t0.addingTimeInterval(10.5))
        XCTAssertEqual(sm.presentationMode, .calm)
        sm.recordVideoMotionScore(0.16, at: t0.addingTimeInterval(11.0))
        XCTAssertEqual(sm.presentationMode, .alert(.motion))

        // Transitioning to empty crib immediately clears stirring and blocks future motion alerts
        let emptyCrib = makeBaby(napActive: false, asleep: false, startedAt: nil, cribState: "empty", breathingState: "off")
        sm.setManualWatch(true)
        sm.applyBridgeStatus(BridgeStatusResponse(ok: true, babies: [emptyCrib]), now: t0.addingTimeInterval(12.0))
        XCTAssertEqual(sm.presentationMode, .calm)

        sm.recordMotion(at: t0.addingTimeInterval(13.0))
        sm.recordVideoMotionScore(0.20, at: t0.addingTimeInterval(13.5))
        sm.recordVideoMotionScore(0.20, at: t0.addingTimeInterval(14.0))
        sm.recordVideoMotionScore(0.20, at: t0.addingTimeInterval(14.5))
        XCTAssertEqual(sm.presentationMode, .calm)
    }

    func testPinDetachesAndUnpinReturnsToCalm() {
        var sm = MonitorStateMachine()
        let t0 = Date(timeIntervalSince1970: 1_700_003_600)
        sm.applyBridgeStatus(BridgeStatusResponse(ok: true, babies: [makeBaby()]), now: t0)

        sm.setHovering(true)
        XCTAssertEqual(sm.presentationMode, .expanded)

        sm.togglePinned()
        XCTAssertEqual(sm.presentationMode, .pinned)

        sm.setHovering(false)
        XCTAssertEqual(sm.presentationMode, .pinned)

        sm.togglePinned()
        XCTAssertEqual(sm.presentationMode, .calm)
    }

    func testDismissHidesCurrentNapOnlyAndResetsForNextNap() {
        var sm = MonitorStateMachine()
        let nap1 = Date(timeIntervalSince1970: 1_700_000_000)
        let nap2 = Date(timeIntervalSince1970: 1_700_020_000)

        sm.applyBridgeStatus(BridgeStatusResponse(ok: true, babies: [makeBaby(startedAt: nap1)]), now: nap1)
        XCTAssertEqual(sm.presentationMode, .calm)

        sm.dismissMonitor()
        XCTAssertEqual(sm.presentationMode, .hidden)

        // Same nap still running -> stays dismissed
        sm.applyBridgeStatus(BridgeStatusResponse(ok: true, babies: [makeBaby(startedAt: nap1)]), now: nap1.addingTimeInterval(60))
        XCTAssertEqual(sm.presentationMode, .hidden)

        // New nap starts -> automatically re-opens
        sm.applyBridgeStatus(BridgeStatusResponse(ok: true, babies: [makeBaby(startedAt: nap2)]), now: nap2)
        XCTAssertEqual(sm.presentationMode, .calm)
    }

    func testOfflineAndCameraSleepModeEdgeStates() {
        var sm = MonitorStateMachine()
        let t0 = Date(timeIntervalSince1970: 1_700_003_600)
        sm.applyBridgeStatus(BridgeStatusResponse(ok: true, babies: [makeBaby(cameraSleepMode: true)]), now: t0)
        XCTAssertEqual(sm.presentationMode, .cameraSleepMode)
        XCTAssertFalse(sm.shouldConnectStream)

        sm.markBridgeOffline(retryInSeconds: 15)
        XCTAssertEqual(sm.presentationMode, .bridgeOffline(retryInSeconds: 15))
        XCTAssertFalse(sm.shouldConnectStream)
    }

    func testFormattersAndJSONDecoding() throws {
        let json = """
        {
          "type": "status",
          "ok": true,
          "server_time": "2026-12-26T17:18:00Z",
          "last_sync": "2026-12-26T17:17:58Z",
          "babies": [
            {
              "baby_uid": "5750737f",
              "child_id": "c1",
              "name": "Maya",
              "asleep": true,
              "settling": false,
              "nap_active": true,
              "sleep_started_at": "2026-12-26T15:48:21Z",
              "room_temp_c": 21.4,
              "humidity": 46,
              "breathing_state": "monitoring",
              "breathing_bpm": 26,
              "video_capable": true,
              "stream_warm": true
            }
          ]
        }
        """.data(using: .utf8)!

        let event = BridgeJSONDecoder.decodeEvent(from: json)
        guard case .status(let resp) = event else {
            return XCTFail("Expected status event")
        }
        XCTAssertEqual(resp.babies.first?.name, "Maya")
        XCTAssertEqual(MonitorFormatters.roomSummary(tempC: 21.4, humidity: 46), "21.4°C · 46%")
        XCTAssertEqual(MonitorFormatters.roomSummary(tempC: 20.8, humidity: nil), "20.8°C")
        XCTAssertEqual(MonitorFormatters.breathingSummary(state: "monitoring", bpm: 26), "26 bpm")
        XCTAssertNil(MonitorFormatters.breathingSummary(state: "off", bpm: nil))

        let start = Date(timeIntervalSince1970: 1_700_000_000)
        XCTAssertNil(MonitorFormatters.napDuration(since: nil, now: start))
        XCTAssertEqual(MonitorFormatters.napDuration(since: start, now: start.addingTimeInterval(68 * 60)), "1h 08m")
        XCTAssertEqual(MonitorFormatters.napDuration(since: start, now: start.addingTimeInterval(675 * 60)), "11h 15m")
        XCTAssertEqual(MonitorFormatters.asleepSince(nil, cribState: "empty"), "Crib empty")
        XCTAssertEqual(MonitorFormatters.asleepSince(nil, cribState: "in_crib"), "In crib")
    }
}
