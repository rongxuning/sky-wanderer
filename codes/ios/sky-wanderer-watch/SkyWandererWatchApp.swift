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
        // Same SF Symbols as the phone glass tab bar: figure.run / book / map.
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
    @ObservedObject private var companion = WatchCompanionMirror.shared
    var sport: SportKind
    @State private var started = false
    @State private var ending = false
    @State private var startedAt = Date()

    init(sport: SportKind, teammates: [TeammateProfile]) {
        self.sport = sport
        _ = teammates
    }

    var body: some View {
        let live = companion.snapshot.active ? companion.snapshot : companion.localLive
        TimelineView(.periodic(from: .now, by: 1)) { _ in
            TabView {
                WatchLiveMetricsPage(
                    sportTitle: sport.title,
                    elapsed: companion.snapshot.active ? live.elapsed : max(live.elapsed, Date().timeIntervalSince(startedAt)),
                    distanceMeters: live.distanceMeters,
                    paceSecPerKm: live.paceSecPerKm,
                    heartRate: live.heartRate,
                    cadence: live.cadence,
                    altitudeMeters: live.altitudeMeters,
                    paused: live.paused,
                    status: companion.snapshot.active ? "手机同步" : nil,
                    onEnd: { Task { await end() } }
                )
                .background(CanvasBackground())
                .navigationBarBackButtonHidden(true)
                WatchLiveMapPage(
                    route: live.routePoints,
                    kilometers: live.kilometerMarks,
                    showsUser: live.userFix != nil,
                    userFix: live.userFix,
                    courseDegrees: live.courseDegrees,
                    accuracyMeters: live.accuracyMeters,
                    userName: app.database.accounts.first(where: { $0.retiredAt == nil })?.name ?? ""
                )
                .navigationBarBackButtonHidden(true)
            }
            .tabViewStyle(.verticalPage)
            .navigationBarBackButtonHidden(true)
            .task {
                guard !started else { return }
                started = true
                startedAt = Date()
                WatchMirroredWorkout.shared.startFromWatch(sport)
            }
            .onChange(of: companion.watchWorkoutEndedToken) { _, token in
                guard token > 0 else { return }
                dismiss()
            }
        }
    }

    private func end() async {
        guard !ending else { return }
        ending = true
        await WatchMirroredWorkout.shared.finishFromWatch()
        // Stay on the live page if the primary is still recording.
        if companion.watchWorkoutEndedToken == 0 {
            ending = false
        }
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
    /// This primary was started on the watch, not by phone `startWatchApp`.
    private var watchInitiated = false
    /// Sport the watch user picked. HealthKit configuration cannot carry trail running.
    private var watchSport: SportKind?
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

    /// Watch 训练 tap. Builds the HealthKit primary, mirrors to the phone, and marks the session live.
    @MainActor
    func startFromWatch(_ sport: SportKind) {
        guard session == nil, !beginInFlight else { return }
        watchInitiated = true
        watchSport = sport
        let configuration = HKWorkoutConfiguration()
        configuration.activityType = sport.hkActivity
        configuration.locationType = sport.hkLocationType
        start(configuration)
    }

    @MainActor
    func finishFromWatch() async {
        let points = WatchCompanionMirror.shared.routePoints()
        await finishPrimary(
            sport: watchSport ?? sportKind,
            startPin: points.first,
            hasRoute: points.count >= 2,
            saveRoute: true
        )
    }

    @MainActor
    func start(_ configuration: HKWorkoutConfiguration) {
        if beginInFlight {
            pendingStart = configuration
            return
        }
        guard session == nil else { return }
        beginInFlight = true
        launchGeneration += 1
        // Phone launch is a prewarm until GO. Watch start is already live.
        if watchSport == nil {
            watchInitiated = false
        }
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
        sportKind = watchSport ?? SportKind.from(configuration)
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
            await stamp(builder, sport: sportKind, startPin: nil, hasRoute: true)
            // Warm sensors, then mirror before beginCollection so the phone
            // adopts this session without waiting on the collection handshake.
            session.prepare()
            session.startMirroringToCompanionDevice { [weak self] success, _ in
                guard !success else { return }
                Task { @MainActor in
                    // A late failure after the workout is underway is a dropped phone,
                    // not a reason to throw away the run.
                    guard let self, !self.collecting, !self.mirrorDetached else { return }
                    // Watch-started runs keep recording when the phone is not there to mirror.
                    if self.watchInitiated { return }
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
            if watchInitiated {
                publishJoinedSession()
            }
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
        watchInitiated = false
        watchSport = nil
        if !saved {
            savedHealthID = nil
            savedSession = nil
        }
        self.builder = nil
        self.session = nil
        lastPushed = PhoneWatchSensorPush.Reading()
        WatchCompanionMirror.shared.endLiveLocation()
        WatchCompanionMirror.shared.apply(.idle())
        WatchCompanionMirror.shared.noteWatchWorkoutEnded()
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
            explicitAbort: abortRequested,
            watchInitiated: watchInitiated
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
                    explicitAbort: self.abortRequested,
                    watchInitiated: self.watchInitiated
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
        publishLocalLive(push)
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
        watchInitiated = false
        watchSport = nil
        // Keep `savedHealthID` and `savedSession`. The phone's abort often arrives after
        // these live refs are gone, and it still needs the UUID resent.
        let endedAt = startedAt
        lastPushed = PhoneWatchSensorPush.Reading()
        WatchCompanionMirror.shared.endLiveLocation()
        WatchCompanionMirror.shared.noteWatchWorkoutEnded()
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
        publishFinishedWorkout(healthID: id, workout: workout)
        clearSessionRefs()
    }

    /// Local watch row plus a catch-up payload. Health was already written once by this primary.
    @MainActor
    private func publishFinishedWorkout(healthID: String, workout: HKWorkout?) {
        let start = startedAt ?? workout?.startDate ?? Date()
        let end = workout?.endDate ?? Date()
        let points = WatchCompanionMirror.shared.routePoints()
        let distance = lastPushed.distance ?? workout?.totalDistance?.doubleValue(for: .meter()) ?? 0
        let energy = lastPushed.energy
            ?? workout?.totalEnergyBurned?.doubleValue(for: .kilocalorie())
            ?? 0
        let heart = lastPushed.heartRate ?? 0
        let elapsed = max(1, end.timeIntervalSince(start))
        let steps = lastPushed.steps ?? 0
        let cadence = steps > 0 ? steps / (elapsed / 60) : 0
        let finished = PhoneWatchFinishedWorkout(
            sportRaw: sportKind.rawValue,
            start: start.timeIntervalSince1970,
            end: end.timeIntervalSince1970,
            distanceMeters: distance,
            energyKilocalories: energy,
            averageHeartRate: heart,
            averageCadence: cadence,
            healthKitUUID: healthID,
            route: PhoneWatchLiveSnapshot.compactRoute(points, limit: 80)
        )
        WatchCompanionMirror.shared.sendFinishedWorkout(finished)
        WatchCompanionMirror.shared.onLocalWorkoutFinished?(finished.record())
    }

    @MainActor
    private func publishLocalLive(_ reading: PhoneWatchSensorPush.Reading) {
        let start = startedAt ?? Date()
        let elapsed = max(0, Date().timeIntervalSince(start))
        let distance = reading.distance ?? 0
        let pace = distance > 1 ? elapsed / (distance / 1000) : 0
        let steps = reading.steps ?? 0
        let cadence = elapsed > 0 && steps > 0 ? steps / (elapsed / 60) : 0
        let fix: GeoPoint?
        if let latitude = reading.latitude, let longitude = reading.longitude {
            fix = GeoPoint.valid(
                latitude: latitude,
                longitude: longitude,
                altitude: reading.altitude ?? 0,
                timestamp: nil
            )
        } else {
            fix = nil
        }
        WatchCompanionMirror.shared.noteLocalLive(
            PhoneWatchLiveSnapshot.from(
                sport: sportKind,
                elapsed: elapsed,
                distanceMeters: distance,
                paceSecPerKm: pace,
                heartRate: reading.heartRate ?? 0,
                cadence: cadence,
                altitudeMeters: reading.altitude ?? 0,
                paused: false,
                userFix: fix,
                courseDegrees: reading.courseDegrees,
                accuracyMeters: reading.horizontalAccuracy,
                route: WatchCompanionMirror.shared.routePoints(),
                kilometers: []
            )
        )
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
            if self.phoneJoinedLive || self.watchInitiated {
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
            push.sessionActive = PhoneWatchSessionMark.sessionActive(
                phoneJoinedLive: joined,
                watchInitiated: self.watchInitiated
            )
            if joined || self.watchInitiated {
                push.sessionSportRaw = self.sportKind.rawValue
                push.sessionStartedAt = self.startedAt?.timeIntervalSince1970
            }
            if let distance = push.distance { push.distance = distance + self.distanceOffset }
            if let steps = push.steps { push.steps = steps + self.stepsOffset }
            if let energy = push.energy { push.energy = energy + self.energyOffset }
            guard push != self.lastPushed else { return }
            self.lastPushed = push
            WatchCompanionMirror.shared.pushSensors(push, ackToken: ackToken)
            if self.watchInitiated || joined {
                self.publishLocalLive(push)
            }
        }
    }

    func workoutBuilderDidCollectEvent(_ workoutBuilder: HKLiveWorkoutBuilder) {}
}
