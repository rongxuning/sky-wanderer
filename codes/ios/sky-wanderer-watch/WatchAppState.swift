import Combine
import Foundation

@MainActor
final class WatchAppState: ObservableObject {
    @Published private(set) var database: Database
    /// Local heart-rate zones. Settings and remote ingest share this instance.
    let heartRateZones = HeartRateZoneStore()
    /// Bumped after a local save or a newer remote profile so the settings list redraws.
    @Published private(set) var heartRateZoneRevision = 0

    private let filename = "watch.json"

    init() {
        if var loaded = AppFiles.load(filename), loaded.seeded {
            let before = loaded.workouts.count
            let routeCount = loaded.routes.count
            loaded.workouts.removeAll { SampleLibrary.isSeededWorkout($0) }
            let needsLines = loaded.workouts.contains { RecordMotivation.storedLine($0.motivationLine) == nil }
            Self.ensurePresetRoute(&loaded)
            RecordMotivation.assignMissing(&loaded.workouts)
            let routesDetached = RouteTrackStore.migrate(&loaded.routes)
            database = loaded
            if loaded.workouts.count != before || needsLines || loaded.routes.count != routeCount || routesDetached {
                AppFiles.save(loaded, name: filename)
            }
        } else {
            var fresh = Database()
            fresh.posts = SampleLibrary.posts()
            fresh.seeded = true
            Self.ensurePresetRoute(&fresh)
            database = fresh
            AppFiles.save(fresh, name: filename)
        }
        let mirror = WatchCompanionMirror.shared
        mirror.onHeartRateZoneProfile = { [weak self] remote in
            self?.applyRemoteHeartRateZone(remote)
        }
        // A profile can arrive before this handler exists. Apply it on `self` here;
        // the closure's weak capture is not used until `init` has returned.
        if let pending = mirror.consumePendingHeartRateZoneProfile() {
            applyRemoteHeartRateZone(pending)
        }
    }

    private func applyRemoteHeartRateZone(_ remote: HeartRateZoneProfile) {
        guard heartRateZones.applyRemote(remote) else { return }
        objectWillChange.send()
        heartRateZoneRevision += 1
    }

    var workouts: [WorkoutRecord] {
        database.workouts
            .filter { !SampleLibrary.isSeededWorkout($0) }
            .sorted { $0.start > $1.start }
    }

    var routes: [SavedRoute] {
        database.routes.sorted { lhs, rhs in
            if lhs.kind != rhs.kind {
                return lhs.kind == .presetRunning
            }
            let left = lhs.importedAt ?? .distantPast
            let right = rhs.importedAt ?? .distantPast
            if left != right { return left > right }
            return lhs.name.localizedStandardCompare(rhs.name) == .orderedAscending
        }
    }

    var members: [TeammateProfile] {
        SampleLibrary.teammates.filter { database.selectedTeammateIDs.contains($0.id) }
    }

    func stats(for window: StatsWindow) -> TrainingStats {
        RecordStats.make(workouts: workouts, window: window)
    }

    func estimate() -> TrainingEstimateSummary {
        TrainingEstimate.summarize(workouts: workouts)
    }

    /// Stamps `updatedAt`, writes UserDefaults, refreshes observers, and pushes a
    /// zone-only WatchConnectivity payload (`transferUserInfo` / `sendMessage`).
    @discardableResult
    func saveHeartRateZoneProfile(_ profile: HeartRateZoneProfile) -> HeartRateZoneProfile {
        var stamped = profile
        stamped.updatedAt = Date()
        heartRateZones.save(stamped)
        objectWillChange.send()
        heartRateZoneRevision += 1
        WatchCompanionMirror.shared.pushHeartRateZoneProfile(stamped)
        return stamped
    }

    /// Recomputes automatic anchors from HealthKit resting samples and saved workouts, then saves.
    /// Manual values stay. When daily resting samples are missing, falls back to
    /// night/sleep heart rates via `resolveResting`. `constrain` drops illegal values.
    func recalculateHeartRateZones(keeping profile: HeartRateZoneProfile) async -> HeartRateZoneProfile {
        try? await AppleHealth.authorize()
        let days = HeartRateAnchorMath.restingWindowDays
        let daily = await AppleHealth.recentRestingHeartRates(days: days)
        var night: [Double] = []
        if HeartRateAnchorMath.computeResting(dailyResting: daily).value == nil {
            night = await AppleHealth.recentNightHeartRates(days: days)
        }
        let now = Date()
        let workouts = self.workouts
        let resting = HeartRateAnchorMath.resolveResting(dailyResting: daily, nightHeartRates: night)
        let maxResult = HeartRateAnchorMath.computeMax(workouts: workouts, now: now)
        let lthr = HeartRateAnchorMath.computeLTHR(
            workouts: workouts,
            now: now,
            maxHR: maxResult.value
        )
        let constrained = HeartRateAnchorMath.constrain(
            resting: resting.value,
            max: maxResult.value,
            lthr: lthr.value
        )
        var next = profile
        next.resting.computed = constrained.resting
        next.resting.note = Self.restingAnchorNote(computed: resting, kept: constrained.resting)
        next.max.computed = constrained.max
        next.max.note = Self.maxAnchorNote(computed: maxResult, kept: constrained.max, workouts: workouts)
        next.lactateThreshold.computed = constrained.lthr
        next.lactateThreshold.note = Self.lthrAnchorNote(computed: lthr, kept: constrained.lthr, workouts: workouts)
        let ftpa = PaceAnchorMath.computeFTPa(workouts: workouts, now: now)
        next.thresholdPace.computed = ftpa.value
        next.thresholdPace.note = Self.ftpaAnchorNote(computed: ftpa, workouts: workouts)
        return saveHeartRateZoneProfile(next)
    }

