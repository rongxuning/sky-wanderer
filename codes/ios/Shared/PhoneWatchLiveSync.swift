import Foundation
#if canImport(HealthKit)
import HealthKit
#endif

/// Phone → Watch live workout snapshot. Kept small for WatchConnectivity.
struct PhoneWatchLiveSnapshot: Codable, Equatable {
    static let contextKey = "sky.live.v1"
    /// Optional JPEG thumbnail for the live map puck. Sent once per session.
    static let avatarContextKey = "sky.live.avatar"
    static let nameContextKey = "sky.live.name"
    static let version = 1

    var version: Int
    var active: Bool
    var sportRaw: String
    var elapsed: TimeInterval
    var distanceMeters: Double
    var paceSecPerKm: Double
    var heartRate: Double
    var cadence: Double
    var altitudeMeters: Double
    var paused: Bool
    var latitude: Double?
    var longitude: Double?
    /// Degrees clockwise from true north for the live user puck.
    var courseDegrees: Double?
    /// Horizontal accuracy in meters for the live puck signal fan.
    var accuracyMeters: Double?
    var route: [PhoneWatchCoord]
    var kilometers: [PhoneWatchKilometer]

    var sport: SportKind {
        SportKind(rawValue: sportRaw) ?? .outdoorRunning
    }

    var userFix: GeoPoint? {
        guard let latitude, let longitude else { return nil }
        return GeoPoint(
            latitude: latitude,
            longitude: longitude,
            altitude: altitudeMeters,
            timestamp: nil
        )
    }

    var routePoints: [GeoPoint] {
        route.map {
            GeoPoint(latitude: $0.lat, longitude: $0.lon, altitude: $0.alt, timestamp: nil)
        }
    }

    var kilometerMarks: [KilometerMarker] {
        kilometers.map {
            KilometerMarker(
                kilometer: $0.km,
                latitude: $0.lat,
                longitude: $0.lon,
                altitude: $0.alt,
                distanceMeters: Double($0.km) * 1000
            )
        }
    }

    static func idle() -> PhoneWatchLiveSnapshot {
        PhoneWatchLiveSnapshot(
            version: version,
            active: false,
            sportRaw: SportKind.outdoorRunning.rawValue,
            elapsed: 0,
            distanceMeters: 0,
            paceSecPerKm: 0,
            heartRate: 0,
            cadence: 0,
            altitudeMeters: 0,
            paused: false,
            latitude: nil,
            longitude: nil,
            courseDegrees: nil,
            accuracyMeters: nil,
            route: [],
            kilometers: []
        )
    }

    static func from(
        sport: SportKind,
        elapsed: TimeInterval,
        distanceMeters: Double,
        paceSecPerKm: Double,
        heartRate: Double,
        cadence: Double,
        altitudeMeters: Double,
        paused: Bool,
        userFix: GeoPoint?,
        courseDegrees: Double? = nil,
        accuracyMeters: Double? = nil,
        route: [GeoPoint],
        kilometers: [KilometerMarker],
        routeLimit: Int = 80
    ) -> PhoneWatchLiveSnapshot {
        PhoneWatchLiveSnapshot(
            version: version,
            active: true,
            sportRaw: sport.rawValue,
            elapsed: elapsed,
            distanceMeters: distanceMeters,
            paceSecPerKm: paceSecPerKm,
            heartRate: heartRate,
            cadence: cadence,
            altitudeMeters: altitudeMeters,
            paused: paused,
            latitude: userFix?.latitude,
            longitude: userFix?.longitude,
            courseDegrees: courseDegrees,
            accuracyMeters: accuracyMeters,
            route: compactRoute(route, limit: routeLimit),
            kilometers: kilometers.map {
                PhoneWatchKilometer(km: $0.kilometer, lat: $0.latitude, lon: $0.longitude, alt: $0.altitude)
            }
        )
    }

    /// Evenly samples the track so the watch payload stays under the context size limit.
    static func compactRoute(_ points: [GeoPoint], limit: Int) -> [PhoneWatchCoord] {
        guard limit > 1, points.count > limit else {
            return points.map { PhoneWatchCoord(lat: $0.latitude, lon: $0.longitude, alt: $0.altitude) }
        }
        let lastIndex = points.count - 1
        return (0..<limit).map { slot in
            let index = Int((Double(slot) * Double(lastIndex) / Double(limit - 1)).rounded())
            let point = points[index]
            return PhoneWatchCoord(lat: point.latitude, lon: point.longitude, alt: point.altitude)
        }
    }

