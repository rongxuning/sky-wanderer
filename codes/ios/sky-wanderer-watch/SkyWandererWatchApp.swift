import CoreLocation
import HealthKit
import SwiftUI
import WatchKit

@main
struct SkyWandererWatchApp: App {
    @WKApplicationDelegateAdaptor(WatchDelegate.self) var delegate
    @StateObject private var app = WatchAppState()

    var body: some Scene {
        WindowGroup {
            WatchRoot()
                .environmentObject(app)
                .task {
                    WatchCompanionMirror.shared.activate()
                }
        }
    }
}

enum WatchPush: Hashable {
    case team
    case live(SportKind)
}

struct WatchRoot: View {
    @ObservedObject private var companion = WatchCompanionMirror.shared

    var body: some View {
        // Same SF Symbols as the phone glass tab bar: book / figure.run / map, plus 我的.
        TabView {
            NavigationStack {
                WatchStartView()
            }
            .tabItem {
                Label("训练", systemImage: "figure.run")
            }
            NavigationStack {
                WatchListView()
            }
            .tabItem {
                Label("记录", systemImage: "book")
            }
            NavigationStack {
                WatchRoutesView()
            }
            .tabItem {
                Label("路线", systemImage: "map")
            }
            NavigationStack {
                WatchMeHomeView()
            }
            .tabItem {
                Label("我的", systemImage: "person.crop.circle")
            }
        }
        .tabViewStyle(.verticalPage)
        .fullScreenCover(isPresented: $companion.showingPhoneWorkout) {
            WatchPhoneLiveView(mirror: companion)
        }
    }
}

struct WatchStartView: View {
    var body: some View {
        ScrollView {
            VStack(spacing: 8) {
                HStack {
                    Label("训练", systemImage: "figure.run")
                        .font(.system(size: 17, weight: .semibold, design: .rounded))
                    Spacer()
                    Text("同训在 iPhone")
                        .font(.system(size: 12, weight: .bold, design: .rounded))
                        .foregroundStyle(Color.omniCobalt)
                }
                ForEach(SportKind.allCases) { sport in
                    NavigationLink(value: WatchPush.live(sport)) {
                        Text(sport.title)
                            .font(.system(size: 18, weight: .heavy, design: .rounded))
                            .foregroundStyle(Color.omniCobalt)
                            .frame(maxWidth: .infinity, minHeight: 44)
                            .glass(radius: 20)
                    }
                    .buttonStyle(.plain)
                }
            }
            .padding(.horizontal, 6)
        }
        .background(CanvasBackground())
        .navigationTitle("训练")
        .navigationDestination(for: WatchPush.self) { push in
            switch push {
            case .team:
                WatchTeamView()
            case .live(let sport):
                WatchLiveView(sport: sport, teammates: [])
            }
        }
    }
}

struct WatchTeamView: View {
    var body: some View {
        Text("同训在 iPhone")
            .navigationTitle("组队")
    }
}

struct WatchLiveView: View {
    @EnvironmentObject private var app: WatchAppState
    @Environment(\.dismiss) private var dismiss
    var sport: SportKind
    @StateObject private var session: LiveSession
    @State private var started = false
    @State private var routeWarning: String?

    init(sport: SportKind, teammates: [TeammateProfile]) {
        self.sport = sport
        _session = StateObject(wrappedValue: LiveSession(
            sport: sport,
            plannedRoute: [],
            teammates: teammates
        ))
    }

    var body: some View {
        TabView {
            WatchLiveMetricsPage(
                sportTitle: sport.title,
                elapsed: session.elapsed,
                distanceMeters: session.distanceMeters,
                paceSecPerKm: session.paceSecPerKm,
                heartRate: session.heartRate,
                cadence: session.cadence,
                altitudeMeters: session.altitudeMeters,
                paused: session.paused,
                status: session.simulating ? "本地模拟" : (session.statusText.isEmpty ? nil : session.statusText),
                onEnd: { Task { await end() } }
            )
            .background(CanvasBackground())
            .navigationBarBackButtonHidden(true)
            WatchLiveMapPage(
                route: session.route,
                kilometers: session.kilometerMarks,
                showsUser: !session.simulating,
                userFix: session.userFix,
                courseDegrees: session.courseDegrees,
                accuracyMeters: session.accuracyMeters,
                userName: app.database.accounts.first(where: { $0.retiredAt == nil })?.name ?? ""
            )
            .navigationBarBackButtonHidden(true)
        }
        .tabViewStyle(.verticalPage)
        .navigationBarBackButtonHidden(true)
        .task {
            guard !started else { return }
            started = true
            await session.start()
        }
        .alert("路线没有写入健康", isPresented: Binding(
            get: { routeWarning != nil },
            set: { if !$0 { routeWarning = nil } }
        )) {
            Button("好") { dismiss() }
        } message: {
            Text(routeWarning ?? "")
        }
    }

