import Combine
import CoreLocation
import CoreMotion
import Foundation
import HealthKit

/// Where the current heart-rate number can come from. The phone has no sensor of its own.
enum LiveHeartSource: Equatable {
    case unknown
    case watch
    case none
}

/// Lock-screen activity. The phone app sets this; the watch leaves it nil.
@MainActor
protocol LiveActivitySink: AnyObject {
    func noteLive(
        sportTitle: String,
        elapsed: TimeInterval,
        distanceMeters: Double,
        paceSecPerKm: Double,
        heartRate: Double,
        paused: Bool
    )
    func endLive()
}

@MainActor
final class LiveSession: ObservableObject {
    enum Phase {
        case idle
        case running
        case finished
    }

    let sport: SportKind
    let plannedRoute: [GeoPoint]
    let memberProfiles: [TeammateProfile]

    @Published var phase: Phase = .idle
    @Published var paused = false
    /// True while the end-review sheet is up. `resume()` is refused until it is released.
    @Published private(set) var reviewHold = false
    @Published var simulating = false
    @Published var statusText = ""
    @Published var elapsed: TimeInterval = 0
    @Published var distanceMeters: Double = 0
    @Published var paceSecPerKm: Double = 0
    @Published var heartRate: Double = 0
    /// `.none` means this session has no heart-rate sensor. Never filled from older Health samples.
    @Published var heartSource: LiveHeartSource = .unknown
    @Published var cadence: Double = 0
    @Published var energyKilocalories: Double = 0
    @Published var elevationGainMeters: Double = 0
    @Published var elevationLossMeters: Double = 0
    /// Latest GPS altitude in meters. The watch companion screen shows this as 实时海拔.
    @Published var altitudeMeters: Double = 0
    /// Heart-rate samples taken while moving. The live sheet plots these.
    @Published private(set) var heartSeries: [SeriesPoint] = []
    /// Cadence samples taken while moving, in steps per minute.
    @Published private(set) var cadenceSeries: [SeriesPoint] = []
    /// Instantaneous GPS pace, seconds per kilometer. Empty until speed is known.
    @Published private(set) var paceSeries: [SeriesPoint] = []
    /// Cumulative pace, elapsed moving time ÷ distance. The live chart's 平均 line.
    @Published private(set) var averagePaceSeries: [SeriesPoint] = []
    /// Downsampled for the map. The saved record and the HealthKit route use `recordedRoute`.
    @Published var route: [GeoPoint] = []
    /// Latest accepted fix. The live map recenters on this, including before the track has two points.
    @Published var userFix: GeoPoint?
    /// Degrees clockwise from true north for the live user puck. `nil` until a course exists.
    @Published var courseDegrees: Double?
    /// Horizontal accuracy in meters for the live puck signal fan. Lower is stronger GPS.
    @Published var accuracyMeters: Double?
    @Published var splits: [KilometerSplit] = []
    /// Where each full kilometer ended. The live map draws one numbered disc per entry.
    @Published private(set) var kilometerMarks: [KilometerMarker] = []
    @Published var teammates: [TeammateLive] = []
    /// Which device owns training sensors for this session (watch preferred when armed).
    @Published private(set) var sensorSource: LiveSensorSource
    /// True when the session is watch-sourced and WatchConnectivity pushes look stale/unreachable.
    @Published private(set) var watchSyncStale = false
    private(set) var routeSaveWarning: String?
    weak var liveActivity: LiveActivitySink?
    /// Phone → Watch live mirror. The watch target leaves this nil.
    weak var watchMirror: PhoneWatchLiveSink?

    private let recorder = AppleWorkoutRecorder()
    private let sync: TeammateSync
    /// Logged-in live room. Sharing starts even when the member list is still empty.
    private let sharesPresence: Bool
    private let pedometer = CMPedometer()
    private let altimeter = CMAltimeter()
    private let location = CLLocationManager()
    private let locationProxy = LocationProxy()
    /// HealthKit samples from the watch or a Bluetooth strap while this session runs.
    private let heartProbe = AppleHealth.LiveHeartProbe()
    private var timer: Timer?
    private var startedAt = Date()
    private var runningSince: Date?
    private var banked: TimeInterval = 0
    private var gpsDistance = 0.0
    private var healthDistance = 0.0
    /// HealthKit totals include a cached-to-live snap. The baseline absorbs that jump.
    private var healthDistanceCounter = TrackNoise.CumulativeCounter()
    private var healthEnergyCounter = TrackNoise.CumulativeCounter()
    /// Fresh fix from GPS prep. The workout starts here instead of on a cached point.
    private var openingFix: CLLocation?
    private var lastLocation: CLLocation?
    private var lastAltitude: Double?
    /// Thresholded climb/drop. Raw GPS altitude still updates `altitudeMeters` for display.
    private var elevationTotals = ElevationNoise.Totals()
    /// Relative altitude from the barometer, once a sample has arrived.
    private var barometerRelative: Double?
    /// GPS altitude at the first barometer sample. Chart altitudes are anchor + relative.
    private var barometerAnchor: Double?
    /// Short window so a one-second pressure pulse (traffic under a bridge) does not count.
    private var barometerWindow: [Double] = []
    /// True after climb totals have been reset onto the barometer.
    private var usesBarometerClimb = false
    /// False after `stopAltimeter`, so a late callback cannot feed the simulation.
    private var acceptBarometer = false
    /// `paceSecPerKm` came from a speed sample, not from elapsed ÷ distance.
    private var paceFromSpeed = false
    /// Core Location reported the current pace. A rolling distance window must not cover it.
    private var paceFromDeviceSpeed = false
    /// Recent (moving time, distance) pairs for the live pace when the watch sends no speed.
    private var paceSamples: [(elapsed: TimeInterval, distance: Double)] = []
    /// Moving time of the last GPS speed sample. Stale speed is not a realtime pace point.
    private var paceSpeedElapsed: TimeInterval = -1
    /// First fix after resume is the cached pre-pause coordinate. Do not anchor on it.
    private var ignoreNextLocation = false
    /// Samples stamped before this were taken during the pause.
    private var resumeAnchorDate = Date.distantPast
    private var splitStartDistance = 0.0
    private var splitStartElapsed: TimeInterval = 0
    private var splitStartEnergy = 0.0
    private var splitHearts: [Double] = []
    private var splitCadences: [Double] = []
    private var strideSeries: [SeriesPoint] = []
    private var elevationSeries: [SeriesPoint] = []
    private var contactSeries: [SeriesPoint] = []
    private var powerSeries: [SeriesPoint] = []
    private var oscillationSeries: [SeriesPoint] = []
    private var stepCount = 0.0
    /// Watch step totals. Phone pedometer cadence is ignored while this window is still fresh.
    private var watchStepsAnchor: (count: Double, date: Date)?
    private var watchCadenceFreshUntil = Date.distantPast
    /// WCSession heart pushes are fresher than mirrored HealthKit / probe.
    private var heartPushFreshUntil = Date.distantPast
    /// WCSession steps / energy / running-dynamics pushes. Kept separate from
    /// heart so a step-only payload cannot block HealthKit heart updates.
    private var metricsPushFreshUntil = Date.distantPast
    private static let sensorPushHoldSeconds: TimeInterval = 4
    private var latestPower = 0.0
    private var latestStride = 0.0
    private var latestContact = 0.0
    private var latestOscillation = 0.0
    private var simHeading = 0.4
    private var simPoint = SampleLibrary.plannedRoutes(around: MapOrigin.fallback)[0].points.first ?? MapOrigin.fallback
    private var sampleTick = 0
    private var usedApple = false
    /// Mirrored watch session is producing this workout. Phone pedometer is only the fallback.
    private var preferWatchMetrics = false
    /// Phone recorder start or a watch takeover is in flight. A late mirror waits in `pendingMirror`.
    private var recorderBusy = false
    private var pendingMirror: HKWorkoutSession?
    private var leavingApple = false
    /// Phone-source background task that tries to promote to a mirrored watch workout.
    private var watchPromoteTask: Task<Void, Never>?
    /// True while `promoteToWatch` is waiting for a confirming sensor push.
    private var awaitingPromoteConfirm = false
    /// Set by `applySensorPush` when a confirming sample arrives during the promote window.
    private var promotionConfirmed = false
    /// Set when the mirrored session fails while a promote confirm window is open.
    private var promotionAborted = false
    private static let watchPromoteConfirmSeconds: TimeInterval = 8
    /// Phone GPS radio kept on only so iOS does not suspend a watch-sourced workout.
    /// Fixes from this manager are not written into the track.
    private var keepingAlive = false
    /// Mirrored Health session already ended. Finish goes to the watch over WatchConnectivity.
    private var shouldFinishWatchOverConnectivity = false
    /// Watch `didFail` while the watch may still be recording. Demote only if pushes stop.
    private var watchFailureTask: Task<Void, Never>?
    private var lastWatchPushAt = Date.distantPast
    /// Watch workout start from the first live push. The phone's GO time is earlier.
    private(set) var watchSessionStartedAt: TimeInterval?
    /// Second `stopLocal` (watch end racing the complete button) returns this row.
    private var stoppedRecord: WorkoutRecord?
    private var teammatesStarted = false
    /// Every accepted point. Display uses a downsample of this.
    private var recordedRoute: [GeoPoint] = []
    /// Indoor pin retries after a location failure while still waiting for a gym fix.
    private var startPinRetries = 0
    /// Horizontal accuracy ceiling for the gym / indoor list pin.
    /// Approximate Location and indoor Wi‑Fi often report 500–3000 m; a neighborhood
    /// map is still better than an empty plate. Outdoor track recording keeps its
    /// own tighter filter in `TrackNoise`.
    private static let indoorPinMaxAccuracyMeters = 3000.0
    /// Live indoor fixes must be recent. `startUpdatingLocation` can replay an
    /// hours-old last-known fix first, which would otherwise end the search.
    private static let indoorLiveFixMaxAge: TimeInterval = 5 * 60