    func dictionary() throws -> [String: Any] {
        let data = try JSONEncoder().encode(self)
        return [Self.contextKey: data]
    }

    static func decode(from dictionary: [String: Any]) -> PhoneWatchLiveSnapshot? {
        guard let data = dictionary[contextKey] as? Data else { return nil }
        return try? JSONDecoder().decode(PhoneWatchLiveSnapshot.self, from: data)
    }
}

struct PhoneWatchCoord: Codable, Equatable {
    var lat: Double
    var lon: Double
    var alt: Double
}

struct PhoneWatchKilometer: Codable, Equatable {
    var km: Int
    var lat: Double
    var lon: Double
    var alt: Double
}

/// Phone LiveSession pushes here. The watch target leaves the sink nil.
@MainActor
protocol PhoneWatchLiveSink: AnyObject {
    func pushLive(_ snapshot: PhoneWatchLiveSnapshot)
    func endLive()
}

/// Watch → Phone live sensor samples. Bypasses HealthKit sync delay so the
/// phone UI can update as soon as the watch builder collects a new quantity.
enum PhoneWatchSensorPush {
    static let key = "sky.sensor.v1"
    static let heartKey = "hr"
    static let distanceKey = "meters"
    static let stepsKey = "steps"
    static let energyKey = "kcal"
    static let powerKey = "watts"
    static let strideKey = "stride"
    static let contactKey = "contactMs"
    static let oscillationKey = "oscMm"
    static let latitudeKey = "lat"
    static let longitudeKey = "lon"
    static let altitudeKey = "altM"
    static let accuracyKey = "accM"
    static let courseKey = "course"
    /// Unix seconds for the location fix (watch GPS timestamp).
    static let locationTimestampKey = "locTs"
    /// Compact backlog of older fixes: [[lat, lon, alt, acc, course, ts], ...]
    static let locationTrailKey = "locTrail"
    static let sessionActiveKey = "live"
    static let sessionSportKey = "sport"
    static let sessionStartedAtKey = "t0"

    struct Reading: Equatable {
        var heartRate: Double? = nil
        /// Walking and running distance from the watch builder, in meters.
        var distance: Double? = nil
        var steps: Double? = nil
        var energy: Double? = nil
        var power: Double? = nil
        var stride: Double? = nil
        var groundContactMilliseconds: Double? = nil
        var verticalOscillationMillimeters: Double? = nil
        var latitude: Double? = nil
        var longitude: Double? = nil
        var altitude: Double? = nil
        var horizontalAccuracy: Double? = nil
        var courseDegrees: Double? = nil
        /// Watch fix time as seconds since 1970. Phone stamps CLLocation with this.
        var locationTimestamp: TimeInterval? = nil
        /// Older watch fixes queued while the phone was unreachable (oldest first).
        var locationTrail: [[Double]]? = nil
        /// Watch workout still collecting. `false` means that session has ended.
        /// Nil on older payloads that only carry metrics.
        var sessionActive: Bool? = nil
        var sessionSportRaw: String? = nil
        /// Unix seconds when the watch workout started. Pairs with `sessionActive`.
        var sessionStartedAt: TimeInterval? = nil

        var hasLocation: Bool {
            guard let latitude, let longitude,
                  latitude.isFinite, longitude.isFinite else { return false }
            return true
        }
    }

