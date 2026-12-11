import Foundation

/// How often a live workout uploads its latest point. The server keeps one row per person.
struct PresenceThrottle {
    var interval: TimeInterval = 10
    private var lastSent: Date?

    mutating func shouldSend(at now: Date) -> Bool {
        if let lastSent, now.timeIntervalSince(lastSent) < interval {
            return false
        }
        lastSent = now
        return true
    }
}

enum TeammateMarkerText {
    /// Name, then 暂停 or 失联, then pace, heart rate, and cadence when each number exists.
    static func label(for mate: TeammateLive) -> String {
        var parts = [mate.name]
        switch mate.presence {
        case .paused:
            parts.append("暂停")
        case .stale:
            parts.append("失联")
        case .running:
            break
        }
        if mate.paceSecPerKm > 0 {
            parts.append(Format.pace(mate.paceSecPerKm))
        }
        if mate.heartRate > 0 {
            parts.append(Format.integer(mate.heartRate))
        }
        if mate.cadence > 0 {
            parts.append(Format.integer(mate.cadence))
        }
        return parts.joined(separator: " ")
    }
}

struct AvatarBlob: Codable, Equatable {
    var imageBase64: String
    var contentType: String?
}

struct FriendCard: Codable, Equatable, Identifiable {
    var userId: String
    var uid: String?
    var displayName: String
    var email: String?
    var phoneMask: String
    /// Training score for a recent window. Absent until the account service publishes one.
    var recentScore: Int?
    var avatar: AvatarBlob?
    var id: String { userId }
}

struct FriendRequestCard: Codable, Equatable, Identifiable {
    var requestId: String
    var userId: String
    var uid: String?
    var displayName: String
    var email: String?
    var phoneMask: String
    var avatar: AvatarBlob?
    var createdAt: String
    var id: String { requestId }
}

struct FriendBook: Codable, Equatable {
    /// Public id of the signed-in account. Friend rows keep their own `uid`.
    var uid: String?
    var friends: [FriendCard]
    var incoming: [FriendRequestCard]
    var outgoing: [FriendRequestCard]

    static let empty = FriendBook(uid: nil, friends: [], incoming: [], outgoing: [])

    var incomingCount: Int { incoming.count }
}

struct LiveRoutePoint: Codable, Equatable {
    var latitude: Double
    var longitude: Double
}

struct LiveMember: Codable, Equatable, Identifiable {
    var userId: String
    var displayName: String
    var role: String
    var inviteStatus: String
    var workoutState: String
    var id: String { userId }
}

struct LiveRoom: Codable, Equatable, Identifiable {
    var id: String
    var sport: String
    var routeName: String
    var hostUserId: String
    var route: [LiveRoutePoint]
    var members: [LiveMember]
    var createdAt: String
    var expiresAt: String

    var sharedPoints: [GeoPoint] {
        route.map {
            GeoPoint(latitude: $0.latitude, longitude: $0.longitude, altitude: 0, timestamp: nil)
        }
    }
}

struct LiveInvite: Codable, Equatable, Identifiable {
    var sessionId: String
    var hostUserId: String
    var hostName: String
    var sport: String
    var routeName: String
    var createdAt: String
    var id: String { sessionId }

    var sportTitle: String {
        SportKind(rawValue: sport)?.title ?? sport
    }

    var hasRoute: Bool {
        !routeName.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
    }
}

struct LiveInbox: Codable, Equatable {
    var invites: [LiveInvite]
    var current: LiveRoom?

    static let empty = LiveInbox(invites: [], current: nil)
}

struct LivePeer: Codable, Equatable, Identifiable {
    var userId: String
    var displayName: String
    var state: String
    var latitude: Double
    var longitude: Double
    var paceSecPerKm: Double?
    var heartRate: Double?
    var cadence: Double?
    var updatedAt: String
    var stale: Bool
    var id: String { userId }

    func teammate() -> TeammateLive {
        let presence: TeammatePresence
        if stale {
            presence = .stale
        } else if state == "paused" {
            presence = .paused
        } else {
            presence = .running
        }
        return TeammateLive(
            id: userId,
            name: displayName,
            latitude: latitude,
            longitude: longitude,
            paceSecPerKm: paceSecPerKm ?? 0,
            heartRate: heartRate ?? 0,
            cadence: cadence ?? 0,
            presence: presence
        )
    }
}

struct LiveSessionBox: Codable {
    var session: LiveRoom
}

struct LivePeerBox: Codable {
    var peers: [LivePeer]
}