    private func end() async {
        let record = session.stopLocal()
        app.add(record)
        app.markPendingHealthWrite(workoutID: record.id)
        if let healthID = await session.commitHealthWrite() {
            app.attachHealthKitWrite(workoutID: record.id, healthKitUUID: healthID)
            var anchored = record
            anchored.healthKitUUID = healthID
            _ = await app.foldParallelHealthWorkouts(around: anchored)
            await app.importFromApple()
            if let latest = app.workouts.first(where: { $0.id == record.id }) {
                _ = await app.foldParallelHealthWorkouts(around: latest)
            }
        } else {
            session.abandonHealthWrite()
            app.clearPendingHealthWrite(workoutID: record.id)
        }
        if let warning = session.routeSaveWarning {
            routeWarning = warning
        } else {
            dismiss()
        }
    }
}

struct WatchListView: View {
    @EnvironmentObject private var app: WatchAppState
    @State private var window: StatsWindow = .week

    private var stats: TrainingStats {
        app.stats(for: window)
    }

    var body: some View {
        List {
            Section {
                Picker("范围", selection: $window) {
                    ForEach(StatsWindow.allCases) { item in
                        Text(item.rawValue).tag(item)
                    }
                }
                .pickerStyle(.navigationLink)
                Text("距离 \(Format.kilometers(stats.distanceMeters)) 公里")
                    .foregroundStyle(Color.skyMetricDistance)
                Text("心率 \(Format.integer(stats.averageHeartRate))")
                    .foregroundStyle(Color.skyMetricHeart)
                Text("爬升 \(stats.elevationGainMeters > 0 ? String(Int(stats.elevationGainMeters.rounded())) : "—") 米")
                    .foregroundStyle(Color.skyMetricElevation)
                Text("步频 \(Format.integer(stats.averageCadence))")
                    .foregroundStyle(Color.skyMetricPace)
            }
            if app.workouts.isEmpty {
                Text("还没有训练记录")
                    .foregroundStyle(Color.omniMuted)
            } else {
                ForEach(app.workouts) { workout in
                    NavigationLink(value: workout.id) {
                        VStack(alignment: .leading, spacing: 2) {
                            Text("\(workout.sport.title) · \(Format.relativeDayTime(workout.start))")
                                .font(.system(size: 13, weight: .semibold, design: .rounded))
                                .foregroundStyle(Color.omniMuted)
                            HStack(alignment: .firstTextBaseline, spacing: 8) {
                                Text(Format.kilometers(workout.distanceMeters))
                                    .font(.system(size: 22, weight: .heavy, design: .rounded))
                                    .foregroundStyle(Color.skyMetricDistance)
                                Text(Format.clock(workout.trainingDuration))
                                    .font(.system(size: 14, weight: .bold, design: .rounded))
                                    .foregroundStyle(Color.skyMetricDuration)
                            }
                        }
                    }
                }
            }
        }
        .navigationTitle("记录")
        .navigationDestination(for: UUID.self) { id in
            if let workout = app.workouts.first(where: { $0.id == id }) {
                WatchDetailView(workout: workout)
            }
        }
        .task {
            await app.importFromApple()
        }
    }
}