    static func message(_ reading: Reading) -> [String: Any] {
        var body: [String: Any] = [:]
        if let heartRate = reading.heartRate, heartRate.isFinite, heartRate > 0 {
            body[heartKey] = heartRate
        }
        if let distance = reading.distance, distance.isFinite, distance > 0 {
            body[distanceKey] = distance
        }
        if let steps = reading.steps, steps.isFinite, steps >= 0 {
            body[stepsKey] = steps
        }
        if let energy = reading.energy, energy.isFinite, energy > 0 {
            body[energyKey] = energy
        }
        if let power = reading.power, power.isFinite, power > 0 {
            body[powerKey] = power
        }
        if let stride = reading.stride, stride.isFinite, stride > 0 {
            body[strideKey] = stride
        }
        if let contact = reading.groundContactMilliseconds, contact.isFinite, contact > 0 {
            body[contactKey] = contact
        }
        if let oscillation = reading.verticalOscillationMillimeters, oscillation.isFinite, oscillation > 0 {
            body[oscillationKey] = oscillation
        }
        if let latitude = reading.latitude, latitude.isFinite {
            body[latitudeKey] = latitude
        }
        if let longitude = reading.longitude, longitude.isFinite {
            body[longitudeKey] = longitude
        }
        if let altitude = reading.altitude, altitude.isFinite {
            body[altitudeKey] = altitude
        }
        if let accuracy = reading.horizontalAccuracy, accuracy.isFinite {
            body[accuracyKey] = accuracy
        }
        if let course = reading.courseDegrees, course.isFinite {
            body[courseKey] = course
        }
        if let locationTimestamp = reading.locationTimestamp, locationTimestamp.isFinite {
            body[locationTimestampKey] = locationTimestamp
        }
        if let trail = reading.locationTrail, !trail.isEmpty {
            body[locationTrailKey] = trail
        }
        if let sessionActive = reading.sessionActive {
            body[sessionActiveKey] = sessionActive ? 1 : 0
        }
        if let sport = reading.sessionSportRaw, !sport.isEmpty {
            body[sessionSportKey] = sport
        }
        if let started = reading.sessionStartedAt, started.isFinite, started > 0 {
            body[sessionStartedAtKey] = started
        }
        guard !body.isEmpty else { return [:] }
        return [key: body]
    }

    static func parse(_ dictionary: [String: Any]) -> Reading? {
        guard let body = dictionary[key] as? [String: Any] else { return nil }
        let trail = body[locationTrailKey] as? [[Double]]
        let reading = Reading(
            heartRate: positive(body[heartKey]),
            distance: positive(body[distanceKey]),
            steps: nonNegative(body[stepsKey]),
            energy: positive(body[energyKey]),
            power: positive(body[powerKey]),
            stride: positive(body[strideKey]),
            groundContactMilliseconds: positive(body[contactKey]),
            verticalOscillationMillimeters: positive(body[oscillationKey]),
            latitude: finite(body[latitudeKey]),
            longitude: finite(body[longitudeKey]),
            altitude: finite(body[altitudeKey]),
            horizontalAccuracy: finite(body[accuracyKey]),
            courseDegrees: finite(body[courseKey]),
            locationTimestamp: finite(body[locationTimestampKey]),
            locationTrail: trail,
            sessionActive: flag(body[sessionActiveKey]),
            sessionSportRaw: body[sessionSportKey] as? String,
            sessionStartedAt: finite(body[sessionStartedAtKey])
        )
        if reading.heartRate == nil,
           reading.distance == nil,
           reading.steps == nil,
           reading.energy == nil,
           reading.power == nil,
           reading.stride == nil,
           reading.groundContactMilliseconds == nil,
           reading.verticalOscillationMillimeters == nil,
           reading.latitude == nil,
           reading.longitude == nil,
           reading.altitude == nil,
           reading.horizontalAccuracy == nil,
           reading.courseDegrees == nil,
           reading.locationTimestamp == nil,
           reading.locationTrail == nil,
           reading.sessionActive == nil,
           reading.sessionSportRaw == nil,
           reading.sessionStartedAt == nil {
            return nil
        }
        return reading
    }

    private static func flag(_ value: Any?) -> Bool? {
        if let number = value as? NSNumber { return number.boolValue }
        if let bool = value as? Bool { return bool }
        if let int = value as? Int { return int != 0 }
        if let double = value as? Double { return double != 0 }
        return nil
    }

    private static func positive(_ value: Any?) -> Double? {
        guard let number = double(value), number.isFinite, number > 0 else { return nil }
        return number
    }

    private static func nonNegative(_ value: Any?) -> Double? {
        guard let number = double(value), number.isFinite, number >= 0 else { return nil }
        return number
    }

    private static func finite(_ value: Any?) -> Double? {
        guard let number = double(value), number.isFinite else { return nil }
        return number
    }

