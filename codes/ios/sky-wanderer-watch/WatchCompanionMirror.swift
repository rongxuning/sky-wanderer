import CoreLocation
import Foundation
import UIKit
import WatchConnectivity

/// Receives phone live snapshots over WatchConnectivity and opens the companion workout UI.
@MainActor
final class WatchCompanionMirror: NSObject, ObservableObject {
    static let shared = WatchCompanionMirror()

    @Published private(set) var snapshot = PhoneWatchLiveSnapshot.idle()
    @Published private(set) var userAvatar: UIImage?
    @Published private(set) var userName = ""
    @Published var showingPhoneWorkout = false
    /// Heart-rate zone profile from the phone (zone-only userInfo / message).
    /// WatchAppState applies this to the store the settings screen reads.
    @MainActor var onHeartRateZoneProfile: ((HeartRateZoneProfile) -> Void)?

    /// Newest zone profile received before `onHeartRateZoneProfile` is installed.
    private var pendingHeartRateZoneProfile: HeartRateZoneProfile?

    private var activated = false
    private let location = CLLocationManager()
    private var warmingGPS = false
    /// Mirrored workout is collecting; keep GPS running for phone track pushes.
    private var liveCollecting = false
    /// Latest fix from warmup or live training GPS. Consumed by sensor pushes.
    private(set) var lastLocation: CLLocation?
    /// Every live fix for this workout. Unsent points stay until the phone acks them.
    private var routeLog: [CLLocation] = []
    private var ackedRouteCount = 0
    /// Bumped when the log is cleared so a late sendMessage reply cannot ack the next workout.
    private var routeEpoch = 0
    /// Bumps on every sensor push so a late sendMessage error cannot write a stale HR sample.
    private var sensorPushGeneration = 0

    func activate() {
        guard !activated else { return }
        activated = true
        location.delegate = self
        location.desiredAccuracy = kCLLocationAccuracyBest
        guard WCSession.isSupported() else { return }
        let session = WCSession.default
        session.delegate = self
        session.activate()
    }

    /// Phone tapped 开始 → GPS. Warm satellites before the GO tap.
    func beginGPSWarmup() {
        warmingGPS = true
        location.requestWhenInUseAuthorization()
        location.desiredAccuracy = kCLLocationAccuracyBest
        location.startUpdatingLocation()
        // `location.location` is often a cached fix: good accuracy, old timestamp,
        // kilometers from here. Publishing it arms GO, then the live correction
        // is counted as distance. Only a fix from the last few seconds counts.
        let fresh = location.location.flatMap { Self.freshFix($0) }
        lastLocation = fresh
        reportGPSWarmup(fresh)
    }

    func endGPSWarmup() {
        warmingGPS = false
        // GO cancels arming warmup; live training GPS must keep running.
        stopLocationIfIdle()
    }

    /// Mirrored workout is collecting — push GPS with each sensor reading.
    func beginLiveLocation() {
        liveCollecting = true
        location.requestWhenInUseAuthorization()
        location.desiredAccuracy = kCLLocationAccuracyBest
        location.startUpdatingLocation()
        if let fresh = location.location.flatMap({ Self.freshFix($0) }) {
            lastLocation = fresh
        }
    }

    func endLiveLocation() {
        liveCollecting = false
        routeEpoch += 1
        routeLog.removeAll(keepingCapacity: false)
        ackedRouteCount = 0
        stopLocationIfIdle()
    }

    /// GPS log for the Health route. Valid until `endLiveLocation`.
    func routePoints() -> [GeoPoint] {
        routeLog.compactMap { fix in
            GeoPoint.valid(
                latitude: fix.coordinate.latitude,
                longitude: fix.coordinate.longitude,
                altitude: fix.altitude,
                timestamp: fix.timestamp
            )
        }
    }

    /// Attach the latest GPS fix plus unsent older fixes.
    /// The returned token is how far to advance the ack after the phone receives this payload.
    func attachLocation(to reading: inout PhoneWatchSensorPush.Reading) -> Int? {
        guard let fix = lastLocation, fix.horizontalAccuracy >= 0 else { return nil }
        reading.latitude = fix.coordinate.latitude
        reading.longitude = fix.coordinate.longitude
        reading.altitude = fix.altitude
        reading.horizontalAccuracy = fix.horizontalAccuracy
        if fix.course >= 0 {
            reading.courseDegrees = fix.course
        }
        reading.locationTimestamp = fix.timestamp.timeIntervalSince1970
        let range = WatchLocationBacklog.trailRange(count: routeLog.count, acknowledged: ackedRouteCount)
        guard !range.isEmpty else { return nil }
        reading.locationTrail = range.map { index in
            let sample = routeLog[index]
            return [
                sample.coordinate.latitude,
                sample.coordinate.longitude,
                sample.altitude,
                sample.horizontalAccuracy,
                sample.course >= 0 ? sample.course : -1,
                sample.timestamp.timeIntervalSince1970
            ]
        }
        return range.upperBound
    }

    func acknowledgeRoute(upTo token: Int) {
        ackedRouteCount = max(ackedRouteCount, min(token, routeLog.count))
    }

