import CoreLocation
import Foundation
import HealthKit

/// Brand extension point. Phase 1 only builds `AppleActivitySource`.
/// A later brand implements this and is constructed beside Apple — the views
/// read workouts, they do not talk to HealthKit directly.
protocol ActivitySource {
    var brandName: String { get }
    func prepare() async throws
    /// Apple Health workouts mapped onto `SportKind`. See `AppleHealth.importWorkouts`.
    /// `prioritize` re-reads known 力量 / 综合 rows that still lack a start pin.
    func importWorkouts(
        known: Set<String>,
        denied: WorkoutDenylist,
        prioritize: Set<String>
    ) async throws -> [WorkoutRecord]
}

extension ActivitySource {
    func importWorkouts(known: Set<String>, denied: WorkoutDenylist) async throws -> [WorkoutRecord] {
        try await importWorkouts(known: known, denied: denied, prioritize: [])
    }
}

struct AppleActivitySource: ActivitySource {
    var brandName: String { "Apple" }

    func prepare() async throws {
        try await AppleHealth.authorize()
    }

    func importWorkouts(
        known: Set<String>,
        denied: WorkoutDenylist,
        prioritize: Set<String>
    ) async throws -> [WorkoutRecord] {
        try await AppleHealth.importWorkouts(known: known, denied: denied, prioritize: prioritize)
    }
}

struct DayHealth: Equatable {
    var heartRate: Double?
    var sleepHours: Double?
    var steps: Int?
}

enum RecorderError: Error {
    case unavailable
    case failed
}

enum AppleHealth {
    static let store = HKHealthStore()
    static var available: Bool { HKHealthStore.isHealthDataAvailable() }
    private static let beatsPerMinute = HKUnit.count().unitDivided(by: .minute())
    private static let vo2Unit = HKUnit.literUnit(with: .milli).unitDivided(by: .gramUnit(with: .kilo).unitMultiplied(by: .minute()))

    static func authorize() async throws {
        guard available else { throw RecorderError.unavailable }
        try await store.requestAuthorization(toShare: shareTypes, read: readTypes)
    }

    /// Share status for workouts. HealthKit does not tell the app whether reads were allowed.
    static func workoutShareAuthorization() -> MeTrainingShareState {
        guard available else { return .unavailable }
        switch store.authorizationStatus(for: HKObjectType.workoutType()) {
        case .sharingAuthorized:
            return .authorized
        case .sharingDenied:
            return .denied
        default:
            return .notDetermined
        }
    }

    /// Newest workouts already stored are rebuilt so a re-import can fill missing series.
    static let refreshWindow = 20
    /// New workouts built per pass. A caller with more history runs another pass.
    static let newBatchSize = 100

    /// A Health workout that overlaps `anchor` in time and sport family.
    struct ParallelWorkout: Equatable {
        var healthKitUUID: String
        /// True when this sample was saved by Sky (phone or watch companion).
        var ownedBySky: Bool
    }

    /// Result of folding Health twins after a Sky write.
    struct FoldParallelOutcome: Equatable {
        /// Foreign (Watch / Fitness) parallels still in Health — Sky cannot delete them.
        var foreignHealthUUIDs: [String]
        /// Sky-authored duplicates removed from HealthKit.
        var deletedOwnedUUIDs: [String]
        /// Sky-authored duplicates that delete failed — still visible in Fitness.
        var undeletedOwnedUUIDs: [String]

        /// UUIDs that may still appear as extras in the Fitness app.
        var remainingFitnessExtras: [String] {
            foreignHealthUUIDs + undeletedOwnedUUIDs
        }

        static let empty = FoldParallelOutcome(
            foreignHealthUUIDs: [],
            deletedOwnedUUIDs: [],
            undeletedOwnedUUIDs: []
        )
    }

    /// Bundle ids that count as Sky-authored Health samples (phone + watch).
    static var skySourceBundles: Set<String> {
        var bundles = Set<String>()
        if let id = Bundle.main.bundleIdentifier, !id.isEmpty {
            bundles.insert(id)
        }
        // Phone process may see the watch companion as a separate source.
        bundles.insert("com.rongxuning.sky-wanderer")
        bundles.insert("com.rongxuning.sky-wanderer.watchkitapp")
        return bundles
    }

    static func isSkySource(_ workout: HKWorkout) -> Bool {
        let bundle = workout.sourceRevision.source.bundleIdentifier
        return skySourceBundles.contains(bundle)
    }

    /// HealthKit UUIDs of workouts that overlap `anchor` in time and sport family,
    /// excluding `anchor`'s own id. Used to denylist system auto-detect twins.
    static func parallelForeignWorkoutUUIDs(around anchor: WorkoutRecord) async -> [String] {
        await parallelWorkouts(around: anchor).map(\.healthKitUUID)
    }

    /// Overlapping Health workouts with ownership so Sky can delete its own duplicates.
    /// Foreign (Watch / Fitness auto-detect) samples cannot be deleted by this app.
    /// An anchor with no Health id has nothing to compare, so this returns empty.
    static func parallelWorkouts(around anchor: WorkoutRecord) async -> [ParallelWorkout] {
        guard let exclude = WorkoutDenylist.healthIdentity(anchor.healthKitUUID) else { return [] }
        return await overlappingWorkouts(
            sport: anchor.sport,
            start: anchor.start,
            end: anchor.end,
            excluding: exclude
        )
    }

    /// Same window as `parallelWorkouts`, including when the local row has no Health id yet.
    static func overlappingWorkouts(
        sport: SportKind,
        start: Date,
        end: Date,
        excluding exclude: String? = nil
    ) async -> [ParallelWorkout] {
        guard available else { return [] }
        let excluded = WorkoutDenylist.healthIdentity(exclude)
        let pad = WorkoutOverlap.wideStartSkewSeconds
        let windowStart = start.addingTimeInterval(-pad)
        let windowEnd = end.addingTimeInterval(pad)
        let samples: [HKWorkout] = await withCheckedContinuation { continuation in
            let predicate = HKQuery.predicateForSamples(
                withStart: windowStart,
                end: windowEnd,
                options: []
            )
            let query = HKSampleQuery(
                sampleType: HKWorkoutType.workoutType(),
                predicate: predicate,
                limit: HKObjectQueryNoLimit,
                sortDescriptors: nil
            ) { _, samples, _ in
                hop((samples as? [HKWorkout]) ?? [], to: continuation)
            }
            execute(query)
        }
        return samples.compactMap { workout -> ParallelWorkout? in
            guard let id = WorkoutDenylist.healthIdentity(workout.uuid.uuidString) else { return nil }
            if let excluded, id == excluded { return nil }
            let sampled = SportKind.from(workout)
            guard WorkoutOverlap.isParallel(
                sportA: sport,
                startA: start,
                endA: end,
                sportB: sampled,
                startB: workout.startDate,
                endB: workout.endDate
            ) else { return nil }
            return ParallelWorkout(healthKitUUID: id, ownedBySky: isSkySource(workout))
        }
    }

    /// One workout by UUID, or nil when Health does not have it yet.
    static func workout(uuid: String) async -> HKWorkout? {
        guard available, let id = UUID(uuidString: uuid) else { return nil }
        let found: [HKWorkout] = await withCheckedContinuation { continuation in
            let query = HKSampleQuery(
                sampleType: HKWorkoutType.workoutType(),
                predicate: HKQuery.predicateForObject(with: id),
                limit: 1,
                sortDescriptors: nil
            ) { _, samples, _ in
                hop((samples as? [HKWorkout]) ?? [], to: continuation)
            }
            execute(query)
        }
        return found.first
    }

    /// Poll until the watch's sample has synced to this device, or the attempts run out.
    static func pollWorkout(uuid: String, attempts: Int) async -> HKWorkout? {
        let tries = max(attempts, 1)
        for attempt in 0..<tries {
            if let workout = await workout(uuid: uuid) { return workout }
            if attempt + 1 < tries {
                try? await Task.sleep(nanoseconds: 500_000_000)
            }
        }
        return nil
    }

    private static let routeGate = NSLock()
    /// GPS routes still waiting for the watch sample to appear in this device's Health store.
    private static var pendingRoutes: [String: [GeoPoint]] = [:]
    private static var flushingRoutes: Set<String> = []
    /// Ids already written to Health in this process. A file that is still on disk must not be attached again.
    private static var attachedRouteIDs: Set<String> = []
    private static let pendingRouteFolder = "health-route-pending"

    /// Remember a route whose Health sample is not on this device yet.
    /// The points are written to disk so a later launch can still attach them.
    /// Returns false when the points could not be stored.
    @discardableResult
    static func enqueueRouteAttach(uuid: String, route: [GeoPoint]) -> Bool {
        guard route.count >= 2, let id = pendingRouteFileID(uuid) else { return false }
        let persisted = persistPendingRoute(id: id, route: route)
        routeGate.lock()
        pendingRoutes[id] = route
        routeGate.unlock()
        Task { await flushPendingRoutes(attemptsEach: 40) }
        return persisted
    }

    /// Write any queued routes whose workouts are now visible. `attemptsEach` is per id.
    /// Each id is tried once per call so a sample that is still absent cannot spin.
    static func flushPendingRoutes(attemptsEach: Int = 1) async {
        mergePersistedRoutes()
        var tried: Set<String> = []
        while let next = takePendingRoute(skipping: tried) {
            tried.insert(next.id)
            let workout = await pollWorkout(uuid: next.id, attempts: attemptsEach)
            if let workout {
                do {
                    try await saveRoute(next.route, workout: workout)
                    // Delete the file before dropping the in-memory entry. A concurrent
                    // flush reloads any file whose id is no longer in memory.
                    if !deletePendingRouteFile(id: next.id) {
                        blankPendingRouteFile(id: next.id)
                    }
                    routeGate.lock()
                    pendingRoutes[next.id] = nil
                    attachedRouteIDs.insert(next.id)
                    routeGate.unlock()
                } catch {
                    // Keep the points. The next import tries again.
                }
            }
            routeGate.lock()
            flushingRoutes.remove(next.id)
            routeGate.unlock()
        }
    }

    private static func takePendingRoute(skipping tried: Set<String>) -> (id: String, route: [GeoPoint])? {
        routeGate.lock()
        defer { routeGate.unlock() }
        guard let id = pendingRoutes.keys.first(where: { !flushingRoutes.contains($0) && !tried.contains($0) }),
              let route = pendingRoutes[id] else { return nil }
        flushingRoutes.insert(id)
        return (id, route)
    }

    private static func pendingRouteFileID(_ raw: String) -> String? {
        guard let id = WorkoutDenylist.healthIdentity(raw),
              id.count >= 32,
              id.unicodeScalars.allSatisfy({ CharacterSet(charactersIn: "0123456789abcdef-").contains($0) }) else { return nil }
        return id
    }

