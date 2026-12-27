import Foundation

public enum AlertKind: Equatable, Sendable {
    case motion
    case crying
}

public enum MonitorPresentation: Equatable, Sendable {
    case hidden
    case calm
    case alert(AlertKind)
    case expanded
    case pinned
    case bridgeOffline(retryInSeconds: Int)
    case cameraSleepMode
}

public struct AudioSample: Equatable, Sendable {
    public let rms: Double
    public let bands: [Double]

    public init(rms: Double, bands: [Double]) {
        self.rms = max(0, min(1, rms))
        self.bands = bands
    }

    public static let silent = AudioSample(rms: 0, bands: [0.08, 0.14, 0.10, 0.08, 0.06])
}

/// Pure, deterministic state machine governing Option 1 (Notch-fused quiet island)
/// plus moveable Pinned PiP mode and safe crying auto-unmute.
public struct MonitorStateMachine: Equatable, Sendable {
    public struct Config: Equatable, Sendable {
        public var alertSettleSeconds: TimeInterval
        public var cryingSustainedSeconds: TimeInterval
        public var autoUnmuteCountdownSeconds: TimeInterval
        public var stayMutedSuppressionSeconds: TimeInterval
        public var motionSnoozeSeconds: TimeInterval
        public var cryRMSThreshold: Double
        public var cryAboveFloorDelta: Double
        public var soundActivityRMSThreshold: Double
        public var motionThreshold: Double
        public var motionMaxScore: Double
        public var motionRequiredConsecutiveFrames: Int
        public var motionFrameMaxGapSeconds: TimeInterval

        public init(
            alertSettleSeconds: TimeInterval = 12.0,
            cryingSustainedSeconds: TimeInterval = 2.5,
            autoUnmuteCountdownSeconds: TimeInterval = 5.0,
            stayMutedSuppressionSeconds: TimeInterval = 300.0,
            motionSnoozeSeconds: TimeInterval = 180.0,
            cryRMSThreshold: Double = 0.24,
            cryAboveFloorDelta: Double = 0.10,
            soundActivityRMSThreshold: Double = 0.11,
            motionThreshold: Double = 0.08,
            motionMaxScore: Double = 0.65,
            motionRequiredConsecutiveFrames: Int = 3,
            motionFrameMaxGapSeconds: TimeInterval = 1.6
        ) {
            self.alertSettleSeconds = alertSettleSeconds
            self.cryingSustainedSeconds = cryingSustainedSeconds
            self.autoUnmuteCountdownSeconds = autoUnmuteCountdownSeconds
            self.stayMutedSuppressionSeconds = stayMutedSuppressionSeconds
            self.motionSnoozeSeconds = motionSnoozeSeconds
            self.cryRMSThreshold = cryRMSThreshold
            self.cryAboveFloorDelta = cryAboveFloorDelta
            self.soundActivityRMSThreshold = soundActivityRMSThreshold
            self.motionThreshold = motionThreshold
            self.motionMaxScore = motionMaxScore
            self.motionRequiredConsecutiveFrames = motionRequiredConsecutiveFrames
            self.motionFrameMaxGapSeconds = motionFrameMaxGapSeconds
        }
    }

    public let config: Config

    public private(set) var bridgeConnected: Bool = false
    public private(set) var retryInSeconds: Int = 5
    public private(set) var lastBridgeError: String?
    public private(set) var baby: BabyMonitorStatus?
    public private(set) var manualWatch: Bool = false
    public private(set) var dismissedForSleepKey: String?
    public private(set) var isHovering: Bool = false
    public private(set) var isPinned: Bool = false
    public private(set) var isMuted: Bool = true
    public private(set) var autoUnmuteEnabled: Bool = false
    public private(set) var volume: Double = 0.65

    public private(set) var activeAlert: AlertKind?
    public private(set) var lastAlertActivityAt: Date?
    public private(set) var cryingStartedAt: Date?
    public private(set) var autoUnmuteDeadline: Date?
    public private(set) var stayMutedUntil: Date?
    public private(set) var motionSnoozedUntil: Date?
    public private(set) var consecutiveMotionFrames: Int = 0
    public private(set) var lastVideoMotionFrameAt: Date?
    public private(set) var ambientAudioFloor: Double = 0
    public private(set) var audio: AudioSample = .silent

