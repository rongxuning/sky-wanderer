import Foundation

extension PhoneAppState {
    func refreshSocial() async {
        await refreshFriends()
        await refreshInbox()
    }

    func refreshFriends() async {
        guard let token = socialToken else { return }
        do {
            friendBook = try await SkyAuthClient.friendBook(token: token)
            if let uid = friendBook.uid, !uid.isEmpty {
                rememberUID(uid)
            }
            clearUnreachableBanner()
        } catch {
            noteSocial(error)
        }
    }

    func refreshInbox() async -> Bool {
        guard let token = socialToken else { return false }
        do {
            liveInbox = try await SkyAuthClient.liveInbox(token: token)
            clearUnreachableBanner()
            return true
        } catch {
            noteSocial(error)
            return false
        }
    }

    func requestFriend(uid: String) async throws {
        guard let token = socialToken else { throw SkyAPIError(code: "not_authenticated", status: 401) }
        _ = try await SkyAuthClient.requestFriend(uid: uid, token: token)
        await refreshFriends()
    }

    private func rememberUID(_ uid: String) {
        guard let accountID = account?.id, account?.uid != uid else { return }
        mutate { database in
            guard let index = database.accounts.firstIndex(where: { $0.id == accountID && $0.retiredAt == nil }) else { return }
            database.accounts[index].uid = uid
        }
    }

    func acceptFriend(_ requestID: String) async {
        guard let token = socialToken else { return }
        do {
            try await SkyAuthClient.acceptFriend(requestID: requestID, token: token)
            await refreshFriends()
        } catch {
            noteSocial(error)
        }
    }

    func declineFriend(_ requestID: String) async {
        guard let token = socialToken else { return }
        do {
            try await SkyAuthClient.declineFriend(requestID: requestID, token: token)
            await refreshFriends()
        } catch {
            noteSocial(error)
        }
    }

    func deleteFriend(_ userID: String) async {
        guard let token = socialToken else { return }
        do {
            try await SkyAuthClient.deleteFriend(userID: userID, token: token)
            await refreshFriends()
        } catch {
            noteSocial(error)
        }
    }

    func createLiveSession(sport: SportKind, routeName: String, route: [GeoPoint], friendIDs: [String]) async throws -> LiveRoom {
        guard let token = socialToken else { throw SkyAPIError(code: "not_authenticated", status: 401) }
        let points = route.map { LiveRoutePoint(latitude: $0.latitude, longitude: $0.longitude) }
        let room = try await SkyAuthClient.createLiveSession(
            sport: sport.rawValue,
            routeName: routeName,
            route: points,
            friendIDs: friendIDs,
            token: token
        )
        await refreshInbox()
        return room
    }

    func reviseLiveSession(
        id: String,
        sport: SportKind,
        routeName: String,
        route: [GeoPoint],
        friendIDs: [String],
        replaceRoute: Bool
    ) async throws -> LiveRoom {
        guard let token = socialToken else { throw SkyAPIError(code: "not_authenticated", status: 401) }
        let points = route.map { LiveRoutePoint(latitude: $0.latitude, longitude: $0.longitude) }
        let room = try await SkyAuthClient.reviseLiveSession(
            id: id,
            sport: sport.rawValue,
            routeName: routeName,
            route: points,
            friendIDs: friendIDs,
            replaceRoute: replaceRoute,
            token: token
        )
        await refreshInbox()
        return room
    }

    func joinLiveSession(id: String, acceptRoute: Bool) async throws -> LiveRoom {
        guard let token = socialToken else { throw SkyAPIError(code: "not_authenticated", status: 401) }
        let room = try await SkyAuthClient.joinLiveSession(id: id, acceptRoute: acceptRoute, token: token)
        await refreshInbox()
        return room
    }

    func finishLiveSession(id: String) async {
        guard let token = socialToken else { return }
        await SkyAuthClient.finishLiveSession(id: id, token: token)
        await refreshInbox()
    }

    func declineLiveSession(id: String) async {
        guard let token = socialToken else { return }
        do {
            try await SkyAuthClient.declineLiveSession(id: id, token: token)
            await refreshInbox()
        } catch {
            noteSocial(error)
        }
    }

    private var socialToken: String? {
        guard isLoggedIn, !SkyAuthConfig.usesLocalDirectory else { return nil }
        let token = database.sessionToken?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
        return token.isEmpty ? nil : token
    }

    private func noteSocial(_ error: Error) {
        if SkyRequestFailure.isCancellation(error) { return }
        if let api = error as? SkyAPIError {
            banner = SkyAPIError.localMessage(for: api.code)
        }
    }

    /// A later successful friend or inbox read means the account service is reachable again.
    private func clearUnreachableBanner() {
        if banner == SkyAPIError.localMessage(for: "unreachable") {
            banner = ""
        }
    }
}

/// Uploads this phone's latest point and applies the peers that come back.
final class HTTPTeammateSync: TeammateSync {
    var onChange: (([TeammateLive]) -> Void)?

    private let sessionID: String
    private let token: String
    private var throttle = PresenceThrottle()
    private var started = false

    init(sessionID: String, token: String) {
        self.sessionID = sessionID
        self.token = token
    }

    func start(context: TeamSessionContext, origin: GeoPoint) {
        started = true
    }

    func publish(_ snapshot: AthleteSnapshot) {
        guard started, throttle.shouldSend(at: snapshot.date) else { return }
        let sessionID = sessionID
        let token = token
        Task { [weak self] in
            do {
                let peers = try await SkyAuthClient.publishPresence(sessionID: sessionID, snapshot: snapshot, token: token)
                let lives = peers.map { $0.teammate() }
                await MainActor.run { self?.onChange?(lives) }
            } catch {
                return
            }
        }
    }

    func stop() {
        guard started else { return }
        started = false
        let sessionID = sessionID
        let token = token
        Task { await SkyAuthClient.finishLiveSession(id: sessionID, token: token) }
        onChange?([])
    }
}
