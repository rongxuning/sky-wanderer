import Combine
import Foundation

/// Owns the GPS → GO arming flow on the training start button.
@MainActor
final class StartGPSController: ObservableObject {
    @Published private(set) var phase: StartGPSGate.Phase = .idle
    /// 0…1 clockwise ring fill from 12 o'clock.
    @Published private(set) var progress: Double = 0

    var label: String { StartGPSGate.label(phase: phase) }

    private var outdoor = true
    private var watchRequired = false
    private var phoneAccuracy: Double?
    private var watchAccuracy: Double?
    private var startedAt: Date?
    private var tickTask: Task<Void, Never>?

    func begin(outdoor: Bool, phoneAccuracyMeters: Double? = nil) {
        cancel(notifyWatch: false)
        self.outdoor = outdoor
        phase = .acquiring
        progress = 0
        phoneAccuracy = phoneAccuracyMeters
        watchAccuracy = nil
        startedAt = Date()
        recompute()
        tickTask = Task { @MainActor in
            while !Task.isCancelled, self.phase == .acquiring {
                self.recompute()
                try? await Task.sleep(nanoseconds: 200_000_000)
            }
        }
        Task { @MainActor in
            let hasWatch = await WatchLink.shared.canLaunchWatchApp()
            guard self.phase == .acquiring || self.phase == .ready else { return }
            self.watchRequired = hasWatch
            if hasWatch {
                WatchLink.shared.beginGPSWarmup { [weak self] accuracy, _ in
                    Task { @MainActor in
                        self?.watchAccuracy = accuracy
                        self?.recompute()
                    }
                }
            }
            self.recompute()
        }
    }

    func notePhoneAccuracy(_ meters: Double?) {
        phoneAccuracy = meters
        guard phase == .acquiring || phase == .ready else { return }
        recompute()
    }

    /// Leaves acquiring/ready and stops the watch warm-up.
    func cancel(notifyWatch: Bool = true) {
        tickTask?.cancel()
        tickTask = nil
        startedAt = nil
        watchRequired = false
        watchAccuracy = nil
        if notifyWatch {
            WatchLink.shared.endGPSWarmup()
        }
        phase = .idle
        progress = 0
    }

    private func recompute() {
        guard phase == .acquiring || phase == .ready else { return }
        let readyMeters = StartGPSGate.readyMeters(outdoor: outdoor)
        let elapsed = startedAt.map { Date().timeIntervalSince($0) } ?? 0
        let nextProgress = StartGPSGate.combinedProgress(
            phoneAccuracyMeters: phoneAccuracy,
            watchAccuracyMeters: watchAccuracy,
            watchRequired: watchRequired,
            readyMeters: readyMeters
        )
        let ready = StartGPSGate.isCombinedReady(
            phoneAccuracyMeters: phoneAccuracy,
            watchAccuracyMeters: watchAccuracy,
            watchRequired: watchRequired,
            readyMeters: readyMeters,
            acquiringForSeconds: elapsed
        )
        if ready {
            phase = .ready
            progress = 1
            tickTask?.cancel()
            tickTask = nil
            return
        }
        // Watch probe may land after the phone alone looked ready — keep acquiring.
        phase = .acquiring
        progress = nextProgress
        if tickTask == nil {
            tickTask = Task { @MainActor in
                while !Task.isCancelled, self.phase == .acquiring {
                    self.recompute()
                    try? await Task.sleep(nanoseconds: 200_000_000)
                }
            }
        }
    }
}