    private static func pendingRouteDirectory() -> URL? {
        try? AppFiles.directory().appendingPathComponent(pendingRouteFolder, isDirectory: true)
    }

    private static func pendingRouteURL(id: String) -> URL? {
        guard let id = pendingRouteFileID(id), let folder = pendingRouteDirectory() else { return nil }
        return folder.appendingPathComponent("\(id).json")
    }

    private static func persistPendingRoute(id: String, route: [GeoPoint]) -> Bool {
        guard let url = pendingRouteURL(id: id) else { return false }
        do {
            try FileManager.default.createDirectory(
                at: url.deletingLastPathComponent(),
                withIntermediateDirectories: true
            )
            let encoder = JSONEncoder()
            encoder.dateEncodingStrategy = .iso8601
            let data = try encoder.encode(route)
            try data.write(to: url, options: .atomic)
            return true
        } catch {
            return false
        }
    }

    @discardableResult
    private static func deletePendingRouteFile(id: String) -> Bool {
        guard let url = pendingRouteURL(id: id) else { return false }
        do {
            try FileManager.default.removeItem(at: url)
            return true
        } catch {
            return false
        }
    }

    /// Leave an empty file when delete fails so the next load does not see a real route.
    private static func blankPendingRouteFile(id: String) {
        guard let url = pendingRouteURL(id: id) else { return }
        try? Data("[]".utf8).write(to: url, options: .atomic)
    }

    /// Pull routes queued by a previous launch into the in-memory map.
    private static func mergePersistedRoutes() {
        guard let folder = pendingRouteDirectory(),
              let files = try? FileManager.default.contentsOfDirectory(
                at: folder,
                includingPropertiesForKeys: nil
              ) else { return }
        let decoder = JSONDecoder()
        decoder.dateDecodingStrategy = .iso8601
        var loaded: [String: [GeoPoint]] = [:]
        for url in files where url.pathExtension == "json" {
            let id = url.deletingPathExtension().lastPathComponent
            guard pendingRouteFileID(id) == id,
                  let data = try? Data(contentsOf: url),
                  let route = try? decoder.decode([GeoPoint].self, from: data) else { continue }
            guard route.count >= 2 else {
                try? FileManager.default.removeItem(at: url)
                continue
            }
            loaded[id] = route
        }
        guard !loaded.isEmpty else { return }
        routeGate.lock()
        for (id, route) in loaded where pendingRoutes[id] == nil && !attachedRouteIDs.contains(id) {
            pendingRoutes[id] = route
        }
        routeGate.unlock()
    }

    static func saveRoute(_ route: [GeoPoint], workout: HKWorkout) async throws {
        let locations = route.map { point in
            CLLocation(
                coordinate: point.coordinate,
                altitude: point.altitude,
                horizontalAccuracy: 8,
                verticalAccuracy: 8,
                timestamp: point.timestamp ?? Date()
            )
        }
        let builder = HKWorkoutRouteBuilder(healthStore: store, device: nil)
        try await withCheckedThrowingContinuation { (continuation: CheckedContinuation<Void, Error>) in
            builder.insertRouteData(locations) { success, error in
                if let error {
                    continuation.resume(throwing: error)
                    return
                }
                guard success else {
                    continuation.resume(throwing: RecorderError.failed)
                    return
                }
                builder.finishRoute(with: workout, metadata: nil) { saved, error in
                    if let error {
                        continuation.resume(throwing: error)
                    } else if saved == nil {
                        continuation.resume(throwing: RecorderError.failed)
                    } else {
                        continuation.resume()
                    }
                }
            }
        }
    }

    /// Deletes Sky-authored Health workouts by UUID. Foreign samples are skipped
    /// (HealthKit only allows deleting objects this app saved).
    @discardableResult
    static func deleteOwnedWorkouts(uuids: [String]) async -> [String] {
        guard available, !uuids.isEmpty else { return [] }
        var removed: [String] = []
        for raw in uuids {
            guard let id = WorkoutDenylist.healthIdentity(raw),
                  let uuid = UUID(uuidString: id) else { continue }
            let lookup: Result<[HKWorkout], Error> = await withCheckedContinuation { continuation in
                let predicate = HKQuery.predicateForObject(with: uuid)
                let query = HKSampleQuery(
                    sampleType: HKWorkoutType.workoutType(),
                    predicate: predicate,
                    limit: 1,
                    sortDescriptors: nil
                ) { _, samples, error in
                    if let error {
                        hop(Result.failure(error), to: continuation)
                        return
                    }
                    hop(Result.success((samples as? [HKWorkout]) ?? []), to: continuation)
                }
                execute(query)
            }
            let samples: [HKWorkout]
            switch lookup {
            case .failure:
                // Query failed — do not pretend the workout was deleted.
                continue
            case .success(let found):
                samples = found
            }
            guard let workout = samples.first else {
                // Lookup succeeded with no sample — already gone from Health.
                removed.append(id)
                continue
            }
            guard isSkySource(workout) else { continue }
            do {
                try await store.delete(workout)
                removed.append(id)
            } catch {
                continue
            }
        }
        return removed
    }

    /// Lists every Apple Health workout, then builds full records only for the newest
    /// `refreshWindow` stored ones and up to `newBatchSize` that are not stored yet.
    /// Deleted workouts are skipped. Activity types outside the app list become `other`.
    /// A pass that returns `newBatchSize` unknown ids may have more history left.
    /// HealthKit ids that should be re-read even when they already sit in the log.
    /// Used to backfill a missing gym / indoor start pin on 力量 / 综合 rows.
    static func importWorkouts(
        known: Set<String>,
        denied: WorkoutDenylist,
        prioritize: Set<String> = []
    ) async throws -> [WorkoutRecord] {
        guard available else { return [] }
        let workouts: [HKWorkout] = try await withCheckedThrowingContinuation { continuation in
            let sort = NSSortDescriptor(key: HKSampleSortIdentifierStartDate, ascending: false)
            let query = HKSampleQuery(
                sampleType: HKWorkoutType.workoutType(),
                predicate: nil,
                limit: HKObjectQueryNoLimit,
                sortDescriptors: [sort]
            ) { _, samples, error in
                if let error {
                    hop(Result<[HKWorkout], Error>.failure(error), to: continuation)
                    return
                }
                hop(Result.success((samples as? [HKWorkout]) ?? []), to: continuation)
            }
            execute(query)
        }
        var records: [WorkoutRecord] = []
        var refreshed = 0
        var prioritized = 0
        var added = 0
        let knownIDs = Set(known.compactMap { WorkoutDenylist.healthIdentity($0) })
        let prioritizeIDs = Set(prioritize.compactMap { WorkoutDenylist.healthIdentity($0) })
        for workout in workouts {
            guard let id = WorkoutDenylist.healthIdentity(workout.uuid.uuidString) else { continue }
            if denied.containsHealthKitUUID(id) { continue }
            if knownIDs.contains(id) {
                if prioritizeIDs.contains(id) {
                    guard prioritized < refreshWindow else { continue }
                    prioritized += 1
                } else {
                    guard refreshed < refreshWindow else { continue }
                    refreshed += 1
                }
            } else {
                guard added < newBatchSize else { continue }
                added += 1
            }
            records.append(await record(from: workout, sport: SportKind.from(workout)))
        }
        return records
    }

    static func today() async -> DayHealth {
        guard available else { return DayHealth(heartRate: nil, sleepHours: nil, steps: nil) }
        async let heart = latestHeartRate()
        async let sleep = sleepHours()
        async let steps = stepCountToday()
        return await DayHealth(heartRate: heart, sleepHours: sleep, steps: steps)
    }

    /// HRV, resting heart rate, and average nightly sleep inside `[start, end)`.
    /// Missing types stay nil. Workout count and calories are never used as stand-ins.
    /// The series uses the same HealthKit samples, bucketed for the analysis period.
    static func recoverySnapshot(
        start: Date,
        end: Date,
        window: StatsWindow,
        anchor: Date,
        earliestWorkout: Date?,
        now: Date = Date(),
        calendar: Calendar = AnalysisPeriodCalendar.shanghai
    ) async -> AnalysisRecoveryHealth {
        guard available, end > start else { return .empty }
        async let hrv = averageQuantity(.heartRateVariabilitySDNN, unit: HKUnit.secondUnit(with: .milli), start: start, end: end)
        async let resting = averageQuantity(.restingHeartRate, unit: beatsPerMinute, start: start, end: end)
        async let sleep = averageNightlySleepHours(start: start, end: end)
        async let hrvSamples = quantitySamples(
            .heartRateVariabilitySDNN,
            unit: HKUnit.secondUnit(with: .milli),
            start: start,
            end: end
        )
        async let restingSamples = quantitySamples(.restingHeartRate, unit: beatsPerMinute, start: start, end: end)
        async let sleepSamples = asleepIntervals(start: start, end: end, overlapping: true)
        async let vo2Samples = quantitySamples(.vo2Max, unit: vo2Unit, start: start, end: end)
        let series = AnalysisDashboard.recoverySeries(
            hrv: await hrvSamples.map { ($0.start, $0.value) },
            restingHeartRate: await restingSamples.map { ($0.start, $0.value) },
            sleepSamples: await sleepSamples,
            vo2Max: await vo2Samples.map { ($0.start, $0.value) },
            window: window,
            anchor: anchor,
            earliestWorkout: earliestWorkout,
            now: now,
            calendar: calendar
        )
        return await AnalysisRecoveryHealth(
            hrvMilliseconds: hrv,
            restingHeartRate: resting,
            sleepHours: sleep,
            series: series
        )
    }

    /// Steps per minute from the workout's step count, divided by moving time.
    /// `HKWorkout.duration` excludes pauses and is the same value stored as `trainingDurationSeconds`.
    /// Elapsed wall-clock time is only the fallback when that duration was not recorded.
    /// A time-range step query is only the fallback when the workout did not store that statistic.
    /// watchOS 26.5 has no `HKQuantityTypeIdentifier.runningCadence` member, and Apple does not
    /// document that identifier, so both targets use step count.
    private static func cadenceStepsPerMinute(for workout: HKWorkout) async -> Double {
        let duration = CadenceMath.trainingDuration(
            moving: workout.duration,
            elapsed: workout.endDate.timeIntervalSince(workout.startDate)
        )
        if let steps = sum(workout, identifier: .stepCount, unit: .count()) {
            let normalized = CadenceMath.stepsPerMinute(steps: steps, duration: duration)
            if normalized > 0 { return normalized }
        }
        if let steps = await quantitySum(.stepCount, unit: .count(), start: workout.startDate, end: workout.endDate) {
            return CadenceMath.stepsPerMinute(steps: steps, duration: duration)
        }
        return 0
    }

