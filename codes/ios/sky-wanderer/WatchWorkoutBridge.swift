import Foundation
import HealthKit
import UIKit
import WatchConnectivity

/// Starts this workout on the paired watch and waits for the mirrored session.
/// The phone keeps its own GPS and pedometer when the watch is absent or silent.
@MainActor
enum WatchWorkoutBridge {
    /// During GPS arming: launch the watch app so optical HR warms up before GO.
    /// Shares one in-flight mirror Task that LiveSession joins after GO.
    static func prewarmTraining(for sport: SportKind) {
        WatchMirrorGate.shared.prewarm(sport)
    }

    /// Fire-and-forget from GO. Reuses an in-flight GPS prewarm when the sport matches.
    static func kickoffTraining(for sport: SportKind) {
        WatchMirrorGate.shared.prewarm(sport)
    }

    /// User abandoned GPS → GO. End an in-flight watch workout that was never adopted.
    static func cancelPrewarm() {
        WatchMirrorGate.shared.cancelPrewarm()
    }

    /// New GPS arming after a previous workout. Clears adopt tracking without ending
    /// a session LiveSession already finished.
    static func resetForNewArming() {
        WatchMirrorGate.shared.resetForNewArming()
    }

    static func mirroredSession(for sport: SportKind) async -> HKWorkoutSession? {
        guard await WatchLink.shared.canLaunchWatchApp() else { return nil }
        return await WatchMirrorGate.shared.awaitMirror(sport)
    }
}

final class WatchLink: NSObject, WCSessionDelegate, PhoneWatchLiveSink {
    static let shared = WatchLink()
    private let lock = NSLock()
    private var activation: CheckedContinuation<Void, Never>?
    /// Tiny JPEG for the live map puck. Re-attached on every active push so a
    /// replaced application context cannot drop the photo before the watch reads it.
    private var pendingAvatarJPEG: Data?
    private var pendingAvatarName = ""
    /// GPS warm-up replies from the watch before GO.
    private var gpsWarmupHandler: ((Double?, Bool) -> Void)?
    /// GPS-phase listener: phone recognizes that watch optical HR is flowing.
    /// Recording into the workout series starts only after GO → LiveSession.
    private var prewarmHeartHandler: ((Double) -> Void)?
    /// Latest BPM seen during GPS prewarm. LiveSession consumes this at GO.
    private var prewarmHeartBPM: Double?
    /// Live sensor samples pushed by the watch builder over WatchConnectivity.
    @MainActor var onSensorReading: ((PhoneWatchSensorPush.Reading) -> Void)?
    /// Watch is still in a workout and this phone has no live session (process was killed).
    @MainActor var onUnownedWatchWorkout: ((PhoneWatchSensorPush.Reading) -> Void)?
    /// Watch ended the workout this phone was showing.
    @MainActor var onWatchWorkoutEnded: ((TimeInterval?) -> Void)?
    /// Watch finished a primary. Used when this phone never opened the live session.
    @MainActor var onWatchFinishedWorkout: ((PhoneWatchFinishedWorkout) -> Void)?
    /// Heart-rate zone profile from the watch (zone-only userInfo / message).
    @MainActor var onHeartRateZoneProfile: ((HeartRateZoneProfile) -> Void)?
    /// UUID the watch saved, delivered over WatchConnectivity when the mirror is already dead.
    private var finishWaiter: CheckedContinuation<String?, Never>?
    private var finishWaitOpen = false
    private var pendingFinishUUID: String?
    /// Bumped for each finish request. A UUID that arrives after that request
    /// has already resumed must not be handed to the next workout.
    private var finishWaitGeneration = 0
    private var finishTimeout: Task<Void, Never>?

    /// Lightweight WC reachability for LiveSession stale-sync tip. Unreachable ≠ workout failure.
    @MainActor
    var isWatchReachable: Bool {
        guard WCSession.isSupported() else { return false }
        let session = WCSession.default
        return session.activationState == .activated && session.isReachable
    }