    func route(id: String) -> SavedRoute? {
        database.routes.first { $0.id == id }
    }

    func toggleTeammate(_ id: String) {
        mutate { database in
            if let index = database.selectedTeammateIDs.firstIndex(of: id) {
                database.selectedTeammateIDs.remove(at: index)
            } else {
                database.selectedTeammateIDs.append(id)
            }
        }
    }

    func add(_ record: WorkoutRecord) {
        guard !SampleLibrary.isSeededWorkout(record) else { return }
        mutate { database in
            let previous = database.workouts.first { existing in
                if existing.id == record.id { return true }
                if let healthID = WorkoutDenylist.healthIdentity(record.healthKitUUID),
                   WorkoutDenylist.healthIdentity(existing.healthKitUUID) == healthID {
                    return true
                }
                return false
            }
            database.workouts.removeAll { $0.id == record.id }
            if let healthID = WorkoutDenylist.healthIdentity(record.healthKitUUID) {
                database.workouts.removeAll {
                    WorkoutDenylist.healthIdentity($0.healthKitUUID) == healthID
                }
            }
            var record = record
            if RecordMotivation.storedLine(record.motivationLine) == nil {
                record.motivationLine = RecordMotivation.storedLine(previous?.motivationLine)
            }
            database.workouts.append(record)
            database.workouts.sort { $0.start > $1.start }
            RecordMotivation.assignMissing(&database.workouts)
        }
    }

    func markPendingHealthWrite(workoutID: UUID) {
        mutate { database in
            database.markPendingSkyHealthWrite(workoutID)
        }
    }

    func clearPendingHealthWrite(workoutID: UUID) {
        mutate { database in
            database.clearPendingSkyHealthWrite(workoutID)
        }
    }

    func attachHealthKitWrite(workoutID: UUID, healthKitUUID: String) {
        guard let id = WorkoutDenylist.healthIdentity(healthKitUUID) else { return }
        mutate { database in
            guard let index = database.workouts.firstIndex(where: { $0.id == workoutID }) else { return }
            let previous = WorkoutDenylist.healthIdentity(database.workouts[index].healthKitUUID)
            if let previous, previous != id {
                database.deletedWorkouts.rememberHealthKitUUID(previous)
                database.workouts.removeAll {
                    $0.id != workoutID && WorkoutDenylist.healthIdentity($0.healthKitUUID) == previous
                }
            }
            database.workouts[index].healthKitUUID = id
            database.rememberSkyHealthWrite(id)
            database.clearPendingSkyHealthWrite(workoutID)
            database.workouts.removeAll {
                $0.id != workoutID && WorkoutDenylist.healthIdentity($0.healthKitUUID) == id
            }
        }
    }

    @discardableResult
    func foldParallelHealthWorkouts(around anchor: WorkoutRecord) async -> AppleHealth.FoldParallelOutcome {
        guard database.isSkyHealthWrite(anchor.healthKitUUID) else {
            return .empty
        }
        let parallels = await AppleHealth.parallelWorkouts(around: anchor)
        let foreignIDs = parallels.filter { !$0.ownedBySky }.map(\.healthKitUUID)
        let deletableOwned = parallels.compactMap { row -> String? in
            guard row.ownedBySky else { return nil }
            if database.isSkyHealthWrite(row.healthKitUUID) { return nil }
            return row.healthKitUUID
        }
        let deletedOwned = await AppleHealth.deleteOwnedWorkouts(uuids: deletableOwned)
        let deletedSet = Set(deletedOwned.compactMap { WorkoutDenylist.healthIdentity($0) })
        let undeletedOwned = deletableOwned.filter {
            guard let id = WorkoutDenylist.healthIdentity($0) else { return true }
            return !deletedSet.contains(id)
        }
        mutate { database in
            var denyIDs = Set(
                (foreignIDs + deletedOwned + undeletedOwned).compactMap { WorkoutDenylist.healthIdentity($0) }
            )
            denyIDs = Set(denyIDs.filter { !database.isSkyHealthWrite($0) })
            for row in database.workouts where row.id != anchor.id {
                guard let healthID = WorkoutDenylist.healthIdentity(row.healthKitUUID) else { continue }
                if database.isSkyHealthWrite(healthID) { continue }
                if WorkoutOverlap.isParallel(anchor, row) {
                    denyIDs.insert(healthID)
                }
            }
            for healthID in denyIDs {
                database.deletedWorkouts.rememberHealthKitUUID(healthID)
                database.workouts.removeAll {
                    WorkoutDenylist.healthIdentity($0.healthKitUUID) == healthID
                }
            }
        }
        return AppleHealth.FoldParallelOutcome(
            foreignHealthUUIDs: foreignIDs,
            deletedOwnedUUIDs: deletedOwned,
            undeletedOwnedUUIDs: undeletedOwned
        )
    }

