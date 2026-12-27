import Foundation

public struct BridgeStatusResponse: Codable, Equatable, Sendable {
    public let ok: Bool
    public let serverTime: Date?
    public let lastSync: Date?
    public let babies: [BabyMonitorStatus]

    enum CodingKeys: String, CodingKey {
        case ok
        case serverTime = "server_time"
        case lastSync = "last_sync"
        case babies
    }

    public init(ok: Bool, serverTime: Date? = nil, lastSync: Date? = nil, babies: [BabyMonitorStatus]) {
        self.ok = ok
        self.serverTime = serverTime
        self.lastSync = lastSync
        self.babies = babies
    }
}

public struct BabyMonitorStatus: Codable, Equatable, Identifiable, Sendable {
    public var id: String { babyUID }

    public let babyUID: String
    public let childID: String?
    public let name: String
    public let asleep: Bool
    public let settling: Bool
    public let napActive: Bool
    public let sleepStartedAt: Date?
    public let sleepSource: String?
    public let cribState: String?
    public let cribActivityAt: Date?
    public let motionActive: Bool
    public let lastMotionAt: Date?
    public let soundActive: Bool
    public let lastSoundAt: Date?
    public let roomTempC: Double?
    public let humidity: Int?
    public let nightVision: Bool?
    public let cameraSleepMode: Bool?
    public let breathingState: String?
    public let breathingBPM: Int?
    public let videoCapable: Bool
    public let streamWarm: Bool