    /// Phone launch: listen for a watch-started workout before the user opens GPS.
    @MainActor
    func activateAtLaunch() {
        Task { @MainActor in
            guard await self.activateIfNeeded() else { return }
            let context = WCSession.default.receivedApplicationContext
            if !context.isEmpty {
                self.ingestWatchPayload(context)
            }
        }
    }

    func canLaunchWatchApp() async -> Bool {
        guard await activateIfNeeded() else { return false }
        let session = WCSession.default
        return session.isPaired && session.isWatchAppInstalled
    }

    /// GPS arming: observe watch HR pushes so the phone can mark the source as seen.
    /// Does not write a workout series — that starts in LiveSession after GO.
    @MainActor
    func beginPrewarmHeartListen(_ handler: @escaping (Double) -> Void) {
        prewarmHeartHandler = handler
    }

    @MainActor
    func endPrewarmHeartListen(clearBPM: Bool) {
        prewarmHeartHandler = nil
        if clearBPM {
            prewarmHeartBPM = nil
        }
    }

    /// Hands the GPS-recognized BPM to LiveSession once, then clears it.
    @MainActor
    func takePrewarmHeartBPM() -> Double? {
        let value = prewarmHeartBPM
        prewarmHeartBPM = nil
        return value
    }

    /// Ask the paired watch to start acquiring satellites. Handler receives accuracy and ready.
    @MainActor
    func beginGPSWarmup(_ handler: @escaping (Double?, Bool) -> Void) {
        gpsWarmupHandler = handler
        Task { @MainActor in
            guard await self.activateIfNeeded() else { return }
            let session = WCSession.default
            guard session.activationState == .activated else { return }
            let payload = PhoneWatchGPSWarmup.acquireMessage()
            try? session.updateApplicationContext(payload)
            if session.isReachable {
                session.sendMessage(payload, replyHandler: { reply in
                    self.ingestGPSWarmup(reply)
                }, errorHandler: { _ in })
            }
        }
    }

    @MainActor
    func endGPSWarmup() {
        gpsWarmupHandler = nil
        Task { @MainActor in
            guard await self.activateIfNeeded() else { return }
            let session = WCSession.default
            guard session.activationState == .activated else { return }
            let payload = PhoneWatchGPSWarmup.cancelMessage()
            try? session.updateApplicationContext(payload)
            if session.isReachable {
                session.sendMessage(payload, replyHandler: nil) { _ in }
            }
        }
    }

    private func ingestGPSWarmup(_ message: [String: Any]) {
        guard let status = PhoneWatchGPSWarmup.parseStatus(message) else { return }
        let handler = gpsWarmupHandler
        DispatchQueue.main.async {
            handler?(status.accuracy, status.ready)
        }
    }

    /// The watch resends GPS it already marked delivered. Used when this process is new.
    @MainActor
    func requestTrailReplay() {
        Task { @MainActor in
            guard await self.activateIfNeeded() else { return }
            let session = WCSession.default
            guard session.activationState == .activated else { return }
            let payload: [String: Any] = [PhoneWatchHealthFinish.replayKey: 1]
            if session.isReachable {
                session.sendMessage(payload, replyHandler: nil) { _ in
                    try? session.updateApplicationContext(payload)
                }
            } else {
                try? session.updateApplicationContext(payload)
            }
        }
    }

