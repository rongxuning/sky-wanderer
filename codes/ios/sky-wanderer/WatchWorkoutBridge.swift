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

    private func ingestWatchPayload(_ message: [String: Any]) {
        ingestGPSWarmup(message)
        guard let reading = PhoneWatchSensorPush.parse(message) else { return }
        Task { @MainActor in
            let link = WatchLink.shared
            if let heart = reading.heartRate, heart > 0 {
                link.prewarmHeartBPM = heart
                link.prewarmHeartHandler?(heart)
            }
            link.onSensorReading?(reading)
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
    /// False after delivery, launch failure, or timeout. A different session is ended
    /// unless `onLateMirror` takes it (phone-only fallback switching to the watch).
    private var accept = false
    /// Bumped on every request / cancel so a previous wait cannot clear the next one.
    private var generation = 0
    /// Shared launch Task. GPS prewarm starts it; LiveSession awaits the same value.
    /// Kept after completion so a late `awaitMirror` still receives the session.
    private var inFlight: Task<HKWorkoutSession?, Never>?
    private var inFlightSport: SportKind?
    /// Identity for the current inFlight Task so a stale defer cannot clear a newer one.
    private var inFlightID = 0
    /// True once LiveSession (or another awaitMirror caller) has taken the session.
    /// cancelPrewarm must not end an adopted session.
    private var consumed = false
    /// Watch unlock / Health prompt often needs more than a few seconds.
    private static let mirrorWaitNanoseconds: UInt64 = 20_000_000_000
    /// After the initial wait gives up, LiveSession can still adopt a late mirror
    /// instead of ending the watch workout that just arrived.
    var onLateMirror: ((HKWorkoutSession) -> Void)?

    /// Starts `startWatchApp` during GPS (or GO). LiveSession joins via `awaitMirror`.
    func prewarm(_ sport: SportKind) {
        _ = ensureInFlight(sport)
    }

    /// Ends an in-flight / completed prewarm that LiveSession never consumed.
    func cancelPrewarm() {
        generation += 1
        accept = false
        onLateMirror = nil
        held?.end()
        held = nil
        if let continuation = waiter {
            waiter = nil
            continuation.resume(returning: nil)
        }
        let task = inFlight
        let shouldEnd = !consumed
        inFlight = nil
        inFlightSport = nil
        inFlightID += 1
        consumed = false
        delivered = nil
        guard shouldEnd, let task else { return }
        Task { @MainActor in
            if let session = await task.value {
                session.end()
            }
        }
    }

    /// Joins the GPS/GO in-flight launch, or starts one.
    func awaitMirror(_ sport: SportKind) async -> HKWorkoutSession? {
        let task = ensureInFlight(sport)
        let session = await task.value
        if session != nil {
            consumed = true
            // Drop the shared task so a later cancel cannot end the live workout.
            if inFlightSport == sport {
                inFlight = nil
                inFlightSport = nil
                inFlightID += 1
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
        consumed = false
        let task = Task { @MainActor in
            let session = await self.request(sport)
            // Keep `inFlight` after completion so a late awaitMirror still joins.
            // Only a matching cancel / consume / newer ensureInFlight clears it.
            _ = id
            return session
        }
        inFlight = task
        inFlightSport = sport
        return task
    }

    private func request(_ sport: SportKind) async -> HKWorkoutSession? {
        generation += 1
        let token = generation
        accept = true
        held = nil
        delivered = nil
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
                    self.giveUp(resumeNil: true)
                    return
                }
                try? await Task.sleep(nanoseconds: Self.mirrorWaitNanoseconds)
                guard token == self.generation else { return }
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

    private func receive(_ session: HKWorkoutSession) {
        if session === delivered || session === held { return }
        if accept {
            if waiter != nil {
                deliver(session)
            } else {
                held = session
            }
            return
        }
        handOffLate(session)
    }

    /// Marks the session delivered before the handler runs, so a repeat callback for the
    /// same object is ignored instead of ending the workout the phone just took over.
    private func handOffLate(_ session: HKWorkoutSession) {
        delivered = session
        if let onLateMirror {
            onLateMirror(session)
        } else if !consumed {
            session.end()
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
