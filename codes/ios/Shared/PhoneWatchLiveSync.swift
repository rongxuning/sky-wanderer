import Foundation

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
    static let stepsKey = "steps"
    static let energyKey = "kcal"
    static let powerKey = "watts"
    static let strideKey = "stride"
    static let contactKey = "contactMs"
    static let oscillationKey = "oscMm"

    struct Reading: Equatable {
        var heartRate: Double? = nil
        var steps: Double? = nil
        var energy: Double? = nil
        var power: Double? = nil
        var stride: Double? = nil
        var groundContactMilliseconds: Double? = nil
        var verticalOscillationMillimeters: Double? = nil
    }

    static func message(_ reading: Reading) -> [String: Any] {
        var body: [String: Any] = [:]
        if let heartRate = reading.heartRate, heartRate.isFinite, heartRate > 0 {
            body[heartKey] = heartRate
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
        guard !body.isEmpty else { return [:] }
        return [key: body]
    }

    static func parse(_ dictionary: [String: Any]) -> Reading? {
        guard let body = dictionary[key] as? [String: Any] else { return nil }
        let reading = Reading(
            heartRate: positive(body[heartKey]),
            steps: nonNegative(body[stepsKey]),
            energy: positive(body[energyKey]),
            power: positive(body[powerKey]),
            stride: positive(body[strideKey]),
            groundContactMilliseconds: positive(body[contactKey]),
            verticalOscillationMillimeters: positive(body[oscillationKey])
        )
        if reading.heartRate == nil,
           reading.steps == nil,
           reading.energy == nil,
           reading.power == nil,
           reading.stride == nil,
           reading.groundContactMilliseconds == nil,
           reading.verticalOscillationMillimeters == nil {
            return nil
        }
        return reading
    }

    private static func positive(_ value: Any?) -> Double? {
        guard let number = double(value), number.isFinite, number > 0 else { return nil }
        return number
    }

    private static func nonNegative(_ value: Any?) -> Double? {
        guard let number = double(value), number.isFinite, number >= 0 else { return nil }
        return number
    }

    private static func double(_ value: Any?) -> Double? {
        if let number = value as? Double { return number }
        if let number = value as? NSNumber { return number.doubleValue }
        return nil
    }
}