    private static func quantitySum(
        _ identifier: HKQuantityTypeIdentifier,
        unit: HKUnit,
        start: Date,
        end: Date
    ) async -> Double? {
        guard let type = HKQuantityType.quantityType(forIdentifier: identifier) else { return nil }
        let predicate = HKQuery.predicateForSamples(withStart: start, end: end, options: [])
        return await withCheckedContinuation { continuation in
            let query = HKStatisticsQuery(
                quantityType: type,
                quantitySamplePredicate: predicate,
                options: .cumulativeSum
            ) { _, stats, _ in
                hop(stats?.sumQuantity()?.doubleValue(for: unit), to: continuation)
            }
            execute(query)
        }
    }

    private static func record(from workout: HKWorkout, sport: SportKind) async -> WorkoutRecord {
        // Prefer statistics. Some imported workouts leave statistics(for:) nil and only
        // fill the older totals, which would otherwise be stored as 0.
        // Heart rate has no workout-level total, so it stays on statistics.
        let distance = sum(workout, identifier: .distanceWalkingRunning, unit: .meter())
            ?? workout.totalDistance?.doubleValue(for: .meter())
            ?? 0
        let energy = sum(workout, identifier: .activeEnergyBurned, unit: .kilocalorie())
            ?? workout.totalEnergyBurned?.doubleValue(for: .kilocalorie())
            ?? 0
        let heart = average(workout, identifier: .heartRate, unit: beatsPerMinute) ?? 0
        var climb = 0.0
        if let quantity = workout.metadata?[HKMetadataKeyElevationAscended] as? HKQuantity {
            climb = quantity.doubleValue(for: .meter())
        }
        let windowStart = workout.startDate
        let windowEnd = workout.endDate
        async let routeTask = routePoints(for: workout)
        async let cadenceTask = cadenceStepsPerMinute(for: workout)
        async let heartSamples = quantitySamples(.heartRate, unit: beatsPerMinute, start: windowStart, end: windowEnd)
        async let stepSamples = quantitySamples(.stepCount, unit: .count(), start: windowStart, end: windowEnd)
        async let strideSamples = quantitySamples(.runningStrideLength, unit: .meter(), start: windowStart, end: windowEnd)
        async let powerSamples = quantitySamples(.runningPower, unit: .watt(), start: windowStart, end: windowEnd)
        async let contactSamples = quantitySamples(.runningGroundContactTime, unit: .second(), start: windowStart, end: windowEnd)
        async let oscillationSamples = quantitySamples(.runningVerticalOscillation, unit: .meter(), start: windowStart, end: windowEnd)
        async let linkedDistance = distanceSamples(for: workout)
        async let recoveryTask = aerobicRecoveryHeartRate(endingAt: windowEnd)
        async let recoverySeriesTask = quantitySamples(
            .heartRate,
            unit: beatsPerMinute,
            start: windowEnd,
            end: windowEnd.addingTimeInterval(HealthSeries.Recovery.window)
        )
        async let vo2Task = vo2Max(atOrBefore: windowEnd)

        let route = await routeTask
        let stepCadence = await cadenceTask
        let heartRate = HealthSeries.instantaneous(await heartSamples, workoutStart: windowStart, workoutEnd: windowEnd)
        let heartRateRecovery = HealthSeries.Recovery.series(
            during: heartRate,
            after: await recoverySeriesTask,
            workoutEnd: windowEnd,
            elapsed: windowEnd.timeIntervalSince(windowStart)
        )
        let cadenceSeries = HealthSeries.cadence(stepSamples: await stepSamples, workoutStart: windowStart, workoutEnd: windowEnd)
        let stride = HealthSeries.instantaneous(await strideSamples, workoutStart: windowStart, workoutEnd: windowEnd)
        let power = HealthSeries.instantaneous(await powerSamples, workoutStart: windowStart, workoutEnd: windowEnd)
        let groundContact = HealthSeries.groundContactMilliseconds(await contactSamples, workoutStart: windowStart, workoutEnd: windowEnd)
        let verticalOscillation = HealthSeries.verticalOscillationMillimeters(
            await oscillationSamples,
            workoutStart: windowStart,
            workoutEnd: windowEnd
        )
        let moving = workout.duration
        let training = moving.isFinite && moving > 0 ? moving : 0
        let pauses = pauseIntervals(for: workout)
        let laps = lapMarks(for: workout)
        let track = HealthSeries.track(
            route: route,
            distanceSamples: await linkedDistance,
            workoutStart: windowStart,
            workoutEnd: windowEnd,
            referenceDistanceMeters: distance,
            heartRate: heartRate,
            cadence: cadenceSeries,
            trainingDuration: training,
            pauses: pauses,
            laps: laps
        )
        return WorkoutRecord(
            id: UUID(),
            sport: sport,
            start: windowStart,
            end: windowEnd,
            distanceMeters: distance,
            energyKilocalories: energy,
            averageHeartRate: TrainingSeriesMath.displayAverage(stored: heart, points: heartRate),
            averageCadence: stepCadence,
            elevationGainMeters: climb,
            route: route,
            splits: track.splits,
            heartRate: heartRate,
            cadenceSeries: cadenceSeries,
            paceSeries: track.pace,
            stride: stride,
            elevation: track.elevation,
            groundContact: groundContact,
            power: power,
            verticalOscillation: verticalOscillation,
            origin: .apple,
            healthKitUUID: WorkoutDenylist.healthIdentity(workout.uuid.uuidString),
            trainingDurationSeconds: training,
            conditions: nil,
            startPlace: nil,
            distanceProgress: track.distanceProgress,
            pauseIntervals: track.pauseIntervals,
            lapMarks: laps,
            aerobicRecoveryHeartRate: await recoveryTask,
            vo2Max: await vo2Task,
            heartRateRecovery: heartRateRecovery
        )
    }

    /// Absolute heart rate ~60s after the workout ends. Prefers a live sample in
    /// that window; falls back to end HR minus Apple’s one-minute recovery delta.
    private static func aerobicRecoveryHeartRate(endingAt end: Date) async -> Double {
        let windowStart = end
        let windowEnd = end.addingTimeInterval(90)
        let samples = await quantitySamples(.heartRate, unit: beatsPerMinute, start: windowStart, end: windowEnd)
        let target = end.addingTimeInterval(60)
        if let closest = samples.min(by: {
            abs($0.end.timeIntervalSince(target)) < abs($1.end.timeIntervalSince(target))
        }), closest.value.isFinite, closest.value > 0 {
            return closest.value
        }
        if let delta = await latestHeartRateRecoveryOneMinute(endingNear: end) {
            let endSamples = await quantitySamples(
                .heartRate,
                unit: beatsPerMinute,
                start: end.addingTimeInterval(-30),
                end: end.addingTimeInterval(5)
            )
            if let endHeart = endSamples.last(where: { $0.value > 0 }) {
                let recovered = endHeart.value - delta
                if recovered.isFinite, recovered > 0 { return recovered }
            }
        }
        return 0
    }

    private static func latestHeartRateRecoveryOneMinute(endingNear end: Date) async -> Double? {
        guard let type = HKQuantityType.quantityType(forIdentifier: .heartRateRecoveryOneMinute) else {
            return nil
        }
        let predicate = HKQuery.predicateForSamples(
            withStart: end.addingTimeInterval(-30),
            end: end.addingTimeInterval(120),
            options: []
        )
        let sort = NSSortDescriptor(key: HKSampleSortIdentifierEndDate, ascending: false)
        return await withCheckedContinuation { continuation in
            let query = HKSampleQuery(
                sampleType: type,
                predicate: predicate,
                limit: 1,
                sortDescriptors: [sort]
            ) { _, samples, _ in
                let sample = samples?.first as? HKQuantitySample
                hop(sample?.quantity.doubleValue(for: beatsPerMinute), to: continuation)
            }
            execute(query)
        }
    }

    /// Newest VO2 Max sample at or before the workout ended.
    private static func vo2Max(atOrBefore end: Date) async -> Double {
        guard let type = HKQuantityType.quantityType(forIdentifier: .vo2Max) else { return 0 }
        let unit = vo2Unit
        let predicate = HKQuery.predicateForSamples(
            withStart: nil,
            end: end.addingTimeInterval(1),
            options: .strictEndDate
        )
        let sort = NSSortDescriptor(key: HKSampleSortIdentifierStartDate, ascending: false)
        return await withCheckedContinuation { continuation in
            let query = HKSampleQuery(
                sampleType: type,
                predicate: predicate,
                limit: 1,
                sortDescriptors: [sort]
            ) { _, samples, _ in
                let sample = samples?.first as? HKQuantitySample
                let value = sample?.quantity.doubleValue(for: unit) ?? 0
                hop(value.isFinite && value > 0 ? value : 0, to: continuation)
            }
            execute(query)
        }
    }

    /// Distance samples that belong to the workout. A time-range query is the fallback
    /// when HealthKit did not link the samples to the workout object.
    private static func distanceSamples(for workout: HKWorkout) async -> [HealthQuantitySample] {
        let linked = await quantitySamples(
            .distanceWalkingRunning,
            unit: .meter(),
            predicate: HKQuery.predicateForObjects(from: workout)
        )
        if linked.contains(where: { $0.value.isFinite && $0.value > 0 }) {
            return linked
        }
        return await quantitySamples(
            .distanceWalkingRunning,
            unit: .meter(),
            start: workout.startDate,
            end: workout.endDate
        )
    }

    /// Manual pauses and motion pauses. Resume closes the open mark.
    /// An event that already has a duration is a finished pause on its own.
    private static func pauseIntervals(for workout: HKWorkout) -> [WorkoutPause] {
        let origin = workout.startDate
        let elapsed = workout.endDate.timeIntervalSince(origin)
        let marks = (workout.workoutEvents ?? []).compactMap { event -> WorkoutPause.Mark? in
            let second = event.dateInterval.start.timeIntervalSince(origin)
            let duration = event.dateInterval.duration
            switch event.type {
            case .pause, .motionPaused:
                return WorkoutPause.Mark(second: second, isResume: false, duration: duration)
            case .resume, .motionResumed:
                return WorkoutPause.Mark(second: second, isResume: true, duration: 0)
            default:
                return nil
            }
        }
        return WorkoutPause.intervals(from: marks, elapsed: elapsed)
    }

    /// Lap events mark the kilometer boundaries when each lap is about 1 km.
    /// Segment events are the same kind of mark on newer watches, and are used
    /// only when the workout recorded no laps. The end of the event is the boundary.
    private static func lapMarks(for workout: HKWorkout) -> [WorkoutLapMark] {
        let origin = workout.startDate
        let events = workout.workoutEvents ?? []
        let laps = events.filter { $0.type == .lap }
        let chosen = laps.isEmpty ? events.filter { $0.type == .segment } : laps
        return chosen.compactMap { event in
            let second = event.dateInterval.end.timeIntervalSince(origin)
            guard second.isFinite, second > 0 else { return nil }
            var meters = 0.0
            if let quantity = event.metadata?[HKMetadataKeyLapLength] as? HKQuantity {
                let value = quantity.doubleValue(for: .meter())
                if value.isFinite, value > 0 { meters = value }
            }
            return WorkoutLapMark(second: second, distanceMeters: meters)
        }
    }

