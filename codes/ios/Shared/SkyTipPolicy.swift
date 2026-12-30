import Foundation

/// Rules for the app-wide centered tip. See 「异常提示」 in `docs/design/sky-design-system.md`.
enum SkyTipPolicy {
    static let maxLines = 2
    static let maxWidth = 280.0
    /// Distinct messages that may wait behind the one on screen.
    static let maxPending = 2

    /// One paragraph, trimmed. Empty means there is nothing to show.
    static func normalized(_ message: String) -> String {
        message
            .components(separatedBy: .newlines)
            .map { $0.trimmingCharacters(in: .whitespaces) }
            .filter { !$0.isEmpty }
            .joined(separator: " ")
    }

    /// Seconds on screen. Longer copy stays a little longer.
    static func duration(for message: String) -> Double {
        min(4, max(2.5, 1.5 + Double(message.count) * 0.08))
    }
}

/// The tip on screen and the few waiting behind it.
struct SkyTipQueue: Equatable {
    enum Admission: Equatable {
        case show
        case extend
        case queued
        case dropped
    }

    private(set) var current: String?
    private(set) var pending: [String] = []

    mutating func admit(_ raw: String) -> Admission {
        let message = SkyTipPolicy.normalized(raw)
        guard !message.isEmpty else { return .dropped }
        guard let current else {
            self.current = message
            return .show
        }
        if current == message { return .extend }
        if pending.contains(message) { return .dropped }
        if pending.count >= SkyTipPolicy.maxPending {
            pending.removeFirst()
        }
        pending.append(message)
        return .queued
    }

    /// Ends the current tip and returns the next one.
    @discardableResult
    mutating func advance() -> String? {
        current = pending.isEmpty ? nil : pending.removeFirst()
        return current
    }
}

/// Lets a repeating background failure speak once until it recovers.
struct SkyFailureLatch: Equatable {
    private(set) var announced = false

    /// True the first time after start or recovery.
    mutating func take() -> Bool {
        guard !announced else { return false }
        announced = true
        return true
    }

    mutating func reset() {
        announced = false
    }
}

/// Teammate sync during a live workout. A few misses in a row mean the link is
/// really down; it speaks at most once per workout.
struct TeamSyncFailureGate: Equatable {
    static let threshold = 3

    private var misses = 0
    private var latch = SkyFailureLatch()

    /// Only a dropped connection or a server outage counts. A closed room does not.
    static func counts(code: String, status: Int) -> Bool {
        code == "unreachable" || code == "db_unavailable" || status >= 500
    }

    mutating func recordSuccess() {
        misses = 0
    }

    /// True when the user should be told now.
    mutating func recordFailure() -> Bool {
        misses += 1
        return misses >= Self.threshold && latch.take()
    }
}

/// Pages that read friends or live rooms from the account service.
enum SocialSurface: Hashable {
    case community
    case team
    case training
}

/// Failed friend / inbox reads. Background reads only record here; a page that
/// depends on the data decides when to tell the user.
struct SocialFailureState: Equatable {
    enum Source: Hashable {
        case friends
        case inbox
    }

    static let retryDelaySeconds: Double = 1
    /// Only quick transport failures are retried. A full timeout is not doubled.
    static let retryWindowSeconds: TimeInterval = 5

    private var failures: [Source: String] = [:]
    private var latches: [SocialSurface: SkyFailureLatch] = [:]

    static func shouldRetry(unreachable: Bool, attempt: Int, elapsed: TimeInterval) -> Bool {
        unreachable && attempt == 0 && elapsed < retryWindowSeconds
    }

    static func source(for surface: SocialSurface) -> Source {
        surface == .training ? .inbox : .friends
    }

    mutating func recordFailure(_ source: Source, message: String) {
        failures[source] = message
    }

    mutating func recordSuccess(_ source: Source) {
        failures[source] = nil
        for surface in [SocialSurface.community, .team, .training] where Self.source(for: surface) == source {
            latches[surface] = nil
        }
    }

    /// Community and team speak once per visit. Training works without the
    /// service, so it speaks once per outage.
    mutating func beginVisit(_ surface: SocialSurface) {
        guard surface != .training else { return }
        latches[surface] = nil
    }

    mutating func takeMessage(for surface: SocialSurface) -> String? {
        guard let message = failures[Self.source(for: surface)] else { return nil }
        var latch = latches[surface] ?? SkyFailureLatch()
        guard latch.take() else { return nil }
        latches[surface] = latch
        return message
    }

    mutating func reset() {
        self = SocialFailureState()
    }
}