    init(
        sport: SportKind,
        plannedRoute: [GeoPoint],
        teammates: [TeammateProfile],
        sensorSource: LiveSensorSource = .phone,
        sync: TeammateSync? = nil,
        sharesPresence: Bool = false
    ) {
        self.sport = sport
        recorder.tagsTrailRun = sport == .trailRunning
        self.plannedRoute = plannedRoute
        self.memberProfiles = teammates
        self.sensorSource = sensorSource
        self.sync = sync ?? LocalTeammateSimulator()
        self.sharesPresence = sharesPresence
        simPoint = MapOrigin.fallback
    }

    /// Wall-clock start. The phone uses it to ignore a stale "workout ended" push.
    var workoutStartedAt: Date { startedAt }

    var currentSplit: KilometerSplit {
        let deltaDistance = max(0, distanceMeters - splitStartDistance)
        let deltaTime = max(0, elapsed - splitStartElapsed)
        let pace = deltaDistance > 15 ? deltaTime / (deltaDistance / 1000) : 0
        return KilometerSplit(
            index: splits.count + 1,
            paceSecPerKm: pace,
            cadence: mean(splitCadences),
            heartRate: mean(splitHearts),
            partial: true,
            energyKilocalories: burnedThisSplit,
            distanceMeters: deltaDistance,
            durationSeconds: deltaTime
        )
    }

    /// Active kilocalories since the current kilometer started.
    private var burnedThisSplit: Double {
        let burned = energyKilocalories - splitStartEnergy
        guard burned.isFinite, burned > 0 else { return 0 }
        return burned
    }

    func start() async {
        guard phase == .idle else { return }
        phase = .running
        startedAt = Date()
        runningSince = Date()
        seedOpeningAnchor()
        wireCallbacks()
        attachWatchSensorSink()
        startTimer()
        publishLive()
        // Location stays off until HealthKit either starts or we choose simulation.
        // Points collected before that choice were being kept, then simulation jumped
        // to the fallback origin and appended a fake track onto them.
        if AppleHealth.available {
            do {
                // Watch-sourced: join GPS-phase / GO prewarm while Health auth runs.
                // Phone-sourced: do not launch the watch here — upgrade monitor promotes later.
                installLateMirrorHandler()
                async let watchMirror = adoptWatchAtStartIfNeeded()
                try await AppleHealth.authorize()
                guard phase == .running else { return }
                // Heart probe always runs; phone GPS/pedometer/altimeter only when
                // this session is phone-sourced. Watch source adopts mirrored metrics.
                startHeartProbe()
                if sensorSource == .phone {
                    startPedometer()
                    startLocation()
                    startAltimeter()
                }
                if await watchMirror {
                    finishStartArming()
                    return
                }
                guard phase == .running else { return }
                // Watch was armed at GO but mirror never arrived — fall back to phone sensors.
                if sensorSource == .watch {
                    demoteWatchToPhone(status: "手表未就绪，已改用手机")
                }
                recorderBusy = true
                do {
                    try await recorder.start(sport: sport)
                } catch {
                    recorderBusy = false
                    guard phase == .running else { return }
                    if await adoptPendingMirror() {
                        finishStartArming()
                        return
                    }
                    beginSimulation("健康数据没有启动，已改用本地模拟")
                    return
                }
                recorderBusy = false
                guard phase == .running else {
                    // stop() already kept a record with no HealthKit id. Do not save this session.
                    recorder.discard()
                    dropPendingMirror()
                    return
                }
                usedApple = true
                // Stay `.unknown` until a sample arrives or the sheet times out to 「无来源」.
                // A lingering watch workout or Bluetooth strap can still feed HealthKit.
                heartSource = .unknown
                simulating = false
                statusText = ""
                if await adoptPendingMirror() {
                    finishStartArming()
                    return
                }
                if !recorder.isSessionOpen, !preferWatchMetrics {
                    beginSimulation("健康数据没有启动，已改用本地模拟")
                    return
                }
            } catch {
                guard phase == .running else { return }
                beginSimulation("健康数据没有启动，已改用本地模拟")
            }
        } else {
            beginSimulation("这台设备没有健康数据，已改用本地模拟")
        }
        guard phase == .running else { return }
        finishStartArming()
    }

    /// After GO arming settles: start phone→watch upgrade polling when still phone-sourced.
    private func finishStartArming() {
        if sensorSource == .watch {
            startWatchKeepAlive()
        } else if sensorSource == .phone {
            startWatchUpgradeMonitor()
        }
        scheduleTeammates()
    }

    /// Reads heart-rate samples written during this workout (mirrored watch, lingering
    /// watch session, or a paired Bluetooth strap). Does not invent older resting samples.
    /// GPS-phase recognition may already have seen a BPM; recording into `heartSeries`
    /// still starts only on the post-GO tick loop below.
    private func startHeartProbe() {
        heartProbe.onHeart = { [weak self] bpm in
            Task { @MainActor in
                self?.applyProbedHeart(bpm)
            }
        }
        heartProbe.start(from: startedAt)
        #if os(iOS)
        // Seed the live number from GPS recognition so the sheet is not blank
        // while the first in-workout sample arrives. Series recording waits for tick().
        if let prewarm = WatchLink.shared.takePrewarmHeartBPM(), prewarm > 0 {
            noteHeart(prewarm)
        }
        WatchLink.shared.onSensorReading = { [weak self] reading in
            self?.applySensorPush(reading)
        }
        #endif
    }

    /// Takes watch samples as soon as the phone workout is running, including the
    /// window before HealthKit authorization. Clears GPS/GO arming so a later
    /// process-kill resume is not blocked.
    private func attachWatchSensorSink() {
        #if os(iOS)
        WatchLink.shared.onSensorReading = { [weak self] reading in
            self?.applySensorPush(reading)
        }
        #endif
    }

    private func applyProbedHeart(_ bpm: Double) {
        guard phase == .running, !paused, !simulating, !leavingApple else { return }
        guard bpm > 0 else { return }
        // A live WCSession heart sample is newer than HealthKit probe sync.
        guard !heartPushIsFresh else { return }
        noteHeart(bpm)
    }

    /// Direct WatchConnectivity samples from the watch builder. Prefer these over
    /// HealthKit sync when both arrive for the same beat.
    private func applySensorPush(_ reading: PhoneWatchSensorPush.Reading) {
        guard phase == .running, !paused, !simulating, !leavingApple else { return }
        if awaitingPromoteConfirm {
            let heartOK = (reading.heartRate ?? 0) > 0
            let distanceOK = (reading.distance ?? 0) > 0
            if reading.hasLocation || heartOK || distanceOK {
                promotionConfirmed = true
            }
        }
        let hold = Date().addingTimeInterval(Self.sensorPushHoldSeconds)
        if let heart = reading.heartRate, heart > 0 {
            noteHeart(heart)
            heartPushFreshUntil = hold
        }
        var metricsTouched = false
        if preferWatchMetrics, let steps = reading.steps {
            noteWatchSteps(steps)
            metricsTouched = true
        }
        if let energy = reading.energy, energy > 0 {
            noteHealthEnergy(energy)
            metricsTouched = true
        }
        if let power = reading.power, power > 0 {
            latestPower = power
            metricsTouched = true
        }
        if let stride = reading.stride, stride > 0 {
            latestStride = stride
            metricsTouched = true
        }
        if let contact = reading.groundContactMilliseconds, contact > 0 {
            latestContact = contact
            metricsTouched = true
        }
        if let oscillation = reading.verticalOscillationMillimeters, oscillation > 0 {
            latestOscillation = oscillation
            metricsTouched = true
        }
        if let distance = reading.distance {
            noteHealthDistance(distance)
            refreshDistance()
        }
        if watchSessionStartedAt == nil, let started = reading.sessionStartedAt, started > 0 {
            watchSessionStartedAt = started
        }
        if sensorSource == .watch {
            lastWatchPushAt = Date()
            watchFailureTask?.cancel()
            watchFailureTask = nil
            applyWatchLocationPush(reading)
        }
        if metricsTouched {
            metricsPushFreshUntil = hold
        }
    }

    /// Apply backlog trail first (oldest → newest), then the latest fix with its watch timestamp.
    private func applyWatchLocationPush(_ reading: PhoneWatchSensorPush.Reading) {
        if let trail = reading.locationTrail {
            for row in trail {
                if let fix = Self.location(fromTrailRow: row) {
                    applyTrainingFix(fix, fromWatch: true)
                }
            }
        }
        guard reading.hasLocation else { return }
        let timestamp = reading.locationTimestamp.map { Date(timeIntervalSince1970: $0) } ?? Date()
        let fix = CLLocation(
            coordinate: CLLocationCoordinate2D(
                latitude: reading.latitude!,
                longitude: reading.longitude!
            ),
            altitude: reading.altitude ?? 0,
            horizontalAccuracy: reading.horizontalAccuracy ?? -1,
            verticalAccuracy: -1,
            course: reading.courseDegrees ?? -1,
            speed: -1,
            timestamp: timestamp
        )
        applyTrainingFix(fix, fromWatch: true)
        watchSyncStale = false
    }

    /// Trail row: `[lat, lon, alt, acc, course, ts]`.
    private static func location(fromTrailRow row: [Double]) -> CLLocation? {
        guard row.count >= 6 else { return nil }
        let lat = row[0], lon = row[1], alt = row[2], acc = row[3], course = row[4], ts = row[5]
        guard lat.isFinite, lon.isFinite, acc.isFinite, acc >= 0, ts.isFinite else { return nil }
        return CLLocation(
            coordinate: CLLocationCoordinate2D(latitude: lat, longitude: lon),
            altitude: alt.isFinite ? alt : 0,
            horizontalAccuracy: acc,
            verticalAccuracy: -1,
            course: course.isFinite ? course : -1,
            speed: -1,
            timestamp: Date(timeIntervalSince1970: ts)
        )
    }