    /// Samples that start inside the workout. A failed query returns none.
    private static func quantitySamples(
        _ identifier: HKQuantityTypeIdentifier,
        unit: HKUnit,
        start: Date,
        end: Date
    ) async -> [HealthQuantitySample] {
        let predicate = HKQuery.predicateForSamples(withStart: start, end: end, options: .strictStartDate)
        return await quantitySamples(identifier, unit: unit, predicate: predicate)
    }

    private static func quantitySamples(
        _ identifier: HKQuantityTypeIdentifier,
        unit: HKUnit,
        predicate: NSPredicate
    ) async -> [HealthQuantitySample] {
        guard let type = HKQuantityType.quantityType(forIdentifier: identifier) else { return [] }
        return await withCheckedContinuation { continuation in
            let sort = NSSortDescriptor(key: HKSampleSortIdentifierStartDate, ascending: true)
            let query = HKSampleQuery(
                sampleType: type,
                predicate: predicate,
                limit: HKObjectQueryNoLimit,
                sortDescriptors: [sort]
            ) { _, samples, _ in
                let raw = samples as? [HKQuantitySample] ?? []
                // Leave HealthKit's callback queue before mapping or resuming.
                // Resuming inline continues the import on that queue, and the next
                // query can then deadlock waiting for the same queue.
                callbackHop.async {
                    let mapped = raw.compactMap { sample -> HealthQuantitySample? in
                        let value = sample.quantity.doubleValue(for: unit)
                        guard value.isFinite else { return nil }
                        return HealthQuantitySample(start: sample.startDate, end: sample.endDate, value: value)
                    }
                    continuation.resume(returning: mapped)
                }
            }
            execute(query)
        }
    }

    private static func sum(_ workout: HKWorkout, identifier: HKQuantityTypeIdentifier, unit: HKUnit) -> Double? {
        guard let type = HKQuantityType.quantityType(forIdentifier: identifier) else { return nil }
        return workout.statistics(for: type)?.sumQuantity()?.doubleValue(for: unit)
    }

    private static func average(_ workout: HKWorkout, identifier: HKQuantityTypeIdentifier, unit: HKUnit) -> Double? {
        guard let type = HKQuantityType.quantityType(forIdentifier: identifier) else { return nil }
        return workout.statistics(for: type)?.averageQuantity()?.doubleValue(for: unit)
    }

    private static func routePoints(for workout: HKWorkout) async -> [GeoPoint] {
        let linked = await routePoints(predicate: HKQuery.predicateForObjects(from: workout))
        if !linked.isEmpty { return linked }
        // Unlinked series: only for sports that need a gym / indoor start pin.
        // A loose time window must not steal a neighboring outdoor run's polyline.
        let sport = SportKind.from(workout)
        guard sport.listUsesStartLocationMap || !sport.usesOutdoorLocation else {
            return []
        }
        // Prefer this workout's metadata pin over any overlapping time-window sample.
        if let pin = metadataStartPin(for: workout) {
            return [pin]
        }
        // Fitness often stamps the gym route a few seconds before `startDate`.
        // A short pad recovers that pin; a long outdoor track in the same window
        // is rejected below so a neighbor run cannot become the gym map.
        let pad: TimeInterval = 120
        let timed = await routePoints(
            predicate: HKQuery.predicateForSamples(
                withStart: workout.startDate.addingTimeInterval(-pad),
                end: workout.endDate.addingTimeInterval(pad),
                options: []
            ),
            sortAscending: true
        )
        return gymStartPin(from: timed)
    }

    /// First point of a short / stationary sample. Rejects a long outdoor track
    /// that only overlaps the indoor clock.
    private static func gymStartPin(from points: [GeoPoint]) -> [GeoPoint] {
        guard let first = points.first.flatMap({
            GeoPoint.valid(
                latitude: $0.latitude,
                longitude: $0.longitude,
                altitude: $0.altitude,
                timestamp: $0.timestamp
            )
        }) else { return [] }
        guard points.count >= 2 else { return [first] }
        let path = RouteStats.distance(points)
        let diameter = TrackNoise.footprintDiameter(points)
        // A real outdoor run is long. Keep a scribble or a short walk to the rack.
        // Also keep a compact footprint under 120 m even when the scribbled path
        // is noisy — Fitness sometimes stamps a dense indoor nest.
        if path <= 200 || (path < 400 && diameter <= 80) || diameter <= 120 {
            return [first]
        }
        return []
    }

    private static func routePoints(
        predicate: NSPredicate,
        sortAscending: Bool? = nil
    ) async -> [GeoPoint] {
        await withCheckedContinuation { continuation in
            let once = ResumeOnce()
            let bag = PointBag()
            let sort: [NSSortDescriptor]? = sortAscending.map {
                [NSSortDescriptor(key: HKSampleSortIdentifierStartDate, ascending: $0)]
            }
            let query = HKSampleQuery(
                sampleType: HKSeriesType.workoutRoute(),
                predicate: predicate,
                limit: 1,
                sortDescriptors: sort
            ) { _, samples, _ in
                guard let route = samples?.first as? HKWorkoutRoute else {
                    once.resume { hop([GeoPoint](), to: continuation) }
                    return
                }
                let routeQuery = HKWorkoutRouteQuery(route: route) { _, locations, done, error in
                    if let locations {
                        bag.append(locations)
                    }
                    if done || error != nil {
                        let snapshot = bag.snapshot()
                        once.resume { hop(snapshot, to: continuation) }
                    }
                }
                // Not `store.execute` here. This handler is on HealthKit's serial
                // callback queue; starting the route query before the handler
                // returns deadlocks that queue, so the import never reaches merge.
                execute(routeQuery)
            }
            execute(query)
        }
    }

    /// Single gym / indoor pin when there is no route series.
    /// Fitness shows this for strength and mixed training; HealthKit may still
    /// carry a `CLLocation` under a public or private metadata key.
    private static func metadataStartPin(for workout: HKWorkout) -> GeoPoint? {
        guard let metadata = workout.metadata, !metadata.isEmpty else { return nil }
        for key in self.startPinMetadataKeys {
            if let point = geoPoint(from: metadata[key]) { return point }
        }
        for (key, value) in metadata {
            // Skip keys already tried. Still scan the rest for a buried CLLocation.
            if self.startPinMetadataKeys.contains(key) { continue }
            if let point = geoPoint(from: value) { return point }
        }
        return nil
    }

    private static let startPinMetadataKeys: [String] = [
        "HKMetadataKeyWorkoutLocation",
        "HKWorkoutLocation",
        "_HKPrivateMetadataKeyWorkoutLocation",
        "WorkoutLocation",
        SportKind.startLocationMetadataKey
    ]

    private static func geoPoint(from value: Any?) -> GeoPoint? {
        guard let value else { return nil }
        if let location = value as? CLLocation {
            return GeoPoint.valid(
                latitude: location.coordinate.latitude,
                longitude: location.coordinate.longitude,
                altitude: location.altitude,
                timestamp: location.timestamp
            )
        }
        if let point = value as? GeoPoint {
            return GeoPoint.valid(
                latitude: point.latitude,
                longitude: point.longitude,
                altitude: point.altitude,
                timestamp: point.timestamp
            )
        }
        if let text = value as? String {
            return geoPoint(fromCSV: text)
        }
        if let data = value as? Data {
            // Fitness / HealthKit sometimes archives CLLocation as NSData.
            if let location = try? NSKeyedUnarchiver.unarchivedObject(
                ofClass: CLLocation.self,
                from: data
            ) {
                return geoPoint(from: location)
            }
        }
        if let dictionary = value as? [String: Any] {
            let latitude = doubleValue(dictionary["latitude"] ?? dictionary["lat"])
            let longitude = doubleValue(dictionary["longitude"] ?? dictionary["lon"] ?? dictionary["lng"])
            guard let latitude, let longitude else { return nil }
            let altitude = doubleValue(dictionary["altitude"] ?? dictionary["alt"]) ?? 0
            return GeoPoint.valid(
                latitude: latitude,
                longitude: longitude,
                altitude: altitude,
                timestamp: nil
            )
        }
        return nil
    }

    /// Parses `lat,lon` or `lat,lon,alt` written by `healthKitFinishMetadata(startPin:)`.
    private static func geoPoint(fromCSV text: String) -> GeoPoint? {
        let parts = text.split(separator: ",").map {
            $0.trimmingCharacters(in: .whitespacesAndNewlines)
        }
        guard parts.count >= 2,
              let latitude = Double(parts[0]),
              let longitude = Double(parts[1]) else {
            return nil
        }
        let altitude = parts.count >= 3 ? Double(parts[2]) ?? 0 : 0
        return GeoPoint.valid(
            latitude: latitude,
            longitude: longitude,
            altitude: altitude,
            timestamp: nil
        )
    }

    private static func doubleValue(_ value: Any?) -> Double? {
        if let value = value as? Double, value.isFinite { return value }
        if let value = value as? Float, value.isFinite { return Double(value) }
        if let value = value as? NSNumber { return value.doubleValue }
        if let value = value as? String, let parsed = Double(value), parsed.isFinite { return parsed }
        return nil
    }

    /// HealthKit callbacks stay on HealthKit's queue. Resume and `execute` hop
    /// off it so a handler cannot run the rest of the import inline, and so a
    /// nested route query is not started on the queue that is still in the handler.
    private static let callbackHop = DispatchQueue(label: "sky.health.callback", qos: .userInitiated)

    private static func execute(_ query: HKQuery) {
        callbackHop.async {
            store.execute(query)
        }
    }

    private static func hop<T>(
        _ value: T,
        to continuation: CheckedContinuation<T, Never>
    ) {
        callbackHop.async {
            continuation.resume(returning: value)
        }
    }

    private static func hop<T>(
        _ result: Result<T, Error>,
        to continuation: CheckedContinuation<T, Error>
    ) {
        callbackHop.async {
            continuation.resume(with: result)
        }
    }

    private static func latestHeartRate() async -> Double? {
        guard let type = HKQuantityType.quantityType(forIdentifier: .heartRate) else { return nil }
        let unit = HKUnit.count().unitDivided(by: .minute())
        return await withCheckedContinuation { continuation in
            let sort = NSSortDescriptor(key: HKSampleSortIdentifierStartDate, ascending: false)
            let query = HKSampleQuery(sampleType: type, predicate: nil, limit: 1, sortDescriptors: [sort]) { _, samples, _ in
                let sample = samples?.first as? HKQuantitySample
                continuation.resume(returning: sample?.quantity.doubleValue(for: unit))
            }
            store.execute(query)
        }
    }