    public init(config: Config = Config(), autoUnmuteEnabled: Bool = false) {
        self.config = config
        self.autoUnmuteEnabled = autoUnmuteEnabled
    }

    public var currentSleepKey: String? {
        guard let baby, baby.effectiveNapActive else { return nil }
        if let start = baby.effectiveSleepStartedAt {
            return "\(baby.babyUID):\(Int(start.timeIntervalSince1970))"
        }
        return "\(baby.babyUID):active"
    }

    public var isDismissedForCurrentNap: Bool {
        guard let key = currentSleepKey, let dismissed = dismissedForSleepKey else { return false }
        return key == dismissed
    }

    public var shouldShowMonitor: Bool {
        if manualWatch { return true }
        guard let baby else { return false }
        return baby.effectiveNapActive && !isDismissedForCurrentNap
    }

    public var shouldConnectStream: Bool {
        guard shouldShowMonitor, bridgeConnected else { return false }
        if baby?.cameraSleepMode == true { return false }
        return baby?.videoCapable ?? true
    }

    /// True only when a nap is actively tracked (via Miara or Nanit fallback) and telemetry does not indicate an empty crib.
    public var canTriggerMotionAlert: Bool {
        guard shouldShowMonitor else { return false }
        guard let baby, baby.effectiveNapActive else { return false }
        if baby.isCribEmpty {
            return false
        }
        if let crib = baby.cribState?.trimmingCharacters(in: .whitespacesAndNewlines).lowercased(),
           crib == "awake" && !baby.napActive {
            return false
        }
        if baby.breathingState?.trimmingCharacters(in: .whitespacesAndNewlines).lowercased() == "not_in_view" {
            return false
        }
        return true
    }

    public func autoUnmuteSecondsRemaining(now: Date) -> Int? {
        guard let deadline = autoUnmuteDeadline, isMuted else { return nil }
        let rem = deadline.timeIntervalSince(now)
        guard rem > 0 else { return 0 }
        return Int(ceil(rem))
    }

    public func autoUnmuteProgress(now: Date) -> Double {
        guard let deadline = autoUnmuteDeadline, isMuted else { return 0 }
        let total = max(0.1, config.autoUnmuteCountdownSeconds)
        let rem = max(0, min(total, deadline.timeIntervalSince(now)))
        return 1.0 - (rem / total)
    }

    public var presentationMode: MonitorPresentation {
        guard shouldShowMonitor else {
            return .hidden
        }
        if !bridgeConnected {
            return .bridgeOffline(retryInSeconds: retryInSeconds)
        }
        if baby?.cameraSleepMode == true {
            return .cameraSleepMode
        }
        if isPinned {
            return .pinned
        }
        if isHovering {
            return .expanded
        }
        if let activeAlert {
            return .alert(activeAlert)
        }
        return .calm
    }

    // MARK: - Mutations