struct WatchDetailView: View {
    var workout: WorkoutRecord

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 6) {
                Text(workout.sport.title)
                    .font(.system(size: 16, weight: .semibold, design: .rounded))
                Text("\(Format.dayTime(workout.start)) · \(Format.duration(workout.trainingDuration))")
                    .font(.system(size: 11, weight: .bold, design: .rounded))
                    .foregroundStyle(Color.omniMuted)
                HStack(alignment: .firstTextBaseline, spacing: 10) {
                    Text(Format.clock(workout.trainingDuration))
                        .font(.system(size: 26, weight: .heavy, design: .rounded))
                        .monospacedDigit()
                        .foregroundStyle(Color.skyMetricDuration)
                        .frame(maxWidth: .infinity, alignment: .leading)
                    Text(Format.kilometers(workout.distanceMeters))
                        .font(.system(size: 26, weight: .heavy, design: .rounded))
                        .monospacedDigit()
                        .foregroundStyle(Color.skyMetricDistance)
                        .frame(maxWidth: .infinity, alignment: .leading)
                }
                HStack(spacing: 8) {
                    detailMetric(Format.pace(workout.averagePaceSecPerKm), color: .skyMetricPace)
                    detailMetric(Format.integer(workout.resolvedAverageHeartRate), color: .skyMetricHeart)
                }
                HStack(spacing: 8) {
                    detailMetric(Format.integer(workout.averageCadence), color: .skyMetricPace)
                    detailMetric(climbText, color: .skyMetricElevation)
                }
                RouteMap(
                    route: workout.route,
                    kilometers: RouteKilometers.markers(along: workout.route),
                    cornerRadius: 12,
                    hidesMapControls: true
                )
                .frame(height: 90)
                if workout.origin != .apple {
                    Text(workout.origin == .sample ? "示例" : "本地模拟")
                        .font(.system(size: 10, weight: .bold, design: .rounded))
                        .foregroundStyle(Color.omniMuted)
                }
            }
            .padding(.horizontal, 4)
        }
        .background(CanvasBackground())
        .navigationTitle("详情")
    }

    private var climbText: String {
        guard workout.elevationGainMeters > 0.5 else { return "—" }
        return String(Int(workout.elevationGainMeters.rounded()))
    }

    private func detailMetric(_ value: String, color: Color) -> some View {
        Text(value)
            .font(.system(size: 16, weight: .heavy, design: .rounded))
            .monospacedDigit()
            .foregroundStyle(color)
            .frame(maxWidth: .infinity, alignment: .leading)
            .minimumScaleFactor(0.7)
            .lineLimit(1)
    }
}

/// Phone `startWatchApp` delivers the configuration here. The watch records heart rate and steps; the phone mirrors them.
final class WatchDelegate: NSObject, WKApplicationDelegate {
    func handle(_ workoutConfiguration: HKWorkoutConfiguration) {
        let sport = SportKind.from(workoutConfiguration)
        Task { @MainActor in
            WatchCompanionMirror.shared.activate()
            WatchCompanionMirror.shared.notePhoneLaunch(sport: sport)
            WatchMirroredWorkout.shared.start(workoutConfiguration)
        }
    }
}

final class WatchMirroredWorkout: NSObject, HKWorkoutSessionDelegate, HKLiveWorkoutBuilderDelegate {
    static let shared = WatchMirroredWorkout()

    private var session: HKWorkoutSession?
    private var builder: HKLiveWorkoutBuilder?
    private var collecting = false
    /// True while `finishPrimary` is inside `finishWorkout`, so a session-end callback cannot discard it.
    private var finishing = false
    /// Phone ended the mirror, or sent abort, while `finishWorkout` was still running.
    private var abortRequested = false
    /// UUID from the one `finishWorkout` on this primary. Kept after the live refs are cleared
    /// so a late abort can resend it. Cleared when the next session starts.
    private var savedHealthID: String?
    /// Session that produced `savedHealthID`. Abort still arrives on this object after `session` is nil.
    private var savedSession: HKWorkoutSession?
    /// Last sensor payload pushed to the phone. Skip duplicates so WCSession is not flooded.
    private var lastPushed = PhoneWatchSensorPush.Reading()
    private var workoutConfiguration: HKWorkoutConfiguration?
    private var sportKind: SportKind = .outdoorRunning
    private var startedAt: Date?
    /// Phone has pushed a live snapshot, so this is past GO and not a prewarm.
    private var phoneJoinedLive = false
    /// Phone mirror died. The replacement session is local; finish comes over WC.
    private var mirrorDetached = false
    private var distanceOffset = 0.0
    private var stepsOffset = 0.0
    private var energyOffset = 0.0
    /// `.ended` waits briefly so a finish/abort message can win over a phone crash.
    private var remoteEndGrace: Task<Void, Never>?

    /// True while `begin` is authorizing or creating the session.
    private var beginInFlight = false
    /// A later `startWatchApp` that arrived while `begin` was still running.
    /// Replayed if that begin ends without a session.
    private var pendingStart: HKWorkoutConfiguration?
    /// Failed begin discards the session and idles the phone snapshot.
    /// Keep a GO join so the replayed launch can mark `sessionActive` again.
    private var restoreJoinOnRetry = false
    /// Bumped for each accepted launch. A GO join counts only for this launch.
    private var launchGeneration = 0
    private var joinedGeneration = 0