    /// Live workout. Streams heart-rate samples stamped at or after `start`.
    /// Used when the phone builder has no sensor of its own but the watch (or a
    /// Bluetooth strap) is writing into HealthKit during this session.
    final class LiveHeartProbe {
        var onHeart: ((Double) -> Void)?
        private var query: HKAnchoredObjectQuery?
        private let unit = HKUnit.count().unitDivided(by: .minute())
        /// Drop samples that finished before the workout began.
        private var workoutStart = Date.distantPast

        func start(from start: Date) {
            stop()
            guard AppleHealth.available else { return }
            guard let type = HKQuantityType.quantityType(forIdentifier: .heartRate) else { return }
            workoutStart = start
            // Default overlap (not `.strictStartDate`): optical HR samples often
            // start a few seconds before the workout clock and would otherwise
            // be filtered out for the first long stretch of the session.
            let predicate = HKQuery.predicateForSamples(withStart: start, end: nil)
            let query = HKAnchoredObjectQuery(
                type: type,
                predicate: predicate,
                anchor: nil,
                limit: HKObjectQueryNoLimit
            ) { [weak self] _, samples, _, _, _ in
                self?.emit(samples)
            }
            query.updateHandler = { [weak self] _, samples, _, _, _ in
                self?.emit(samples)
            }
            self.query = query
            AppleHealth.store.execute(query)
        }

        func stop() {
            if let query {
                AppleHealth.store.stop(query)
            }
            query = nil
            workoutStart = .distantPast
        }

        private func emit(_ samples: [HKSample]?) {
            guard let samples = samples as? [HKQuantitySample] else { return }
            let start = workoutStart
            let fresh = samples.filter { $0.endDate >= start }
            guard let latest = fresh.max(by: { $0.endDate < $1.endDate }) else { return }
            let bpm = latest.quantity.doubleValue(for: unit)
            guard bpm.isFinite, bpm > 0 else { return }
            let handler = onHeart
            DispatchQueue.main.async {
                handler?(bpm)
            }
        }
    }

    private static func stepCountToday() async -> Int? {
        guard let type = HKQuantityType.quantityType(forIdentifier: .stepCount) else { return nil }
        let start = Calendar.current.startOfDay(for: Date())
        let predicate = HKQuery.predicateForSamples(withStart: start, end: Date(), options: .strictStartDate)
        return await withCheckedContinuation { continuation in
            let query = HKStatisticsQuery(quantityType: type, quantitySamplePredicate: predicate, options: .cumulativeSum) { _, stats, _ in
                let steps = stats?.sumQuantity()?.doubleValue(for: .count())
                continuation.resume(returning: steps.map { Int($0.rounded()) })
            }
            store.execute(query)
        }
    }

    private static func sleepHours() async -> Double? {
        await sleepHours(start: Date().addingTimeInterval(-36 * 60 * 60), end: Date())
    }

    private static func sleepHours(start: Date, end: Date) async -> Double? {
        let samples = await asleepIntervals(start: start, end: end, overlapping: false)
        let seconds = samples.reduce(0.0) { partial, sample in
            let overlapStart = max(sample.start, start)
            let overlapEnd = min(sample.end, end)
            return partial + max(0, overlapEnd.timeIntervalSince(overlapStart))
        }
        return seconds > 0 ? seconds / 3600 : nil
    }

    /// Overlapping nights are kept, then clipped. The result is the average
    /// night in the period, not the sum of every night.
    private static func averageNightlySleepHours(start: Date, end: Date) async -> Double? {
        let samples = await asleepIntervals(start: start, end: end, overlapping: true)
        return AnalysisDashboard.averageSleepHours(samples: samples, start: start, end: end)
    }

    private static func asleepIntervals(
        start: Date,
        end: Date,
        overlapping: Bool
    ) async -> [(start: Date, end: Date)] {
        guard let type = HKObjectType.categoryType(forIdentifier: .sleepAnalysis) else { return [] }
        // Empty options match a sample that overlaps the range. `.strictStartDate`
        // drops a night that began before the period and ended inside it.
        let options: HKQueryOptions = overlapping ? [] : .strictStartDate
        let predicate = HKQuery.predicateForSamples(withStart: start, end: end, options: options)
        return await withCheckedContinuation { continuation in
            let query = HKSampleQuery(sampleType: type, predicate: predicate, limit: HKObjectQueryNoLimit, sortDescriptors: nil) { _, samples, _ in
                let asleep: Set<Int> = [
                    HKCategoryValueSleepAnalysis.asleepUnspecified.rawValue,
                    HKCategoryValueSleepAnalysis.asleepCore.rawValue,
                    HKCategoryValueSleepAnalysis.asleepDeep.rawValue,
                    HKCategoryValueSleepAnalysis.asleepREM.rawValue,
                    1 // older asleep samples
                ]
                let intervals = (samples as? [HKCategorySample] ?? []).compactMap { sample -> (start: Date, end: Date)? in
                    guard asleep.contains(sample.value) else { return nil }
                    return (sample.startDate, sample.endDate)
                }
                continuation.resume(returning: intervals)
            }
            store.execute(query)
        }
    }

    private static func averageQuantity(
        _ identifier: HKQuantityTypeIdentifier,
        unit: HKUnit,
        start: Date,
        end: Date
    ) async -> Double? {
        guard let type = HKQuantityType.quantityType(forIdentifier: identifier) else { return nil }
        let predicate = HKQuery.predicateForSamples(withStart: start, end: end, options: .strictStartDate)
        return await withCheckedContinuation { continuation in
            let query = HKStatisticsQuery(
                quantityType: type,
                quantitySamplePredicate: predicate,
                options: .discreteAverage
            ) { _, stats, _ in
                let value = stats?.averageQuantity()?.doubleValue(for: unit)
                if let value, value.isFinite, value > 0 {
                    continuation.resume(returning: value)
                } else {
                    continuation.resume(returning: nil)
                }
            }
            store.execute(query)
        }
    }

    /// One resting heart rate per calendar day over the last `days` days, beats per minute.
    /// A day with several samples keeps the latest. Empty when HealthKit has none.
    /// `HeartRateAnchorMath.computeResting` takes the median and the 35–100 bpm gate.
    static func recentRestingHeartRates(days: Int) async -> [Double] {
        guard days > 0, available else { return [] }
        let end = Date()
        guard let start = Calendar.current.date(byAdding: .day, value: -days, to: end) else { return [] }
        let predicate = HKQuery.predicateForSamples(withStart: start, end: end, options: .strictStartDate)
        let samples = await quantitySamples(.restingHeartRate, unit: beatsPerMinute, predicate: predicate)
        var latest: [Date: (end: Date, value: Double)] = [:]
        let calendar = Calendar.current
        for sample in samples {
            guard sample.value.isFinite, sample.value > 0 else { continue }
            let day = calendar.startOfDay(for: sample.start)
            if let existing = latest[day], existing.end > sample.end { continue }
            latest[day] = (sample.end, sample.value)
        }
        return latest.keys.sorted().compactMap { latest[$0]?.value }
    }

    /// Heart-rate samples for the overnight resting fallback (last `days` days).
    /// Prefers samples that fall inside HealthKit asleep sleep-analysis windows;
    /// if those are empty, uses local calendar 00:00–05:00. Callers pass the
    /// result to `HeartRateAnchorMath.computeRestingFromNight`.
    static func recentNightHeartRates(days: Int) async -> [Double] {
        guard days > 0, available else { return [] }
        let sleep = await heartRatesDuringSleep(days: days)
        if !sleep.isEmpty { return sleep }
        return await heartRatesDuringLocalNight(days: days)
    }

    private static func heartRatesDuringSleep(days: Int) async -> [Double] {
        guard let type = HKObjectType.categoryType(forIdentifier: .sleepAnalysis) else { return [] }
        let end = Date()
        guard let start = Calendar.current.date(byAdding: .day, value: -days, to: end) else { return [] }
        let asleep: Set<Int> = [
            HKCategoryValueSleepAnalysis.asleepUnspecified.rawValue,
            HKCategoryValueSleepAnalysis.asleepCore.rawValue,
            HKCategoryValueSleepAnalysis.asleepDeep.rawValue,
            HKCategoryValueSleepAnalysis.asleepREM.rawValue,
            1
        ]
        let intervals: [(start: Date, end: Date)] = await withCheckedContinuation { continuation in
            let predicate = HKQuery.predicateForSamples(withStart: start, end: end, options: .strictStartDate)
            let query = HKSampleQuery(
                sampleType: type,
                predicate: predicate,
                limit: HKObjectQueryNoLimit,
                sortDescriptors: nil
            ) { _, samples, _ in
                let mapped = (samples as? [HKCategorySample] ?? []).compactMap { sample -> (Date, Date)? in
                    guard asleep.contains(sample.value) else { return nil }
                    return (sample.startDate, sample.endDate)
                }
                continuation.resume(returning: mapped)
            }
            store.execute(query)
        }
        let merged = HeartRateAnchorMath.mergeTimeIntervals(intervals)
        guard !merged.isEmpty else { return [] }
        // One wide query, then keep samples that fall in the union. UUID dedupe
        // so overlapping sources cannot count the same beat twice.
        let rangeStart = merged.map(\.start).min() ?? start
        let rangeEnd = merged.map(\.end).max() ?? end
        return await heartRates(
            start: rangeStart,
            end: rangeEnd,
            matching: merged
        )
    }

    /// Heart-rate bpm values in `[start, end)` that also fall inside `matching`.
    /// Dedupes by HealthKit sample UUID (falls back to start+value if UUID missing).
    private static func heartRates(
        start: Date,
        end: Date,
        matching intervals: [(start: Date, end: Date)]
    ) async -> [Double] {
        guard let type = HKQuantityType.quantityType(forIdentifier: .heartRate) else { return [] }
        let unit = beatsPerMinute
        let predicate = HKQuery.predicateForSamples(withStart: start, end: end, options: .strictStartDate)
        return await withCheckedContinuation { continuation in
            let sort = NSSortDescriptor(key: HKSampleSortIdentifierStartDate, ascending: true)
            let query = HKSampleQuery(
                sampleType: type,
                predicate: predicate,
                limit: HKObjectQueryNoLimit,
                sortDescriptors: [sort]
            ) { _, samples, _ in
                callbackHop.async {
                    var seen = Set<String>()
                    var values: [Double] = []
                    for sample in samples as? [HKQuantitySample] ?? [] {
                        let bpm = sample.quantity.doubleValue(for: unit)
                        guard bpm.isFinite, bpm > 0 else { continue }
                        guard HeartRateAnchorMath.instant(sample.startDate, isInside: intervals) else {
                            continue
                        }
                        let key = sample.uuid.uuidString
                        guard seen.insert(key).inserted else { continue }
                        values.append(bpm)
                    }
                    continuation.resume(returning: values)
                }
            }
            execute(query)
        }
    }