    private static func double(_ value: Any?) -> Double? {
        if let number = value as? Double { return number }
        if let number = value as? NSNumber { return number.doubleValue }
        return nil
    }
}

/// Unsent watch fixes. The newest sample is sent as the live coordinate, not in the trail.
enum WatchLocationBacklog {
    static let batchLimit = 40

    /// Indexes of stored fixes to attach as `locationTrail`, excluding the newest.
    static func trailRange(count: Int, acknowledged: Int, limit: Int = batchLimit) -> Range<Int> {
        guard count >= 2, limit > 0 else { return 0..<0 }
        let start = min(max(0, acknowledged), count - 1)
        let end = min(count - 1, start + limit)
        guard end > start else { return 0..<0 }
        return start..<end
    }
}

/// What the watch does when the phone mirror session ends.
/// A phone crash ends the mirror without an abort. That must not discard the run.
enum WatchRemoteEndPolicy {
    enum Decision: Equatable {
        /// User finish or an already-saved primary. Leave that path alone.
        case finishInProgress
        /// Explicit abort, or the phone never joined the live workout (prewarm cancel).
        case discard
        /// Phone had joined, then the mirror vanished. Keep GPS and start a local session.
        case keep
    }

    static func decide(
        phoneJoinedLive: Bool,
        finishing: Bool,
        alreadySaved: Bool,
        explicitAbort: Bool
    ) -> Decision {
        if finishing || alreadySaved { return .finishInProgress }
        if explicitAbort || !phoneJoinedLive { return .discard }
        return .keep
    }
}

/// Phone → watch "save this mirrored session once" and the UUID the watch sends back.
/// The watch is the primary session. Only that side calls `finishWorkout`, unless the
/// phone times out and sends `abort` so it can save the mirror itself.
enum PhoneWatchHealthFinish {
    static let requestMark = "sky.health.finish"
    static let resultMark = "sky.health.finished"
    static let abortMark = "sky.health.abort"
    static let abortedMark = "sky.health.aborted"
    static let busyMark = "sky.health.busy"
    /// WCSession payload whose value is `requestData` / `resultData` / `abortData`.
    static let wcKey = "sky.health.wc"
    /// Phone came back without the track it had already acked. Watch resends from the start.
    static let replayKey = "sky.loc.replay"
    /// `MirroredFinishWait` resume value when the watch discarded and did not save.
    static let abortedToken = "sky.health.aborted"
    /// Watch is inside `finishWorkout`. The phone must not save its mirror yet.
    static let busyToken = "sky.health.busy"
    private static let sportKey = "sport"
    private static let pinKey = "pin"
    private static let startedKey = "t0"
    /// Phone already has a track. `"0"` means it does not, so the watch stamps the
    /// Fitness glyph. Missing means an older phone, which still counts as a route.
    private static let routeKey = "route"
    /// Watch should write its own GPS log into Health. Independent of `routeKey`.
    private static let saveKey = "save"
    private static let uuidKey = "uuid"

    struct Request: Equatable {
        var sport: SportKind
        var startPin: GeoPoint?
        /// False when the phone has fewer than two track points. The watch then
        /// stamps the Fitness glyph so a routeless row still draws the app icon.
        var hasRoute: Bool
        /// Watch writes its GPS log into Health. Set when the phone has no track of its own.
        var saveRoute: Bool = false
    }

    static func requestData(
        sport: SportKind,
        startPin: GeoPoint?,
        hasRoute: Bool,
        saveRoute: Bool = false
    ) -> Data {
        var body: [String: String] = [
            requestMark: "1",
            sportKey: sport.rawValue,
            routeKey: hasRoute ? "1" : "0"
        ]
        if saveRoute {
            body[saveKey] = "1"
        }
        if let pin = startPin.flatMap({
            GeoPoint.valid(latitude: $0.latitude, longitude: $0.longitude, altitude: $0.altitude, timestamp: $0.timestamp)
        }) {
            body[pinKey] = String(
                format: "%.6f,%.6f,%.2f",
                locale: Locale(identifier: "en_US_POSIX"),
                pin.latitude,
                pin.longitude,
                pin.altitude
            )
        }
        return (try? JSONSerialization.data(withJSONObject: body)) ?? Data()
    }