    private var heartPushIsFresh: Bool {
        Date() < heartPushFreshUntil
    }

    private var metricsPushIsFresh: Bool {
        Date() < metricsPushFreshUntil
    }

    private func noteHeart(_ bpm: Double) {
        heartRate = bpm
        if heartSource == .unknown || heartSource == .none {
            heartSource = .watch
        }
    }

    /// Only watch-sourced GO launches the companion immediately.
    private func adoptWatchAtStartIfNeeded() async -> Bool {
        guard sensorSource == .watch else { return false }
        return await adoptMirroredWatch()
    }

    /// Phone asks the paired watch to record this workout. False on watchOS, with no watch, or if mirroring does not start.
    /// Phone-sourced sessions go through the promote confirm window so GPS stops only after success.
    private func adoptMirroredWatch() async -> Bool {
        #if os(iOS)
        guard let mirrored = await WatchWorkoutBridge.mirroredSession(for: sport) else { return false }
        if sensorSource == .phone {
            await promoteToWatch(session: mirrored)
            return sensorSource == .watch
        }
        return await takeOverMirrored(mirrored)
        #else
        return false
        #endif
    }

    /// After the mirror wait times out, the watch may still enter workout mode.
    /// Keep that session instead of ending it, and switch off the phone-only builder.
    private func installLateMirrorHandler() {
        #if os(iOS)
        WatchMirrorGate.shared.onLateMirror = { [weak self] session in
            Task { @MainActor in
                guard let self else {
                    PhoneWatchHealthFinish.stopRemote(session)
                    return
                }
                guard self.phase == .running, !self.leavingApple else {
                    PhoneWatchHealthFinish.stopRemote(session)
                    return
                }
                if self.recorderBusy {
                    if self.pendingMirror == nil {
                        self.pendingMirror = session
                    } else {
                        PhoneWatchHealthFinish.stopRemote(session)
                    }
                    return
                }
                await self.adoptOrPromoteMirrored(session)
            }
        }
        #endif
    }

    private func clearLateMirrorHandler() {
        #if os(iOS)
        WatchMirrorGate.shared.onLateMirror = nil
        #endif
        dropPendingMirror()
    }

    private func dropPendingMirror() {
        if let pending = pendingMirror {
            PhoneWatchHealthFinish.stopRemote(pending)
        }
        pendingMirror = nil
    }

    /// Takes the mirror that arrived while the phone recorder was starting, if any.
    private func adoptPendingMirror() async -> Bool {
        guard let late = pendingMirror else { return false }
        pendingMirror = nil
        return await adoptOrPromoteMirrored(late)
    }

    /// Watch-sourced: adopt immediately. Phone-sourced: promote with confirm window (stops phone GPS).
    @discardableResult
    private func adoptOrPromoteMirrored(_ mirrored: HKWorkoutSession) async -> Bool {
        #if os(iOS)
        if sensorSource == .phone {
            await promoteToWatch(session: mirrored)
            return sensorSource == .watch
        }
        return await takeOverMirrored(mirrored)
        #else
        mirrored.end()
        return false
        #endif
    }

    /// Mid-workout phone→watch upgrade: adopt mirror, wait for a confirming sample, then stop phone sensors.
    private func promoteToWatch(session: HKWorkoutSession) async {
        #if os(iOS)
        guard phase == .running, !leavingApple, sensorSource == .phone else {
            PhoneWatchHealthFinish.stopRemote(session)
            return
        }
        promotionConfirmed = false
        promotionAborted = false
        awaitingPromoteConfirm = true
        defer { awaitingPromoteConfirm = false }

        let ok = await takeOverMirrored(session)
        guard ok else {
            // takeOverMirrored may have discarded the phone builder before failing.
            if phase == .running, sensorSource == .phone, !leavingApple, !paused {
                startPedometer()
                startLocation()
                startAltimeter()
                await restartPhoneHealthRecorder()
            }
            return
        }
        guard phase == .running, !leavingApple, sensorSource == .phone else { return }

        let deadline = Date().addingTimeInterval(Self.watchPromoteConfirmSeconds)
        while Date() < deadline {
            if leavingApple || phase != .running || promotionAborted { return }
            if promotionConfirmed {
                stopLocationUpdates()
                sensorSource = .watch
                pedometer.stopUpdates()
                preferWatchMetrics = true
                watchSyncStale = false
                statusText = ""
                cancelWatchPromoteMonitor()
                startWatchKeepAlive()
                return
            }
            try? await Task.sleep(nanoseconds: 200_000_000)
        }

        // Timeout: discard watch mirror, keep phone as the source.
        // `takeOverMirrored` already discarded the phone builder — restart it.
        guard phase == .running, !leavingApple, !promotionAborted else { return }
        preferWatchMetrics = false
        usedApple = false
        promotionConfirmed = false
        recorder.discard()
        statusText = "手表未就绪，继续用手机"
        installLateMirrorHandler()
        if sensorSource == .phone, !paused {
            startPedometer()
            startLocation()
            startAltimeter()
            await restartPhoneHealthRecorder()
        }
        #else
        session.end()
        #endif
    }

    /// After a failed promote, open a fresh phone HealthKit workout builder again.
    private func restartPhoneHealthRecorder() async {
        #if os(iOS)
        guard phase == .running, sensorSource == .phone, !leavingApple, !simulating else { return }
        guard AppleHealth.available, !recorder.isSessionOpen, !recorderBusy else { return }
        recorderBusy = true
        defer { recorderBusy = false }
        do {
            try await recorder.start(sport: sport)
            guard phase == .running, sensorSource == .phone, !leavingApple else {
                recorder.discard()
                return
            }
            usedApple = true
            heartSource = .unknown
        } catch {
            // Phone GPS / pedometer still run; metrics stay local until Health recovers.
        }
        #endif
    }

    /// Background poll: while phone-sourced, try to launch/adopt a watch workout and promote.
    private func startWatchUpgradeMonitor() {
        #if os(iOS)
        cancelWatchPromoteMonitor()
        guard sensorSource == .phone else { return }
        watchPromoteTask = Task { @MainActor [weak self] in
            while let self, !Task.isCancelled,
                  self.phase == .running,
                  self.sensorSource == .phone,
                  !self.leavingApple {
                if await WatchLink.shared.canLaunchWatchApp() {
                    WatchWorkoutBridge.kickoffTraining(for: self.sport)
                    if let mirrored = await WatchWorkoutBridge.mirroredSession(for: self.sport) {
                        await self.promoteToWatch(session: mirrored)
                        if self.sensorSource == .watch { return }
                    }
                }
                try? await Task.sleep(nanoseconds: 15_000_000_000)
            }
        }
        #endif
    }

    private func cancelWatchPromoteMonitor() {
        watchPromoteTask?.cancel()
        watchPromoteTask = nil
    }

    /// Adopts a mirrored watch session, discarding any phone-only builder first.
    /// On false the session has already been ended, so callers never own it afterward.
    private func takeOverMirrored(_ mirrored: HKWorkoutSession) async -> Bool {
        #if os(iOS)
        recorderBusy = true
        defer { recorderBusy = false }
        guard phase == .running, !leavingApple, !simulating else {
            PhoneWatchHealthFinish.stopRemote(mirrored)
            return false
        }
        if preferWatchMetrics {
            // A watch session already drives this workout. Reject the extra one.
            mirrored.end()
            return false
        }
        if recorder.isSessionOpen {
            recorder.discard()
        }
        do {
            try await recorder.adoptMirrored(mirrored, preferredSport: sport)
        } catch {
            recorder.discard()
            return false
        }
        guard phase == .running else {
            recorder.discard()
            return false
        }
        usedApple = true
        preferWatchMetrics = true
        heartSource = .watch
        simulating = false
        statusText = ""
        clearLateMirrorHandler()
        return true
        #else
        mirrored.end()
        return false
        #endif
    }

    private func scheduleTeammates() {
        Task { @MainActor [weak self] in
            try? await Task.sleep(nanoseconds: 3_000_000_000)
            guard let self, self.phase == .running, !self.teammatesStarted else { return }
            if let location = self.lastLocation {
                self.startTeammates(at: GeoPoint(
                    latitude: location.coordinate.latitude,
                    longitude: location.coordinate.longitude,
                    altitude: location.altitude,
                    timestamp: location.timestamp
                ))
            } else {
                self.startTeammates(at: MapOrigin.fallback)
            }
        }
    }

    /// Foreground return. Elapsed time is derived from the clock, and location is started again if the system stopped it.
    func catchUp() {
        guard phase == .running else { return }
        elapsed = movingTime(at: Date())
        publishLive()
        guard !paused, !simulating else { return }
        guard sensorSource == .phone else { return }
        let status = location.authorizationStatus
        guard status == .authorizedAlways || status == .authorizedWhenInUse else { return }
        startLocation()
    }

    func pause() {
        guard phase == .running, !paused else { return }
        let now = Date()
        elapsed = movingTime(at: now)
        banked = elapsed
        runningSince = nil
        paused = true
        if sensorSource == .phone {
            stopLocationUpdates()
        }
        lastLocation = nil
        lastAltitude = nil
        // Drop the altitude baseline so resume does not credit pause-time GPS
        // wander as climb/descent. Cumulative gain/loss stay as-is.
        elevationTotals.baselineMeters = nil
        // The altimeter keeps running. noteBarometer still refreshes the median
        // while paused, and this nil baseline makes the first sample after resume
        // a new zero instead of booking the pause as climb or descent.
        if usedApple { recorder.pause() }
        pedometer.stopUpdates()
        publishLive()
    }

    /// Pauses the clock and keeps it paused until the end review is answered.
    func holdForReview() {
        pause()
        reviewHold = true
    }

    /// 返回训练 leaves the workout paused; the user resumes it explicitly.
    func releaseReviewHold() {
        reviewHold = false
    }