    /// Ask the watch to finish the workout it still owns. Used when the phone mirror has died.
    @MainActor
    func requestWatchFinish(
        sport: SportKind,
        startPin: GeoPoint?,
        hasRoute: Bool,
        saveRoute: Bool
    ) async -> String? {
        if let pendingFinishUUID {
            self.pendingFinishUUID = nil
            return pendingFinishUUID
        }
        guard await activateIfNeeded() else { return nil }
        let session = WCSession.default
        guard session.activationState == .activated else { return nil }
        let payload: [String: Any] = [
            PhoneWatchHealthFinish.wcKey: PhoneWatchHealthFinish.requestData(
                sport: sport,
                startPin: startPin,
                hasRoute: hasRoute,
                saveRoute: saveRoute
            )
        ]
        finishWaitGeneration += 1
        let generation = finishWaitGeneration
        finishTimeout?.cancel()
        return await withCheckedContinuation { continuation in
            self.finishWaiter = continuation
            self.finishWaitOpen = true
            if session.isReachable {
                session.sendMessage(payload, replyHandler: nil) { _ in
                    try? session.updateApplicationContext(payload)
                }
            } else {
                try? session.updateApplicationContext(payload)
            }
            self.finishTimeout = Task { @MainActor in
                try? await Task.sleep(nanoseconds: 20_000_000_000)
                guard self.finishWaitGeneration == generation else { return }
                self.deliverFinishUUID(nil)
            }
        }
    }

    @MainActor
    func deliverFinishUUID(_ uuid: String?) {
        guard finishWaitOpen else {
            // Reply won the race with the waiter being installed. Keep it for
            // this request. A reply after the waiter closed is a late UUID from
            // a workout we already gave up on, and must not label the next one.
            if let uuid, pendingFinishUUID == nil, finishWaiter != nil {
                pendingFinishUUID = uuid
            }
            return
        }
        finishWaitOpen = false
        finishTimeout?.cancel()
        finishTimeout = nil
        let waiter = finishWaiter
        finishWaiter = nil
        waiter?.resume(returning: uuid)
    }

    private func ingestWatchPayload(_ message: [String: Any]) {
        if let profile = PhoneWatchHeartRateZone.parse(message) {
            Task { @MainActor in
                WatchLink.shared.onHeartRateZoneProfile?(profile)
            }
        }
        if let data = message[PhoneWatchHealthFinish.wcKey] as? Data,
           let uuid = PhoneWatchHealthFinish.parseResult(data) {
            Task { @MainActor in
                WatchLink.shared.deliverFinishUUID(uuid)
            }
        }
        if let finished = PhoneWatchFinishedWorkout.parse(message) {
            Task { @MainActor in
                WatchLink.shared.onWatchFinishedWorkout?(finished)
            }
        }
        ingestGPSWarmup(message)
        guard let reading = PhoneWatchSensorPush.parse(message) else { return }
        Task { @MainActor in
            let link = WatchLink.shared
            if let heart = reading.heartRate, heart > 0 {
                link.prewarmHeartBPM = heart
                link.prewarmHeartHandler?(heart)
            }
            if reading.sessionActive == false {
                link.onWatchWorkoutEnded?(reading.sessionStartedAt)
                return
            }
            if let onSensorReading = link.onSensorReading {
                onSensorReading(reading)
            } else if reading.sessionActive == true {
                link.onUnownedWatchWorkout?(reading)
            }
        }
    }

    @MainActor
    func prepareLiveAvatar(image: UIImage?, name: String) {
        pendingAvatarName = name
        guard let image else {
            pendingAvatarJPEG = nil
            return
        }
        let side: CGFloat = 72
        let format = UIGraphicsImageRendererFormat.default()
        format.scale = 1
        let renderer = UIGraphicsImageRenderer(size: CGSize(width: side, height: side), format: format)
        let square = renderer.image { _ in
            image.draw(in: CGRect(x: 0, y: 0, width: side, height: side))
        }
        pendingAvatarJPEG = square.jpegData(compressionQuality: 0.55)
    }

    @MainActor
    func pushLive(_ snapshot: PhoneWatchLiveSnapshot) {
        guard WCSession.isSupported() else { return }
        Task { @MainActor in
            guard await self.activateIfNeeded() else { return }
            let session = WCSession.default
            guard session.activationState == .activated else { return }
            guard var payload = try? snapshot.dictionary() else { return }
            if snapshot.active {
                if let jpeg = self.pendingAvatarJPEG {
                    payload[PhoneWatchLiveSnapshot.avatarContextKey] = jpeg
                }
                if !self.pendingAvatarName.isEmpty {
                    payload[PhoneWatchLiveSnapshot.nameContextKey] = self.pendingAvatarName
                }
            }
            try? session.updateApplicationContext(payload)
            if session.isReachable {
                session.sendMessage(payload, replyHandler: nil) { _ in }
            }
        }
    }