    static func parseRequest(_ data: Data) -> Request? {
        guard let body = json(data), body[requestMark] == "1" else { return nil }
        let sport = SportKind(rawValue: body[sportKey] ?? "") ?? .other
        // A request from an older phone omits the flag. Treat that as a route so
        // an outdoor session is not relabeled just because the key is missing.
        let hasRoute = body[routeKey] != "0"
        return Request(
            sport: sport,
            startPin: pin(body[pinKey]),
            hasRoute: hasRoute,
            saveRoute: body[saveKey] == "1"
        )
    }

#if canImport(HealthKit)
    /// Ends a phone-side mirror and tells the watch this was intentional.
    /// A mirror that dies without this abort is a phone crash, not a user stop.
    static func stopRemote(_ session: HKWorkoutSession) {
        #if os(iOS)
        if session.type == .mirrored {
            session.sendToRemoteWorkoutSession(data: abortData()) { _, _ in }
        }
        #endif
        switch session.state {
        case .ended, .stopped:
            return
        default:
            session.end()
        }
    }
#endif

    static func resultData(uuid: String, startedAt: Date? = nil) -> Data {
        var body = [resultMark: "1", uuidKey: uuid]
        if let startedAt {
            body[startedKey] = String(
                format: "%.3f",
                locale: Locale(identifier: "en_US_POSIX"),
                startedAt.timeIntervalSince1970
            )
        }
        return (try? JSONSerialization.data(withJSONObject: body)) ?? Data()
    }

    static func parseResult(_ data: Data) -> String? {
        guard let body = json(data), body[resultMark] == "1" else { return nil }
        let uuid = body[uuidKey]?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
        return uuid.isEmpty ? nil : uuid
    }

    /// Watch start stamped on the result. Missing on a payload from an older watch.
    static func resultStartedAt(_ data: Data) -> TimeInterval? {
        guard let body = json(data), body[resultMark] == "1", let raw = body[startedKey] else { return nil }
        return Double(raw)
    }

    /// Phone gave up waiting. The watch must discard the unsaved primary so it does not
    /// also `finishWorkout` after the phone saves the mirror.
    static func abortData() -> Data {
        let body = [abortMark: "1"]
        return (try? JSONSerialization.data(withJSONObject: body)) ?? Data()
    }

    static func isAbort(_ data: Data) -> Bool {
        guard let body = json(data) else { return false }
        return body[abortMark] == "1"
    }

    /// Watch dropped the unsaved primary. The phone may save its mirror.
    static func abortedData() -> Data {
        let body = [abortedMark: "1"]
        return (try? JSONSerialization.data(withJSONObject: body)) ?? Data()
    }

    static func isAborted(_ data: Data) -> Bool {
        guard let body = json(data) else { return false }
        return body[abortedMark] == "1"
    }

    /// Watch is still inside `finishWorkout`. Silence is not a discard.
    static func busyData() -> Data {
        let body = [busyMark: "1"]
        return (try? JSONSerialization.data(withJSONObject: body)) ?? Data()
    }

    static func isBusy(_ data: Data) -> Bool {
        guard let body = json(data) else { return false }
        return body[busyMark] == "1"
    }

    private static func json(_ data: Data) -> [String: String]? {
        try? JSONSerialization.jsonObject(with: data) as? [String: String]
    }

    private static func pin(_ raw: String?) -> GeoPoint? {
        guard let raw else { return nil }
        let parts = raw.split(separator: ",").map { String($0) }
        guard parts.count == 3,
              let latitude = Double(parts[0]),
              let longitude = Double(parts[1]),
              let altitude = Double(parts[2]) else { return nil }
        return GeoPoint.valid(latitude: latitude, longitude: longitude, altitude: altitude, timestamp: nil)
    }
}

/// Replay request rides along with later live payloads. Application context replaces
/// the whole dictionary, so a replay-only write disappears when the phone publishes.
enum WatchTrailReplay {
    static func token(from value: Any?) -> String? {
        switch value {
        case let text as String:
            let trimmed = text.trimmingCharacters(in: .whitespacesAndNewlines)
            return trimmed.isEmpty ? nil : trimmed
        case let number as NSNumber:
            return number.stringValue
        case let int as Int:
            return String(int)
        default:
            return nil
        }
    }