    /// Phone process was killed after acking. Send the log again; the phone drops duplicates.
    func replayRoute() {
        ackedRouteCount = 0
    }

    private func noteLiveFix(_ fix: CLLocation) {
        guard Self.freshFix(fix) != nil else { return }
        lastLocation = fix
        guard liveCollecting else { return }
        routeLog.append(fix)
    }

    /// A cached Core Location fix keeps its original timestamp. Accuracy alone is not enough.
    private static func freshFix(_ fix: CLLocation) -> CLLocation? {
        guard fix.horizontalAccuracy >= 0, TrackNoise.isFreshFix(timestamp: fix.timestamp) else { return nil }
        return fix
    }

    private func stopLocationIfIdle() {
        guard !warmingGPS, !liveCollecting else { return }
        location.stopUpdatingLocation()
    }

    private func reportGPSWarmup(_ fix: CLLocation?) {
        guard warmingGPS else { return }
        let fresh = fix.flatMap { Self.freshFix($0) }
        let accuracy = fresh?.horizontalAccuracy
        let ready = StartGPSGate.isReady(
            accuracyMeters: accuracy,
            readyMeters: StartGPSGate.outdoorReadyMeters
        )
        let payload = PhoneWatchGPSWarmup.statusMessage(accuracyMeters: accuracy, ready: ready)
        // GPS warm-up keeps writing application context so a late phone attach
        // still sees the latest accuracy without another fix.
        sendToPhone(payload, alsoUpdateContext: true, sensorGeneration: nil)
    }

    /// Live HR / steps / running dynamics from the watch workout builder.
    func pushSensors(_ reading: PhoneWatchSensorPush.Reading, ackToken: Int? = nil) {
        let payload = PhoneWatchSensorPush.message(reading)
        guard !payload.isEmpty else { return }
        sensorPushGeneration += 1
        let generation = sensorPushGeneration
        let epoch = routeEpoch
        // Prefer reachable sendMessage; fall back to application context so a
        // briefly unreachable phone still sees the latest sample when it wakes.
        // Ack on any successful reply for this log. A newer push must not cancel
        // the ack, or the trail stays on the first batch for the whole workout.
        sendToPhone(payload, alsoUpdateContext: false, sensorGeneration: generation) {
            guard epoch == self.routeEpoch else { return }
            if let ackToken {
                self.acknowledgeRoute(upTo: ackToken)
            }
        }
    }

    func sendHealthPayload(_ data: Data) {
        sendToPhone([PhoneWatchHealthFinish.wcKey: data], alsoUpdateContext: true, sensorGeneration: nil, onSuccess: nil)
    }

    /// Pushes only the heart-rate zone payload. Uses `transferUserInfo` (queued) and
    /// `sendMessage` when reachable. Never writes `applicationContext`, so a zone edit
    /// cannot replay finish / abort / GPS warmup / live snapshot keys.
    func pushHeartRateZoneProfile(_ profile: HeartRateZoneProfile) {
        let zone = PhoneWatchHeartRateZone.payload(profile)
        guard !zone.isEmpty else { return }
        activate()
        guard WCSession.isSupported() else { return }
        let session = WCSession.default
        if session.activationState == .activated {
            sendZoneOnly(zone, session: session)
            return
        }
        Task { @MainActor in
            for _ in 0..<6 {
                if session.activationState == .activated {
                    self.sendZoneOnly(zone, session: session)
                    return
                }
                try? await Task.sleep(nanoseconds: 500_000_000)
            }
        }
    }

    private func sendZoneOnly(_ zone: [String: Any], session: WCSession) {
        _ = session.transferUserInfo(zone)
        if session.isReachable {
            session.sendMessage(zone, replyHandler: nil) { _ in }
        }
    }

    private func sendToPhone(
        _ payload: [String: Any],
        alsoUpdateContext: Bool,
        sensorGeneration: Int?,
        onSuccess: (@MainActor () -> Void)? = nil
    ) {
        guard WCSession.isSupported() else { return }
        let session = WCSession.default
        guard session.activationState == .activated else { return }
        if session.isReachable {
            session.sendMessage(payload, replyHandler: { [weak self] _ in
                Task { @MainActor in
                    guard let self else { return }
                    onSuccess?()
                }
            }, errorHandler: { [weak self] _ in
                // sendMessage can fail while isReachable is still true (radio blip).
                // Fall back only when this is still the newest sensor push.
                // Do not ack: the phone has not applied this trail yet.
                Task { @MainActor in
                    guard let self else { return }
                    if let sensorGeneration, sensorGeneration != self.sensorPushGeneration {
                        return
                    }
                    try? session.updateApplicationContext(payload)
                }
            })
            if alsoUpdateContext {
                try? session.updateApplicationContext(payload)
            }
        } else {
            try? session.updateApplicationContext(payload)
        }
    }