    @MainActor
    func endLive() {
        pushLive(.idle())
    }

    /// Pushes only the heart-rate zone payload. Uses `transferUserInfo` (queued) and
    /// `sendMessage` when reachable. Never writes `applicationContext`, so a zone edit
    /// cannot replay finish / abort / GPS warmup / live snapshot keys.
    @MainActor
    func pushHeartRateZoneProfile(_ profile: HeartRateZoneProfile) {
        guard WCSession.isSupported() else { return }
        Task { @MainActor in
            guard await self.activateIfNeeded() else { return }
            let session = WCSession.default
            guard session.activationState == .activated else { return }
            let zone = PhoneWatchHeartRateZone.payload(profile)
            guard !zone.isEmpty else { return }
            _ = session.transferUserInfo(zone)
            if session.isReachable {
                session.sendMessage(zone, replyHandler: nil) { _ in }
            }
        }
    }

    @discardableResult
    private func activateIfNeeded() async -> Bool {
        guard WCSession.isSupported() else { return false }
        let session = WCSession.default
        session.delegate = self
        if session.activationState == .activated { return true }
        await withCheckedContinuation { (continuation: CheckedContinuation<Void, Never>) in
            self.lock.lock()
            self.activation = continuation
            self.lock.unlock()
            session.activate()
            Task {
                try? await Task.sleep(nanoseconds: 3_000_000_000)
                self.finishActivation()
            }
        }
        return session.activationState == .activated
    }

    func session(
        _ session: WCSession,
        activationDidCompleteWith activationState: WCSessionActivationState,
        error: Error?
    ) {
        self.finishActivation()
    }

    func sessionDidBecomeInactive(_ session: WCSession) {}

    func sessionDidDeactivate(_ session: WCSession) {
        WCSession.default.activate()
    }

    func session(_ session: WCSession, didReceiveMessage message: [String: Any]) {
        ingestWatchPayload(message)
    }

    func session(
        _ session: WCSession,
        didReceiveMessage message: [String: Any],
        replyHandler: @escaping ([String: Any]) -> Void
    ) {
        ingestWatchPayload(message)
        replyHandler([:])
    }

    func session(_ session: WCSession, didReceiveApplicationContext applicationContext: [String: Any]) {
        ingestWatchPayload(applicationContext)
    }

    func session(_ session: WCSession, didReceiveUserInfo userInfo: [String: Any] = [:]) {
        ingestWatchPayload(userInfo)
    }

    private func finishActivation() {
        lock.lock()
        let continuation = activation
        activation = nil
        lock.unlock()
        continuation?.resume()
    }
}

@MainActor
final class WatchMirrorGate {
    static let shared = WatchMirrorGate()
    private var waiter: CheckedContinuation<HKWorkoutSession?, Never>?
    /// Arrived before the waiter was installed. Delivered as soon as the waiter exists.
    private var held: HKWorkoutSession?
    /// Already returned to the phone. A second callback for this object must not end it.
    private var delivered: HKWorkoutSession?
    /// Session LiveSession adopted. Survives cancel tracking so late callbacks dedupe.
    private var adoptedSession: HKWorkoutSession?
    /// False after delivery, launch failure, or timeout. A different session is ended
    /// unless `onLateMirror` takes it (phone-only fallback switching to the watch).
    private var accept = false
    /// Bumped on every request / cancel so a previous wait cannot clear the next one.
    private var generation = 0
    /// Shared launch Task. GPS prewarm starts it; LiveSession awaits the same value.
    private var inFlight: Task<HKWorkoutSession?, Never>?
    private var inFlightSport: SportKind?
    /// Identity for the current inFlight Task so a stale clear cannot drop a newer one.
    private var inFlightID = 0
    /// True only when `startWatchApp` itself failed. A wait timeout is not a launch
    /// failure — the watch workout may still be running and arrive late.
    private var launchFailed = false
    /// Watch unlock / Health prompt often needs more than a few seconds.
    private static let mirrorWaitNanoseconds: UInt64 = 20_000_000_000
    /// After the initial wait gives up, LiveSession can still adopt a late mirror
    /// instead of ending the watch workout that just arrived.
    var onLateMirror: ((HKWorkoutSession) -> Void)?
    /// Unsolicited mirror from a watch-started workout. Not ended on arrival.
    private var watchStartedMirror: HKWorkoutSession?
    /// Live page is already open and can adopt a mirror that arrives after the first WC mark.
    var onWatchStartedMirror: (() -> Void)?