    enum CodingKeys: String, CodingKey {
        case babyUID = "baby_uid"
        case childID = "child_id"
        case name
        case asleep
        case settling
        case napActive = "nap_active"
        case sleepStartedAt = "sleep_started_at"
        case sleepSource = "sleep_source"
        case cribState = "crib_state"
        case cribActivityAt = "crib_activity_at"
        case motionActive = "motion_active"
        case lastMotionAt = "last_motion_at"
        case soundActive = "sound_active"
        case lastSoundAt = "last_sound_at"
        case roomTempC = "room_temp_c"
        case humidity
        case nightVision = "night_vision"
        case cameraSleepMode = "camera_sleep_mode"
        case breathingState = "breathing_state"
        case breathingBPM = "breathing_bpm"
        case videoCapable = "video_capable"
        case streamWarm = "stream_warm"
    }

    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        babyUID = try c.decode(String.self, forKey: .babyUID)
        childID = try c.decodeIfPresent(String.self, forKey: .childID)
        let rawName = try c.decodeIfPresent(String.self, forKey: .name) ?? "Baby"
        let trimmedName = rawName.trimmingCharacters(in: .whitespacesAndNewlines)
        name = trimmedName.isEmpty ? "Baby" : trimmedName
        asleep = try c.decodeIfPresent(Bool.self, forKey: .asleep) ?? false
        settling = try c.decodeIfPresent(Bool.self, forKey: .settling) ?? false
        napActive = try c.decodeIfPresent(Bool.self, forKey: .napActive) ?? false
        sleepStartedAt = try c.decodeIfPresent(Date.self, forKey: .sleepStartedAt)
        sleepSource = try c.decodeIfPresent(String.self, forKey: .sleepSource)
        cribState = try c.decodeIfPresent(String.self, forKey: .cribState)
        cribActivityAt = try c.decodeIfPresent(Date.self, forKey: .cribActivityAt)
        motionActive = try c.decodeIfPresent(Bool.self, forKey: .motionActive) ?? false
        lastMotionAt = try c.decodeIfPresent(Date.self, forKey: .lastMotionAt)
        soundActive = try c.decodeIfPresent(Bool.self, forKey: .soundActive) ?? false
        lastSoundAt = try c.decodeIfPresent(Date.self, forKey: .lastSoundAt)
        roomTempC = try c.decodeIfPresent(Double.self, forKey: .roomTempC)
        humidity = try c.decodeIfPresent(Int.self, forKey: .humidity)
        nightVision = try c.decodeIfPresent(Bool.self, forKey: .nightVision)
        cameraSleepMode = try c.decodeIfPresent(Bool.self, forKey: .cameraSleepMode)
        breathingState = try c.decodeIfPresent(String.self, forKey: .breathingState)
        breathingBPM = try c.decodeIfPresent(Int.self, forKey: .breathingBPM)
        videoCapable = try c.decodeIfPresent(Bool.self, forKey: .videoCapable) ?? true
        streamWarm = try c.decodeIfPresent(Bool.self, forKey: .streamWarm) ?? false
    }

    public init(
        babyUID: String,
        childID: String? = nil,
        name: String,
        asleep: Bool,
        settling: Bool = false,
        napActive: Bool,
        sleepStartedAt: Date? = nil,
        sleepSource: String? = nil,
        cribState: String? = nil,
        cribActivityAt: Date? = nil,
        motionActive: Bool = false,
        lastMotionAt: Date? = nil,
        soundActive: Bool = false,
        lastSoundAt: Date? = nil,
        roomTempC: Double? = nil,
        humidity: Int? = nil,
        nightVision: Bool? = nil,
        cameraSleepMode: Bool? = nil,
        breathingState: String? = nil,
        breathingBPM: Int? = nil,
        videoCapable: Bool = true,
        streamWarm: Bool = false
    ) {
        self.babyUID = babyUID
        self.childID = childID
        self.name = name
        self.asleep = asleep
        self.settling = settling
        self.napActive = napActive
        self.sleepStartedAt = sleepStartedAt
        self.sleepSource = sleepSource
        self.cribState = cribState
        self.cribActivityAt = cribActivityAt
        self.motionActive = motionActive
        self.lastMotionAt = lastMotionAt
        self.soundActive = soundActive
        self.lastSoundAt = lastSoundAt
        self.roomTempC = roomTempC
        self.humidity = humidity
        self.nightVision = nightVision
        self.cameraSleepMode = cameraSleepMode
        self.breathingState = breathingState
        self.breathingBPM = breathingBPM
        self.videoCapable = videoCapable
        self.streamWarm = streamWarm
    }

    /// True when Nanit explicitly reports the crib is empty / baby is out of crib.
    public var isCribEmpty: Bool {
        guard let crib = cribState?.trimmingCharacters(in: .whitespacesAndNewlines).lowercased() else {
            return false
        }
        return crib == "empty" || crib == "out_of_crib" || crib == "not_in_crib"
    }

    /// Active nap status: prefers Miara-synced `napActive`, and falls back to Nanit's own
    /// sleep/crib/breathing detection for non-Miara users.
    public var effectiveNapActive: Bool {
        if napActive { return true }
        if isCribEmpty { return false }
        if asleep || settling { return true }
        if let crib = cribState?.trimmingCharacters(in: .whitespacesAndNewlines).lowercased(),
           crib == "asleep" || crib == "sleeping" || crib == "in_crib" {
            return true
        }
        if breathingState?.trimmingCharacters(in: .whitespacesAndNewlines).lowercased() == "monitoring" {
            return true
        }
        return false
    }

    /// Elapsed nap start time: prefers Miara's `sleepStartedAt`, falling back to Nanit's
    /// `cribActivityAt` whenever Nanit reports an active nap/in-crib session.
    public var effectiveSleepStartedAt: Date? {
        if let sleepStartedAt { return sleepStartedAt }
        guard effectiveNapActive else { return nil }
        return cribActivityAt
    }
}

public enum BridgeEvent: Equatable, Sendable {
    case status(BridgeStatusResponse)
    case motion(babyUID: String, at: Date)
    case sound(babyUID: String, at: Date)
    case pong
}

public enum BridgeJSONDecoder {
    public static func make() -> JSONDecoder {
        let decoder = JSONDecoder()
        decoder.dateDecodingStrategy = .custom { decoder in
            let container = try decoder.singleValueContainer()
            let str = try container.decode(String.self)
            let isoFractional = ISO8601DateFormatter()
            isoFractional.formatOptions = [.withInternetDateTime, .withFractionalSeconds]
            if let date = isoFractional.date(from: str) {
                return date
            }
            let isoBasic = ISO8601DateFormatter()
            isoBasic.formatOptions = [.withInternetDateTime]
            if let date = isoBasic.date(from: str) {
                return date
            }
            throw DecodingError.dataCorruptedError(
                in: container,
                debugDescription: "Invalid ISO8601 date: \(str)"
            )
        }
        return decoder
    }

