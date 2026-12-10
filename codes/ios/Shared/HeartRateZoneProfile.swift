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
    var updatedAt: Date

    static var draft: HeartRateZoneProfile {
        let emptyAnchor = HeartRateAnchor(auto: true, manual: nil, computed: nil, note: "")
        return HeartRateZoneProfile(
            method: .maxHR,
            resting: emptyAnchor,
            max: emptyAnchor,
            lactateThreshold: emptyAnchor,
            updatedAt: Date(timeIntervalSince1970: 0)
        )
    }
}