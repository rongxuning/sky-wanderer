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

    private var activated = false
    private let location = CLLocationManager()
    private var warmingGPS = false
    /// Mirrored workout is collecting; keep GPS running for phone track pushes.
    private var liveCollecting = false
    /// Latest fix from warmup or live training GPS. Consumed by sensor pushes.
    private(set) var lastLocation: CLLocation?
    /// Live fixes buffered while collecting — drained into `locationTrail` on push.
    private var pendingLocationTrail: [CLLocation] = []
    private let locationTrailCap = 400
    private let locationTrailBatchLimit = 40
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
        if let cached = location.location {
            lastLocation = cached
        }
        reportGPSWarmup(location.location)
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
        if let cached = location.location {
            lastLocation = cached
        }
    }

    func endLiveLocation() {
        liveCollecting = false
        pendingLocationTrail.removeAll(keepingCapacity: false)
        stopLocationIfIdle()
    }

    /// Attach the latest GPS fix plus a short backlog trail for leave-phone-behind reconnect.
    func attachLocation(to reading: inout PhoneWatchSensorPush.Reading) {
        guard let fix = lastLocation, fix.horizontalAccuracy >= 0 else { return }
        reading.latitude = fix.coordinate.latitude
        reading.longitude = fix.coordinate.longitude
        reading.altitude = fix.altitude
        reading.horizontalAccuracy = fix.horizontalAccuracy
        if fix.course >= 0 {
            reading.courseDegrees = fix.course
        }
        reading.locationTimestamp = fix.timestamp.timeIntervalSince1970
        let trail = drainLocationTrail(keepingLatest: fix)
        if !trail.isEmpty {
            reading.locationTrail = trail
        }
    }

    private func noteLiveFix(_ fix: CLLocation) {
        lastLocation = fix
        guard liveCollecting, fix.horizontalAccuracy >= 0 else { return }
        pendingLocationTrail.append(fix)
        if pendingLocationTrail.count > locationTrailCap {
            pendingLocationTrail.removeFirst(pendingLocationTrail.count - locationTrailCap)
        }
    }

    /// Oldest-first backlog rows `[lat, lon, alt, acc, course, ts]`, excluding the latest fix.
    private func drainLocationTrail(keepingLatest latest: CLLocation) -> [[Double]] {
        guard pendingLocationTrail.count > 1 else {
            pendingLocationTrail = [latest]
            return []
        }
        let older = Array(pendingLocationTrail.dropLast())
        let batch = Array(older.prefix(locationTrailBatchLimit))
        let remainingOlder = Array(older.dropFirst(batch.count))
        pendingLocationTrail = remainingOlder + [latest]
        return batch.map { fix in
            [
                fix.coordinate.latitude,
                fix.coordinate.longitude,
                fix.altitude,
                fix.horizontalAccuracy,
                fix.course >= 0 ? fix.course : -1,
                fix.timestamp.timeIntervalSince1970
            ]
        }
    }

    private func stopLocationIfIdle() {
        guard !warmingGPS, !liveCollecting else { return }
        location.stopUpdatingLocation()
    }

    private func reportGPSWarmup(_ fix: CLLocation?) {
        guard warmingGPS else { return }
        let accuracy = fix.flatMap { $0.horizontalAccuracy >= 0 ? $0.horizontalAccuracy : nil }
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
    func pushSensors(_ reading: PhoneWatchSensorPush.Reading) {
        let payload = PhoneWatchSensorPush.message(reading)
        guard !payload.isEmpty else { return }
        sensorPushGeneration += 1
        let generation = sensorPushGeneration
        // Prefer reachable sendMessage; fall back to application context so a
        // briefly unreachable phone still sees the latest sample when it wakes.
        sendToPhone(payload, alsoUpdateContext: false, sensorGeneration: generation)
    }

    private func sendToPhone(
        _ payload: [String: Any],
        alsoUpdateContext: Bool,
        sensorGeneration: Int?
    ) {
        guard WCSession.isSupported() else { return }
        let session = WCSession.default
        guard session.activationState == .activated else { return }
        if session.isReachable {
            session.sendMessage(payload, replyHandler: nil) { [weak self] _ in
                // sendMessage can fail while isReachable is still true (radio blip).
                // Fall back only when this is still the newest sensor push.
                Task { @MainActor in
                    guard let self else { return }
                    if let sensorGeneration, sensorGeneration != self.sensorPushGeneration {
                        return
                    }
                    try? session.updateApplicationContext(payload)
                }
            }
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
            showingPhoneWorkout = true
        } else if showingPhoneWorkout {
            showingPhoneWorkout = false
            userAvatar = nil
            userName = ""
        }
    }

    private func ingest(_ dictionary: [String: Any]) {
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
}

extension WatchCompanionMirror: CLLocationManagerDelegate {
    nonisolated func locationManager(_ manager: CLLocationManager, didUpdateLocations locations: [CLLocation]) {
        guard let fix = locations.last else { return }
        Task { @MainActor in
            if self.liveCollecting {
                for sample in locations where sample.horizontalAccuracy >= 0 {
                    self.noteLiveFix(sample)
                }
            } else {
                self.lastLocation = fix
            }
            self.reportGPSWarmup(fix)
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