    @MainActor
    func start(_ configuration: HKWorkoutConfiguration) {
        if beginInFlight {
            pendingStart = configuration
            return
        }
        guard session == nil else { return }
        beginInFlight = true
        launchGeneration += 1
        // A new launch starts unjoined. A GO snapshot that arrives during this
        // begin is kept, because `notePhoneJoinedLive` stamps `joinedGeneration`.
        phoneJoinedLive = false
        if restoreJoinOnRetry {
            restoreJoinOnRetry = false
            notePhoneJoinedLive()
        }
        let generation = launchGeneration
        Task { @MainActor in
            await self.begin(configuration, generation: generation)
            self.beginInFlight = false
            guard self.session == nil, let pending = self.pendingStart else {
                self.pendingStart = nil
                return
            }
            self.pendingStart = nil
            self.start(pending)
        }
    }

    @MainActor
    private func begin(_ configuration: HKWorkoutConfiguration, generation: Int) async {
        guard session == nil, generation == launchGeneration else { return }
        savedHealthID = nil
        savedSession = nil
        finishing = false
        abortRequested = false
        mirrorDetached = false
        distanceOffset = 0
        stepsOffset = 0
        energyOffset = 0
        remoteEndGrace?.cancel()
        remoteEndGrace = nil
        sportKind = SportKind.from(configuration)
        workoutConfiguration = configuration
        do {
            // Skip the permission sheet when share is already allowed so the
            // watch can enter workout mode as soon as startWatchApp lands.
            if AppleHealth.workoutShareAuthorization() != .authorized {
                try await AppleHealth.authorize()
            }
            let session = try HKWorkoutSession(healthStore: AppleHealth.store, configuration: configuration)
            let builder = session.associatedWorkoutBuilder()
            builder.dataSource = AppleWorkoutRecorder.makeDataSource(configuration)
            session.delegate = self
            builder.delegate = self
            self.session = session
            self.builder = builder
            // GO may have landed while this launch was authorizing, or a failed
            // begin may have cleared the join before this retry started.
            if WatchCompanionMirror.shared.snapshot.active {
                notePhoneJoinedLive()
            }
            if phoneJoinedLive, joinedGeneration == generation {
                publishJoinedSession()
            }
            // Stamp before collection. A workout saved without IndoorWorkout shows a
            // blank icon in 健身「训练与练习」 even when 摘要 already has the App Icon.
            // The glyph itself is the watch App Icon; the phone reads the companion-settings size.
            // The route is not known yet. Finish stamps again with the phone's flag.
            await stamp(builder, sport: SportKind.from(configuration), startPin: nil, hasRoute: true)
            // Warm sensors, then mirror before beginCollection so the phone
            // adopts this session without waiting on the collection handshake.
            session.prepare()
            session.startMirroringToCompanionDevice { [weak self] success, _ in
                guard !success else { return }
                Task { @MainActor in
                    // A late failure after the workout is underway is a dropped phone,
                    // not a reason to throw away the run.
                    guard let self, !self.collecting, !self.mirrorDetached else { return }
                    self.discard()
                }
            }
            // Start live GPS before beginCollection so early builder samples
            // already carry a fix. Warmup cancel must not stop this path.
            WatchCompanionMirror.shared.beginLiveLocation()
            let start = Date()
            startedAt = start
            session.startActivity(with: start)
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
            collecting = true
        } catch {
            discard()
        }
    }

    @MainActor
    private func discard() {
        let wasCollecting = collecting
        let saved = savedHealthID != nil
        let target = session
        let builder = self.builder
        collecting = false
        finishing = false
        abortRequested = false
        if pendingStart != nil,
           phoneJoinedLive || WatchCompanionMirror.shared.snapshot.active {
            restoreJoinOnRetry = true
        }
        phoneJoinedLive = false
        joinedGeneration = 0
        mirrorDetached = false
        if !saved {
            savedHealthID = nil
            savedSession = nil
        }
        self.builder = nil
        self.session = nil
        lastPushed = PhoneWatchSensorPush.Reading()
        WatchCompanionMirror.shared.endLiveLocation()
        WatchCompanionMirror.shared.apply(.idle())
        // A saved primary must not be discarded — that deletes the one Health workout.
        // discardWorkout after the session has ended throws an exception the app cannot catch.
        if wasCollecting, !saved, let target {
            switch target.state {
            case .ended, .stopped:
                break
            default:
                builder?.discardWorkout()
            }
        }
        if !saved, let target {
            sendAborted(session: target)
        }
        if let target {
            switch target.state {
            case .ended, .stopped:
                break
            default:
                target.end()
            }
        }
    }

