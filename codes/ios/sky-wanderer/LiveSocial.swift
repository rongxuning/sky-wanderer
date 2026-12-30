import Foundation

/// In-flight friend and inbox reads, shared by every caller.
@MainActor
final class SocialReads {
    struct Read {
        var id = UUID()
        var token: String
        var task: Task<Bool, Never>
    }

    var reads: [SocialFailureState.Source: Read] = [:]
    var failures = SocialFailureState()

    func reset() {
        for read in reads.values { read.task.cancel() }
        reads = [:]
        failures.reset()
    }
}

extension PhoneAppState {
    /// Background refresh. Failures are recorded for the pages that need this data.
    func refreshSocial(afterFriends: () -> Void = {}) async {
        await refreshFriends()
        afterFriends()
        await refreshInbox()
    }

    @discardableResult
    func refreshFriends() async -> Bool {
        await readSocial(.friends)
    }

    @discardableResult
    func refreshInbox() async -> Bool {
        await readSocial(.inbox)
    }

    /// Call when a page that depends on this data opens. Reports a failure once.
    /// Returns true when the read succeeded.
    @discardableResult
    func openSocial(_ surface: SocialSurface) async -> Bool {
        socialReads.failures.beginVisit(surface)
        let loaded = await readSocial(.friends)
        if !loaded, !Task.isCancelled {
            announceSocialFailure(on: surface)
        }
        return loaded
    }

    /// Reports the recorded failure unless this page already did.
    func announceSocialFailure(on surface: SocialSurface) {
        guard socialToken != nil, let message = socialReads.failures.takeMessage(for: surface) else { return }
        SkyTip.show(message)
    }

    @discardableResult
    private func readSocial(_ source: SocialFailureState.Source, fresh: Bool = false) async -> Bool {
        guard let token = socialToken else { return false }
        if !fresh, let running = socialReads.reads[source], running.token == token {
            return await settle(running, source: source)
        }
        let id = UUID()
        let task = Task { @MainActor [weak self] () -> Bool in
            guard let self else { return false }
            defer {
                if self.socialReads.reads[source]?.id == id {
                    self.socialReads.reads[source] = nil
                }
            }
            do {
                switch source {
                case .friends:
                    let book = try await self.retryingRead(token: token) {
                        try await SkyAuthClient.friendBook(token: token)
                    }
                    guard self.isCurrentRead(source, id: id, token: token) else { return false }
                    self.friendBook = book
                    if let uid = book.uid, !uid.isEmpty {
                        self.rememberUID(uid)
                    }
                case .inbox:
                    let inbox = try await self.retryingRead(token: token) {
                        try await SkyAuthClient.liveInbox(token: token)
                    }
                    guard self.isCurrentRead(source, id: id, token: token) else { return false }
                    self.liveInbox = inbox
                }
                self.socialReads.failures.recordSuccess(source)
                return true
            } catch {
                guard self.isCurrentRead(source, id: id, token: token),
                      let message = Self.socialMessage(error) else { return false }
                self.socialReads.failures.recordFailure(source, message: message)
                return false
            }
        }
        let read = SocialReads.Read(id: id, token: token, task: task)
        socialReads.reads[source] = read
        return await settle(read, source: source)
    }

    /// Waits for this read, or for the newer one that replaced it.
    private func settle(_ read: SocialReads.Read, source: SocialFailureState.Source) async -> Bool {
        var read = read
        while true {
            let loaded = await read.task.value
            guard let newer = socialReads.reads[source], newer.id != read.id, newer.token == read.token else {
                return loaded
            }
            read = newer
        }
    }

    /// Reload after a friend action the user took in community.
    private func reloadFriends() async {
        if !(await readSocial(.friends, fresh: true)) {
            announceSocialFailure(on: .community)
        }
    }

    /// Reload after a live-room action the user took on the training map.
    private func reloadInbox(token: String) async {
        guard !(await readSocial(.inbox, fresh: true)), socialToken == token,
              let message = socialReads.failures.message(for: .inbox) else { return }
        SkyTip.show(message)
    }

    /// Drops results from a signed-out session or from a read a newer one replaced.
    private func isCurrentRead(_ source: SocialFailureState.Source, id: UUID, token: String) -> Bool {
        socialToken == token && socialReads.reads[source]?.id == id
    }