    public static func decodeEvent(from data: Data) -> BridgeEvent? {
        guard let obj = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
              let type = obj["type"] as? String else {
            return nil
        }
        let decoder = make()
        switch type {
        case "status":
            guard let status = try? decoder.decode(BridgeStatusResponse.self, from: data) else {
                return nil
            }
            return .status(status)
        case "motion":
            guard let uid = obj["baby_uid"] as? String else { return nil }
            let at = parseDate(obj["at"] as? String) ?? Date()
            return .motion(babyUID: uid, at: at)
        case "sound":
            guard let uid = obj["baby_uid"] as? String else { return nil }
            let at = parseDate(obj["at"] as? String) ?? Date()
            return .sound(babyUID: uid, at: at)
        case "pong":
            return .pong
        default:
            return nil
        }
    }

    private static func parseDate(_ raw: String?) -> Date? {
        guard let raw else { return nil }
        let f1 = ISO8601DateFormatter()
        f1.formatOptions = [.withInternetDateTime, .withFractionalSeconds]
        if let d = f1.date(from: raw) { return d }
        let f2 = ISO8601DateFormatter()
        f2.formatOptions = [.withInternetDateTime]
        return f2.date(from: raw)
    }
}

public enum MonitorFormatters {
    /// Format elapsed nap duration concisely: "12m", "1h 08m", "11h 15m".
    /// Returns nil when no synced nap start time is present (avoiding a noisy "Live" fallback).
    public static func napDuration(since start: Date?, now: Date = Date()) -> String? {
        guard let start else { return nil }
        let seconds = max(0, Int(now.timeIntervalSince(start)))
        let totalMinutes = seconds / 60
        let hours = totalMinutes / 60
        let minutes = totalMinutes % 60
        if hours == 0 {
            return "\(minutes)m"
        }
        return String(format: "%dh %02dm", hours, minutes)
    }

    /// Format asleep-since subtitle in Miara voice: "Asleep since 2:14", "In crib since 2:14",
    /// "Crib empty", or "In crib".
    public static func asleepSince(
        _ start: Date?,
        cribState: String? = nil,
        isAsleep: Bool = true,
        locale: Locale = .current,
        timeZone: TimeZone = .current
    ) -> String {
        guard let start else {
            let normalized = cribState?.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
            if normalized == "empty" || normalized == "out_of_crib" || normalized == "not_in_crib" {
                return "Crib empty"
            }
            return "In crib"
        }
        let df = DateFormatter()
        df.locale = locale
        df.timeZone = timeZone
        df.dateFormat = "h:mm"
        let prefix = isAsleep ? "Asleep since" : "In crib since"
        return "\(prefix) \(df.string(from: start))"
    }

    /// Convenience formatter for a BabyMonitorStatus (prefers Miara start time, falls back to Nanit crib time).
    public static func statusSubtitle(
        for baby: BabyMonitorStatus?,
        locale: Locale = .current,
        timeZone: TimeZone = .current
    ) -> String {
        guard let baby else { return "In crib" }
        let isAsleep = baby.asleep || baby.napActive || baby.sleepStartedAt != nil
            || baby.cribState?.trimmingCharacters(in: .whitespacesAndNewlines).lowercased() == "asleep"
        return asleepSince(
            baby.effectiveSleepStartedAt,
            cribState: baby.cribState,
            isAsleep: isAsleep,
            locale: locale,
            timeZone: timeZone
        )
    }

    /// Format room readings cleanly without placeholder dashes when missing.
    public static func roomSummary(tempC: Double?, humidity: Int?, useFahrenheit: Bool = false) -> String? {
        var parts: [String] = []
        if let c = tempC {
            if useFahrenheit {
                let f = c * 9.0 / 5.0 + 32.0
                parts.append(String(format: "%.0f°F", f))
            } else {
                parts.append(String(format: "%.1f°C", c))
            }
        }
        if let h = humidity {
            parts.append("\(h)%")
        }
        guard !parts.isEmpty else { return nil }
        return parts.joined(separator: " · ")
    }

    /// Format breathing telemetry honestly.
    public static func breathingSummary(state: String?, bpm: Int?) -> String? {
        switch state {
        case "monitoring":
            if let bpm, bpm > 0 {
                return "\(bpm) bpm"
            }
            return "Monitoring"
        case "searching":
            return "Searching"
        case "not_in_view":
            return "Not in view"
        default:
            return nil
        }
    }
}