    func workoutSession(
        _ workoutSession: HKWorkoutSession,
        didChangeTo toState: HKWorkoutSessionState,
        from fromState: HKWorkoutSessionState,
        date: Date
    ) {
        guard toState == .ended || toState == .stopped else { return }
        Task { @MainActor in
            // A replacement session is already recording. This event belongs to the dead mirror.
            if let current = self.session, current !== workoutSession { return }
            self.releaseAfterRemoteEnd(date)
        }
    }

    /// Session ended.
    /// Finish and an already-saved primary are left to that path.
    /// An explicit abort, or a mirror that dies before the phone joins the live
    /// workout, discards. A phone crash after GO keeps GPS and opens a local session.
    /// `endCollection` alone lets watchOS write a second workout beside the phone's finish.
    /// An end that arrives during `finishWorkout` is remembered. Ignoring it left the
    /// session installed when `finishWorkout` then failed, so the next workout could not start.
    @MainActor
    private func releaseAfterRemoteEnd(_ date: Date) {
        _ = date
        let decision = WatchRemoteEndPolicy.decide(
            phoneJoinedLive: phoneJoinedLive,
            finishing: finishing,
            alreadySaved: savedHealthID != nil,
            explicitAbort: abortRequested
        )
        switch decision {
        case .finishInProgress:
            if savedHealthID != nil, !finishing {
                clearSessionRefs()
            }
            return
        case .discard:
            discard()
            return
        case .keep:
            remoteEndGrace?.cancel()
            remoteEndGrace = Task { @MainActor in
                try? await Task.sleep(nanoseconds: 2_000_000_000)
                guard !Task.isCancelled else { return }
                let again = WatchRemoteEndPolicy.decide(
                    phoneJoinedLive: self.phoneJoinedLive,
                    finishing: self.finishing,
                    alreadySaved: self.savedHealthID != nil,
                    explicitAbort: self.abortRequested
                )
                switch again {
                case .keep:
                    await self.continueAfterMirrorLoss()
                case .discard:
                    self.discard()
                case .finishInProgress:
                    if self.savedHealthID != nil, !self.finishing {
                        self.clearSessionRefs()
                    }
                }
            }
        }
    }

    /// Phone mirror died after GO. Discard only if it is still safe, then keep recording locally.
    /// `force` is for `didFailWithError`, where the session can still report `.running`.
    @MainActor
    private func continueAfterMirrorLoss(force: Bool = false) async {
        guard !mirrorDetached else { return }
        if !force, session?.state == .running || session?.state == .paused { return }
        let prior = builder.map { AppleWorkoutRecorder.liveReading(from: $0) }
        let config = workoutConfiguration
        let start = startedAt ?? Date()
        releaseDeadSessionKeepingGPS()
        mirrorDetached = true
        guard let config else { return }
        do {
            try await beginContinuation(config, start: start)
            if let builder = self.builder {
                await carry(prior, onto: builder, start: start)
            }
        } catch {
            if let distance = prior?.distance { distanceOffset += distance }
            if let steps = prior?.steps { stepsOffset += steps }
            if let energy = prior?.energy { energyOffset += energy }
            try? await beginContinuation(config, start: Date())
        }
    }

    /// The new builder does not contain the discarded session's totals.
    /// Write the missing distance, steps, and energy into it so the saved workout
    /// is the whole run. Skip a stat the new builder already has, so a backfilled
    /// sample is not counted twice. If the write fails, the phone UI still adds it.
    @MainActor
    private func carry(
        _ prior: AppleWorkoutRecorder.Reading?,
        onto builder: HKLiveWorkoutBuilder,
        start: Date
    ) async {
        guard let prior else { return }
        let resumed = AppleWorkoutRecorder.liveReading(from: builder)
        let distance = max(0, (prior.distance ?? 0) - (resumed.distance ?? 0))
        let steps = max(0, (prior.steps ?? 0) - (resumed.steps ?? 0))
        let energy = max(0, (prior.energy ?? 0) - (resumed.energy ?? 0))
        let end = Date()
        guard end > start else { return }
        var samples: [HKSample] = []
        if distance > 1, let type = HKQuantityType.quantityType(forIdentifier: .distanceWalkingRunning) {
            samples.append(HKQuantitySample(
                type: type,
                quantity: HKQuantity(unit: .meter(), doubleValue: distance),
                start: start,
                end: end
            ))
        }
        if steps > 1, let type = HKQuantityType.quantityType(forIdentifier: .stepCount) {
            samples.append(HKQuantitySample(
                type: type,
                quantity: HKQuantity(unit: .count(), doubleValue: steps),
                start: start,
                end: end
            ))
        }
        if energy > 0.5, let type = HKQuantityType.quantityType(forIdentifier: .activeEnergyBurned) {
            samples.append(HKQuantitySample(
                type: type,
                quantity: HKQuantity(unit: .kilocalorie(), doubleValue: energy),
                start: start,
                end: end
            ))
        }
        guard !samples.isEmpty else { return }
        let wrote = await withCheckedContinuation { (continuation: CheckedContinuation<Bool, Never>) in
            builder.add(samples) { success, _ in
                continuation.resume(returning: success)
            }
        }
        guard !wrote else { return }
        if distance > 1 { distanceOffset += distance }
        if steps > 1 { stepsOffset += steps }
        if energy > 0.5 { energyOffset += energy }
    }