    public mutating func applyBridgeStatus(_ response: BridgeStatusResponse, now: Date) {
        bridgeConnected = true
        retryInSeconds = 5
        lastBridgeError = nil

        let previousKey = currentSleepKey
        let previousStart = baby?.effectiveSleepStartedAt
        let previousBabyUID = baby?.babyUID
        let chosen = response.babies.first(where: { $0.effectiveNapActive }) ?? response.babies.first
        baby = chosen

        // When a brand-new nap begins, clear any prior dismissal and auto-reset mute safety.
        let newKey = currentSleepKey
        let newStart = chosen?.effectiveSleepStartedAt
        if newKey != previousKey {
            let isSameSessionTimestampRefinement: Bool = {
                guard previousKey != nil, newKey != nil,
                      previousBabyUID == chosen?.babyUID,
                      let pStart = previousStart, let nStart = newStart else {
                    return false
                }
                return abs(nStart.timeIntervalSince(pStart)) < 15 * 60
            }()

            if isSameSessionTimestampRefinement {
                // Keep dismissal intact if Miara refines Nanit's start timestamp by a few minutes on the same nap.
                if dismissedForSleepKey == previousKey {
                    dismissedForSleepKey = newKey
                }
            } else {
                motionSnoozedUntil = nil
                consecutiveMotionFrames = 0
                lastVideoMotionFrameAt = nil
                if newKey != nil {
                    dismissedForSleepKey = nil
                } else {
                    // Nap ended — clear pinned/alert/manual-free state cleanly.
                    if !manualWatch {
                        isPinned = false
                        isHovering = false
                        activeAlert = nil
                        autoUnmuteDeadline = nil
                        cryingStartedAt = nil
                        isMuted = true
                    }
                }
            }
        }

        // If crib is now reported empty or nap ended, immediately clear any lingering stir alert.
        if activeAlert == .motion && !canTriggerMotionAlert {
            activeAlert = nil
            lastAlertActivityAt = nil
            consecutiveMotionFrames = 0
        }

        if let chosen, chosen.motionActive {
            recordMotion(at: now)
        }
        if let chosen, chosen.soundActive {
            recordSoundAlert(at: now)
        }
    }

    public mutating func markBridgeOffline(retryInSeconds: Int, reason: String? = nil) {
        bridgeConnected = false
        self.retryInSeconds = max(1, retryInSeconds)
        self.lastBridgeError = reason
        autoUnmuteDeadline = nil
        cryingStartedAt = nil
    }

    public mutating func setManualWatch(_ enabled: Bool) {
        manualWatch = enabled
        if enabled {
            dismissedForSleepKey = nil
        } else {
            isPinned = false
            isHovering = false
            activeAlert = nil
            autoUnmuteDeadline = nil
            cryingStartedAt = nil
            motionSnoozedUntil = nil
            consecutiveMotionFrames = 0
            lastVideoMotionFrameAt = nil
            isMuted = true
        }
    }

    public mutating func toggleManualWatch() {
        if shouldShowMonitor {
            dismissMonitor()
        } else {
            setManualWatch(true)
        }
    }

    /// Dismiss hides the Mac monitor for the current nap only — never alters Miara's sleep log.
    public mutating func dismissMonitor() {
        if let key = currentSleepKey {
            dismissedForSleepKey = key
        }
        manualWatch = false
        isPinned = false
        isHovering = false
        activeAlert = nil
        autoUnmuteDeadline = nil
        cryingStartedAt = nil
        motionSnoozedUntil = nil
        consecutiveMotionFrames = 0
        lastVideoMotionFrameAt = nil
        isMuted = true
    }

    /// Collapses a stirring alert back to the calm notch and snoozes motion alerts briefly
    /// without hiding the monitor for the nap. Crying still breaks through immediately.
    public mutating func dismissStirAlert(now: Date) {
        guard activeAlert == .motion else { return }
        activeAlert = nil
        lastAlertActivityAt = nil
        isHovering = false
        consecutiveMotionFrames = 0
        lastVideoMotionFrameAt = nil
        motionSnoozedUntil = now.addingTimeInterval(config.motionSnoozeSeconds)
    }

    public mutating func setHovering(_ hovering: Bool) {
        isHovering = hovering
    }

    public mutating func setPinned(_ pinned: Bool) {
        isPinned = pinned
        if !pinned {
            isHovering = false
        }
    }

    public mutating func togglePinned() {
        setPinned(!isPinned)
    }

    public mutating func listen() {
        isMuted = false
        autoUnmuteDeadline = nil
        cryingStartedAt = nil
        stayMutedUntil = nil
    }

    public mutating func mute() {
        isMuted = true
        autoUnmuteDeadline = nil
        cryingStartedAt = nil
    }

    /// Cancels an active auto-unmute countdown and keeps audio muted for the suppression window.
    public mutating func stayMuted(now: Date) {
        isMuted = true
        autoUnmuteDeadline = nil
        cryingStartedAt = nil
        stayMutedUntil = now.addingTimeInterval(config.stayMutedSuppressionSeconds)
    }

    public mutating func setVolume(_ value: Double) {
        volume = max(0, min(1, value))
    }