    func resume() {
        guard phase == .running, paused, !reviewHold else { return }
        let now = Date()
        // Keep a short window for the batch HealthKit had not delivered yet.
        // The minutes spent paused are not part of that window, so a cached jump
        // cannot hide in them.
        healthDistanceCounter.allowLateBatch(now: now)
        healthEnergyCounter.allowLateBatch(now: now)
        runningSince = now
        paused = false
        if usedApple { recorder.resume() }
        publishLive()
        guard !simulating else { return }
        guard sensorSource == .phone else { return }
        startPedometer()
        ignoreNextLocation = true
        resumeAnchorDate = Date()
        startLocation()
    }

    /// True after `stopLocal` while the HealthKit builder is still open for commit or discard.
    private var healthCommitPending = false

    /// Stops sensors and builds the local record. Keeps the HealthKit builder open so the
    /// caller can save to Sky first, then `commitHealthWrite()` or `abandonHealthWrite()`.
    func stopLocal() -> WorkoutRecord {
        if let stoppedRecord { return stoppedRecord }
        // Mark leaving / finished before tearing down the recorder so an onFailure
        // during discard / finish cannot demote watch→phone.
        leavingApple = true
        watchFailureTask?.cancel()
        watchFailureTask = nil
        cancelWatchPromoteMonitor()
        awaitingPromoteConfirm = false
        let stoppedAt: Date
        if phase == .running {
            let now = Date()
            elapsed = movingTime(at: now)
            banked = elapsed
            runningSince = nil
            stoppedAt = now
        } else {
            stoppedAt = startedAt.addingTimeInterval(max(0, elapsed))
        }
        phase = .finished
        timer?.invalidate()
        pedometer.stopUpdates()
        seedIndoorStartPinIfNeeded()
        stopKeepAlive()
        stopLocationUpdates()
        stopAltimeter()
        heartProbe.stop()
        heartProbe.onHeart = nil
        #if os(iOS)
        WatchLink.shared.onSensorReading = nil
        #endif
        scrubStationaryTrack()
        let leftover = distanceMeters - splitStartDistance
        if Format.showsListedKilometer(leftover) {
            closeSplit(distance: leftover, partial: true)
        }
        clearLateMirrorHandler()
        healthCommitPending = usedApple
        sync.stop()
        liveActivity?.endLive()
        watchMirror?.endLive()
        let record = makeRecord(healthID: nil, stoppedAt: stoppedAt)
        stoppedRecord = record
        return record
    }

    /// Writes the open builder into Health / Fitness. Call only after the local Sky row is saved.
    @discardableResult
    func commitHealthWrite() async -> String? {
        #if os(iOS)
        if sensorSource == .watch, shouldFinishWatchOverConnectivity || recorder.needsRemoteWatchFinish {
            shouldFinishWatchOverConnectivity = false
            healthCommitPending = false
            usedApple = false
            recorder.releaseEndedMirror()
            return await finishWatchOverConnectivity()
        }
        #endif
        guard healthCommitPending else { return nil }
        healthCommitPending = false
        usedApple = false
        let outcome = await recorder.finish(route: recordedRoute)
        if let routeError = outcome.routeError {
            routeSaveWarning = "路线没有写入健康：\(routeError)"
            statusText = routeSaveWarning ?? ""
        }
        return outcome.healthID
    }

    #if os(iOS)
    /// The phone mirror is already dead. The watch still holds the workout.
    private func finishWatchOverConnectivity() async -> String? {
        let route = recordedRoute
        let id = await WatchLink.shared.requestWatchFinish(
            sport: sport,
            startPin: route.first,
            hasRoute: route.count >= 2,
            saveRoute: true
        )
        return id
    }
    #endif

    /// Takes the mirror the phone held because the watch started the workout.
    func adoptWatchStartedMirror() async {
        #if os(iOS)
        guard let mirrored = WatchMirrorGate.shared.takeWatchStartedMirror() else { return }
        let heldPreference = preferWatchMetrics
        // `joinRunningWatch` already prefers watch metrics. Adoption must still take this mirror.
        preferWatchMetrics = false
        let adopted = await takeOverMirrored(mirrored)
        if !adopted {
            preferWatchMetrics = heldPreference
        }
        #endif
    }

    /// Phone was killed and came back while the watch was still recording.
    func joinRunningWatch(startedAt start: Date) {
        guard phase == .idle else { return }
        phase = .running
        startedAt = start
        runningSince = start
        banked = 0
        elapsed = movingTime(at: Date())
        shouldFinishWatchOverConnectivity = true
        preferWatchMetrics = true
        heartSource = .watch
        simulating = false
        wireCallbacks()
        attachWatchSensorSink()
        startTimer()
        startHeartProbe()
        startWatchKeepAlive()
        #if os(iOS)
        WatchLink.shared.requestTrailReplay()
        #endif
        publishLive()
    }

    func ingestWatchReading(_ reading: PhoneWatchSensorPush.Reading) {
        applySensorPush(reading)
    }

    /// Drops the open builder without writing to Health. No-op when already committed.
    func abandonHealthWrite() {
        guard healthCommitPending else { return }
        healthCommitPending = false
        usedApple = false
        recorder.discard()
    }

    /// Local finalize + discard any open Health session (no write-back). Prefer
    /// `stopLocal` + `commitHealthWrite` on the phone complete path.
    func stop() async -> WorkoutRecord {
        let record = stopLocal()
        abandonHealthWrite()
        return record
    }

    /// Drops an in-place GPS nest so the saved record and Health route are not a scribble.
    private func scrubStationaryTrack() {
        let cleaned = TrackNoise.scrubStationaryDrift(recordedRoute)
        guard cleaned.count != recordedRoute.count else { return }
        recordedRoute = cleaned
        route = Self.displayRoute(recordedRoute)
        guard recordedRoute.count < 2 else { return }
        // The collapsed path is GPS wander. The watch builder's walking distance
        // is a separate measurement and stays, so a short effort the phone GPS
        // rejected is still the saved distance.
        gpsDistance = 0
        distanceMeters = healthDistance
        elevationGainMeters = 0
        elevationLossMeters = 0
        elevationTotals = ElevationNoise.Totals()
        if let only = recordedRoute.first {
            elevationTotals.baselineMeters = only.altitude
            lastAltitude = only.altitude
            altitudeMeters = only.altitude
        }
        kilometerMarks = []
        splits = []
        splitStartDistance = 0
        splitStartElapsed = 0
        splitStartEnergy = 0
        splitHearts = heartSeries.map(\.value).filter { $0 > 0 }
        splitCadences = cadenceSeries.map(\.value).filter { $0 > 0 }
        // Per-kilometer clocks belonged to the GPS path just dropped. A kept
        // distance of a kilometer or more has no split times, so the table stays
        // empty instead of one row timed from the previous kilometer.
        if distanceMeters >= 1000 {
            splitStartDistance = distanceMeters
            splitStartElapsed = elapsed
            splitStartEnergy = energyKilocalories
        }
        if distanceMeters > 1, elapsed > 0 {
            paceSecPerKm = elapsed / (distanceMeters / 1000)
        } else {
            paceSecPerKm = 0
        }
    }

    /// Drops the Apple session without saving it, then records only simulated points.
    private func beginSimulation(_ reason: String) {
        guard phase == .running, !simulating, !leavingApple else { return }
        leavingApple = true
        cancelWatchPromoteMonitor()
        awaitingPromoteConfirm = false
        clearLateMirrorHandler()
        usedApple = false
        stopLocationUpdates()
        stopAltimeter()
        pedometer.stopUpdates()
        heartProbe.stop()
        heartProbe.onHeart = nil
        #if os(iOS)
        WatchLink.shared.onSensorReading = nil
        #endif
        if recorder.isSessionOpen {
            recorder.discard()
        }
        guard phase == .running else { return }
        statusText = reason
        resetTrack()
        simulating = true
        leavingApple = false
        simPoint = MapOrigin.fallback
        startTeammates(at: MapOrigin.fallback)
    }

    /// Watch pushes kept arriving, so this was a dropped mirror rather than a dead watch.
    /// If they stop, the watch workout itself failed and the phone takes over.
    private func scheduleWatchFailureDemotion() {
        watchFailureTask?.cancel()
        let mark = Date()
        watchFailureTask = Task { @MainActor [weak self] in
            try? await Task.sleep(nanoseconds: 20_000_000_000)
            guard let self, !Task.isCancelled else { return }
            guard self.phase == .running, !self.leavingApple, self.sensorSource == .watch else { return }
            if self.lastWatchPushAt > mark {
                if self.recorder.needsRemoteWatchFinish {
                    self.shouldFinishWatchOverConnectivity = true
                    self.usedApple = false
                }
                return
            }
            self.demoteWatchToPhone(status: "手表锻炼中断，已改用手机")
        }
    }

    /// Watch → phone demotion after abnormal mirrored workout failure while still running.
    private func demoteWatchToPhone(status: String) {
        guard phase == .running, !leavingApple, sensorSource == .watch else { return }
        stopKeepAlive()
        stopLocationUpdates()
        sensorSource = .phone
        preferWatchMetrics = false
        watchSyncStale = false
        // Probe can still pick up strap / residual HealthKit samples.
        heartSource = heartRate > 0 ? .watch : .unknown
        watchCadenceFreshUntil = .distantPast
        watchStepsAnchor = nil
        heartPushFreshUntil = .distantPast
        metricsPushFreshUntil = .distantPast
        statusText = status
        installLateMirrorHandler()
        if !paused {
            startPedometer()
            startLocation()
        }
        startWatchUpgradeMonitor()
    }

    private func startTeammates(at origin: GeoPoint) {
        guard !teammatesStarted, sharesPresence || !memberProfiles.isEmpty else { return }
        teammatesStarted = true
        sync.onChange = { [weak self] lives in
            Task { @MainActor in
                self?.teammates = lives
            }
        }
        sync.start(
            context: TeamSessionContext(teamID: UUID(), sport: sport, members: memberProfiles),
            origin: origin
        )
    }

