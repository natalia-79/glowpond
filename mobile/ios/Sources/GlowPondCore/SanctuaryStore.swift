import Foundation

/// State engine for the GlowPond mobile companion.
public final class SanctuaryStore {
    public private(set) var lotus: LotusGoal
    public private(set) var comfort: ComfortSettings
    public private(set) var soundsEnabled: Bool

    public init(
        lotus: LotusGoal? = nil,
        comfort: ComfortSettings? = nil,
        reduceMotion: Bool = false,
        currentDay: String = SanctuaryStore.formatDay(Date())
    ) {
        self.lotus = lotus ?? LotusGoal(day: currentDay)
        self.comfort = comfort ?? ComfortSettings.defaults(reduceMotion: reduceMotion)
        self.soundsEnabled = false
    }

    public var currentStage: LotusStage {
        lotus.stage
    }

    public var milestoneStage: LotusStage {
        lotus.milestoneStage
    }

    /// Records a visit for the given local date (YYYY-MM-DD).
    /// Days visited only ever grows; taking a break never resets progress.
    public func recordVisit(on day: String) {
        if lotus.lastVisit != day {
            lotus.daysVisited += 1
            lotus.lastVisit = day
        }
        if lotus.day != day {
            lotus.day = day
            lotus.todayMs = 0
        }
    }

    /// Adds one calm minute to today's lotus goal.
    public func tendMinute(on day: String) {
        addCalm(milliseconds: 60_000, on: day)
    }

    /// Adds calm time in milliseconds and checks daily completion.
    public func addCalm(milliseconds: Int64, on day: String) {
        guard milliseconds > 0 else { return }
        rolloverIfNeeded(on: day)
        lotus.todayMs = min(LotusGoal.maxDailyMilliseconds, lotus.todayMs + milliseconds)
        checkCompletion()
    }

    /// Marks today's gentle goal complete immediately.
    public func markTodayComplete(on day: String) {
        rolloverIfNeeded(on: day)
        lotus.todayMs = max(lotus.todayMs, lotus.targetMs)
        checkCompletion()
    }

    /// Sets the user's intention, trimmed and bounded to 40 characters.
    public func setIntention(_ rawText: String) {
        let trimmed = rawText.trimmingCharacters(in: .whitespacesAndNewlines)
        lotus.intention = String(trimmed.prefix(LotusGoal.maxIntentionLength))
    }

    /// Updates the daily pace target if it matches one of GlowPond's supported paces.
    @discardableResult
    public func setTargetMinutes(_ minutes: Int) -> Bool {
        guard LotusGoal.validTargets.contains(minutes) else { return false }
        lotus.target = minutes
        checkCompletion()
        return true
    }

    public func cycleScene() {
        lotus.scene = lotus.scene.next
    }

    public func setScene(_ scene: PondScene) {
        lotus.scene = scene
    }

    public func updateComfort(
        motion: MotionLevel? = nil,
        theme: ColorPalette? = nil,
        text: TextDensity? = nil
    ) {
        if let motion { comfort.motion = motion }
        if let theme { comfort.theme = theme }
        if let text { comfort.text = text }
    }

    public func setSoundsEnabled(_ enabled: Bool) {
        soundsEnabled = enabled
    }

    public func setVolumes(pad: Int? = nil, water: Int? = nil, chime: Int? = nil) {
        lotus.volumes = SoundMix(
            pad: pad ?? lotus.volumes.pad,
            water: water ?? lotus.volumes.water,
            chime: chime ?? lotus.volumes.chime
        )
    }

    /// Immediately silences all ambient audio channels.
    public func quietAll() {
        soundsEnabled = false
        lotus.volumes = .silent
    }

    /// Exports the current lotus and comfort state as formatted JSON.
    public func exportSnapshotJSON() throws -> Data {
        let snapshot = SanctuarySnapshot(lotus: lotus, comfort: comfort)
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.prettyPrinted, .sortedKeys]
        return try encoder.encode(snapshot)
    }

    /// Decodes a previously exported snapshot.
    public static func decodeSnapshotJSON(_ data: Data) throws -> SanctuarySnapshot {
        try JSONDecoder().decode(SanctuarySnapshot.self, from: data)
    }

    /// Restores store state from a JSON snapshot while keeping audio safely off.
    public func restore(fromSnapshotJSON data: Data) throws {
        let snapshot = try Self.decodeSnapshotJSON(data)
        self.lotus = LotusGoal(
            intention: snapshot.lotus.intention,
            target: snapshot.lotus.target,
            day: snapshot.lotus.day,
            todayMs: snapshot.lotus.todayMs,
            completedDay: snapshot.lotus.completedDay,
            daysVisited: snapshot.lotus.daysVisited,
            lastVisit: snapshot.lotus.lastVisit,
            scene: snapshot.lotus.scene,
            welcomed: snapshot.lotus.welcomed,
            volumes: snapshot.lotus.volumes
        )
        self.comfort = snapshot.comfort
        self.soundsEnabled = false
    }

    /// Formats a Date as a local YYYY-MM-DD calendar key.
    public static func formatDay(_ date: Date, calendar: Calendar = .current) -> String {
        let comps = calendar.dateComponents([.year, .month, .day], from: date)
        let year = comps.year ?? 1970
        let month = comps.month ?? 1
        let day = comps.day ?? 1
        return String(format: "%04d-%02d-%02d", year, month, day)
    }

    private func rolloverIfNeeded(on day: String) {
        if lotus.day != day || lotus.lastVisit != day {
            recordVisit(on: day)
        }
    }

    private func checkCompletion() {
        if lotus.progress >= 1.0 && lotus.completedDay != lotus.day {
            lotus.completedDay = lotus.day
        }
    }

    /// Applies lotus and comfort state reconciled with the Sanctuary API. Audio stays off.
    public func restoreReconciled(lotus reconciledLotus: LotusGoal, comfort reconciledComfort: ComfortSettings) {
        self.lotus = reconciledLotus
        self.comfort = reconciledComfort
        self.soundsEnabled = false
    }
}