    public mutating func setAutoUnmuteEnabled(_ enabled: Bool) {
        autoUnmuteEnabled = enabled
        if !enabled {
            autoUnmuteDeadline = nil
        }
    }

    public mutating func recordMotion(at now: Date) {
        guard canTriggerMotionAlert else { return }
        if let snoozed = motionSnoozedUntil, now < snoozed {
            return
        }
        lastAlertActivityAt = now
        if activeAlert != .crying {
            activeAlert = .motion
        }
    }

    public mutating func recordVideoMotionScore(_ score: Double, at now: Date) {
        guard canTriggerMotionAlert else {
            consecutiveMotionFrames = 0
            lastVideoMotionFrameAt = nil
            return
        }
        if let snoozed = motionSnoozedUntil, now < snoozed {
            consecutiveMotionFrames = 0
            lastVideoMotionFrameAt = nil
            return
        }

        // Ignore subtle noise below threshold AND whole-frame jumps (IR cut filter / exposure / stream glitch).
        guard score >= config.motionThreshold, score <= config.motionMaxScore else {
            consecutiveMotionFrames = 0
            return
        }

        if let prev = lastVideoMotionFrameAt,
           now.timeIntervalSince(prev) <= config.motionFrameMaxGapSeconds {
            consecutiveMotionFrames += 1
        } else {
            consecutiveMotionFrames = 1
        }
        lastVideoMotionFrameAt = now

        if consecutiveMotionFrames >= max(1, config.motionRequiredConsecutiveFrames) {
            recordMotion(at: now)
        }
    }

    public mutating func recordSoundAlert(at now: Date) {
        guard shouldShowMonitor else { return }
        lastAlertActivityAt = now
        activeAlert = .crying
        maybeStartAutoUnmuteCountdown(now: now)
    }

    public mutating func recordAudioSample(_ sample: AudioSample, at now: Date) {
        audio = sample
        guard shouldShowMonitor else { return }

        let effectiveCryThreshold = max(config.cryRMSThreshold, ambientAudioFloor + config.cryAboveFloorDelta)

        if sample.rms >= effectiveCryThreshold {
            // If there was a gap > 3s since the previous activity, treat this as a fresh crying onset.
            if let last = lastAlertActivityAt, now.timeIntervalSince(last) > 3.0 {
                cryingStartedAt = nil
            }
            lastAlertActivityAt = now
            activeAlert = .crying
            if cryingStartedAt == nil {
                cryingStartedAt = now
            } else if let started = cryingStartedAt,
                      now.timeIntervalSince(started) >= config.cryingSustainedSeconds {
                maybeStartAutoUnmuteCountdown(now: now)
            }
        } else {
            // Adapt slowly to steady ambient sound (white noise machine / HVAC) without triggering stirring.
            let alpha = sample.rms < ambientAudioFloor ? 0.05 : 0.015
            ambientAudioFloor = ambientAudioFloor + alpha * (sample.rms - ambientAudioFloor)

            cryingStartedAt = nil
            // If crying stopped before countdown finished, cancel auto-unmute cleanly.
            if let deadline = autoUnmuteDeadline, now < deadline, sample.rms < effectiveCryThreshold * 0.7 {
                autoUnmuteDeadline = nil
            }
        }
    }

    public mutating func tick(now: Date) {
        if let deadline = autoUnmuteDeadline, isMuted, now >= deadline {
            isMuted = false
            autoUnmuteDeadline = nil
            cryingStartedAt = nil
        }

        if let last = lastAlertActivityAt,
           activeAlert != nil,
           now.timeIntervalSince(last) >= config.alertSettleSeconds {
            activeAlert = nil
            autoUnmuteDeadline = nil
            cryingStartedAt = nil
        }
    }

    private mutating func maybeStartAutoUnmuteCountdown(now: Date) {
        guard autoUnmuteEnabled, isMuted else { return }
        if let suppressed = stayMutedUntil, now < suppressed {
            return
        }
        if autoUnmuteDeadline == nil {
            autoUnmuteDeadline = now.addingTimeInterval(config.autoUnmuteCountdownSeconds)
        }
    }
}
