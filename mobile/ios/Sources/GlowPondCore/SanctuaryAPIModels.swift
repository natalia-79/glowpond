import Foundation

/// Platform recorded on a sanctuary sync checkpoint.
public enum SyncPlatform: String, Codable, Equatable, Sendable {
    case web
    case ios
    case macos
    case android
}

/// Mood tags accepted by the reflection journal.
public enum ReflectionMood: String, CaseIterable, Codable, Equatable, Sendable {
    case calm
    case grounded
    case rested
    case grateful
    case tender
    case quiet
}

/// Comfort preferences as stored by the Sanctuary API.
public struct RemoteComfort: Codable, Equatable, Sendable {
    public var profileId: Int?
    public var motion: MotionLevel
    public var theme: ColorPalette
    public var textDensity: TextDensity
    public var reduceMotionOverride: Bool
    public var updatedAt: String?

    public init(
        profileId: Int? = nil,
        motion: MotionLevel,
        theme: ColorPalette,
        textDensity: TextDensity,
        reduceMotionOverride: Bool = false,
        updatedAt: String? = nil
    ) {
        self.profileId = profileId
        self.motion = motion
        self.theme = theme
        self.textDensity = textDensity
        self.reduceMotionOverride = reduceMotionOverride
        self.updatedAt = updatedAt
    }

    public var settings: ComfortSettings {
        ComfortSettings(motion: motion, theme: theme, text: textDensity)
    }
}

/// A lotus session row returned by the Sanctuary API.
public struct RemoteLotusSession: Codable, Equatable, Sendable {
    public var id: Int
    public var profileId: Int
    public var sessionDay: String
    public var intentionText: String
    public var targetMinutes: Int
    public var calmMs: Int64
    public var completed: Bool
    public var scene: PondScene
    public var createdAt: String?
    public var updatedAt: String?
    public var progressRatio: Double?
    public var lotusStage: String?
}

/// A reflection journal note returned by the Sanctuary API.
public struct RemoteReflection: Codable, Equatable, Sendable {
    public var id: Int
    public var profileId: Int
    public var sessionDay: String
    public var moodTag: String
    public var noteText: String
    public var createdAt: String?
}

/// An ambient sound preset returned by the Sanctuary API.
public struct RemoteSoundPreset: Codable, Equatable, Sendable {
    public var id: Int
    public var profileId: Int?
    public var name: String
    public var padVolume: Int
    public var waterVolume: Int
    public var chimeVolume: Int
    public var isDefault: Bool
}

/// Sanctuary profile details.
public struct RemoteProfile: Codable, Equatable, Sendable {
    public var id: Int
    public var displayName: String
    public var preferredScene: PondScene
    public var dailyTargetMinutes: Int
    public var daysVisited: Int
    public var lastVisitDay: String?
    public var welcomed: Bool
    public var comfort: RemoteComfort?
}

/// Portable export document (`glowpond.sanctuary.v1`) returned by sync and export.
public struct SanctuaryExport: Codable, Equatable, Sendable {
    public var schemaVersion: String
    public var profile: RemoteProfile
    public var sessions: [RemoteLotusSession]
    public var reflections: [RemoteReflection]
    public var soundPresets: [RemoteSoundPreset]
}

/// Per-device sync checkpoint recorded by the Sanctuary API.
public struct SyncCheckpoint: Codable, Equatable, Sendable {
    public var profileId: Int
    public var deviceId: String
    public var platform: String
    public var clientRevision: Int
    public var stateHash: String
    public var lastSyncedAt: String?
}

/// Result of `POST /api/v1/profiles/{id}/sync`.
public struct SyncResult: Codable, Equatable, Sendable {
    public var stateHash: String
    public var unchanged: Bool
    public var checkpoint: SyncCheckpoint
    public var snapshot: SanctuaryExport?
}

/// Body for `POST /api/v1/profiles/{id}/sync`.
public struct SyncRequest: Codable, Equatable, Sendable {
    public var deviceId: String
    public var platform: SyncPlatform
    public var clientRevision: Int
    public var knownStateHash: String?

    public init(deviceId: String, platform: SyncPlatform = .ios, clientRevision: Int = 0, knownStateHash: String? = nil) {
        self.deviceId = deviceId
        self.platform = platform
        self.clientRevision = clientRevision
        self.knownStateHash = knownStateHash
    }
}

/// Body for `POST /api/v1/profiles/{id}/sessions`. Calm time is accumulated server-side.
public struct RecordCalmRequest: Codable, Equatable, Sendable {
    public var sessionDay: String
    public var calmMsDelta: Int64
    public var intentionText: String?
    public var targetMinutes: Int?
    public var scene: PondScene?

    public init(
        sessionDay: String,
        calmMsDelta: Int64,
        intentionText: String? = nil,
        targetMinutes: Int? = nil,
        scene: PondScene? = nil
    ) {
        self.sessionDay = sessionDay
        self.calmMsDelta = calmMsDelta
        self.intentionText = intentionText
        self.targetMinutes = targetMinutes
        self.scene = scene
    }
}

/// Body for `POST /api/v1/profiles/{id}/reflections`.
public struct AddReflectionRequest: Codable, Equatable, Sendable {
    public var sessionDay: String
    public var moodTag: ReflectionMood
    public var noteText: String

    public init(sessionDay: String, moodTag: ReflectionMood = .calm, noteText: String) {
        self.sessionDay = sessionDay
        self.moodTag = moodTag
        self.noteText = noteText
    }
}

/// Body for `PUT /api/v1/profiles/{id}/comfort`.
public struct UpdateComfortRequest: Codable, Equatable, Sendable {
    public var motion: MotionLevel?
    public var theme: ColorPalette?
    public var textDensity: TextDensity?
    public var reduceMotionOverride: Bool?

    public init(
        motion: MotionLevel? = nil,
        theme: ColorPalette? = nil,
        textDensity: TextDensity? = nil,
        reduceMotionOverride: Bool? = nil
    ) {
        self.motion = motion
        self.theme = theme
        self.textDensity = textDensity
        self.reduceMotionOverride = reduceMotionOverride
    }
}

enum DayKey {
    static func isValid(_ day: String) -> Bool {
        let parts = day.split(separator: "-", omittingEmptySubsequences: false)
        guard day.count == 10, parts.count == 3,
              parts[0].count == 4, parts[1].count == 2, parts[2].count == 2,
              day.allSatisfy({ $0 == "-" || ($0.isASCII && $0.isNumber) }),
              let month = Int(parts[1]), let dom = Int(parts[2]) else { return false }
        return (1...12).contains(month) && (1...31).contains(dom)
    }
}
