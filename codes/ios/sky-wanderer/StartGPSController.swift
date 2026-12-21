import Combine
import Foundation

/// Owns the GPS → GO arming flow on the training start button.
///
/// Arms **one** live sensor source at a time (`armedSource`): watch when
/// `canLaunchWatchApp` is true, otherwise phone. Watch path warms GPS + HR and
/// prewarms the workout; phone path only tracks phone accuracy. GO readiness
/// comes solely from that source. Phone only **recognizes** watch HR during
/// arming; workout **recording** starts after GO → LiveSession.
@MainActor
final class StartGPSController: ObservableObject {
    @Published private(set) var phase: StartGPSGate.Phase = .idle
    /// 0…1 clockwise ring fill from 12 o'clock.
    @Published private(set) var progress: Double = 0
    /// True once the phone has seen a positive watch HR sample during GPS.
    @Published private(set) var heartRecognized = false
    /// Exclusive sensor source for this arming. Nil while resolving watch reachability
    /// or when idle; non-nil in acquiring/ready once the path is chosen.
    @Published private(set) var armedSource: LiveSensorSource?

    var label: String { StartGPSGate.label(phase: phase) }

    private var outdoor = true
    private var sport: SportKind = .outdoorRunning
    private var phoneAccuracy: Double?
    private var watchAccuracy: Double?
    private var startedAt: Date?
    private var tickTask: Task<Void, Never>?
    private var armingTask: Task<Void, Never>?

    func begin(outdoor: Bool, sport: SportKind, phoneAccuracyMeters: Double? = nil) {
        cancel(notifyWatch: false)
        // Fresh arming after a previous workout — clear adopt tracking without
        // ending a session LiveSession already finished.
        WatchWorkoutBridge.resetForNewArming()
        WatchLink.shared.endPrewarmHeartListen(clearBPM: true)
        self.outdoor = outdoor
        self.sport = sport
        phase = .acquiring
        WatchLink.shared.setPhoneArming(true)
        progress = 0
        heartRecognized = false
        phoneAccuracy = phoneAccuracyMeters
        watchAccuracy = nil
        armedSource = nil
        startedAt = Date()
        startTicking()
        armingTask = Task { @MainActor in
            let hasWatch = await WatchLink.shared.canLaunchWatchApp()
            guard !Task.isCancelled, self.phase == .acquiring || self.phase == .ready else { return }
            if hasWatch {
                self.armedSource = .watch
                // Warm satellites and start the watch workout so optical HR flows.
                // Phone only recognizes samples here; LiveSession records after GO.
                WatchLink.shared.beginGPSWarmup { [weak self] accuracy, _ in
                    Task { @MainActor in
                        self?.watchAccuracy = accuracy
                        self?.recompute()
                    }
                }
                WatchLink.shared.beginPrewarmHeartListen { [weak self] _ in
                    self?.heartRecognized = true
                }
                WatchWorkoutBridge.prewarmTraining(for: self.sport)
            } else {
                self.armedSource = .phone
            }
            self.recompute()
        }
    }

    func notePhoneAccuracy(_ meters: Double?) {
        phoneAccuracy = meters
        guard phase == .acquiring, armedSource == .phone else { return }
        recompute()
    }

    /// Leaves acquiring/ready and stops the watch warm-up / HR prewarm.
    /// - Parameter notifyWatch: when false (GO path), keep the parked mirror and
    ///   the last recognized BPM for LiveSession; only detach the GPS listener.
    func cancel(notifyWatch: Bool = true) {
        tickTask?.cancel()
        tickTask = nil
        armingTask?.cancel()
        armingTask = nil
        startedAt = nil
        armedSource = nil
        watchAccuracy = nil
        heartRecognized = false
        // Always stop listening; clear BPM only when abandoning the arming.
        WatchLink.shared.endPrewarmHeartListen(clearBPM: notifyWatch)
        if notifyWatch {
            WatchLink.shared.setPhoneArming(false)
            WatchLink.shared.endGPSWarmup()
            WatchWorkoutBridge.cancelPrewarm()
        }
        // GO leaves arming set until LiveSession attaches the watch stream.
        // Clearing it here would let a late prewarm push open live before GO finishes.
        phase = .idle
        progress = 0
    }

    private func startTicking() {
        tickTask?.cancel()
        tickTask = Task { @MainActor in
            while !Task.isCancelled, self.phase == .acquiring {
                self.recompute()
                try? await Task.sleep(nanoseconds: 200_000_000)
            }
        }
    }

    private func recompute() {
        // Once GO is shown it stays shown until the user starts or leaves the page.
        guard phase == .acquiring else { return }
        let readyMeters = StartGPSGate.readyMeters(outdoor: outdoor)
        let elapsed = startedAt.map { Date().timeIntervalSince($0) } ?? 0
        // Watch reachability still resolving — soft crawl only; never arm GO yet.
        guard let source = armedSource else {
            progress = livingProgress(measured: 0, elapsed: elapsed)
            return
        }
        let accuracy = (source == .watch) ? watchAccuracy : phoneAccuracy
        let measured = StartGPSGate.progress(accuracyMeters: accuracy, readyMeters: readyMeters)
        if StartGPSGate.isReady(accuracyMeters: accuracy, readyMeters: readyMeters) {
            phase = .ready
            progress = 1
            tickTask?.cancel()
            tickTask = nil
            return
        }
        progress = livingProgress(measured: measured, elapsed: elapsed)
    }

    /// Soft crawl while the first usable fix is still missing, so the ring never sits blank.
    private func livingProgress(measured: Double, elapsed: TimeInterval) -> Double {
        let crawl = min(0.12, max(0, elapsed) / 10)
        return max(measured, crawl)
    }
}