    private static func heartRatesDuringLocalNight(days: Int) async -> [Double] {
        let calendar = Calendar.current
        let today = calendar.startOfDay(for: Date())
        var values: [Double] = []
        for offset in 0..<days {
            guard let day = calendar.date(byAdding: .day, value: -offset, to: today),
                  let windowStart = calendar.date(bySettingHour: 0, minute: 0, second: 0, of: day),
                  let windowEnd = calendar.date(bySettingHour: 5, minute: 0, second: 0, of: day)
            else { continue }
            let samples = await quantitySamples(
                .heartRate,
                unit: beatsPerMinute,
                start: windowStart,
                end: windowEnd
            )
            values.append(contentsOf: samples.map(\.value).filter { $0.isFinite && $0 > 0 })
        }
        return values
    }

    private static var shareTypes: Set<HKSampleType> {
        // save(route:) writes an HKWorkoutRoute, so share permission has to include the series type.
        var types: Set<HKSampleType> = [HKObjectType.workoutType(), HKSeriesType.workoutRoute()]
        for identifier in [HKQuantityTypeIdentifier.heartRate, .activeEnergyBurned, .distanceWalkingRunning, .stepCount] {
            if let type = HKQuantityType.quantityType(forIdentifier: identifier) {
                types.insert(type)
            }
        }
        return types
    }

    private static var readTypes: Set<HKObjectType> {
        var types: Set<HKObjectType> = [HKObjectType.workoutType(), HKSeriesType.workoutRoute()]
        let quantities: [HKQuantityTypeIdentifier] = [
            .heartRate, .restingHeartRate, .heartRateVariabilitySDNN, .activeEnergyBurned, .distanceWalkingRunning, .stepCount,
            .runningPower, .runningStrideLength, .runningGroundContactTime,
            .runningVerticalOscillation, .flightsClimbed,
            .vo2Max, .heartRateRecoveryOneMinute
        ]
        for identifier in quantities {
            if let type = HKQuantityType.quantityType(forIdentifier: identifier) {
                types.insert(type)
            }
        }
        if let sleep = HKObjectType.categoryType(forIdentifier: .sleepAnalysis) {
            types.insert(sleep)
        }
        return types
    }
}

extension SportKind {
    var hkActivity: HKWorkoutActivityType {
        switch self {
        case .outdoorRunning, .indoorRunning: return .running
        case .trailRunning: return .running
        case .outdoorWalking: return .walking
        case .hiking: return .hiking
        case .functionalStrength: return .functionalStrengthTraining
        case .hiit: return .highIntensityIntervalTraining
        case .other: return .other
        }
    }

    var hkLocationType: HKWorkoutSessionLocationType {
        usesOutdoorLocation ? .outdoor : .indoor
    }

    /// Maps a HealthKit workout, including indoor vs outdoor running metadata.
    static func from(_ workout: HKWorkout) -> SportKind {
        switch workout.workoutActivityType {
        case .running:
            if isTrailRun(workout) { return .trailRunning }
            return isIndoor(workout) ? .indoorRunning : .outdoorRunning
        case .walking:
            // Indoor walks stay `other` until the app has a dedicated indoor walking type.
            return isIndoor(workout) ? .other : .outdoorWalking
        case .hiking:
            return .hiking
        case .functionalStrengthTraining, .traditionalStrengthTraining:
            return .functionalStrength
        case .highIntensityIntervalTraining:
            return .hiit
        default:
            return .other
        }
    }

    /// Activity type alone. Running without location metadata is outdoor.
    static func from(_ type: HKWorkoutActivityType) -> SportKind {
        switch type {
        case .running: return .outdoorRunning
        case .walking: return .outdoorWalking
        case .hiking: return .hiking
        case .functionalStrengthTraining, .traditionalStrengthTraining: return .functionalStrength
        case .highIntensityIntervalTraining: return .hiit
        default: return .other
        }
    }

    /// Configuration from a mirrored or phone-started session.
    static func from(_ configuration: HKWorkoutConfiguration) -> SportKind {
        if configuration.activityType == .running {
            return configuration.locationType == .indoor ? .indoorRunning : .outdoorRunning
        }
        if configuration.activityType == .walking {
            return configuration.locationType == .indoor ? .other : .outdoorWalking
        }
        return from(configuration.activityType)
    }

    /// HealthKit has no trail-run activity type. A trail run is saved as `.running`
    /// and tagged with this key so the app can tell it from an outdoor run.
    static let trailRunMetadataKey = "SkyWandererTrailRun"
    /// Set when an outdoor session forced `HKMetadataKeyIndoorWorkout` on so a
    /// routeless row still draws the app icon. Import treats this as outdoors.
    /// Stored as true — a false custom flag can be dropped and would look indoor.
    static let outdoorGlyphMetadataKey = "SkyWandererOutdoor"
    /// Lat/lon dictionary for the list start-pin when a session has no polyline.
    /// Written beside the indoor/outdoor flags so a later import can rebuild the map.
    static let startLocationMetadataKey = "SkyWandererStartLocation"

    /// Metadata stamped before collection, before the route is known.
    /// A later finish stamp overwrites this with the real route flag.
    var healthKitFinishMetadata: [String: Any] {
        healthKitFinishMetadata(startPin: nil, hasRoute: true)
    }

    /// Finish metadata plus an optional start pin for strength / mixed / indoor.
    /// The pin is a property-list string (`lat,lon,alt`) — HealthKit rejects nested
    /// dictionaries and `CLLocation` in workout metadata.
    ///
    /// `HKMetadataKeyWorkoutBrandName` is the row title in 训练与练习, so it is the
    /// Sky sport name (户外跑步, 越野跑, …), not the app name.
    /// The list glyph is this app's App Icon. Those slots have to be assigned
    /// sizes in the catalog (iPhone 20/29/40/60pt, watch companion settings and
    /// launchers). A single 1024 leaves the row on the blue placeholder, because
    /// Fitness does not slice that image. The watch is usually the source.
    /// An outdoor workout with no route leaves the glyph blank unless
    /// `HKMetadataKeyIndoorWorkout` is true. That forced flag is not the real place;
    /// `outdoorGlyphMetadataKey` says the session is still outdoors.
    func healthKitFinishMetadata(startPin: GeoPoint?, hasRoute: Bool = true) -> [String: Any] {
        let mark = fitnessWorkoutMark(hasRoute: hasRoute)
        var metadata: [String: Any] = [
            HKMetadataKeyIndoorWorkout: mark.indoor,
            HKMetadataKeyWorkoutBrandName: mark.brandName
        ]
        if mark.trailRun {
            metadata[Self.trailRunMetadataKey] = true
        }
        if mark.outdoorGlyph {
            metadata[Self.outdoorGlyphMetadataKey] = true
        }
        guard let startPin,
              let pin = GeoPoint.valid(
                latitude: startPin.latitude,
                longitude: startPin.longitude,
                altitude: startPin.altitude,
                timestamp: startPin.timestamp
              ) else {
            return metadata
        }
        metadata[Self.startLocationMetadataKey] = String(
            format: "%.6f,%.6f,%.2f",
            locale: Locale(identifier: "en_US_POSIX"),
            pin.latitude,
            pin.longitude,
            pin.altitude
        )
        return metadata
    }

    private static func isTrailRun(_ workout: HKWorkout) -> Bool {
        flag(workout.metadata?[trailRunMetadataKey])
    }

    private static func isIndoor(_ workout: HKWorkout) -> Bool {
        if flag(workout.metadata?[outdoorGlyphMetadataKey]) { return false }
        return flag(workout.metadata?[HKMetadataKeyIndoorWorkout])
    }

    /// HealthKit metadata booleans arrive as `NSNumber` or `Bool`.
    private static func flag(_ value: Any?) -> Bool {
        if let number = value as? NSNumber { return number.boolValue }
        if let bool = value as? Bool { return bool }
        return false
    }
}

final class AppleWorkoutRecorder: NSObject, HKWorkoutSessionDelegate, HKLiveWorkoutBuilderDelegate {
    struct Reading {
        var heartRate: Double?
        var distance: Double?
        var steps: Double?
        var energy: Double?
        var power: Double?
        var stride: Double?
        var groundContactMilliseconds: Double?
        /// Millimeters, matching the detail chart.
        var verticalOscillationMillimeters: Double?
    }

    var onReading: ((Reading) -> Void)?
    var onFailure: ((String) -> Void)?
    /// Mirrored session already left `.running`. The phone must not call `finishWorkout` on it.
    var onEnded: (() -> Void)?

    private var session: HKWorkoutSession?
    private var builder: HKLiveWorkoutBuilder?
    private var collecting = false
    /// Sport recorded for this session. Finish metadata (indoor / trail) is built from it.
    private var recordedSport: SportKind = .other
    /// Set while a mirrored session is waiting for the watch to finish the primary.
    private var mirroredFinishWait: MirroredFinishWait?
    /// UUID, aborted, or busy that arrived after the current wait had already resumed.
    private var heldWatchToken: String?

    func start(sport: SportKind) async throws {
        recordedSport = sport
        tagsTrailRun = sport == .trailRunning
        let configuration = HKWorkoutConfiguration()
        configuration.activityType = sport.hkActivity
        configuration.locationType = sport.hkLocationType
        let session = try HKWorkoutSession(healthStore: AppleHealth.store, configuration: configuration)
        let builder = session.associatedWorkoutBuilder()
        // Warm sensors before collection so the first seconds are not empty.
        session.prepare()
        try await begin(session: session, builder: builder, configuration: configuration, start: Date())
    }

    /// Mirrored session the watch already started. Do not start the activity again or move its start date.
    /// `preferredSport` keeps trail / indoor flags when configuration alone maps to outdoor run.
    func adoptMirrored(_ session: HKWorkoutSession, preferredSport: SportKind? = nil) async throws {
        let configuration = session.workoutConfiguration
        let fromConfig = SportKind.from(configuration)
        if let preferredSport {
            recordedSport = preferredSport
            tagsTrailRun = preferredSport == .trailRunning || fromConfig == .trailRunning
        } else {
            recordedSport = fromConfig
            tagsTrailRun = fromConfig == .trailRunning
        }
        let builder = session.associatedWorkoutBuilder()
        let start = session.startDate ?? Date()
        builder.dataSource = Self.makeDataSource(configuration)
        session.delegate = self
        builder.delegate = self
        self.session = session
        self.builder = builder
        let alreadyRunning = session.state == .running || session.state == .paused
        if !alreadyRunning {
            session.startActivity(with: start)
        }
        // Stamp before collection, same as the watch primary. If this mirror is
        // later the saver, a workout without IndoorWorkout draws a blank glyph
        // in 健身「训练与练习」, and without the brand name the row uses the
        // system activity title. The watch usually saves; finish stamps again.
        await stampFitnessMetadata(on: builder, sport: recordedSport)
        // `alreadyRunning` is only the start decision. Stamp and collection both
        // await, and the mirror can end during either wait. An ended session is
        // not an adoption, even when it was running on entry.
        if session.state == .ended || session.state == .stopped {
            releaseEndedMirror()
            throw RecorderError.failed
        }
        do {
            try await collect(builder, from: start)
        } catch {
            let running = session.state == .running || session.state == .paused
            if running {
                collecting = true
                return
            }
            if session.state == .ended || session.state == .stopped {
                releaseEndedMirror()
            } else {
                discard()
            }
            throw error
        }
        if session.state == .ended || session.state == .stopped {
            releaseEndedMirror()
            throw RecorderError.failed
        }
        collecting = true
    }