    private func wireCallbacks() {
        recorder.onReading = { [weak self] reading in
            Task { @MainActor in
                self?.apply(reading)
            }
        }
        recorder.onFailure = { [weak self] message in
            Task { @MainActor in
                guard let self, self.phase == .running, !self.simulating, !self.leavingApple else { return }
                // Abnormal watch workout failure only — never demote on user stop / teardown.
                if self.sensorSource == .watch {
                    self.scheduleWatchFailureDemotion()
                    return
                }
                // Promote confirm window (still phone-sourced, watch metrics preferred).
                if self.preferWatchMetrics {
                    self.preferWatchMetrics = false
                    self.promotionAborted = true
                    self.awaitingPromoteConfirm = false
                    self.promotionConfirmed = false
                    self.usedApple = self.recorder.isSessionOpen
                    self.heartSource = self.heartRate > 0 ? .watch : .unknown
                    self.watchCadenceFreshUntil = .distantPast
                    self.watchStepsAnchor = nil
                    self.heartPushFreshUntil = .distantPast
                    self.metricsPushFreshUntil = .distantPast
                    self.statusText = "手表未就绪，继续用手机"
                    self.installLateMirrorHandler()
                    if !self.paused {
                        self.startPedometer()
                        self.startLocation()
                    }
                    return
                }
                // Phone-sourced HealthKit failure → local simulation fallback.
                // Skip intentional discards (promote timeout / takeover) where usedApple was cleared first.
                guard self.usedApple || self.recorder.isSessionOpen else { return }
                self.beginSimulation("锻炼中断（\(message)），已改用本地模拟")
            }
        }
        recorder.onEnded = { [weak self] in
            Task { @MainActor in
                guard let self, self.phase == .running, !self.leavingApple, self.sensorSource == .watch else { return }
                // The watch keeps the workout. Do not open phone GPS over the hole.
                self.shouldFinishWatchOverConnectivity = true
                self.usedApple = false
                self.watchFailureTask?.cancel()
                self.watchFailureTask = nil
            }
        }
        locationProxy.onLocation = { [weak self] location in
            Task { @MainActor in
                guard let self else { return }
                // Watch-sourced track comes only from sensor push. The manager may
                // still be running so the phone process is not suspended.
                guard self.sensorSource == .phone else { return }
                self.apply(location)
            }
        }
        locationProxy.onAuthorization = { [weak self] manager in
            Task { @MainActor in
                guard let self else { return }
                if self.sensorSource == .watch, self.keepingAlive {
                    self.startWatchKeepAlive()
                    return
                }
                guard self.sensorSource == .phone else { return }
                if self.sport.usesOutdoorLocation {
                    self.enableBackgroundLocation(manager)
                } else {
                    self.beginIndoorStartPin(manager)
                }
            }
        }
        locationProxy.onFailure = { [weak self] manager, error in
            Task { @MainActor in
                guard let self, !self.sport.usesOutdoorLocation else { return }
                guard self.sensorSource == .phone else { return }
                if let clError = error as? CLError, clError.code == .denied { return }
                guard self.recordedRoute.isEmpty else { return }
                guard self.startPinRetries < 3 else { return }
                self.startPinRetries += 1
                self.beginIndoorStartPin(manager)
            }
        }
    }

    private func startTimer() {
        timer?.invalidate()
        let timer = Timer(timeInterval: 1, repeats: true) { [weak self] _ in
            Task { @MainActor in
                self?.tick()
            }
        }
        RunLoop.main.add(timer, forMode: .common)
        self.timer = timer
    }

    private func startPedometer() {
        guard CMPedometer.isStepCountingAvailable() else { return }
        pedometer.startUpdates(from: Date()) { [weak self] data, _ in
            guard let data else { return }
            let cadence = (data.currentCadence?.doubleValue ?? 0) * 60
            let steps = data.numberOfSteps.doubleValue
            Task { @MainActor in
                guard let self, !self.simulating, !self.paused, !self.leavingApple else { return }
                let watchFresh = Date() < self.watchCadenceFreshUntil
                if cadence > 0, !watchFresh {
                    self.cadence = cadence
                    self.splitCadences.append(cadence)
                }
                if self.watchStepsAnchor == nil {
                    self.stepCount = steps
                }
            }
        }
    }

    private func startLocation() {
        location.delegate = locationProxy
        location.activityType = .fitness
        #if os(iOS)
        location.pausesLocationUpdatesAutomatically = false
        #endif
        location.requestWhenInUseAuthorization()
        if sport.usesOutdoorLocation {
            location.desiredAccuracy = kCLLocationAccuracyBest
            location.distanceFilter = kCLDistanceFilterNone
            enableBackgroundLocation(location)
        } else {
            // Keep listening until the first usable gym pin lands. A single
            // `requestLocation` often times out indoors before Wi‑Fi positioning.
            // Best accuracy still helps when Precise Location is on; Approximate
            // Location answers with a coarse fix that we accept below.
            location.desiredAccuracy = kCLLocationAccuracyBest
            location.distanceFilter = kCLDistanceFilterNone
            beginIndoorStartPin(location)
        }
    }

    /// Background updates stay off until When In Use is granted. The delegate calls this again after the prompt.
    private func enableBackgroundLocation(_ manager: CLLocationManager) {
        guard sport.usesOutdoorLocation else { return }
        guard sensorSource == .phone else { return }
        guard phase == .running, !paused, !simulating else { return }
        let status = manager.authorizationStatus
        guard status == .authorizedAlways || status == .authorizedWhenInUse else { return }
        #if os(iOS)
        manager.allowsBackgroundLocationUpdates = true
        manager.showsBackgroundLocationIndicator = true
        #endif
        manager.startUpdatingLocation()
    }

    /// Barometer relative altitude. GPS height under a bridge is often tens of meters
    /// off and then "corrects" on open road; the pressure sensor does not follow that jump.
    private func startAltimeter() {
        guard sport.usesOutdoorLocation else { return }
        guard CMAltimeter.isRelativeAltitudeAvailable() else { return }
        acceptBarometer = true
        altimeter.startRelativeAltitudeUpdates(to: .main) { [weak self] data, _ in
            guard let relative = data?.relativeAltitude.doubleValue, relative.isFinite else { return }
            Task { @MainActor in
                self?.noteBarometer(relative)
            }
        }
    }

    private func stopAltimeter() {
        acceptBarometer = false
        altimeter.stopRelativeAltitudeUpdates()
        barometerRelative = nil
        barometerWindow.removeAll()
    }

    /// Median of the latest samples. A truck under the bridge can pulse pressure for a second.
    private func smoothedBarometer(_ relative: Double) -> Double {
        barometerWindow.append(relative)
        if barometerWindow.count > 5 {
            barometerWindow.removeFirst(barometerWindow.count - 5)
        }
        let sorted = barometerWindow.sorted()
        return sorted[sorted.count / 2]
    }

    private func noteBarometer(_ relative: Double) {
        guard acceptBarometer, phase == .running, !simulating, !leavingApple else { return }
        let smoothed = smoothedBarometer(relative)
        barometerRelative = smoothed
        // Pause keeps the median current and does not move climb. Resume then
        // seeds the cleared baseline with the altitude at resume, not the one from before the pause.
        guard !paused else { return }
        let anchorSource = barometerAnchor ?? recordedRoute.last?.altitude
        guard let anchorSource else { return }
        if barometerAnchor == nil { barometerAnchor = anchorSource }
        adoptBarometer(anchor: barometerAnchor ?? anchorSource, relative: smoothed)
    }

    /// Indoor / strength sessions only need the gym location once.
    /// Continuous updates until the first fix; then `apply` stops them.
    private func beginIndoorStartPin(_ manager: CLLocationManager) {
        guard !sport.usesOutdoorLocation else { return }
        guard sensorSource == .phone else { return }
        guard phase == .running, !paused, !simulating, !leavingApple else { return }
        guard recordedRoute.isEmpty else { return }
        let status = manager.authorizationStatus
        guard status == .authorizedAlways || status == .authorizedWhenInUse else { return }
        // Prefer a fresh fix, but seed from the last known location when it is
        // still usable so a brief gym session is not left without a map.
        if let cached = manager.location,
           acceptsIndoorPin(cached, maxAge: Self.indoorLiveFixMaxAge) {
            apply(cached)
            if !recordedRoute.isEmpty { return }
        }
        manager.startUpdatingLocation()
        // One-shot nudge alongside continuous updates — Wi‑Fi positioning often
        // answers requestLocation after startUpdatingLocation is already running.
        manager.requestLocation()
    }

    private func acceptsIndoorPin(_ location: CLLocation, maxAge: TimeInterval?) -> Bool {
        guard location.horizontalAccuracy >= 0,
              location.horizontalAccuracy <= Self.indoorPinMaxAccuracyMeters else {
            return false
        }
        if let maxAge {
            guard abs(location.timestamp.timeIntervalSinceNow) < maxAge else { return false }
        }
        return GeoPoint.valid(
            latitude: location.coordinate.latitude,
            longitude: location.coordinate.longitude,
            altitude: location.altitude,
            timestamp: location.timestamp
        ) != nil
    }

    /// Keeps the phone process alive while the watch owns the track.
    /// `location` is the only background mode iOS App Store allows here, and it
    /// does nothing unless this manager is actually updating.
    private func startWatchKeepAlive() {
        #if os(iOS)
        guard sensorSource == .watch, phase == .running, !leavingApple else { return }
        keepingAlive = true
        location.delegate = locationProxy
        location.activityType = .fitness
        location.pausesLocationUpdatesAutomatically = false
        location.desiredAccuracy = kCLLocationAccuracyHundredMeters
        location.distanceFilter = 50
        location.requestWhenInUseAuthorization()
        let status = location.authorizationStatus
        guard status == .authorizedAlways || status == .authorizedWhenInUse else { return }
        location.allowsBackgroundLocationUpdates = true
        location.showsBackgroundLocationIndicator = true
        location.startUpdatingLocation()
        #endif
    }

