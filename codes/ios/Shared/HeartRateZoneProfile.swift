import Foundation

enum HeartRateZoneMethod: String, Codable, CaseIterable {
    case maxHR
    case heartRateReserve
    case lactateThreshold
}

struct HeartRateAnchor: Codable, Equatable {
    var auto: Bool
    var manual: Double?
    var computed: Double?
    var note: String

    var effective: Double? {
        auto ? computed : manual
    }
}

struct HeartRateZoneProfile: Codable, Equatable {
    var method: HeartRateZoneMethod
    var resting: HeartRateAnchor
    var max: HeartRateAnchor
    var lactateThreshold: HeartRateAnchor
    var thresholdPace: HeartRateAnchor
    var updatedAt: Date

    private enum CodingKeys: String, CodingKey {
        case method, resting, max, lactateThreshold, thresholdPace, updatedAt
    }

    init(
        method: HeartRateZoneMethod,
        resting: HeartRateAnchor,
        max: HeartRateAnchor,
        lactateThreshold: HeartRateAnchor,
        thresholdPace: HeartRateAnchor,
        updatedAt: Date
    ) {
        self.method = method
        self.resting = resting
        self.max = max
        self.lactateThreshold = lactateThreshold
        self.thresholdPace = thresholdPace
        self.updatedAt = updatedAt
    }

    init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        method = try container.decode(HeartRateZoneMethod.self, forKey: .method)
        resting = try container.decode(HeartRateAnchor.self, forKey: .resting)
        max = try container.decode(HeartRateAnchor.self, forKey: .max)
        lactateThreshold = try container.decode(HeartRateAnchor.self, forKey: .lactateThreshold)
        let emptyAnchor = HeartRateAnchor(auto: true, manual: nil, computed: nil, note: "")
        thresholdPace = try container.decodeIfPresent(HeartRateAnchor.self, forKey: .thresholdPace) ?? emptyAnchor
        updatedAt = try container.decode(Date.self, forKey: .updatedAt)
    }

    func encode(to encoder: Encoder) throws {
        var container = encoder.container(keyedBy: CodingKeys.self)
        try container.encode(method, forKey: .method)
        try container.encode(resting, forKey: .resting)
        try container.encode(max, forKey: .max)
        try container.encode(lactateThreshold, forKey: .lactateThreshold)
        try container.encode(thresholdPace, forKey: .thresholdPace)
        try container.encode(updatedAt, forKey: .updatedAt)
    }

    static var draft: HeartRateZoneProfile {
        let emptyAnchor = HeartRateAnchor(auto: true, manual: nil, computed: nil, note: "")
        return HeartRateZoneProfile(
            method: .maxHR,
            resting: emptyAnchor,
            max: emptyAnchor,
            lactateThreshold: emptyAnchor,
            thresholdPace: emptyAnchor,
            updatedAt: Date(timeIntervalSince1970: 0)
        )
    }
}