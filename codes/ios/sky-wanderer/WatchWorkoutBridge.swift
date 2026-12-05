import Foundation
import HealthKit
import UIKit
import WatchConnectivity

/// Starts this workout on the paired watch and waits for the mirrored session.
/// The phone keeps its own GPS and pedometer when the watch is absent or silent.
@MainActor
enum WatchWorkoutBridge {
    /// During GPS arming: launch the watch app so optical HR warms up before GO.
    /// Parks the mirrored session for `mirroredSession` / LiveSession to adopt.
    static func prewarmTraining(for sport: SportKind) {
        WatchMirrorGate.shared.prewarm(sport)
    }

    /// Fire-and-forget from GO so the watch enters workout mode while the phone navigates.
    /// Reuses an in-flight GPS prewarm when the sport matches.
    static func kickoffTraining(for sport: SportKind) {
        WatchMirrorGate.shared.prewarm(sport)
    }

    /// User abandoned GPS → GO. End a parked / in-flight watch workout that was never adopted.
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
    /// Mirrored during GPS prewarm before LiveSession asked. Kept until adopt or cancel.
    private var parked: HKWorkoutSession?
    private var parkedSport: SportKind?
    /// Session already handed to LiveSession (or another awaitMirror consumer).
    /// `cancelPrewarm` must not `end()` this object.
    private var adopted: HKWorkoutSession?
    /// False after delivery, launch failure, or timeout. A different session is ended
    /// unless `onLateMirror` takes it (phone-only fallback switching to the watch).
    private var accept = false
    /// Bumped on every request so a previous wait cannot clear the next one.
    private var generation = 0
    /// Shared in-flight launch so GPS prewarm, GO, and LiveSession await the same mirror.
    private var inFlight: Task<HKWorkoutSession?, Never>?
    private var inFlightSport: SportKind?
    /// Watch unlock / Health prompt often needs more than a few seconds.
    private static let mirrorWaitNanoseconds: UInt64 = 20_000_000_000
    /// After the initial wait gives up, LiveSession can still adopt a late mirror
    /// instead of ending the watch workout that just arrived.
    var onLateMirror: ((HKWorkoutSession) -> Void)?

    /// Starts `startWatchApp` during GPS (or GO) without consuming the mirror.
    /// When the session arrives with no waiter, it is parked for `awaitMirror`.
    func prewarm(_ sport: SportKind) {
        if let parked, parkedSport == sport { return }
        if inFlight != nil, inFlightSport == sport { return }
        let task = Task { @MainActor in
            defer {
                if self.inFlightSport == sport {
                    self.inFlight = nil
                    self.inFlightSport = nil
                }
            }
            return await self.requestPrewarm(sport)
        }
        inFlight = task
        inFlightSport = sport
    }

    /// Ends a GPS-prewarmed watch workout that was never handed to LiveSession.
    func cancelPrewarm() {
        generation += 1
        accept = false
        onLateMirror = nil
        endIfNotAdopted(parked)
        parked = nil
        parkedSport = nil
        endIfNotAdopted(held)
        held = nil
        if let continuation = waiter {
            waiter = nil
            continuation.resume(returning: nil)
        }
        inFlight = nil
        inFlightSport = nil
        // Keep `adopted` / `delivered` if LiveSession already owns the session.
        if delivered !== adopted {
            delivered = nil
        }
    }

    /// Reuses a parked GPS prewarm or an in-flight launch when the sport matches.
    func awaitMirror(_ sport: SportKind) async -> HKWorkoutSession? {
        if let parked, parkedSport == sport {
            let session = parked
            self.parked = nil
            parkedSport = nil
            return claim(session)
        }
        if let inFlight, inFlightSport == sport {
            // Join the prewarm launch as the waiter so we receive `held` / the mirror
            // instead of racing the prewarm park path.
            if accept, waiter == nil {
                let session: HKWorkoutSession? = await withCheckedContinuation { continuation in
                    waiter = continuation
                    if let held {
                        self.held = nil
                        deliver(held)
                    }
                }
                return claim(session)
            }
            let session = await inFlight.value
            if let parked, parkedSport == sport {
                self.parked = nil
                parkedSport = nil
                return claim(parked)
            }
            return claim(session)
        }
        let task = Task { @MainActor in
            defer {
                if self.inFlightSport == sport {
                    self.inFlight = nil
                    self.inFlightSport = nil
                }
            }
            return await self.request(sport)
        }
        inFlight = task
        inFlightSport = sport
        return claim(await task.value)
    }

    /// Launch with no waiter. Park the mirrored session when it arrives.
    private func requestPrewarm(_ sport: SportKind) async -> HKWorkoutSession? {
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
        let launched = await launch(sport)
        guard token == generation else { return nil }
        if !launched {
            accept = false
            return nil
        }
        let slices = Int(Self.mirrorWaitNanoseconds / 100_000_000)
        for _ in 0..<max(1, slices) {
            guard token == generation else { return nil }
            if let session = takeHeldForPark(sport: sport) {
                return session
            }
            // A consumer may have installed a waiter and claimed deliver.
            if let adopted, token == generation {
                return adopted
            }
            try? await Task.sleep(nanoseconds: 100_000_000)
        }
        guard token == generation else { return nil }
        accept = false
        // A LiveSession waiter may have joined mid-prewarm — resume or hand off.
        if let continuation = waiter {
            waiter = nil
            if let held {
                self.held = nil
                delivered = held
                continuation.resume(returning: held)
                return held
            }
            continuation.resume(returning: nil)
            return nil
        }
        if let held {
            self.held = nil
            handOffLate(held)
        }
        return nil
    }

    private func takeHeldForPark(sport: SportKind) -> HKWorkoutSession? {
        // Prefer an already-parked session (receive → held → we park below).
        if let parked, parkedSport == sport {
            return parked
        }
        guard let session = held else { return nil }
        held = nil
        delivered = session
        accept = false
        // Only park when nobody has claimed the session yet.
        if adopted == nil {
            parked = session
            parkedSport = sport
        }
        return session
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
            } else if let parked, parkedSport == sport {
                self.parked = nil
                parkedSport = nil
                deliver(parked)
            }
            Task { @MainActor in
                let launched = await self.launch(sport)
                guard token == self.generation else { return }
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
        if session === delivered || session === held || session === parked || session === adopted {
            return
        }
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
        } else if session !== adopted {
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

    private func claim(_ session: HKWorkoutSession?) -> HKWorkoutSession? {
        guard let session else { return nil }
        adopted = session
        if parked === session {
            parked = nil
            parkedSport = nil
        }
        return session
    }

    private func endIfNotAdopted(_ session: HKWorkoutSession?) {
        guard let session, session !== adopted else { return }
        session.end()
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