    private func stopKeepAlive() {
        keepingAlive = false
    }

    private func stopLocationUpdates() {
        guard !keepingAlive else { return }
        location.stopUpdatingLocation()
        #if os(iOS)
        location.allowsBackgroundLocationUpdates = false
        location.showsBackgroundLocationIndicator = false
        #endif
    }

    /// Last chance before save: if the gym pin never arrived, reuse any usable
    /// last-known fix so 力量 / 综合 still get a list map. Age is not capped here —
    /// an older coarse fix still beats an empty plate.
    private func seedIndoorStartPinIfNeeded() {
        guard !sport.usesOutdoorLocation else { return }
        guard recordedRoute.isEmpty else { return }
        guard let cached = location.location,
              acceptsIndoorPin(cached, maxAge: nil) else { return }
        let fix = GeoPoint(
            latitude: cached.coordinate.latitude,
            longitude: cached.coordinate.longitude,
            altitude: cached.altitude,
            timestamp: cached.timestamp
        )
        recordedRoute = [fix]
        route = Self.displayRoute(recordedRoute)
        userFix = fix
        accuracyMeters = cached.horizontalAccuracy >= 0 ? cached.horizontalAccuracy : nil
        lastLocation = cached
    }

    private func tick() {
        guard phase == .running, !leavingApple else { return }
        if paused {
            publishPresence(paused: true)
            return
        }
        elapsed = movingTime(at: Date())
        if simulating {
            advanceSimulation()
        } else if usedApple {
            // Builder callbacks can coalesce; poll so the live number keeps moving.
            recorder.poll()
        }
        refreshDistance()
        noteSplitProgress()
        sampleTick += 1
        // Heart + cadence every second once a sensor is live; other series every 5s.
        // Split hearts are time-weighted here so a steady BPM still counts.
        if heartRate > 0 {
            heartSeries.append(SeriesPoint(second: elapsed, value: heartRate))
            if !simulating {
                splitHearts.append(heartRate)
            }
        }
        if cadence > 0 {
            cadenceSeries.append(SeriesPoint(second: elapsed, value: cadence))
        }
        if sampleTick % 5 == 0 {
            captureSample()
        }
        // Indoor / strength: keep nudging for a gym pin. Wi‑Fi positioning can
        // take tens of seconds after authorization.
        if !sport.usesOutdoorLocation,
           recordedRoute.isEmpty,
           !simulating,
           sampleTick % 10 == 0 {
            beginIndoorStartPin(location)
        }
        // Phone has no optical HR. After a short wait with no watch / strap sample,
        // mark `.none` so the live sheet can show 「无来源」 without staying on `.unknown`.
        if !simulating, heartRate <= 0, heartSource == .unknown, elapsed > 35 {
            heartSource = .none
        }
        refreshWatchSyncStale()
        publishLive()
        publishPresence(paused: false)
    }

    /// Latest point for friends. Location updates call this too, so a background
    /// fix still uploads when the one-second timer is suspended. The transport throttles.
    private func publishPresence(paused pausedNow: Bool) {
        guard teammatesStarted else { return }
        let point = route.last ?? userFix
        guard let point else { return }
        sync.publish(AthleteSnapshot(
            latitude: point.latitude,
            longitude: point.longitude,
            paceSecPerKm: paceSecPerKm,
            heartRate: heartRate,
            cadence: cadence,
            paused: pausedNow,
            date: Date()
        ))
    }

    private func advanceSimulation() {
        let speed = sport.isRunFamily ? Double.random(in: 2.7...3.15) : Double.random(in: 1.15...1.45)
        simHeading += Double.random(in: -0.25...0.25)
        let north = cos(simHeading) * speed
        let east = sin(simHeading) * speed
        simPoint = simPoint.moved(northMeters: north, eastMeters: east)
        simPoint.altitude = 18 + 6 * sin(elapsed / 40)
        simPoint.timestamp = Date()
        gpsDistance += speed
        appendPoint(simPoint)
        userFix = simPoint
        accuracyMeters = 12
        var degrees = (simHeading * 180 / .pi).truncatingRemainder(dividingBy: 360)
        if degrees < 0 { degrees += 360 }
        courseDegrees = degrees
        paceSecPerKm = 1000 / speed
        paceFromSpeed = true
        paceFromDeviceSpeed = true
        paceSpeedElapsed = elapsed
        heartRate = (sport.isRunFamily ? 156 : 118) + sin(elapsed / 12) * 6
        cadence = sport.isRunFamily ? 174 + sin(elapsed / 9) * 4 : 110 + sin(elapsed / 10) * 3
        // HealthKit is not feeding energy here. Rough display estimate only: 65 kcal/km running, 50 otherwise.
        energyKilocalories = (gpsDistance / 1000) * (sport.isRunFamily ? 65 : 50)
        noteAltitude(simPoint.altitude)
        splitHearts.append(heartRate)
        splitCadences.append(cadence)
    }

    private func apply(_ reading: AppleWorkoutRecorder.Reading) {
        guard phase == .running, !paused, !simulating, !leavingApple else { return }
        // Mirrored builder / poll can lag behind WCSession. Hold each field
        // family only while that family's push is still fresh.
        if !heartPushIsFresh, let heart = reading.heartRate, heart > 0 {
            noteHeart(heart)
        }
        // Cumulative distance only moves up. A lagged phone sample must not
        // replace a larger distance the watch already pushed.
        if let distance = reading.distance {
            noteHealthDistance(distance)
        }
        let holdMetrics = metricsPushIsFresh
        if !holdMetrics, preferWatchMetrics, let steps = reading.steps {
            noteWatchSteps(steps)
        }
        if !holdMetrics, let energy = reading.energy, energy > 0 {
            noteHealthEnergy(energy)
        }
        if !holdMetrics, let power = reading.power, power > 0 { latestPower = power }
        if !holdMetrics, let stride = reading.stride, stride > 0 { latestStride = stride }
        if !holdMetrics, let contact = reading.groundContactMilliseconds, contact > 0 {
            latestContact = contact
        }
        if !holdMetrics, let oscillation = reading.verticalOscillationMillimeters, oscillation > 0 {
            latestOscillation = oscillation
        }
        refreshDistance()
    }

    /// Current cadence from the watch workout's cumulative step count. Phone pedometer stays the fallback.
    private func noteWatchSteps(_ steps: Double) {
        guard steps.isFinite, steps >= 0 else { return }
        let now = Date()
        if let anchor = watchStepsAnchor {
            let span = now.timeIntervalSince(anchor.date)
            let delta = steps - anchor.count
            // Flat polls (delta == 0) must not restart the window, or a later
            // catch-up burst looks like an impossible cadence and is discarded.
            if span >= 3, delta > 0 {
                let cadence = delta / (span / 60)
                if cadence >= 40, cadence <= 250 {
                    self.cadence = cadence
                    splitCadences.append(cadence)
                    watchCadenceFreshUntil = now.addingTimeInterval(8)
                }
                watchStepsAnchor = (steps, now)
            } else if delta < 0 {
                watchStepsAnchor = (steps, now)
            }
        } else {
            watchStepsAnchor = (steps, now)
        }
        if steps > stepCount { stepCount = steps }
    }

    /// Phone `CLLocationManager` path. Rejected while watch is the active source —
    /// watch track points enter via `applyTrainingFix` from sensor push only.
    private func apply(_ location: CLLocation) {
        guard sensorSource == .phone else { return }
        applyTrainingFix(location)
    }

    /// Shared outdoor/indoor track filter for phone GPS and watch-pushed fixes.
    private func applyTrainingFix(_ location: CLLocation, fromWatch: Bool = false) {
        guard phase == .running, !paused, !simulating, !leavingApple else { return }
        guard location.horizontalAccuracy >= 0 else { return }
        // Points from before GO are the cached fix GPS prep already replaced.
        // A watch backlog taken during this workout is older than a few seconds and still counts.
        if sport.usesOutdoorLocation, location.timestamp < startedAt.addingTimeInterval(-5) {
            return
        }
        if let previous = lastLocation,
           location.timestamp.timeIntervalSince(previous.timestamp) < -0.05 {
            return
        }
        let fix = GeoPoint(
            latitude: location.coordinate.latitude,
            longitude: location.coordinate.longitude,
            altitude: location.altitude,
            timestamp: location.timestamp
        )
        if !sport.usesOutdoorLocation {
            // Keep the first usable fix as the list start pin; do not build a track.
            // Indoor sessions ignore the resume jump filter — one dropped fix would
            // leave 力量 / 综合 without a map after a pause or a late authorization.
            guard recordedRoute.isEmpty else { return }
            guard acceptsIndoorPin(location, maxAge: Self.indoorLiveFixMaxAge) else { return }
            ignoreNextLocation = false
            userFix = fix
            accuracyMeters = location.horizontalAccuracy
            lastLocation = location
            appendPoint(fix)
            startTeammates(at: fix)
            publishPresence(paused: false)
            if location.altitude.isFinite {
                altitudeMeters = location.altitude
            }
            // Gym pin landed — stop listening so the session does not keep the GPS radio.
            stopLocationUpdates()
            return
        }
        if ignoreNextLocation || location.timestamp < resumeAnchorDate {
            ignoreNextLocation = false
            return
        }
        // Map follow uses every usable fix. Track and climb wait for real movement.
        userFix = fix
        accuracyMeters = location.horizontalAccuracy
        let firstFix = lastLocation == nil
        let moved = lastLocation.map { location.distance(from: $0) } ?? 0
        let elapsedGap = lastLocation.map { location.timestamp.timeIntervalSince($0.timestamp) } ?? 0
        let accuracyLimit = fromWatch
            ? TrackNoise.maxWatchHorizontalAccuracyMeters
            : TrackNoise.maxHorizontalAccuracyMeters
        let stepLimit = TrackNoise.stepLimit(movedMeters: moved, elapsed: elapsedGap, fromWatch: fromWatch)
        let advancesTrack = TrackNoise.acceptsTrackFix(
            horizontalAccuracy: location.horizontalAccuracy,
            speedMetersPerSecond: location.speed,
            movedMeters: moved,
            isFirst: firstFix,
            accuracyLimit: accuracyLimit,
            maxStep: stepLimit
        )
        guard advancesTrack else {
            if location.altitude.isFinite {
                altitudeMeters = location.altitude
            }
            // Gap / teleport: re-anchor so the next real step can be accepted.
            // Without this, every later fix stays ≥ maxStep from a stale lastLocation
            // and the track freezes for the rest of the session.
            if moved >= stepLimit,
               location.horizontalAccuracy >= 0,
               location.horizontalAccuracy < accuracyLimit {
                lastLocation = location
                noteCourse(from: nil, to: location, moved: moved)
            }
            return
        }
        let previousStamp = lastLocation?.timestamp
        if !firstFix {
            gpsDistance += moved
            noteCourse(from: lastLocation, to: location, moved: moved)
        }
        lastLocation = location
        startTeammates(at: fix)
        if location.speed > TrackNoise.minSpeedMetersPerSecond {
            noteInstantPace(1000 / location.speed, deviceSpeed: true)
        } else if location.speed < 0, let previousStamp, !firstFix,
                  let pace = TrackNoise.paceSecPerKilometer(
                    movedMeters: moved,
                    seconds: location.timestamp.timeIntervalSince(previousStamp)
                  ) {
            // Watch pushes carry no CL speed. A phone speed still inside the
            // priority window stays; noteInstantPace leaves it in place.
            noteInstantPace(pace, deviceSpeed: false)
        }
        appendPoint(fix)
        publishPresence(paused: false)
        noteAltitude(location.altitude, verticalAccuracy: location.verticalAccuracy)
        refreshDistance()
    }