    func importFromApple() async {
        guard AppleHealth.available else { return }
        do {
            try await AppleHealth.authorize()
        } catch {
            return
        }
        let known = Set(database.workouts.compactMap { WorkoutDenylist.healthIdentity($0.healthKitUUID) })
        let denied = database.deletedWorkouts
        let outcome = await RecordsRefresh.performAsync {
            try await AppleActivitySource().importWorkouts(known: known, denied: denied)
        }
        guard !outcome.failed, !outcome.cancelled else { return }
        mutate { database in
            WorkoutImport.merge(
                outcome.records,
                into: &database.workouts,
                skipping: &database.deletedWorkouts,
                skyWritten: Set(database.skyWrittenHealthKitUUIDs),
                pendingSkyHealthWriteIDs: Set(database.pendingSkyHealthWriteIDs)
            )
        }
    }

    private static func ensurePresetRoute(_ database: inout Database) {
        guard !database.routes.contains(where: { $0.id == SavedRoute.presetRunningID }) else { return }
        database.routes.insert(SampleLibrary.presetRunningRoute(), at: 0)
    }

    private func mutate(_ body: (inout Database) -> Void) {
        var copy = database
        body(&copy)
        database = copy
        AppFiles.save(copy, name: filename)
    }

    private static func restingAnchorNote(
        computed: (value: Double?, note: String),
        kept: Double?
    ) -> String {
        if kept != nil { return computed.note }
        if computed.value != nil { return "静息心率需在 35–100 次/分" }
        return computed.note
    }

    private static func maxAnchorNote(
        computed: (value: Double?, workoutID: UUID?, note: String),
        kept: Double?,
        workouts: [WorkoutRecord]
    ) -> String {
        if let kept {
            var note = computed.note
            if let id = computed.workoutID, let workout = workouts.first(where: { $0.id == id }) {
                note += "。\(anchorWorkoutLine(workout, bpm: kept))"
            }
            return note
        }
        if computed.value != nil {
            return "最大心率需在 120–220，且比静息心率至少高 20 次/分"
        }
        return computed.note
    }

    private static func ftpaAnchorNote(
        computed: (value: Double?, note: String, workoutID: UUID?, sourcePaceSecPerKm: Double?),
        workouts: [WorkoutRecord]
    ) -> String {
        if computed.value != nil {
            var note = computed.note
            if let id = computed.workoutID,
               let workout = workouts.first(where: { $0.id == id }),
               let sourcePace = computed.sourcePaceSecPerKm {
                note += "。\(anchorWorkoutPaceLine(workout, paceSecPerKm: sourcePace))"
            }
            return note
        }
        return computed.note
    }

    private static func anchorWorkoutPaceLine(_ workout: WorkoutRecord, paceSecPerKm: Double) -> String {
        let minutes = max(1, Int((workout.trainingDuration / 60).rounded()))
        var line = "\(Format.dayTime(workout.start)) \(workout.sport.title)，\(minutes) 分钟，\(Format.pace(paceSecPerKm))"
        if workout.distanceMeters > 1 {
            line += "，\(Format.kilometers(workout.distanceMeters)) 公里"
        }
        return line
    }

    private static func lthrAnchorNote(
        computed: (value: Double?, candidates: [(id: UUID, contribution: Double)], note: String),
        kept: Double?,
        workouts: [WorkoutRecord]
    ) -> String {
        if kept != nil {
            var lines = [computed.note]
            for candidate in computed.candidates.prefix(5) {
                guard let workout = workouts.first(where: { $0.id == candidate.id }) else { continue }
                lines.append(anchorWorkoutLine(workout, bpm: candidate.contribution))
            }
            return lines.joined(separator: "\n")
        }
        if computed.value != nil {
            return "乳酸阈心率需不低于静息 + 30，且不超过最大心率 − 5"
        }
        return computed.note
    }

    private static func anchorWorkoutLine(_ workout: WorkoutRecord, bpm: Double) -> String {
        let minutes = max(1, Int((workout.trainingDuration / 60).rounded()))
        var line = "\(Format.dayTime(workout.start)) \(workout.sport.title)，\(minutes) 分钟，\(Int(bpm.rounded())) 次/分"
        if workout.distanceMeters > 1 {
            line += "，\(Format.kilometers(workout.distanceMeters)) 公里"
        }
        return line
    }
}