    private func retryingRead<T>(token: String, _ work: () async throws -> T) async throws -> T {
        var attempt = 0
        while true {
            let started = Date()
            do {
                return try await work()
            } catch {
                let unreachable = (error as? SkyAPIError)?.code == "unreachable"
                guard SocialFailureState.shouldRetry(
                    unreachable: unreachable,
                    attempt: attempt,
                    elapsed: Date().timeIntervalSince(started)
                ), socialToken == token else { throw error }
                attempt += 1
                try await Task.sleep(for: .seconds(SocialFailureState.retryDelaySeconds))
                guard socialToken == token else { throw CancellationError() }
            }
        }
    }

    func requestFriend(uid: String) async throws {
        guard let token = socialToken else { throw SkyAPIError(code: "not_authenticated", status: 401) }
        _ = try await SkyAuthClient.requestFriend(uid: uid, token: token)
        await reloadFriends()
    }

    func acceptFriend(_ requestID: String) async {
        guard let token = socialToken else { return }
        do {
            try await SkyAuthClient.acceptFriend(requestID: requestID, token: token)
            await reloadFriends()
        } catch {
            noteSocial(error, token: token)
        }
    }

    func declineFriend(_ requestID: String) async {
        guard let token = socialToken else { return }
        do {
            try await SkyAuthClient.declineFriend(requestID: requestID, token: token)
            await reloadFriends()
        } catch {
            noteSocial(error, token: token)
        }
    }

    func deleteFriend(_ userID: String) async {
        guard let token = socialToken else { return }
        do {
            try await SkyAuthClient.deleteFriend(userID: userID, token: token)
            await reloadFriends()
        } catch {
            noteSocial(error, token: token)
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
        await readSocial(.inbox, fresh: true)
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
        await readSocial(.inbox, fresh: true)
        return room
    }

    func joinLiveSession(id: String, acceptRoute: Bool) async throws -> LiveRoom {
        guard let token = socialToken else { throw SkyAPIError(code: "not_authenticated", status: 401) }
        let room = try await SkyAuthClient.joinLiveSession(id: id, acceptRoute: acceptRoute, token: token)
        await readSocial(.inbox, fresh: true)
        return room
    }

    /// Leaving still clears the local room. The user is told when
    /// the service could not be reached; a room already gone is not a failure.
    func finishLiveSession(id: String) async {
        guard let token = socialToken else { return }
        do {
            try await SkyAuthClient.endLiveSession(id: id, token: token)
        } catch let error as SkyAPIError
            where TeamSyncFailureGate.counts(code: error.code, status: error.status) {
            noteSocial(error, token: token)
        } catch {}
        await readSocial(.inbox, fresh: true)
    }

    func declineLiveSession(id: String) async {
        guard let token = socialToken else { return }
        do {
            try await SkyAuthClient.declineLiveSession(id: id, token: token)
            await reloadInbox(token: token)
        } catch {
            noteSocial(error, token: token)
        }
    }

    private var socialToken: String? {
        guard isLoggedIn, !SkyAuthConfig.usesLocalDirectory else { return nil }
        let token = database.sessionToken?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
        return token.isEmpty ? nil : token
    }

    /// A failed action the user asked for.
    private func noteSocial(_ error: Error, token: String) {
        guard socialToken == token, let message = Self.socialMessage(error) else { return }
        SkyTip.show(message)
    }

    private static func socialMessage(_ error: Error) -> String? {
        if SkyRequestFailure.isCancellation(error) { return nil }
        guard let api = error as? SkyAPIError else { return nil }
        return SkyAPIError.socialMessage(for: api.code)
    }
}

/// Uploads this phone's latest point and applies the peers that come back.
final class HTTPTeammateSync: TeammateSync {
    var onChange: (([TeammateLive]) -> Void)?

    private let sessionID: String
    private let token: String
    private var throttle = PresenceThrottle()
    private var started = false
    /// Touched on the main actor only.
    private var failureGate = TeamSyncFailureGate()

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
                await MainActor.run {
                    self?.failureGate.recordSuccess()
                    self?.onChange?(lives)
                }
            } catch let error as SkyAPIError {
                guard TeamSyncFailureGate.counts(code: error.code, status: error.status) else { return }
                await MainActor.run {
                    guard let self, self.started, self.failureGate.recordFailure() else { return }
                    SkyTip.show("队友位置暂时无法同步")
                }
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