    /// Starts `startWatchApp` during GPS (or GO). LiveSession joins via `awaitMirror`.
    func prewarm(_ sport: SportKind) {
        _ = ensureInFlight(sport)
    }

    /// Ends an in-flight / completed prewarm that LiveSession never consumed.
    func cancelPrewarm() {
        generation += 1
        accept = false
        onLateMirror = nil
        launchFailed = false
        if let held {
            PhoneWatchHealthFinish.stopRemote(held)
        }
        held = nil
        if let continuation = waiter {
            waiter = nil
            continuation.resume(returning: nil)
        }
        let task = inFlight
        let protect = adoptedSession
        clearInFlight()
        // Keep adopt identity for receive dedup while a live workout may still run.
        // Do not end an adopted session.
        if protect == nil {
            delivered = nil
        } else {
            delivered = protect
        }
        guard protect == nil, let task else { return }
        Task { @MainActor in
            if let session = await task.value, session !== self.adoptedSession {
                PhoneWatchHealthFinish.stopRemote(session)
            }
        }
    }

    /// Next GPS arming after a previous workout. Clears adopt tracking and ends any
    /// leftover unadopted prewarm so a new `startWatchApp` does not stack.
    func resetForNewArming() {
        generation += 1
        accept = false
        onLateMirror = nil
        launchFailed = false
        if let held {
            PhoneWatchHealthFinish.stopRemote(held)
        }
        held = nil
        if let continuation = waiter {
            waiter = nil
            continuation.resume(returning: nil)
        }
        let task = inFlight
        let protect = adoptedSession
        clearInFlight()
        delivered = nil
        adoptedSession = nil
        guard let task else { return }
        Task { @MainActor in
            // Never end a session LiveSession already adopted.
            if let session = await task.value, session !== protect {
                PhoneWatchHealthFinish.stopRemote(session)
            }
        }
    }

    /// Joins the GPS/GO in-flight launch, or starts one.
    /// Retries once only when `startWatchApp` failed — not on wait timeout, which
    /// would start a second watch workout while the first may still arrive late.
    func awaitMirror(_ sport: SportKind) async -> HKWorkoutSession? {
        let first = ensureInFlight(sport)
        var session = await first.value
        if session == nil, launchFailed {
            clearInFlight()
            launchFailed = false
            session = await ensureInFlight(sport).value
        }
        if let session {
            adoptedSession = session
            delivered = session
            launchFailed = false
            if inFlightSport == sport {
                clearInFlight()
            }
        }
        return session
    }

    private func ensureInFlight(_ sport: SportKind) -> Task<HKWorkoutSession?, Never> {
        if let inFlight, inFlightSport == sport {
            return inFlight
        }
        inFlightID += 1
        let id = inFlightID
        let task = Task { @MainActor in
            let session = await self.request(sport)
            // Drop a hard launch failure so GO can retry. Keep a timeout `nil`
            // cached so ensureInFlight does not call startWatchApp again.
            if session == nil, self.inFlightID == id, self.launchFailed {
                self.inFlight = nil
                self.inFlightSport = nil
            }
            return session
        }
        inFlight = task
        inFlightSport = sport
        return task
    }

    private func clearInFlight() {
        inFlight = nil
        inFlightSport = nil
        inFlightID += 1
    }