    @MainActor
    private func beginContinuation(_ configuration: HKWorkoutConfiguration, start: Date) async throws {
        let session = try HKWorkoutSession(healthStore: AppleHealth.store, configuration: configuration)
        let builder = session.associatedWorkoutBuilder()
        builder.dataSource = AppleWorkoutRecorder.makeDataSource(configuration)
        session.delegate = self
        builder.delegate = self
        self.session = session
        self.builder = builder
        // Start before the stamp await. `finishPrimary` ignores a session that
        // is not yet running, so a phone finish during that await would be dropped.
        session.startActivity(with: start)
        // The replacement builder starts empty. A workout saved without
        // IndoorWorkout shows a blank icon in 健身「训练与练习」, and without the
        // brand name the row falls back to the system activity title.
        // Finish stamps again with the phone's sport, pin, and route flag.
        await stamp(builder, sport: sportKind, startPin: nil, hasRoute: true)
        do {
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
            collecting = true
        } catch {
            self.session = nil
            self.builder = nil
            collecting = false
            if session.state != .ended && session.state != .stopped {
                builder.discardWorkout()
                session.end()
            }
            throw error
        }
    }

    /// Ends a dead mirror without stopping GPS or deleting the in-memory track.
    @MainActor
    private func releaseDeadSessionKeepingGPS() {
        let deadSession = session
        let deadBuilder = builder
        session = nil
        builder = nil
        collecting = false
        guard let deadSession else { return }
        switch deadSession.state {
        case .running, .paused, .prepared, .notStarted:
            deadBuilder?.discardWorkout()
            deadSession.end()
        default:
            break
        }
    }

    @MainActor
    func notePhoneJoinedLive() {
        // A snapshot after the workout ended must not arm the next prewarm.
        // Continuation keeps `mirrorDetached` while the replacement session is built.
        guard beginInFlight || session != nil || mirrorDetached else { return }
        let firstJoin = !phoneJoinedLive || joinedGeneration != launchGeneration
        phoneJoinedLive = true
        joinedGeneration = launchGeneration
        // Session may still be authorizing. `begin` publishes the mark once it exists.
        guard firstJoin, session != nil else { return }
        publishJoinedSession()
    }

    /// Tell the phone this is a live workout, even before the next builder sample.
    /// A process kill right after GO can then resume from `sessionActive`.
    @MainActor
    private func publishJoinedSession() {
        var push = lastPushed
        push.sessionActive = true
        push.sessionSportRaw = sportKind.rawValue
        push.sessionStartedAt = startedAt?.timeIntervalSince1970
        lastPushed = push
        WatchCompanionMirror.shared.pushSensors(push)
    }

    @MainActor
    func finishFromPhone(_ request: PhoneWatchHealthFinish.Request) async {
        remoteEndGrace?.cancel()
        await finishPrimary(
            sport: request.sport,
            startPin: request.startPin,
            hasRoute: request.hasRoute,
            saveRoute: request.saveRoute
        )
    }

    @MainActor
    func abortFromPhone() {
        remoteEndGrace?.cancel()
        // The phone mirror is already gone and this watch is the only recorder.
        // Abort here used to discard that continuation. Finish it instead.
        if mirrorDetached, savedHealthID == nil {
            // The phone still has the track and will attach it after this UUID.
            // Saving the watch log here as well writes a second Health route.
            Task {
                await self.finishPrimary(
                    sport: self.sportKind,
                    startPin: nil,
                    hasRoute: true,
                    saveRoute: false
                )
            }
            return
        }
        abortRequested = true
        abortPrimary()
    }