    private func noteInstantPace(_ pace: Double, deviceSpeed: Bool) {
        guard pace.isFinite, pace > 0, pace < 3_600 else { return }
        if !deviceSpeed, paceFromDeviceSpeed, elapsed - paceSpeedElapsed <= 8 {
            return
        }
        paceSecPerKm = pace
        paceFromSpeed = true
        paceFromDeviceSpeed = deviceSpeed
        paceSpeedElapsed = elapsed
    }

    private func noteCourse(from previous: CLLocation?, to location: CLLocation, moved: Double) {
        if location.course >= 0 {
            courseDegrees = location.course
            return
        }
        guard let previous, moved >= 2 else { return }
        courseDegrees = Self.bearingDegrees(from: previous.coordinate, to: location.coordinate)
    }

    private static func bearingDegrees(from start: CLLocationCoordinate2D, to end: CLLocationCoordinate2D) -> Double {
        let lat1 = start.latitude * .pi / 180
        let lat2 = end.latitude * .pi / 180
        let dLon = (end.longitude - start.longitude) * .pi / 180
        let y = sin(dLon) * cos(lat2)
        let x = cos(lat1) * sin(lat2) - sin(lat1) * cos(lat2) * cos(dLon)
        let bearing = atan2(y, x) * 180 / .pi
        return bearing < 0 ? bearing + 360 : bearing
    }

    private func appendPoint(_ point: GeoPoint) {
        recordedRoute.append(point)
        route = Self.displayRoute(recordedRoute)
    }

    /// Map display only. `recordedRoute` stays complete for the saved workout and HealthKit.
    private static func displayRoute(_ points: [GeoPoint]) -> [GeoPoint] {
        let limit = 600
        guard points.count > limit else { return points }
        let lastIndex = points.count - 1
        return (0..<limit).map { slot in
            let index = Int((Double(slot) * Double(lastIndex) / Double(limit - 1)).rounded())
            return points[index]
        }
    }

    private func resetTrack() {
        recordedRoute = []
        route = []
        gpsDistance = 0
        healthDistance = 0
        healthDistanceCounter = TrackNoise.CumulativeCounter()
        healthEnergyCounter = TrackNoise.CumulativeCounter()
        distanceMeters = 0
        paceSecPerKm = 0
        heartRate = 0
        cadence = 0
        energyKilocalories = 0
        elevationGainMeters = 0
        elevationLossMeters = 0
        altitudeMeters = 0
        lastLocation = nil
        lastAltitude = nil
        elevationTotals = ElevationNoise.Totals()
        userFix = nil
        courseDegrees = nil
        accuracyMeters = nil
        ignoreNextLocation = false
        resumeAnchorDate = .distantPast
        splits = []
        kilometerMarks = []
        splitStartDistance = 0
        splitStartElapsed = 0
        splitStartEnergy = 0
        splitHearts = []
        splitCadences = []
        heartSeries = []
        cadenceSeries = []
        paceSeries = []
        averagePaceSeries = []
        strideSeries = []
        paceFromSpeed = false
        paceFromDeviceSpeed = false
        paceSamples = []
        paceSpeedElapsed = -1
        barometerAnchor = nil
        usesBarometerClimb = false
        elevationSeries = []
        contactSeries = []
        powerSeries = []
        oscillationSeries = []
        stepCount = 0
        watchStepsAnchor = nil
        watchCadenceFreshUntil = .distantPast
        heartPushFreshUntil = .distantPast
        metricsPushFreshUntil = .distantPast
        preferWatchMetrics = false
        heartSource = .unknown
        latestPower = 0
        latestStride = 0
        latestContact = 0
        latestOscillation = 0
        sampleTick = 0
        startedAt = Date()
        runningSince = Date()
        banked = 0
        elapsed = 0
    }

    /// GPS prep already showed this position. Distance starts at zero here.
    func adoptOpeningFix(_ fix: CLLocation?) {
        openingFix = fix
    }

    /// Anchor the track on the position the start map just confirmed.
    /// The fix is not a distance sample. A later cached point cannot become the origin.
    private func seedOpeningAnchor() {
        guard sensorSource == .phone, sport.usesOutdoorLocation, let fix = openingFix else { return }
        guard fix.horizontalAccuracy >= 0,
              fix.horizontalAccuracy <= StartGPSGate.outdoorReadyMeters,
              TrackNoise.isFreshFix(timestamp: fix.timestamp) else { return }
        lastLocation = fix
        userFix = GeoPoint(
            latitude: fix.coordinate.latitude,
            longitude: fix.coordinate.longitude,
            altitude: fix.altitude,
            timestamp: fix.timestamp
        )
        accuracyMeters = fix.horizontalAccuracy
    }

    /// HealthKit's sum can jump by kilometers when a cached fix snaps to the live one.
    /// That jump is removed; meters after it still accumulate.
    private func noteHealthDistance(_ raw: Double) {
        healthDistanceCounter.adopt(
            raw,
            now: Date(),
            startedAt: startedAt,
            accepts: TrackNoise.acceptsCumulativeDistanceDelta
        )
        healthDistance = healthDistanceCounter.displayed
    }

    private func noteHealthEnergy(_ raw: Double) {
        healthEnergyCounter.adopt(
            raw,
            now: Date(),
            startedAt: startedAt,
            accepts: TrackNoise.acceptsCumulativeEnergyDelta
        )
        let shown = healthEnergyCounter.displayed
        if shown > 0 {
            energyKilocalories = shown
        }
    }

    private func refreshDistance() {
        switch sensorSource {
        case .watch:
            // Watch source: HealthKit / WC distance is authoritative (leave-phone-behind).
            distanceMeters = healthDistance
        case .phone:
            // Same phone: GPS track vs phone HealthKit — take the larger live reading.
            distanceMeters = max(gpsDistance, healthDistance)
        }
        noteRollingPace()
        if paceSecPerKm == 0, elapsed > 20, distanceMeters > 30 {
            paceSecPerKm = elapsed / (distanceMeters / 1000)
        }
    }

    /// Watch distance keeps climbing after the phone's first GPS speed is gone.
    /// A fresh Core Location speed wins; otherwise 实时 is the last 20 seconds of distance.
    private func noteRollingPace() {
        guard distanceMeters.isFinite, elapsed.isFinite, distanceMeters >= 0, elapsed >= 0 else { return }
        if paceSamples.last?.elapsed != elapsed {
            paceSamples.append((elapsed, distanceMeters))
        } else {
            paceSamples[paceSamples.count - 1] = (elapsed, distanceMeters)
        }
        paceSamples.removeAll { elapsed - $0.elapsed > 20 }
        let deviceSpeedFresh = paceFromDeviceSpeed && elapsed - paceSpeedElapsed <= 8
        guard !deviceSpeedFresh else { return }
        let samples = paceSamples.map {
            TrackNoise.PaceSample(elapsed: $0.elapsed, distanceMeters: $0.distance)
        }
        guard let pace = TrackNoise.rollingPaceSecPerKilometer(samples, now: elapsed) else { return }
        noteInstantPace(pace, deviceSpeed: false)
    }

    private func noteAltitude(_ altitude: Double, verticalAccuracy: Double = 5) {
        guard altitude.isFinite else { return }
        altitudeMeters = altitude
        if let relative = barometerRelative {
            if barometerAnchor == nil { barometerAnchor = altitude }
            adoptBarometer(anchor: barometerAnchor ?? altitude, relative: relative)
            return
        }
        let beforeGain = elevationTotals.gainMeters
        let beforeLoss = elevationTotals.lossMeters
        ElevationNoise.note(
            altitude: altitude,
            verticalAccuracy: verticalAccuracy,
            into: &elevationTotals,
            opening: elapsed < 180
        )
        publishElevationTotals()
        guard elevationTotals.rebased, let baseline = elevationTotals.baselineMeters else { return }
        // Opening correction (bridge → open sky) before any real hill: flatten the track.
        // A later spike only corrects the point just stored, so earlier climb stays on the chart.
        if beforeGain == 0, beforeLoss == 0 {
            rewriteTrackAltitude(baseline)
        } else if !recordedRoute.isEmpty {
            recordedRoute[recordedRoute.count - 1].altitude = baseline
            route = Self.displayRoute(recordedRoute)
        }
    }