    private func request(_ sport: SportKind) async -> HKWorkoutSession? {
        generation += 1
        let token = generation
        accept = true
        launchFailed = false
        held = nil
        // Keep `delivered` if it still names the adopted live session.
        if adoptedSession == nil {
            delivered = nil
        }
        AppleHealth.store.workoutSessionMirroringStartHandler = { session in
            Task { @MainActor in
                WatchMirrorGate.shared.receive(session)
            }
        }
        return await withCheckedContinuation { continuation in
            waiter = continuation
            if let held {
                self.held = nil
                deliver(held)
            }
            Task { @MainActor in
                let launched = await self.launch(sport)
                guard token == self.generation else {
                    // Cancelled mid-launch: waiter already resumed by cancelPrewarm.
                    return
                }
                if !launched {
                    self.launchFailed = true
                    self.giveUp(resumeNil: true)
                    return
                }
                try? await Task.sleep(nanoseconds: Self.mirrorWaitNanoseconds)
                guard token == self.generation else { return }
                // Timeout: watch app likely started; do not mark launchFailed.
                self.giveUp(resumeNil: self.waiter != nil)
            }
        }
    }

    private func launch(_ sport: SportKind) async -> Bool {
        let configuration = HKWorkoutConfiguration()
        configuration.activityType = sport.hkActivity
        configuration.locationType = sport.hkLocationType
        return await withCheckedContinuation { continuation in
            AppleHealth.store.startWatchApp(with: configuration) { success, _ in
                continuation.resume(returning: success)
            }
        }
    }

    /// Hold mirrors as soon as the phone process starts. A watch-started workout
    /// arrives without `startWatchApp`, and ending that session would drop the run.
    func installLaunchHandler() {
        AppleHealth.store.workoutSessionMirroringStartHandler = { session in
            Task { @MainActor in
                WatchMirrorGate.shared.receive(session)
            }
        }
    }

    /// Mirror held because the watch started the workout and the phone had not launched it.
    func takeWatchStartedMirror() -> HKWorkoutSession? {
        let session = watchStartedMirror
        watchStartedMirror = nil
        if let session {
            adoptedSession = session
            delivered = session
        }
        return session
    }

    private func receive(_ session: HKWorkoutSession) {
        if session === delivered || session === held || session === adoptedSession || session === watchStartedMirror { return }
        if accept {
            if waiter != nil {
                deliver(session)
            } else {
                held = session
            }
            return
        }
        // Phone did not launch this workout. Keep the mirror for the live page.
        if inFlight == nil, onLateMirror == nil, adoptedSession == nil {
            watchStartedMirror = session
            onWatchStartedMirror?()
            return
        }
        handOffLate(session)
    }

    /// Marks the session delivered before the handler runs, so a repeat callback for the
    /// same object is ignored instead of ending the workout the phone just took over.
    private func handOffLate(_ session: HKWorkoutSession) {
        if session === adoptedSession { return }
        // Never replace a session awaitMirror already handed to LiveSession.
        // A stray second mirror would otherwise steal `adoptedSession` / `delivered`
        // and leave the live workout unprotected against a later end().
        if adoptedSession != nil {
            session.end()
            return
        }
        delivered = session
        if let onLateMirror {
            // Timeout path: phone fell back, LiveSession may still take this over.
            adoptedSession = session
            onLateMirror(session)
        } else {
            PhoneWatchHealthFinish.stopRemote(session)
        }
    }

    private func deliver(_ session: HKWorkoutSession) {
        let continuation = waiter
        waiter = nil
        delivered = session
        accept = false
        continuation?.resume(returning: session)
    }

    /// Launch failed or the wait expired. A held session is offered to `onLateMirror`
    /// when the phone already fell back; otherwise it is ended.
    private func giveUp(resumeNil: Bool) {
        accept = false
        let extra = held
        held = nil
        if let extra {
            handOffLate(extra)
        }
        guard resumeNil, let continuation = waiter else { return }
        waiter = nil
        continuation.resume(returning: nil)
    }
}