    @MainActor
    private func clearSessionRefs() {
        session = nil
        builder = nil
        collecting = false
        finishing = false
        abortRequested = false
        phoneJoinedLive = false
        joinedGeneration = 0
        mirrorDetached = false
        // Keep `savedHealthID` and `savedSession`. The phone's abort often arrives after
        // these live refs are gone, and it still needs the UUID resent.
        let endedAt = startedAt
        lastPushed = PhoneWatchSensorPush.Reading()
        WatchCompanionMirror.shared.endLiveLocation()
        var ended = PhoneWatchSensorPush.Reading(sessionActive: false)
        ended.sessionStartedAt = endedAt?.timeIntervalSince1970
        ended.sessionSportRaw = sportKind.rawValue
        WatchCompanionMirror.shared.pushSensors(ended)
        WatchCompanionMirror.shared.apply(.idle())
    }

    /// Phone timed out and is waiting. Resend a saved UUID, or discard and say so.
    /// Do not start a second save on the phone while this primary still has a sample.
    @MainActor
    private func abortPrimary() {
        remoteEndGrace?.cancel()
        if let savedHealthID, let target = session ?? savedSession {
            sendFinished(uuid: savedHealthID, session: target)
            return
        }
        if finishing {
            abortRequested = true
            // Still inside finishWorkout. Saying nothing looks like a discard, and the phone
            // would save its mirror beside this sample.
            if let target = session {
                sendBusy(session: target)
            }
            return
        }
        discard()
    }

    /// Phone asked this primary to be the only saver. Stamp the real sport (trail / indoor)
    /// and finish once, then send the UUID back so the phone can discard its mirror.
    @MainActor
    private func finishPrimary(
        sport: SportKind,
        startPin: GeoPoint?,
        hasRoute: Bool,
        saveRoute: Bool
    ) async {
        remoteEndGrace?.cancel()
        if let savedHealthID, let target = session ?? savedSession {
            sendFinished(uuid: savedHealthID, session: target)
            return
        }
        if finishing || abortRequested { return }
        finishing = true
        if session == nil || session?.state == .ended || session?.state == .stopped {
            await continueAfterMirrorLoss()
        }
        guard let session, let builder else {
            finishing = false
            return
        }
        guard session.state == .running || session.state == .paused else {
            finishing = false
            return
        }
        let watchWillSaveRoute = saveRoute && WatchCompanionMirror.shared.routePoints().count >= 2
        await stamp(builder, sport: sport, startPin: startPin, hasRoute: hasRoute || watchWillSaveRoute)
        if abortRequested {
            discard()
            return
        }
        await withCheckedContinuation { (continuation: CheckedContinuation<Void, Never>) in
            builder.endCollection(withEnd: Date()) { _, _ in
                continuation.resume()
            }
        }
        if abortRequested {
            // endCollection without finishWorkout. Discard so watchOS does not keep a second sample.
            discard()
            return
        }
        let workout: HKWorkout? = await withCheckedContinuation { continuation in
            builder.finishWorkout { workout, _ in
                continuation.resume(returning: workout)
            }
        }
        guard let id = workout?.uuid.uuidString else {
            // Failed save must release the session. Leaving it installed blocks the next workout.
            discard()
            return
        }
        // Set before clearing `finishing`, so an `.ended` callback cannot discard this sample.
        // Keep the session object: abort arrives on it after `clearSessionRefs` nils `session`.
        savedHealthID = id
        savedSession = session
        if saveRoute, let workout {
            let points = WatchCompanionMirror.shared.routePoints()
            if points.count >= 2 {
                try? await AppleHealth.saveRoute(points, workout: workout)
            }
        }
        finishing = false
        sendFinished(uuid: id, session: session)
        clearSessionRefs()
    }

    /// WatchConnectivity delivery goes through the main-actor mirror.
    @MainActor
    private func sendFinished(uuid: String, session: HKWorkoutSession) {
        let data = PhoneWatchHealthFinish.resultData(uuid: uuid)
        session.sendToRemoteWorkoutSession(data: data) { _, _ in }
        WatchCompanionMirror.shared.sendHealthPayload(data)
    }

    private func sendAborted(session: HKWorkoutSession) {
        let data = PhoneWatchHealthFinish.abortedData()
        session.sendToRemoteWorkoutSession(data: data) { _, _ in }
    }