    /// HealthKit `startWatchApp` landed. Show the companion screens even before the first payload.
    func notePhoneLaunch(sport: SportKind) {
        if !snapshot.active {
            snapshot = PhoneWatchLiveSnapshot.from(
                sport: sport,
                elapsed: 0,
                distanceMeters: 0,
                paceSecPerKm: 0,
                heartRate: 0,
                cadence: 0,
                altitudeMeters: 0,
                paused: false,
                userFix: nil,
                route: [],
                kilometers: []
            )
        }
        showingPhoneWorkout = true
    }

    func apply(_ next: PhoneWatchLiveSnapshot) {
        snapshot = next
        if next.active {
            WatchMirroredWorkout.shared.notePhoneJoinedLive()
        }
        if next.active {
            showingPhoneWorkout = true
        } else if showingPhoneWorkout {
            showingPhoneWorkout = false
            userAvatar = nil
            userName = ""
        }
    }

    /// Hands the profile to WatchAppState’s store. Until that handler exists, keeps the newest payload.
    private func deliverHeartRateZoneProfile(_ profile: HeartRateZoneProfile) {
        if let onHeartRateZoneProfile {
            onHeartRateZoneProfile(profile)
            return
        }
        if let pending = pendingHeartRateZoneProfile, pending.updatedAt >= profile.updatedAt {
            return
        }
        pendingHeartRateZoneProfile = profile
    }

    /// Profile held until WatchAppState installs `onHeartRateZoneProfile`.
    func consumePendingHeartRateZoneProfile() -> HeartRateZoneProfile? {
        defer { pendingHeartRateZoneProfile = nil }
        return pendingHeartRateZoneProfile
    }

    private func ingest(_ dictionary: [String: Any]) {
        // Zone-only payloads (transferUserInfo / sendMessage) carry just the profile key.
        // Apply that first; training-event handlers below no-op when their keys are absent.
        if let profile = PhoneWatchHeartRateZone.parse(dictionary) {
            deliverHeartRateZoneProfile(profile)
        }
        if let command = PhoneWatchGPSWarmup.parseCommand(dictionary) {
            switch command {
            case .acquire:
                beginGPSWarmup()
            case .cancel:
                endGPSWarmup()
            case .status:
                break
            }
        }
        if let jpeg = dictionary[PhoneWatchLiveSnapshot.avatarContextKey] as? Data, let image = UIImage(data: jpeg) {
            userAvatar = image
        }
        if let name = dictionary[PhoneWatchLiveSnapshot.nameContextKey] as? String {
            userName = name
        }
        if dictionary[PhoneWatchHealthFinish.replayKey] != nil {
            replayRoute()
        }
        if let data = dictionary[PhoneWatchHealthFinish.wcKey] as? Data {
            if PhoneWatchHealthFinish.isAbort(data) {
                WatchMirroredWorkout.shared.abortFromPhone()
            } else if let request = PhoneWatchHealthFinish.parseRequest(data) {
                Task { await WatchMirroredWorkout.shared.finishFromPhone(request) }
            }
        }
        guard let next = PhoneWatchLiveSnapshot.decode(from: dictionary) else { return }
        apply(next)
    }
}

extension WatchCompanionMirror: WCSessionDelegate {
    nonisolated func session(
        _ session: WCSession,
        activationDidCompleteWith activationState: WCSessionActivationState,
        error: Error?
    ) {
        guard activationState == .activated else { return }
        let context = session.receivedApplicationContext
        Task { @MainActor in
            if !context.isEmpty {
                self.ingest(context)
            }
        }
    }

    nonisolated func session(_ session: WCSession, didReceiveApplicationContext applicationContext: [String: Any]) {
        Task { @MainActor in
            self.ingest(applicationContext)
        }
    }

    nonisolated func session(_ session: WCSession, didReceiveMessage message: [String: Any]) {
        Task { @MainActor in
            self.ingest(message)
        }
    }

    nonisolated func session(
        _ session: WCSession,
        didReceiveMessage message: [String: Any],
        replyHandler: @escaping ([String: Any]) -> Void
    ) {
        Task { @MainActor in
            self.ingest(message)
            replyHandler([:])
        }
    }

    nonisolated func session(_ session: WCSession, didReceiveUserInfo userInfo: [String: Any] = [:]) {
        Task { @MainActor in
            self.ingest(userInfo)
        }
    }
}

extension WatchCompanionMirror: CLLocationManagerDelegate {
    nonisolated func locationManager(_ manager: CLLocationManager, didUpdateLocations locations: [CLLocation]) {
        let fresh = locations.filter {
            $0.horizontalAccuracy >= 0 && TrackNoise.isFreshFix(timestamp: $0.timestamp)
        }
        guard let latest = fresh.last else { return }
        Task { @MainActor in
            if self.liveCollecting {
                for sample in fresh {
                    self.noteLiveFix(sample)
                }
            } else {
                self.lastLocation = latest
            }
            self.reportGPSWarmup(latest)
        }
    }

    nonisolated func locationManagerDidChangeAuthorization(_ manager: CLLocationManager) {
        Task { @MainActor in
            guard self.warmingGPS || self.liveCollecting else { return }
            let status = manager.authorizationStatus
            if status == .authorizedWhenInUse || status == .authorizedAlways {
                manager.startUpdatingLocation()
            }
        }
    }
}