    static func makeDataSource(_ configuration: HKWorkoutConfiguration) -> HKLiveWorkoutDataSource {
        let dataSource = HKLiveWorkoutDataSource(healthStore: AppleHealth.store, workoutConfiguration: configuration)
        let identifiers: [HKQuantityTypeIdentifier] = [
            .heartRate, .stepCount, .distanceWalkingRunning, .activeEnergyBurned,
            .runningPower, .runningStrideLength, .runningGroundContactTime, .runningVerticalOscillation
        ]
        for identifier in identifiers {
            if let type = HKQuantityType.quantityType(forIdentifier: identifier) {
                dataSource.enableCollection(for: type, predicate: nil)
            }
        }
        return dataSource
    }

    private func begin(
        session: HKWorkoutSession,
        builder: HKLiveWorkoutBuilder,
        configuration: HKWorkoutConfiguration,
        start: Date
    ) async throws {
        builder.dataSource = Self.makeDataSource(configuration)
        session.delegate = self
        builder.delegate = self
        self.session = session
        self.builder = builder
        // Start before the stamp await so a finish that arrives during that
        // await still sees a running session. Stamp stays before collection.
        session.startActivity(with: start)
        // A phone-only workout saved without IndoorWorkout shows a blank icon
        // in 健身「训练与练习」, and without the brand name the row falls back
        // to the system activity title. Finish stamps again with the real route flag.
        await stampFitnessMetadata(on: builder, sport: recordedSport)
        do {
            try await collect(builder, from: start)
            collecting = true
        } catch {
            discard()
            throw error
        }
    }

    /// Stamps indoor/outdoor + brand early so Fitness does not show a blank glyph
    /// if finish metadata is delayed or partially applied.
    private func stampFitnessMetadata(on builder: HKLiveWorkoutBuilder, sport: SportKind) async {
        let metadata = sport.healthKitFinishMetadata
        _ = await withCheckedContinuation { (continuation: CheckedContinuation<Bool, Never>) in
            builder.addMetadata(metadata) { success, _ in
                continuation.resume(returning: success)
            }
        }
    }

    private func collect(_ builder: HKLiveWorkoutBuilder, from start: Date) async throws {
        try await withCheckedThrowingContinuation { (continuation: CheckedContinuation<Void, Error>) in
            builder.beginCollection(withStart: start) { success, error in
                if let error {
                    continuation.resume(throwing: error)
                } else if success {
                    continuation.resume()
                } else {
                    continuation.resume(throwing: RecorderError.failed)
                }
            }
        }
    }

    func pause() {
        session?.pause()
    }

    func resume() {
        session?.resume()
    }

    var isSessionOpen: Bool { session != nil }

    /// Phone mirror already ended. `finishWorkout` on it throws and kills the app.
    var needsRemoteWatchFinish: Bool {
        guard let session, session.type == .mirrored else { return false }
        switch session.state {
        case .ended, .stopped:
            return true
        default:
            return false
        }
    }

    /// Drops a mirror that HealthKit already ended. Does not call `discardWorkout` or `end`.
    func releaseEndedMirror() {
        collecting = false
        session = nil
        builder = nil
        recordedSport = .other
        tagsTrailRun = false
        mirroredFinishWait = nil
        heldWatchToken = nil
    }

    /// Ends the session without `finishWorkout`, so Health does not keep a workout or route.
    func discard() {
        guard let session, let builder else { return }
        let wasCollecting = collecting
        collecting = false
        self.session = nil
        self.builder = nil
        recordedSport = .other
        tagsTrailRun = false
        if wasCollecting {
            safeDiscard(builder: builder, session: session)
        } else {
            PhoneWatchHealthFinish.stopRemote(session)
        }
    }

    struct FinishOutcome {
        var healthID: String?
        var routeError: String?
    }

    /// Set for a trail run so the saved running workout carries `SportKind.trailRunMetadataKey`.
    /// Prefer `recordedSport`; this flag stays for callers that set it before `start`.
    var tagsTrailRun = false

    /// Persists the builder into Health / Fitness. Called from `LiveSession.commitHealthWrite`
    /// after the local Sky row is already saved.
    ///
    /// A mirrored session's primary lives on the watch. Finishing both builders
    /// writes two workouts. The watch finishes once and this side discards, unless
    /// the watch does not answer — then the phone saves the mirror and the watch discards.
    func finish(route: [GeoPoint]) async -> FinishOutcome {
        guard let session, let builder else { return FinishOutcome(healthID: nil, routeError: nil) }
        if session.state == .ended || session.state == .stopped {
            releaseEndedMirror()
            return FinishOutcome(healthID: nil, routeError: nil)
        }
        collecting = false
        var sport = recordedSport
        if tagsTrailRun {
            sport = .trailRunning
        }
        if session.type == .mirrored {
            return await finishMirrored(session: session, builder: builder, sport: sport, route: route)
        }
        return await finishOnThisDevice(session: session, builder: builder, sport: sport, route: route)
    }

    /// Phone-started session (no watch). This device is the primary and the only saver.
    /// HealthKit's finish callbacks have no deadline. A missing one used to leave the
    /// phone unable to start another workout, so each step gives up after 8 seconds.
    private func finishOnThisDevice(
        session: HKWorkoutSession,
        builder: HKLiveWorkoutBuilder,
        sport: SportKind,
        route: [GeoPoint]
    ) async -> FinishOutcome {
        let stamped = await stamp(builder, sport: sport, startPin: route.first, hasRoute: route.count >= 2)
        guard stamped else {
            return abandonStuckFinish(session: session, builder: builder)
        }
        let collected = await waitForCallback(nanoseconds: Self.healthCallbackTimeout, fallback: false) { resume in
            builder.endCollection(withEnd: Date()) { _, _ in
                resume(true)
            }
        }
        guard collected else {
            return abandonStuckFinish(session: session, builder: builder)
        }
        let workout: HKWorkout? = await waitForCallback(nanoseconds: Self.healthCallbackTimeout, fallback: nil) { resume in
            builder.finishWorkout { workout, _ in
                resume(workout)
            }
        }
        guard let workout else {
            return abandonStuckFinish(session: session, builder: builder)
        }
        safeEnd(session)
        self.session = nil
        self.builder = nil
        recordedSport = .other
        tagsTrailRun = false
        var routeError: String?
        if !route.isEmpty {
            do {
                try await save(route: route, workout: workout)
            } catch {
                routeError = error.localizedDescription
            }
        }
        return FinishOutcome(healthID: workout.uuid.uuidString, routeError: routeError)
    }

    /// HealthKit finish step. 8 seconds is long enough for a live callback and short
    /// enough that a missing one cannot hold the next workout shut.
    private static let healthCallbackTimeout: UInt64 = 8_000_000_000

    /// Resumes the continuation on the first result. The sleep and the HealthKit
    /// callback can both arrive; the second one is ignored.
    private func waitForCallback<T>(
        nanoseconds: UInt64,
        fallback: T,
        _ start: @escaping (@escaping (T) -> Void) -> Void
    ) async -> T {
        let gate = ResumeGate()
        return await withCheckedContinuation { continuation in
            start { value in
                if gate.claim() { continuation.resume(returning: value) }
            }
            Task {
                try? await Task.sleep(nanoseconds: nanoseconds)
                if gate.claim() { continuation.resume(returning: fallback) }
            }
        }
    }

    /// First caller wins. HealthKit's queue and the timeout task are not the same thread.
    private final class ResumeGate: @unchecked Sendable {
        private let lock = NSLock()
        private var fired = false

        func claim() -> Bool {
            lock.lock()
            defer { lock.unlock() }
            if fired { return false }
            fired = true
            return true
        }
    }

    /// Drops a builder whose finish callback never arrived, so HealthKit can open another session.
    private func abandonStuckFinish(
        session: HKWorkoutSession,
        builder: HKLiveWorkoutBuilder
    ) -> FinishOutcome {
        self.session = nil
        self.builder = nil
        recordedSport = .other
        tagsTrailRun = false
        safeDiscard(builder: builder, session: session)
        return FinishOutcome(healthID: nil, routeError: "健康写入超时")
    }

    /// `finishWorkout` / `discardWorkout` after `end` raises an ObjC exception the app cannot catch.
    private func safeEnd(_ session: HKWorkoutSession) {
        switch session.state {
        case .ended, .stopped:
            return
        default:
            session.end()
        }
    }

    private func safeDiscard(builder: HKLiveWorkoutBuilder, session: HKWorkoutSession) {
        switch session.state {
        case .ended, .stopped:
            return
        default:
            if session.type == .mirrored {
                session.sendToRemoteWorkoutSession(data: PhoneWatchHealthFinish.abortData()) { _, _ in }
            }
            builder.discardWorkout()
            safeEnd(session)
        }
    }

    /// Ask the watch to finish the primary, then discard this mirror so it cannot save a twin.
    private func finishMirrored(
        session: HKWorkoutSession,
        builder: HKLiveWorkoutBuilder,
        sport: SportKind,
        route: [GeoPoint]
    ) async -> FinishOutcome {
        let request = PhoneWatchHealthFinish.requestData(
            sport: sport,
            startPin: route.first,
            hasRoute: route.count >= 2
        )
        session.sendToRemoteWorkoutSession(data: request) { _, _ in }
        let first = await waitForWatch(nanoseconds: 12_000_000_000)
        if let decided = await outcome(for: first, session: session, builder: builder, sport: sport, route: route) {
            return decided
        }
        // The watch may be inside finishWorkout, or it may already have saved and cleared
        // its live session. Abort asks it to resend the UUID, say it is still saving, or confirm the discard.
        session.sendToRemoteWorkoutSession(data: PhoneWatchHealthFinish.abortData()) { _, _ in }
        let second = await waitForWatch(nanoseconds: 8_000_000_000)
        if let decided = await outcome(for: second, session: session, builder: builder, sport: sport, route: route) {
            return decided
        }
        if second == PhoneWatchHealthFinish.busyToken {
            let third = await waitForWatch(nanoseconds: 20_000_000_000)
            if let decided = await outcome(for: third, session: session, builder: builder, sport: sport, route: route) {
                return decided
            }
        }
        if let late = heldWatchToken {
            heldWatchToken = nil
            if let decided = await outcome(for: late, session: session, builder: builder, sport: sport, route: route) {
                return decided
            }
        }
        // Silence is not a discard. The watch may still be inside finishWorkout.
        // Saving this mirror now writes a second Fitness workout.
        return await dropMirrorWithoutSaving(session: session, builder: builder)
    }