    private func sendBusy(session: HKWorkoutSession) {
        let data = PhoneWatchHealthFinish.busyData()
        session.sendToRemoteWorkoutSession(data: data) { _, _ in }
    }

    /// Retried once. A missed indoor / brand stamp leaves a blank glyph in 健身「训练与练习」.
    @MainActor
    private func stamp(
        _ builder: HKLiveWorkoutBuilder,
        sport: SportKind,
        startPin: GeoPoint?,
        hasRoute: Bool
    ) async {
        let metadata = sport.healthKitFinishMetadata(startPin: startPin, hasRoute: hasRoute)
        let stamped = await withCheckedContinuation { (continuation: CheckedContinuation<Bool, Never>) in
            builder.addMetadata(metadata) { success, _ in
                continuation.resume(returning: success)
            }
        }
        if stamped { return }
        await withCheckedContinuation { (continuation: CheckedContinuation<Void, Never>) in
            builder.addMetadata(metadata) { _, _ in
                continuation.resume()
            }
        }
    }

    func workoutSession(
        _ workoutSession: HKWorkoutSession,
        didReceiveDataFromRemoteWorkoutSession data: [Data]
    ) {
        for blob in data {
            if PhoneWatchHealthFinish.isAbort(blob) {
                Task { @MainActor in
                    // `clearSessionRefs` nils `session` after a save. Abort still arrives on that object.
                    // A detached continuation has a new session; the phone's abort names the dead mirror.
                    guard workoutSession === self.session || workoutSession === self.savedSession || self.mirrorDetached else { return }
                    self.abortFromPhone()
                }
                return
            }
            guard let request = PhoneWatchHealthFinish.parseRequest(blob) else { continue }
            Task { @MainActor in
                guard workoutSession === self.session || self.mirrorDetached else { return }
                await self.finishPrimary(
                    sport: request.sport,
                    startPin: request.startPin,
                    hasRoute: request.hasRoute,
                    saveRoute: request.saveRoute
                )
            }
            return
        }
    }

    func workoutSession(_ workoutSession: HKWorkoutSession, didFailWithError error: Error) {
        Task { @MainActor in
            guard workoutSession === self.session else { return }
            if self.phoneJoinedLive {
                await self.continueAfterMirrorLoss(force: true)
                return
            }
            self.discard()
        }
    }

    func workoutBuilder(_ workoutBuilder: HKLiveWorkoutBuilder, didCollectDataOf collectedTypes: Set<HKSampleType>) {
        // Push fresh sensor values to the phone immediately. Mirrored HealthKit
        // statistics on the phone can lag or coalesce; WCSession sendMessage is
        // the low-latency path for the live training UI.
        let reading = AppleWorkoutRecorder.liveReading(from: workoutBuilder)
        var push = PhoneWatchSensorPush.Reading(
            heartRate: reading.heartRate,
            distance: reading.distance,
            steps: reading.steps,
            energy: reading.energy,
            power: reading.power,
            stride: reading.stride,
            groundContactMilliseconds: reading.groundContactMilliseconds,
            verticalOscillationMillimeters: reading.verticalOscillationMillimeters
        )
        // Dedupe and send only on the main actor so ending the workout cannot
        // race HealthKit's background builder callback on `lastPushed`.
        Task { @MainActor in
            // Match the live builder, not `collecting`: beginCollection awaits
            // with collecting still false, but early samples should already push.
            // discard / release nil `builder`, so ended-session callbacks drop.
            guard self.builder === workoutBuilder else { return }
            let ackToken = WatchCompanionMirror.shared.attachLocation(to: &push)
            // Prewarm collects HR/GPS before GO. Marking that live made the phone
            // skip GO and open the workout screen on its own.
            let joined = self.phoneJoinedLive && self.joinedGeneration == self.launchGeneration
            push.sessionActive = PhoneWatchSessionMark.sessionActive(phoneJoinedLive: joined)
            if joined {
                push.sessionSportRaw = self.sportKind.rawValue
                push.sessionStartedAt = self.startedAt?.timeIntervalSince1970
            }
            if let distance = push.distance { push.distance = distance + self.distanceOffset }
            if let steps = push.steps { push.steps = steps + self.stepsOffset }
            if let energy = push.energy { push.energy = energy + self.energyOffset }
            guard push != self.lastPushed else { return }
            self.lastPushed = push
            WatchCompanionMirror.shared.pushSensors(push, ackToken: ackToken)
        }
    }

    func workoutBuilderDidCollectEvent(_ workoutBuilder: HKLiveWorkoutBuilder) {}
}
