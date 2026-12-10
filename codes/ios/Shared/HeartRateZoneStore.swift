import Foundation

/// Persists the heart-rate zone profile locally and builds WatchConnectivity payloads.
final class HeartRateZoneStore {
    static let storageKey = "sky.hrZone.profile"

    private let defaults: UserDefaults
    private(set) var profile: HeartRateZoneProfile

    init(defaults: UserDefaults = .standard) {
        self.defaults = defaults
        profile = Self.decode(from: defaults) ?? .draft
    }

    func load() {
        profile = Self.decode(from: defaults) ?? .draft
    }

    func save(_ profile: HeartRateZoneProfile) {
        self.profile = profile
        Self.encode(profile, into: defaults)
    }

    /// Remote wins when its `updatedAt` is strictly newer than the local copy.
    @discardableResult
    func applyRemote(_ remote: HeartRateZoneProfile) -> Bool {
        guard remote.updatedAt > profile.updatedAt else { return false }
        save(remote)
        return true
    }

    /// Last profile saved under `storageKey`, or `.draft` when the key is empty.
    /// `WorkoutRecord.sessionLoad` and `AnalysisScore.impulse(of:)` read `.standard`.
    static func persisted(defaults: UserDefaults = .standard) -> HeartRateZoneProfile {
        decode(from: defaults) ?? .draft
    }

    static func payload(_ profile: HeartRateZoneProfile) -> [String: Any] {
        guard let data = try? JSONEncoder().encode(profile) else { return [:] }
        return [storageKey: data]
    }

    static func parse(_ message: [String: Any]) -> HeartRateZoneProfile? {
        guard let data = message[storageKey] as? Data else { return nil }
        return try? JSONDecoder().decode(HeartRateZoneProfile.self, from: data)
    }

    private static func decode(from defaults: UserDefaults) -> HeartRateZoneProfile? {
        guard let data = defaults.data(forKey: storageKey) else { return nil }
        return try? JSONDecoder().decode(HeartRateZoneProfile.self, from: data)
    }

    private static func encode(_ profile: HeartRateZoneProfile, into defaults: UserDefaults) {
        guard let data = try? JSONEncoder().encode(profile) else { return }
        defaults.set(data, forKey: storageKey)
    }
}