    /// Climb follows the barometer. GPS altitude stays on `altitudeMeters` for the watch.
    private func adoptBarometer(anchor: Double, relative: Double) {
        let smoothed = anchor + relative
        if !usesBarometerClimb {
            elevationTotals = ElevationNoise.Totals()
            usesBarometerClimb = true
            rewriteTrackAltitude(smoothed)
        }
        ElevationNoise.note(altitude: smoothed, verticalAccuracy: 0, into: &elevationTotals)
        publishElevationTotals()
        guard !recordedRoute.isEmpty else { return }
        recordedRoute[recordedRoute.count - 1].altitude = smoothed
        route = Self.displayRoute(recordedRoute)
    }

    private func publishElevationTotals() {
        lastAltitude = elevationTotals.baselineMeters
        elevationGainMeters = elevationTotals.gainMeters
        elevationLossMeters = elevationTotals.lossMeters
    }

    private func rewriteTrackAltitude(_ altitude: Double) {
        for index in recordedRoute.indices {
            recordedRoute[index].altitude = altitude
        }
        route = Self.displayRoute(recordedRoute)
        for index in elevationSeries.indices {
            elevationSeries[index].value = altitude
        }
    }

    private func noteSplitProgress() {
        let span = distanceMeters - splitStartDistance
        guard span.isFinite, span >= 1000, span < 400_000 else { return }
        let pendingKilometers = Int(span / 1000)
        guard pendingKilometers > 0 else { return }
        let energyEach = burnedThisSplit / Double(pendingKilometers)
        for _ in 0..<pendingKilometers {
            closeSplit(distance: 1000, partial: false, energy: energyEach)
            splitStartDistance += 1000
            splitStartElapsed = elapsed
            splitHearts = []
            splitCadences = []
        }
        splitStartEnergy = energyKilocalories
        markKilometer()
    }

    /// Pins the kilometer that just closed to the newest recorded point. Without a fix
    /// there is no pin. When several kilometers close in one tick, only the last has a
    /// known place.
    private func markKilometer() {
        let kilometer = splits.count
        guard let spot = recordedRoute.last else { return }
        kilometerMarks.append(KilometerMarker(
            kilometer: kilometer,
            latitude: spot.latitude,
            longitude: spot.longitude,
            altitude: spot.altitude,
            distanceMeters: Double(kilometer) * 1000
        ))
    }

    private func closeSplit(distance: Double, partial: Bool, energy: Double? = nil) {
        let deltaTime = max(1, elapsed - splitStartElapsed)
        let pace = deltaTime / (distance / 1000)
        let burned = energy ?? burnedThisSplit
        splits.append(KilometerSplit(
            index: splits.count + 1,
            paceSecPerKm: pace,
            cadence: mean(splitCadences),
            heartRate: mean(splitHearts),
            partial: partial,
            energyKilocalories: burned.isFinite && burned > 0 ? burned : 0,
            distanceMeters: distance,
            durationSeconds: deltaTime
        ))
    }

    private func captureSample() {
        let second = elapsed
        // Heart rate and cadence are appended every tick above so live charts stay dense.
        // Realtime pace is GPS speed only. The cumulative average is a separate curve,
        // so a fallback elapsed÷distance value is not drawn as if it were instantaneous.
        let speedFresh = paceFromSpeed && second - paceSpeedElapsed <= 8
        if speedFresh, paceSecPerKm > 0, paceSecPerKm < 3_600 {
            paceSeries.append(SeriesPoint(second: second, value: paceSecPerKm))
        }
        if distanceMeters > 30, second > 0 {
            let average = second / (distanceMeters / 1000)
            if average > 0, average < 3_600 {
                averagePaceSeries.append(SeriesPoint(second: second, value: average))
            }
        }
        elevationSeries.append(SeriesPoint(second: second, value: lastAltitude ?? route.last?.altitude ?? 0))
        if simulating {
            let stride = sport.isRunFamily ? 1.12 + sin(elapsed / 15) * 0.06 : 0.76 + sin(elapsed / 18) * 0.04
            let contact = sport.isRunFamily ? 230 + sin(elapsed / 11) * 12 : 284 + sin(elapsed / 13) * 8
            let watts = sport.isRunFamily ? 240 + sin(elapsed / 8) * 20 : 148 + sin(elapsed / 9) * 12
            strideSeries.append(SeriesPoint(second: second, value: stride))
            contactSeries.append(SeriesPoint(second: second, value: contact))
            powerSeries.append(SeriesPoint(second: second, value: watts))
            if sport.isRunFamily {
                let oscillation = 84 + sin(elapsed / 10) * 6
                oscillationSeries.append(SeriesPoint(second: second, value: oscillation))
            }
        } else {
            if latestStride > 0 {
                strideSeries.append(SeriesPoint(second: second, value: latestStride))
            } else if cadence > 30, paceSecPerKm > 0 {
                let speed = 1000 / paceSecPerKm
                strideSeries.append(SeriesPoint(second: second, value: speed / (cadence / 60)))
            }
            if latestContact > 0 {
                contactSeries.append(SeriesPoint(second: second, value: latestContact))
            }
            if latestPower > 0 {
                powerSeries.append(SeriesPoint(second: second, value: latestPower))
            }
            if latestOscillation > 0 {
                oscillationSeries.append(SeriesPoint(second: second, value: latestOscillation))
            }
        }
    }

    /// WC unreachable while watch-sourced marks sync stale; never changes `sensorSource`.
    private func refreshWatchSyncStale() {
        #if os(iOS)
        guard sensorSource == .watch, phase == .running, !leavingApple else {
            if sensorSource != .watch { watchSyncStale = false }
            return
        }
        watchSyncStale = !WatchLink.shared.isWatchReachable
        #endif
    }

    private func publishLive() {
        let shownHeart = simulating ? 0 : heartRate
        liveActivity?.noteLive(
            sportTitle: sport.title,
            elapsed: elapsed,
            distanceMeters: distanceMeters,
            paceSecPerKm: paceSecPerKm,
            heartRate: shownHeart,
            paused: paused
        )
        watchMirror?.pushLive(PhoneWatchLiveSnapshot.from(
            sport: sport,
            elapsed: elapsed,
            distanceMeters: distanceMeters,
            paceSecPerKm: paceSecPerKm,
            heartRate: shownHeart,
            cadence: cadence,
            altitudeMeters: altitudeMeters,
            paused: paused,
            userFix: userFix,
            courseDegrees: courseDegrees,
            accuracyMeters: accuracyMeters,
            route: recordedRoute.isEmpty ? route : recordedRoute,
            kilometers: kilometerMarks
        ))
    }

    /// Moving time already banked, plus the current unpaused segment.
    private func movingTime(at date: Date) -> TimeInterval {
        guard !paused, let runningSince else { return max(banked, elapsed) }
        return banked + max(0, date.timeIntervalSince(runningSince))
    }

    private func makeRecord(healthID: String?, stoppedAt: Date) -> WorkoutRecord {
        let end = max(stoppedAt, startedAt)
        let wall = max(0, end.timeIntervalSince(startedAt))
        let moving = min(max(0, elapsed), wall)
        let hearts = heartSeries.map(\.value)
        // Headline cadence is total steps ÷ moving minutes. The series stays on the chart.
        let stepCadence = CadenceMath.stepsPerMinute(steps: stepCount, duration: max(moving, 1))
        return WorkoutRecord(
            id: UUID(),
            sport: sport,
            start: startedAt,
            end: end,
            distanceMeters: distanceMeters,
            energyKilocalories: energyKilocalories,
            averageHeartRate: TrainingSeriesMath.displayAverage(stored: mean(hearts), points: heartSeries),
            averageCadence: stepCadence > 0
                ? stepCadence
                : TrainingSeriesMath.displayAverage(stored: 0, points: cadenceSeries),
            elevationGainMeters: elevationGainMeters,
            route: recordedRoute,
            splits: splits,
            heartRate: heartSeries,
            cadenceSeries: cadenceSeries,
            paceSeries: paceSeries,
            stride: strideSeries,
            elevation: elevationSeries,
            groundContact: contactSeries,
            power: powerSeries,
            verticalOscillation: oscillationSeries,
            origin: simulating ? .simulated : .apple,
            healthKitUUID: healthID,
            trainingDurationSeconds: moving
        )
    }

    private func mean(_ values: [Double]) -> Double {
        let usable = values.filter { $0 > 0 }
        guard !usable.isEmpty else { return 0 }
        return usable.reduce(0, +) / Double(usable.count)
    }
}

enum MapOrigin {
    static let fallback = GeoPoint(latitude: 31.240, longitude: 121.490, altitude: 12, timestamp: nil)
}

final class LocationProxy: NSObject, CLLocationManagerDelegate {
    var onLocation: ((CLLocation) -> Void)?
    var onAuthorization: ((CLLocationManager) -> Void)?
    var onFailure: ((CLLocationManager, Error) -> Void)?

    func locationManager(_ manager: CLLocationManager, didUpdateLocations locations: [CLLocation]) {
        guard let location = locations.last else { return }
        onLocation?(location)
    }

    func locationManager(_ manager: CLLocationManager, didFailWithError error: Error) {
        // `requestLocation` can fail (denied / timeout). The session may retry
        // once for an indoor start pin; otherwise the list draws RecordEmptyMark.
        onFailure?(manager, error)
    }

    func locationManagerDidChangeAuthorization(_ manager: CLLocationManager) {
        onAuthorization?(manager)
    }
}