    /// UUID keeps the watch sample. An explicit discard lets this phone save. Anything else waits.
    private func outcome(
        for token: String?,
        session: HKWorkoutSession,
        builder: HKLiveWorkoutBuilder,
        sport: SportKind,
        route: [GeoPoint]
    ) async -> FinishOutcome? {
        if let healthID = savedHealthID(from: token) {
            return await closeDiscardedMirror(session: session, builder: builder, healthID: healthID, route: route)
        }
        if token == PhoneWatchHealthFinish.abortedToken {
            mirroredFinishWait = nil
            return await finishOnThisDevice(session: session, builder: builder, sport: sport, route: route)
        }
        return nil
    }

    private func dropMirrorWithoutSaving(
        session: HKWorkoutSession,
        builder: HKLiveWorkoutBuilder
    ) async -> FinishOutcome {
        mirroredFinishWait = nil
        heldWatchToken = nil
        recordedSport = .other
        tagsTrailRun = false
        self.session = nil
        self.builder = nil
        // Drop the phone mirror without an abort. The watch may still be saving,
        // and an abort here would delete that workout.
        switch session.state {
        case .ended, .stopped:
            break
        default:
            builder.discardWorkout()
            safeEnd(session)
        }
        return FinishOutcome(healthID: nil, routeError: nil)
    }

    private func savedHealthID(from token: String?) -> String? {
        guard let token,
              token != PhoneWatchHealthFinish.abortedToken,
              token != PhoneWatchHealthFinish.busyToken else { return nil }
        let trimmed = token.trimmingCharacters(in: .whitespacesAndNewlines)
        return trimmed.isEmpty ? nil : trimmed
    }

    private func waitForWatch(nanoseconds: UInt64) async -> String? {
        if let held = heldWatchToken {
            heldWatchToken = nil
            return held
        }
        let wait = MirroredFinishWait()
        mirroredFinishWait = wait
        return await waitForWatch(existing: wait, nanoseconds: nanoseconds)
    }

    private func waitForWatch(existing wait: MirroredFinishWait, nanoseconds: UInt64) async -> String? {
        await withCheckedContinuation { continuation in
            wait.bind(continuation)
            Task {
                try? await Task.sleep(nanoseconds: nanoseconds)
                wait.resume(nil)
            }
        }
    }

    /// Discard the mirror only after the watch has saved. Ending first would drop the primary.
    private func closeDiscardedMirror(
        session: HKWorkoutSession,
        builder: HKLiveWorkoutBuilder,
        healthID: String,
        route: [GeoPoint]
    ) async -> FinishOutcome {
        mirroredFinishWait = nil
        recordedSport = .other
        tagsTrailRun = false
        self.session = nil
        self.builder = nil
        safeDiscard(builder: builder, session: session)
        let routeError = await attachMirroredRoute(uuid: healthID, route: route)
        return FinishOutcome(healthID: healthID, routeError: routeError)
    }

    /// Attach the phone's GPS once the watch sample has synced. A miss within the
    /// finish wait is stored on disk and retried; it is not reported as a failed write
    /// unless that store fails.
    private func attachMirroredRoute(uuid: String, route: [GeoPoint]) async -> String? {
        // One point is not a Health route. Skipping it is not a failed write.
        guard route.count >= 2 else { return nil }
        if let workout = await AppleHealth.pollWorkout(uuid: uuid, attempts: 10) {
            do {
                try await AppleHealth.saveRoute(route, workout: workout)
                return nil
            } catch {
                return error.localizedDescription
            }
        }
        if AppleHealth.enqueueRouteAttach(uuid: uuid, route: route) {
            return nil
        }
        return "没能记下待补写的路线"
    }

    /// Indoor / outdoor / brand / trail. Retried once — a missed stamp leaves a blank Fitness icon.
    /// Returns false when HealthKit never calls back, so finish can drop the builder.
    private func stamp(
        _ builder: HKLiveWorkoutBuilder,
        sport: SportKind,
        startPin: GeoPoint?,
        hasRoute: Bool
    ) async -> Bool {
        let metadata = sport.healthKitFinishMetadata(startPin: startPin, hasRoute: hasRoute)
        let first: Bool? = await waitForCallback(nanoseconds: Self.healthCallbackTimeout, fallback: nil) { resume in
            builder.addMetadata(metadata) { success, _ in
                resume(success)
            }
        }
        if first == nil { return false }
        if first == true { return true }
        let second: Bool? = await waitForCallback(nanoseconds: Self.healthCallbackTimeout, fallback: nil) { resume in
            builder.addMetadata(metadata) { success, _ in
                resume(success)
            }
        }
        return second == true
    }

    func workoutSession(_ workoutSession: HKWorkoutSession, didChangeTo toState: HKWorkoutSessionState, from fromState: HKWorkoutSessionState, date: Date) {
        guard workoutSession === session else { return }
        guard toState == .ended || toState == .stopped else { return }
        onEnded?()
    }

    func workoutSession(_ workoutSession: HKWorkoutSession, didReceiveDataFromRemoteWorkoutSession data: [Data]) {
        for blob in data {
            if PhoneWatchHealthFinish.isAborted(blob) {
                deliverWatchToken(PhoneWatchHealthFinish.abortedToken)
                return
            }
            if PhoneWatchHealthFinish.isBusy(blob) {
                deliverWatchToken(PhoneWatchHealthFinish.busyToken)
                return
            }
            if let uuid = PhoneWatchHealthFinish.parseResult(blob) {
                deliverWatchToken(uuid)
                return
            }
        }
    }

    func workoutSession(_ workoutSession: HKWorkoutSession, didFailWithError error: Error) {
        onFailure?(error.localizedDescription)
    }

    func workoutBuilder(_ workoutBuilder: HKLiveWorkoutBuilder, didCollectDataOf collectedTypes: Set<HKSampleType>) {
        onReading?(Self.liveReading(from: workoutBuilder))
    }

    func workoutBuilderDidCollectEvent(_ workoutBuilder: HKLiveWorkoutBuilder) {}

    /// Keep a reply that lands after the current wait already resumed, so the next wait can use it.
    /// A saved UUID replaces a busy or aborted token. The reverse does not.
    private func deliverWatchToken(_ token: String) {
        if mirroredFinishWait?.resume(token) == true { return }
        if heldWatchToken == nil || savedHealthID(from: token) != nil {
            heldWatchToken = token
        }
    }

    /// Pull the latest builder statistics even when `didCollectDataOf` coalesces.
    /// LiveSession calls this on the 1 Hz tick so the phone UI does not stall
    /// between HealthKit callbacks.
    func poll() {
        guard collecting, let builder else { return }
        onReading?(Self.liveReading(from: builder))
    }

    /// Shared with the watch so it can push the same fields over WatchConnectivity.
    static func liveReading(from builder: HKLiveWorkoutBuilder) -> Reading {
        Reading(
            heartRate: recent(builder, .heartRate, HKUnit.count().unitDivided(by: .minute())),
            distance: sum(builder, .distanceWalkingRunning, .meter()),
            steps: sum(builder, .stepCount, .count()),
            energy: sum(builder, .activeEnergyBurned, .kilocalorie()),
            power: recent(builder, .runningPower, .watt()),
            stride: recent(builder, .runningStrideLength, .meter()),
            groundContactMilliseconds: recent(builder, .runningGroundContactTime, .second()).map { $0 * 1000 },
            verticalOscillationMillimeters: recent(builder, .runningVerticalOscillation, .meter()).map { $0 * 1000 }
        )
    }

    private static func recent(_ builder: HKLiveWorkoutBuilder, _ identifier: HKQuantityTypeIdentifier, _ unit: HKUnit) -> Double? {
        guard let type = HKQuantityType.quantityType(forIdentifier: identifier) else { return nil }
        return builder.statistics(for: type)?.mostRecentQuantity()?.doubleValue(for: unit)
    }

    private static func sum(_ builder: HKLiveWorkoutBuilder, _ identifier: HKQuantityTypeIdentifier, _ unit: HKUnit) -> Double? {
        guard let type = HKQuantityType.quantityType(forIdentifier: identifier) else { return nil }
        return builder.statistics(for: type)?.sumQuantity()?.doubleValue(for: unit)
    }

    private func save(route: [GeoPoint], workout: HKWorkout) async throws {
        try await AppleHealth.saveRoute(route, workout: workout)
    }
}

private final class PointBag: @unchecked Sendable {
    private(set) var points: [GeoPoint] = []
    private let lock = NSLock()

    func append(_ locations: [CLLocation]) {
        lock.lock()
        points.append(contentsOf: locations.map { location in
            GeoPoint(
                latitude: location.coordinate.latitude,
                longitude: location.coordinate.longitude,
                altitude: location.altitude,
                timestamp: location.timestamp
            )
        })
        lock.unlock()
    }

    func snapshot() -> [GeoPoint] {
        lock.lock()
        defer { lock.unlock() }
        return points
    }
}

/// One-shot bridge from the watch's finish reply (and a timeout) to `finishMirrored`.
private final class MirroredFinishWait: @unchecked Sendable {
    private var continuation: CheckedContinuation<String?, Never>?
    private var value: String?
    private var finished = false
    private let lock = NSLock()

    func bind(_ continuation: CheckedContinuation<String?, Never>) {
        lock.lock()
        if finished {
            let value = self.value
            lock.unlock()
            continuation.resume(returning: value)
            return
        }
        self.continuation = continuation
        lock.unlock()
    }

    @discardableResult
    func resume(_ uuid: String?) -> Bool {
        lock.lock()
        if finished {
            lock.unlock()
            return false
        }
        finished = true
        value = uuid
        let continuation = self.continuation
        self.continuation = nil
        lock.unlock()
        continuation?.resume(returning: uuid)
        return true
    }
}

private final class ResumeOnce: @unchecked Sendable {
    private var fired = false
    private let lock = NSLock()

    func resume(_ body: () -> Void) {
        lock.lock()
        if fired {
            lock.unlock()
            return
        }
        fired = true
        lock.unlock()
        // Unlock first. `body` resumes the import, and holding the lock across
        // that resume deadlocks if the import touches this gate again on the
        // same thread.
        body()
    }
}