    /// A new token resets the watch ack once. Repeating the same token does not.
    static func shouldReplay(lastToken: String?, token: String?) -> Bool {
        guard let token, !token.isEmpty else { return false }
        return token != lastToken
    }

    static func merging(_ payload: [String: Any], token: String?) -> [String: Any] {
        guard let token, !token.isEmpty else { return payload }
        var merged = payload
        merged[PhoneWatchHealthFinish.replayKey] = token
        return merged
    }
}

/// A Health UUID belongs to this workout when its watch start matches the session.
enum WatchFinishMatch {
    static func matches(
        resultStartedAt: TimeInterval?,
        phoneStartedAt: TimeInterval,
        watchStartedAt: TimeInterval?,
        now: TimeInterval,
        allowUntimed: Bool
    ) -> Bool {
        guard let resultStartedAt else { return allowUntimed }
        if let watchStartedAt {
            return abs(watchStartedAt - resultStartedAt) < 2
        }
        return resultStartedAt >= phoneStartedAt - 30 && resultStartedAt <= now + 5
    }
}

enum WatchFinishSignal: Equatable {
    /// Keep waiting. This UUID is not for the open request.
    case hold
    /// Resume the waiter. `nil` is a timeout or a failed activation.
    case resume(String?)
}

/// Holds a Health UUID that arrives before the finish waiter, and drops one that arrives after.
struct WatchFinishLatch {
    private(set) var waiterOpen = false
    private var closed = false
    private var sent = false
    private var pendingUUID: String?
    private var pendingStartedAt: TimeInterval?
    private var seen: Set<String> = []
    private var phoneStartedAt: TimeInterval = 0
    private var watchStartedAt: TimeInterval?
    private var now: TimeInterval = 0

    mutating func takePending(
        phoneStartedAt: TimeInterval,
        watchStartedAt: TimeInterval?,
        now: TimeInterval
    ) -> String? {
        guard let uuid = pendingUUID else { return nil }
        let started = pendingStartedAt
        pendingUUID = nil
        pendingStartedAt = nil
        let matches = WatchFinishMatch.matches(
            resultStartedAt: started,
            phoneStartedAt: phoneStartedAt,
            watchStartedAt: watchStartedAt,
            now: now,
            allowUntimed: false
        )
        guard matches else {
            if started != nil { seen.insert(uuid) }
            return nil
        }
        seen.insert(uuid)
        return uuid
    }

    mutating func open(phoneStartedAt: TimeInterval, watchStartedAt: TimeInterval?, now: TimeInterval) {
        self.phoneStartedAt = phoneStartedAt
        self.watchStartedAt = watchStartedAt
        self.now = now
        waiterOpen = true
        closed = false
        sent = false
    }

    mutating func noteSent() {
        sent = true
    }

    mutating func receive(uuid: String?, startedAt: TimeInterval?) -> WatchFinishSignal {
        if waiterOpen {
            guard let uuid else {
                waiterOpen = false
                closed = true
                pendingUUID = nil
                pendingStartedAt = nil
                return .resume(nil)
            }
            if seen.contains(uuid) { return .hold }
            guard allows(startedAt) else { return .hold }
            seen.insert(uuid)
            waiterOpen = false
            closed = true
            pendingUUID = nil
            pendingStartedAt = nil
            return .resume(uuid)
        }
        if let uuid, !seen.contains(uuid), !closed, pendingUUID == nil {
            pendingUUID = uuid
            pendingStartedAt = startedAt
        }
        return .hold
    }

    /// A new workout on this process. The UUID already queued belongs to the previous one.
    mutating func discardUnsolicited(contextUUID: String?) {
        if let pendingUUID { seen.insert(pendingUUID) }
        if let contextUUID, !contextUUID.isEmpty { seen.insert(contextUUID) }
        pendingUUID = nil
        pendingStartedAt = nil
        if !waiterOpen { closed = false }
    }

    private func allows(_ startedAt: TimeInterval?) -> Bool {
        WatchFinishMatch.matches(
            resultStartedAt: startedAt,
            phoneStartedAt: phoneStartedAt,
            watchStartedAt: watchStartedAt,
            now: now,
            allowUntimed: sent
        )
    }
}
