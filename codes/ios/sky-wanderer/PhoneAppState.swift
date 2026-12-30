import CryptoKit
import Foundation
import SwiftUI
import UIKit

enum LocalDemoCode {
    /// Shown on the forgot-password screen after 获取验证码.
    /// This is a local demo. It is not emailed. There is no length rule and no expiry.
    static let token = "OMNI-LOCAL"
}

struct AuthFailure: Error, Identifiable {
    var id: String { message }
    var message: String
    /// The typed value is wrong. Forms keep these beside the fields; the rest go to `SkyTip`.
    var isInputError = false
}

@MainActor
final class PhoneAppState: ObservableObject {
    @Published private(set) var database: Database
    /// Shared friend / inbox reads and the failures they recorded.
    let socialReads = SocialReads()
    private var healthImportFailure = SkyFailureLatch()
    /// Last successful friend list. Memory only; not written to phone.json.
    @Published var friendBook = FriendBook.empty
    /// Invites and the room the signed-in account still belongs to.
    @Published var liveInbox = LiveInbox.empty
    @Published var activeSession: LiveSession?
    @Published var finishedToken = 0
    /// Bumps when a watch workout is still running after this process was killed.
    @Published var resumeWorkoutToken = 0
    /// The workout whose HealthKit session is still inside `finishWorkout`.
    /// A new live session must wait; a mirrored watch can hold this for tens of seconds.
    @Published private(set) var isClosingHealthSession = false
    /// Blocks Health import while a record merge is writing.
    private(set) var isMerging = false
    private var healthFinishSession: LiveSession?
    /// Local heart-rate zones. List and analysis load read the same UserDefaults key.
    let heartRateZones = HeartRateZoneStore()
    /// HealthKit HRV, resting heart rate, and sleep for the analysis period.
    /// Sample placeholders from 「我」 are not copied here.
    @Published var analysisRecovery = AnalysisRecoveryHealth.empty
    /// Drops a slower HealthKit read after the analysis period has already changed.
    private var analysisRecoveryGeneration = 0

    private let filename = "phone.json"
    private var pendingResetEmail: String?
    private var verifiedResetEmail: String?
    /// One Health import shared by the records list, the analysis tab, and pull-to-refresh.
    private var healthImport: (id: UUID, task: Task<RecordsRefresh.Outcome, Never>)?
    /// Serial disk writes so UI can publish before JSON encode finishes.
    /// Favorite taps used to stall on the main-thread encode of every route point.
    private let persistQueue = DispatchQueue(label: "sky.phone.persist", qos: .utility)
    /// Bumped on every in-memory mutate; advanced after that snapshot reaches disk.
    private var memoryGeneration = 0
    private var persistedGeneration = 0
    /// Track sidecars waiting for a successful `phone.json` write. Retried from any persist path
    /// so a failed first save cannot leave GPS files after a later flush commits the deletion.
    private var pendingTrackSidecarDeletes: [(id: UUID, filename: String?)] = []
    /// GPX / route-track sidecars waiting for a successful `phone.json` write after a route delete.
    private var pendingRouteSidecarDeletes: [(id: String, gpxFilename: String?, trackFilename: String?)] = []

    init() {
        var loaded: Database
        let retiredSampleFiles: [String]
        if var existing = AppFiles.load(filename), existing.seeded {
            if existing.metricOrder.isEmpty {
                existing.metricOrder = LiveBlock.standard
            }
            existing.workouts.removeAll { SampleLibrary.isSeededWorkout($0) }
            Self.ensurePreset(&existing)
            retiredSampleFiles = existing.retireSeededSampleRoute()
            RouteGPXStore.mergeCutoffs(into: &existing.routes)
            loaded = existing
        } else {
            var fresh = Database()
            fresh.posts = SampleLibrary.posts()
            fresh.seeded = true
            Self.ensurePreset(&fresh)
            retiredSampleFiles = fresh.retireSeededSampleRoute()
            loaded = fresh
        }
        SessionContinuity.reconcile(&loaded, keychain: SessionKeychain.read())
        RecordMotivation.assignMissing(&loaded.workouts)
        // Pull long GPS tracks out of phone.json before the launch encode.
        _ = WorkoutTrackStore.migrate(&loaded.workouts)
        _ = RouteTrackStore.migrate(&loaded.routes)
        database = loaded
        AppFiles.save(loaded, name: filename)
        for name in retiredSampleFiles {
            RouteGPXStore.delete(filename: name)
        }
        SessionKeychain.store(SessionContinuity.credential(in: loaded))
        WatchMirrorGate.shared.installLaunchHandler()
        WatchMirrorGate.shared.onWatchStartedMirror = { [weak self] in
            guard let live = self?.activeSession, live.phase == .running else { return }
            Task { await live.adoptWatchStartedMirror() }
        }
        WatchLink.shared.activateAtLaunch()
        WatchLink.shared.onUnownedWatchWorkout = { [weak self] reading in
            self?.resumeWatchWorkout(from: reading)
        }
        WatchLink.shared.onWatchWorkoutEnded = { [weak self] startedAt in
            self?.watchEndedRemotely(startedAt: startedAt)
        }
        WatchLink.shared.onWatchFinishedWorkout = { [weak self] finished in
            self?.catchUpWatchWorkout(finished)
        }
        WatchLink.shared.onHeartRateZoneProfile = { [weak self] remote in
            guard let self else { return }
            if self.heartRateZones.applyRemote(remote) {
                self.objectWillChange.send()
            }
        }
        Task { await self.confirmRemoteSession() }
        Task { await WorkoutLiveActivityCenter.shared.endLingering() }
    }

    /// Watch kept recording after this process died. Open the live screen on that session.
    private func resumeWatchWorkout(from reading: PhoneWatchSensorPush.Reading) {
        guard PhoneWatchUnownedResume.shouldOpenLive(
            sessionActive: reading.sessionActive,
            liveSessionOpen: activeSession.map { $0.phase != .finished } ?? false,
            closingHealthSession: isClosingHealthSession
        ) else { return }
        let sport = SportKind(rawValue: reading.sessionSportRaw ?? "") ?? .outdoorRunning
        let started = reading.sessionStartedAt.map { Date(timeIntervalSince1970: $0) } ?? Date()
        let live = session(for: sport, route: [], teammates: [], sensorSource: .watch)
        guard live.phase == .idle else { return }
        live.joinRunningWatch(startedAt: started)
        live.ingestWatchReading(reading)
        resumeWorkoutToken += 1
        Task { await live.adoptWatchStartedMirror() }
    }

    /// Watch finished while this phone had no live session. Write through the phone list path.
    private func catchUpWatchWorkout(_ finished: PhoneWatchFinishedWorkout) {
        let record = finished.record()
        let healthID = WorkoutDenylist.healthIdentity(record.healthKitUUID)
        let uuidSaved = healthID != nil && database.workouts.contains {
            WorkoutDenylist.healthIdentity($0.healthKitUUID) == healthID
        }
        let recent = database.workouts.contains {
            $0.sport == record.sport && abs($0.start.timeIntervalSince(record.start)) < 3
        }
        guard PhoneWatchFinishCatchUp.shouldInsert(
            liveSessionOpen: activeSession.map { $0.phase != .finished } ?? false,
            closingHealthSession: isClosingHealthSession,
            healthUUIDAlreadySaved: uuidSaved,
            matchingRecentWorkout: recent
        ) else { return }
        addWorkout(record)
        markPendingHealthWrite(workoutID: record.id)
        if let healthID = record.healthKitUUID {
            attachHealthKitWrite(workoutID: record.id, healthKitUUID: healthID)
        }
        Task { @MainActor in
            if var anchored = self.database.workouts.first(where: { $0.id == record.id }) {
                _ = await self.foldParallelHealthWorkouts(around: anchored)
                await self.importFromApple()
                if let latest = self.database.workouts.first(where: { $0.id == record.id }) {
                    anchored = latest
                    _ = await self.foldParallelHealthWorkouts(around: anchored)
                }
            } else {
                await self.importFromApple()
            }
        }
    }

    /// Watch finished the workout. Save whatever track has arrived and leave the live screen.
    private func watchEndedRemotely(startedAt: TimeInterval?) {
        guard let startedAt, let live = activeSession, live.phase == .running else { return }
        guard watchEndMatches(live, startedAt: startedAt) else { return }
        // The end sheet is up. Popping now destroys the view that owns the sheet.
        // 完成 still saves this session.
        guard !live.reviewHold else { return }
        let record = live.stopLocal()
        addWorkout(record)
        markPendingHealthWrite(workoutID: record.id)
        reconcileHealthWrite(session: live, workoutID: record.id)
        noteFinished()
    }

    /// The watch stamps its session at `startActivity`, after the phone has already
    /// stamped GO. Match the start the watch has been sending, not the phone clock.
    private func watchEndMatches(_ live: LiveSession, startedAt: TimeInterval) -> Bool {
        if let known = live.watchSessionStartedAt {
            return abs(known - startedAt) < 2
        }
        let phoneStart = live.workoutStartedAt.timeIntervalSince1970
        return startedAt >= phoneStart - 30 && startedAt <= Date().timeIntervalSince1970 + 5
    }

    /// Full GPS track for detail, export, and planned-route reuse.
    /// The records list keeps `workout.route` as a short summary only.
    func routePoints(for workout: WorkoutRecord) -> [GeoPoint] {
        WorkoutTrackStore.points(for: workout)
    }

    /// Full planned-route polyline. List cards keep a short summary in `SavedRoute.points`.
    func routePoints(for route: SavedRoute) -> [GeoPoint] {
        RouteTrackStore.points(for: route)
    }

    private static func ensurePreset(_ database: inout Database) {
        guard !database.routes.contains(where: { $0.kind == .presetRunning }) else { return }
        database.routes.insert(SampleLibrary.presetRunningRoute(), at: 0)
    }

    var account: Account? {
        guard let id = database.sessionAccountID else { return nil }
        return activeAccount(id: id)
    }

    /// Identities linked to the signed-in account. Empty when logged out.
    var identities: [AuthIdentity] {
        guard let id = account?.id else { return [] }
        return database.identities.filter { $0.userId == id }
    }

    /// Local hash for the on-device directory, or an email identity on the account service.
    var hasAccountPassword: Bool {
        if SkyAuthConfig.usesLocalDirectory {
            return !(account?.passwordHash.isEmpty ?? true)
        }
        return identities.contains { $0.type == .email }
    }

    var isLoggedIn: Bool { account != nil }

    var workouts: [WorkoutRecord] {
        database.workouts
            .filter { !SampleLibrary.isSeededWorkout($0) }
            .sorted { $0.start > $1.start }
    }

    var posts: [SocialPost] {
        database.posts.sorted { $0.createdAt > $1.createdAt }
    }

    var savedRoutes: [SavedRoute] { database.routes }

    var importedRoutes: [SavedRoute] {
        RouteListSearch.ordered(database.routes.filter { $0.kind == .gpx })
    }

    func replacePresetRunning(points: [GeoPoint]) {
        guard let preset = database.routes.first(where: { $0.kind == .presetRunning }) else { return }
        let previousFilename = preset.trackFilename
        let previousRouteID = preset.id
        // Long → long overwrites the same path inside detach; keep a copy to restore on save failure.
        let backupPoints = RouteTrackStore.load(filename: previousFilename)
        var nextFilename: String?
        let saved = mutate(persist: .immediate) { database in
            guard let index = database.routes.firstIndex(where: { $0.kind == .presetRunning }) else { return }
            database.routes[index].points = points
            database.routes[index].trackFilename = nil
            database.routes[index].pointCount = 0
            database.routes[index].trackDistanceMeters = 0
            database.routes[index].trackAscentMeters = 0
            database.routes[index].climbMethod = nil
            _ = RouteTrackStore.detach(&database.routes[index])
            nextFilename = database.routes[index].trackFilename
        }
        if saved {
            // Short replace leaves the previous side file unreferenced once phone.json commits.
            if previousFilename != nextFilename {
                RouteTrackStore.delete(filename: previousFilename)
            }
            return
        }
        if let nextFilename, nextFilename != previousFilename {
            // Detach wrote a new side file but phone.json did not commit — drop the orphan.
            RouteTrackStore.delete(filename: nextFilename)
        } else if nextFilename != nil,
                  nextFilename == previousFilename,
                  let backupPoints,
                  !backupPoints.isEmpty {
            // Same path was overwritten before the failed save — put the old track back.
            _ = RouteTrackStore.save(backupPoints, routeID: previousRouteID)
        }
    }

    /// Saves each track as its own route. `source` is the original GPX; every created route gets its own copy.
    func addGPXRoutes(_ imported: [GPXTrack], source: Data) -> [String] {
        var identifiers: [String] = []
        var warm: [(id: String, points: [GeoPoint])] = []
        var createdGPX: [String] = []
        var createdTracks: [String] = []
        let saved = mutate(persist: .immediate) { database in
            for item in imported where item.points.count >= 2 {
                let identifier = UUID().uuidString
                var title = item.name.trimmingCharacters(in: .whitespacesAndNewlines)
                if title.isEmpty { title = "导入路线" }
                let base = title
                var suffix = 2
                while database.routes.contains(where: { $0.name == title }) {
                    title = "\(base) \(suffix)"
                    suffix += 1
                }
                let creator = item.creator.trimmingCharacters(in: .whitespacesAndNewlines)
                let filename = RouteGPXStore.save(source, routeID: identifier)
                if let filename {
                    createdGPX.append(filename)
                }
                var route = SavedRoute(
                    id: identifier,
                    name: title,
                    points: item.points,
                    kind: .gpx,
                    importedAt: Date(),
                    creator: creator,
                    waypoints: item.waypoints,
                    gpxFilename: filename,
                    cutoffResolved: true
                )
                _ = RouteTrackStore.detach(&route)
                Self.applyDeclaredRouteStats(item, to: &route)
                if let trackFilename = route.trackFilename {
                    createdTracks.append(trackFilename)
                }
                database.routes.append(route)
                identifiers.append(identifier)
                warm.append((identifier, item.points))
            }
        }
        guard saved else {
            for name in createdGPX {
                RouteGPXStore.delete(filename: name)
            }
            for name in createdTracks {
                RouteTrackStore.delete(filename: name)
            }
            return []
        }
        for item in warm {
            RouteMapThumbnails.shared.enqueueWarm(
                for: item.id,
                points: item.points,
                size: CGSize(
                    width: RouteCardLayout.trackWidth,
                    height: RouteCardLayout.trackHeight
                )
            )
        }
        return identifiers
    }

    /// Prefer outdoor-app `<extensions>` distance / climb when the file declares them.
    /// Seeds list caches and the totals / 终点 cards so import matches the published route.
    private static func applyDeclaredRouteStats(_ track: GPXTrack, to route: inout SavedRoute) {
        let distance = track.declaredDistanceMeters
        let ascent = track.declaredAscentMeters
        let descent = track.declaredDescentMeters
        guard distance != nil || ascent != nil || descent != nil else { return }
        if let distance, distance > 0 {
            route.trackDistanceMeters = distance
        }
        if let ascent, ascent > 0 {
            route.trackAscentMeters = ascent
        }
        var totals = route.factOverrides?.totals ?? RouteTotalOverrides()
        if let distance, distance > 0 { totals.distanceMeters = distance }
        if let ascent, ascent > 0 { totals.ascentMeters = ascent }
        if let descent, descent > 0 { totals.descentMeters = descent }
        var finish = route.factOverrides?.finish ?? RouteFinishFactOverride()
        if let distance, distance > 0 { finish.cumulativeDistanceMeters = distance }
        if let ascent, ascent > 0 { finish.cumulativeAscentMeters = ascent }
        if let descent, descent > 0 { finish.cumulativeDescentMeters = descent }
        var overrides = route.factOverrides ?? RouteFactOverrides()
        overrides.totals = totals.isEmpty ? nil : totals
        overrides.finish = finish.isEmpty ? nil : finish
        route.factOverrides = overrides.isEmpty ? nil : overrides
    }

    /// Turns a finished workout GPS track into an imported GPX route.
    /// Uses planned-route checkpoints when the workout was along a library route;
    /// otherwise kilometer markers. Returns false when there is no usable track.
    @discardableResult
    func saveWorkoutTrackAsRoute(_ record: WorkoutRecord) -> Bool {
        let title = "\(record.sport.title) \(Format.dayTime(record.start))"
        let track = routePoints(for: record)
        let course: [RouteWaypoint]
        if let plannedID = record.plannedRouteID,
           let waypoints = savedRoutes.first(where: { $0.id == plannedID })?.waypoints {
            course = waypoints
        } else {
            course = []
        }
        guard let gpx = WorkoutTrackExport.gpx(name: title, points: track, course: course) else {
            return false
        }
        let parsed = GPXFile.parse(gpx)
        return !addGPXRoutes(parsed, source: gpx).isEmpty
    }

    /// Publishes the list update first, then encodes `phone.json` on the persist queue.
    /// GPX / track sidecars are queued before that write and removed after any successful
    /// persist — confirming delete no longer freezes the route list on a full-database encode.
    func deleteRoute(id: String) {
        guard id != SavedRoute.presetRunningID else { return }
        guard let row = database.routes.first(where: { $0.id == id && $0.kind == .gpx }) else { return }
        // Queue before `schedulePersist` snapshots the pending list.
        pendingRouteSidecarDeletes.append(
            (id: id, gpxFilename: row.gpxFilename, trackFilename: row.trackFilename)
        )
        var copy = database
        copy.routes.removeAll { $0.id == id && $0.kind == .gpx }
        memoryGeneration += 1
        let generation = memoryGeneration
        database = copy
        RouteMapThumbnails.shared.forget(id: id)
        schedulePersist(copy, generation: generation)
    }

    /// Writes the cached province / city onto one imported route. Other fields stay.
    func storeRouteStartRegion(id: String, region: RouteStartRegion) {
        guard database.routes.contains(where: { $0.id == id && $0.startRegion != region }) else { return }
        mutate { database in
            guard let index = database.routes.firstIndex(where: { $0.id == id }) else { return }
            database.routes[index].startRegion = region
        }
    }

    /// Writes route-detail card edits onto `Database.routes` in phone.json.
    /// Does not open or modify the original GPX file. An empty override list is stored as nil.
    func saveRouteFactOverrides(id: String, overrides: RouteFactOverrides?) {
        let stored: RouteFactOverrides? = (overrides?.isEmpty == false) ? overrides : nil
        guard database.routes.contains(where: { $0.id == id && $0.factOverrides != stored }) else { return }
        mutate { database in
            guard let index = database.routes.firstIndex(where: { $0.id == id }) else { return }
            database.routes[index].factOverrides = stored
        }
    }

    /// Replaces the on-device checkpoint list for one route. The original GPX file is not rewritten.
    func updateRouteWaypoints(id: String, waypoints: [RouteWaypoint], factOverrides: RouteFactOverrides?) {
        let stored: RouteFactOverrides? = (factOverrides?.isEmpty == false) ? factOverrides : nil
        guard database.routes.contains(where: {
            $0.id == id && ($0.waypoints != waypoints || $0.factOverrides != stored)
        }) else { return }
        mutate { database in
            guard let index = database.routes.firstIndex(where: { $0.id == id }) else { return }
            database.routes[index].waypoints = waypoints
            database.routes[index].factOverrides = stored
        }
    }

    /// Saves a new display name on the on-device route (`Database.routes` in phone.json).
    /// Blank names are ignored so the previous title stays. The list and the training line read this same field.
    func renameRoute(id: String, name: String) {
        let trimmed = name.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return }
        guard database.routes.contains(where: { $0.id == id && $0.kind == .gpx && $0.name != trimmed }) else { return }
        mutate { database in
            guard let index = database.routes.firstIndex(where: { $0.id == id && $0.kind == .gpx }) else { return }
            database.routes[index].name = trimmed
        }
    }

    /// Writes the creator shown on the route list and detail card.
    /// Blank clears the name so the UI shows 未知. The original GPX file is not changed.
    func updateRouteCreator(id: String, creator: String) {
        let trimmed = creator.trimmingCharacters(in: .whitespacesAndNewlines)
        guard database.routes.contains(where: { $0.id == id && $0.creator != trimmed }) else { return }
        mutate { database in
            guard let index = database.routes.firstIndex(where: { $0.id == id }) else { return }
            database.routes[index].creator = trimmed
        }
    }

    /// Toggles favorite on an imported GPX route. Favoriting stamps `favoritedAt` with now;
    /// clearing sets it back to nil so the route returns to import-time order.
    func toggleRouteFavorite(id: String) {
        guard database.routes.contains(where: { $0.id == id && $0.kind == .gpx }) else { return }
        mutate { database in
            guard let index = database.routes.firstIndex(where: { $0.id == id && $0.kind == .gpx }) else { return }
            if database.routes[index].favoritedAt == nil {
                database.routes[index].favoritedAt = Date()
            } else {
                database.routes[index].favoritedAt = nil
            }
        }
    }

    var metricOrder: [LiveBlock] {
        let saved = database.metricOrder.filter { LiveBlock.standard.contains($0) }
        let missing = LiveBlock.standard.filter { !saved.contains($0) }
        return saved + missing
    }

    var estimate: TrainingEstimateSummary {
        TrainingEstimate.summarize(workouts: workouts)
    }

    func register(name: String, password: String, email: String) throws {
        let accountName = name.trimmingCharacters(in: .whitespacesAndNewlines)
        let mail = email.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        guard !accountName.isEmpty, !password.isEmpty, !mail.isEmpty else {
            throw AuthFailure(message: "请填写账号、密码和邮箱", isInputError: true)
        }
        guard mail.contains("@") else {
            throw AuthFailure(message: "请填写邮箱", isInputError: true)
        }
        if database.accounts.contains(where: {
            $0.retiredAt == nil && $0.name.compare(accountName, options: .caseInsensitive) == .orderedSame
        }) {
            throw AuthFailure(message: "这个账号已经注册", isInputError: true)
        }
        if database.accounts.contains(where: { $0.retiredAt == nil && $0.email.lowercased() == mail }) {
            throw AuthFailure(message: "这个邮箱已经注册", isInputError: true)
        }
        let created = Account(id: UUID(), name: accountName, email: mail, passwordHash: Self.hash(password), createdAt: Date(), uid: Account.makeUID())
        let identity = AuthIdentity(
            id: UUID(),
            type: .email,
            providerSubject: mail,
            email: mail,
            phone: nil,
            userId: created.id,
            createdAt: created.createdAt
        )
        mutate { database in
            database.accounts.append(created)
            database.identities.append(identity)
            Self.issueSession(on: &database, accountID: created.id)
        }
    }

    /// Email and password. Uses the on-device directory when `SkyAuthConfig.usesLocalDirectory` is set.
    /// Otherwise the account service creates the user and this stores the returned session.
    @discardableResult
    func registerEmail(name: String, password: String, email: String) async throws -> IdentityAuthResult {
        let accountName = name.trimmingCharacters(in: .whitespacesAndNewlines)
        let mail = email.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        guard !accountName.isEmpty, !password.isEmpty, !mail.isEmpty else {
            throw AuthFailure(message: "请填写账号、密码和邮箱", isInputError: true)
        }
        if SkyAuthConfig.usesLocalDirectory {
            try register(name: accountName, password: password, email: mail)
            return try currentIdentityResult(created: true)
        }
        return try await catching {
            let payload = try await SkyAuthClient.register([
                "type": "email",
                "email": mail,
                "password": password,
                "displayName": accountName,
            ])
            return try self.applyRemote(payload)
        }
    }

    /// Email and password. A configured API checks the password and stores the session like phone login.
    @discardableResult
    func signInEmail(email: String, password: String) async throws -> IdentityAuthResult {
        let mail = email.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        guard !mail.isEmpty, !password.isEmpty else {
            throw AuthFailure(message: "请填写邮箱和密码", isInputError: true)
        }
        if SkyAuthConfig.usesLocalDirectory {
            try loginByEmail(mail, password: password)
            return try currentIdentityResult(created: false)
        }
        return try await loginRemote([
            "type": "email",
            "email": mail,
            "password": password,
        ])
    }

    func login(name: String, password: String) throws {
        let accountName = name.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !accountName.isEmpty, !password.isEmpty else {
            throw AuthFailure(message: "请填写账号和密码", isInputError: true)
        }
        let digest = Self.hash(password)
        guard let match = database.accounts.first(where: {
            $0.retiredAt == nil
                && !$0.passwordHash.isEmpty
                && $0.name.compare(accountName, options: .caseInsensitive) == .orderedSame
                && $0.passwordHash == digest
        }) else {
            throw AuthFailure(message: "账号或密码不正确", isInputError: true)
        }
        mutate { database in
            Self.issueSession(on: &database, accountID: match.id)
        }
    }

    /// Ask the account service for an SMS code. The on-device demo returns `IdentityDemoCode` and does not send one.
    func requestPhoneCode(phone: String) async throws -> PhoneCodeTicket {
        if SkyAuthConfig.usesLocalDirectory {
            let trimmed = phone.trimmingCharacters(in: .whitespacesAndNewlines)
            if trimmed.isEmpty { throw AuthFailure(message: "请填写手机号", isInputError: true) }
            return PhoneCodeTicket(phone: trimmed, expiresInSeconds: 0, demoCode: IdentityDemoCode.token)
        }
        return try await catching {
            try await SkyAuthClient.sendPhoneCode(phone: phone)
        }
    }

    /// Phone identity. `demoCode` is the SMS code. The on-device demo still expects `IdentityDemoCode.token`.
    @discardableResult
    func signInPhone(phone: String, demoCode: String, displayName: String? = nil) async throws -> IdentityAuthResult {
        if SkyAuthConfig.usesLocalDirectory {
            return try performIdentity { directory in
                try directory.loginOrRegister(
                    type: .phone,
                    providerSubject: phone,
                    demoCode: demoCode,
                    displayName: displayName
                )
            }
        }
        var body = ["type": "phone", "providerSubject": phone, "smsCode": demoCode]
        if let displayName, !displayName.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
            body["displayName"] = displayName
        }
        return try await loginRemote(body)
    }

    /// WeChat. The on-device demo uses a placeholder openid. A configured API opens WeChat's QR page and sends only the authorization code.
    @discardableResult
    func signInWeChat() async throws -> IdentityAuthResult {
        if SkyAuthConfig.usesLocalDirectory {
            return try performIdentity { directory in
                try directory.loginOrRegister(type: .wechat, providerSubject: "demo-wechat-openid")
            }
        }
        let code = try await wechatAuthorizationCode()
        return try await loginRemote(["type": "wechat", "authorizationCode": code])
    }

    /// Google. The on-device demo uses a placeholder subject. A configured API completes the browser code flow; the server checks the ID token.
    @discardableResult
    func signInGoogle() async throws -> IdentityAuthResult {
        if SkyAuthConfig.usesLocalDirectory {
            return try performIdentity { directory in
                try directory.loginOrRegister(type: .google, providerSubject: "demo-google-sub")
            }
        }
        return try await loginRemote(try await googleAuthorizationBody())
    }

    @discardableResult
    func bindPhone(phone: String, demoCode: String) async throws -> IdentityAuthResult {
        if SkyAuthConfig.usesLocalDirectory {
            try ensureSessionToken()
            return try performIdentity { directory in
                try directory.bind(type: .phone, providerSubject: phone, demoCode: demoCode)
            }
        }
        return try await bindRemote(["type": "phone", "providerSubject": phone, "smsCode": demoCode])
    }

    /// Local demo binds `openId`. A configured API does not trust a client openid; use `bindWeChatCode`.
    @discardableResult
    func bindWeChat(openId: String) async throws -> IdentityAuthResult {
        if SkyAuthConfig.usesLocalDirectory {
            try ensureSessionToken()
            return try performIdentity { directory in
                try directory.bind(type: .wechat, providerSubject: openId)
            }
        }
        throw AuthFailure(message: "绑定微信需要授权码")
    }

    @discardableResult
    func bindWeChatCode(_ authorizationCode: String) async throws -> IdentityAuthResult {
        if SkyAuthConfig.usesLocalDirectory {
            throw AuthFailure(message: "本机演示请直接绑定 openid")
        }
        return try await bindRemote(["type": "wechat", "authorizationCode": authorizationCode])
    }

    /// Local demo binds `subject`. A configured API does not trust a client subject; use `bindGoogleCode` or `bindGoogleToken`.
    @discardableResult
    func bindGoogle(subject: String, email: String? = nil) async throws -> IdentityAuthResult {
        if SkyAuthConfig.usesLocalDirectory {
            try ensureSessionToken()
            return try performIdentity { directory in
                try directory.bind(type: .google, providerSubject: subject, email: email)
            }
        }
        throw AuthFailure(message: "绑定 Google 需要授权码或 ID token")
    }

    @discardableResult
    func bindGoogleToken(_ idToken: String) async throws -> IdentityAuthResult {
        if SkyAuthConfig.usesLocalDirectory {
            throw AuthFailure(message: "本机演示请直接绑定 subject")
        }
        return try await bindRemote(["type": "google", "idToken": idToken])
    }

    @discardableResult
    func bindGoogleCode(
        authorizationCode: String,
        codeVerifier: String,
        redirectUri: String,
        clientId: String,
        nonce: String
    ) async throws -> IdentityAuthResult {
        if SkyAuthConfig.usesLocalDirectory {
            throw AuthFailure(message: "本机演示请直接绑定 subject")
        }
        return try await bindRemote([
            "type": "google",
            "authorizationCode": authorizationCode,
            "codeVerifier": codeVerifier,
            "redirectUri": redirectUri,
            "clientId": clientId,
            "nonce": nonce,
        ])
    }

    func unbindIdentity(_ type: IdentityType, providerSubject: String) async throws {
        if SkyAuthConfig.usesLocalDirectory {
            try ensureSessionToken()
            _ = try performIdentity { directory in
                try directory.unbind(type: type, providerSubject: providerSubject)
            }
            return
        }
        let token = try requireToken()
        let identities = try await catching {
            try await SkyAuthClient.unbind(type: type.rawValue, providerSubject: providerSubject, token: token)
        }
        try replaceIdentities(identities)
    }

    func logout() {
        logout(revokeRemote: true)
    }

    /// Writes the display name locally, and on the account service when configured.
    func updateDisplayName(_ raw: String) async throws {
        guard let account else {
            throw AuthFailure(message: MeProfileError.notSignedIn.message)
        }
        let name: String
        switch MeProfileRules.normalizedName(raw) {
        case .failure(let error):
            throw AuthFailure(message: error.message, isInputError: true)
        case .success(let value):
            name = value
        }
        if SkyAuthConfig.usesLocalDirectory {
            if database.accounts.contains(where: {
                $0.id != account.id
                    && $0.retiredAt == nil
                    && $0.name.compare(name, options: .caseInsensitive) == .orderedSame
            }) {
                throw AuthFailure(message: "这个用户名已经有人使用", isInputError: true)
            }
        } else {
            let token = try requireToken()
            let remote = try await catching {
                try await SkyAuthClient.updateProfile(displayName: name, token: token)
            }
            mutate { database in
                guard let index = database.accounts.firstIndex(where: { $0.id == account.id && $0.retiredAt == nil }) else { return }
                database.accounts[index].name = remote.displayName
                if let uid = remote.uid, !uid.isEmpty {
                    database.accounts[index].uid = uid
                }
            }
            return
        }
        mutate { database in
            guard let index = database.accounts.firstIndex(where: { $0.id == account.id && $0.retiredAt == nil }) else { return }
            database.accounts[index].name = name
        }
    }

    /// Local directory writes a device hash. Account service updates the email identity password.
    func changePassword(current: String, newPassword: String, confirm: String) async throws {
        guard let account else {
            throw AuthFailure(message: MeProfileError.notSignedIn.message)
        }
        let hasPassword = hasAccountPassword
        let password: String
        switch MeProfileRules.validatePasswordChange(
            current: current,
            new: newPassword,
            confirm: confirm,
            hasExistingPassword: hasPassword
        ) {
        case .failure(let error):
            throw AuthFailure(message: error.message, isInputError: true)
        case .success(let value):
            password = value
        }
        if SkyAuthConfig.usesLocalDirectory {
            if hasPassword, Self.hash(current) != account.passwordHash {
                throw AuthFailure(message: "当前密码不正确", isInputError: true)
            }
            mutate { database in
                guard let index = database.accounts.firstIndex(where: { $0.id == account.id && $0.retiredAt == nil }) else { return }
                database.accounts[index].passwordHash = Self.hash(password)
            }
            return
        }
        guard hasPassword else {
            throw AuthFailure(message: MeProfileError.passwordUnavailable.message)
        }
        let token = try requireToken()
        try await catching {
            try await SkyAuthClient.changePassword(
                currentPassword: current,
                newPassword: password,
                token: token
            )
        }
    }

    /// Server avatar writes run one at a time, in request order. Each step updates
    /// local state itself, so the next step always sees the result of the previous one.
    private var avatarWriteQueue: Task<Void, Never>?

    private func serializeAvatarWrite(_ work: @escaping @MainActor () async throws -> Void) async throws {
        let previous = avatarWriteQueue
        let job = Task { @MainActor () async throws -> Void in
            _ = await previous?.value
            try await work()
        }
        avatarWriteQueue = Task { @MainActor in _ = try? await job.value }
        try await job.value
    }

    func setAvatarImage(_ data: Data) async throws {
        guard let accountID = account?.id else {
            throw AuthFailure(message: MeProfileError.notSignedIn.message)
        }
        guard let prepared = prepareAvatarJPEG(data) else {
            throw AuthFailure(message: "这张照片没法保存")
        }
        let synced = !SkyAuthConfig.usesLocalDirectory
        let token: String? = try synced ? requireToken() : nil
        try await serializeAvatarWrite { () async throws -> Void in
            if let token {
                try await self.catching {
                    try await SkyAuthClient.setAvatar(
                        imageBase64: prepared.jpeg.base64EncodedString(),
                        contentType: "image/jpeg",
                        token: token
                    )
                }
            }
            guard let filename = self.storeJPEG(prepared.jpeg) else {
                throw AuthFailure(message: "这张照片没法保存")
            }
            let previous = self.account?.avatarFilename
            self.setAvatarFile(filename, synced: synced, accountID: accountID, expecting: previous)
            guard self.account?.avatarFilename == filename else {
                self.removeStoredImage(filename)
                throw AuthFailure(message: MeProfileError.notSignedIn.message)
            }
        }
    }

    func clearAvatar() async throws {
        guard let accountID = account?.id else {
            throw AuthFailure(message: MeProfileError.notSignedIn.message)
        }
        let synced = !SkyAuthConfig.usesLocalDirectory
        let token: String? = try synced ? requireToken() : nil
        try await serializeAvatarWrite { () async throws -> Void in
            if let token {
                try await self.catching {
                    try await SkyAuthClient.clearAvatar(token: token)
                }
            }
            if let local = self.account?.avatarFilename {
                self.setAvatarFile(nil, synced: false, accountID: accountID, expecting: local)
            }
        }
    }

    func refreshNotificationConfig() async {
        guard !SkyAuthConfig.usesLocalDirectory, let token = try? requireToken() else { return }
        guard let payload = try? await SkyAuthClient.getConfig(kind: "notifications", token: token) else { return }
        MeNotificationPreference.apply(payload: payload)
        objectWillChange.send()
    }

    func syncNotificationConfig() async {
        guard !SkyAuthConfig.usesLocalDirectory, let token = try? requireToken() else { return }
        _ = try? await SkyAuthClient.putConfig(
            kind: "notifications",
            payload: MeNotificationPreference.payload(),
            token: token
        )
    }

    /// Stamps `updatedAt`, writes UserDefaults, refreshes observers, and pushes a
    /// zone-only WatchConnectivity payload (`transferUserInfo` / `sendMessage`).
    @discardableResult
    func saveHeartRateZoneProfile(_ profile: HeartRateZoneProfile) -> HeartRateZoneProfile {
        var stamped = profile
        stamped.updatedAt = Date()
        heartRateZones.save(stamped)
        objectWillChange.send()
        WatchLink.shared.pushHeartRateZoneProfile(stamped)
        return stamped
    }

    /// Recomputes automatic anchors from HealthKit resting samples and saved workouts, then saves.
    /// Manual values stay. When daily resting samples are missing, falls back to
    /// night/sleep heart rates via `computeRestingFromNight`. `constrain` drops illegal values.
    func recalculateHeartRateZones(keeping profile: HeartRateZoneProfile) async -> HeartRateZoneProfile {
        try? await AppleHealth.authorize()
        let days = HeartRateAnchorMath.restingWindowDays
        let daily = await AppleHealth.recentRestingHeartRates(days: days)
        var night: [Double] = []
        if HeartRateAnchorMath.computeResting(dailyResting: daily).value == nil {
            night = await AppleHealth.recentNightHeartRates(days: days)
        }
        let now = Date()
        let workouts = self.workouts
        let resting = HeartRateAnchorMath.resolveResting(dailyResting: daily, nightHeartRates: night)
        let maxResult = HeartRateAnchorMath.computeMax(workouts: workouts, now: now)
        let lthr = HeartRateAnchorMath.computeLTHR(
            workouts: workouts,
            now: now,
            maxHR: maxResult.value
        )
        let constrained = HeartRateAnchorMath.constrain(
            resting: resting.value,
            max: maxResult.value,
            lthr: lthr.value
        )
        var next = profile
        next.resting.computed = constrained.resting
        next.resting.note = Self.restingAnchorNote(computed: resting, kept: constrained.resting)
        next.max.computed = constrained.max
        next.max.note = Self.maxAnchorNote(computed: maxResult, kept: constrained.max, workouts: workouts)
        next.lactateThreshold.computed = constrained.lthr
        next.lactateThreshold.note = Self.lthrAnchorNote(computed: lthr, kept: constrained.lthr, workouts: workouts)
        let ftpa = PaceAnchorMath.computeFTPa(workouts: workouts, now: now)
        next.thresholdPace.computed = ftpa.value
        next.thresholdPace.note = Self.ftpaAnchorNote(computed: ftpa, workouts: workouts)
        return saveHeartRateZoneProfile(next)
    }

    private static func restingAnchorNote(
        computed: (value: Double?, note: String),
        kept: Double?
    ) -> String {
        if kept != nil { return computed.note }
        if computed.value != nil { return "静息心率需在 35–100 次/分" }
        return computed.note
    }

    private static func maxAnchorNote(
        computed: (value: Double?, workoutID: UUID?, note: String),
        kept: Double?,
        workouts: [WorkoutRecord]
    ) -> String {
        if let kept {
            var note = computed.note
            if let id = computed.workoutID, let workout = workouts.first(where: { $0.id == id }) {
                note += "。\(anchorWorkoutLine(workout, bpm: kept))"
            }
            return note
        }
        if computed.value != nil {
            return "最大心率需在 120–220，且比静息心率至少高 20 次/分"
        }
        return computed.note
    }

    private static func ftpaAnchorNote(
        computed: (value: Double?, note: String, workoutID: UUID?, sourcePaceSecPerKm: Double?),
        workouts: [WorkoutRecord]
    ) -> String {
        if computed.value != nil {
            var note = computed.note
            if let id = computed.workoutID,
               let workout = workouts.first(where: { $0.id == id }),
               let sourcePace = computed.sourcePaceSecPerKm {
                note += "。\(anchorWorkoutPaceLine(workout, paceSecPerKm: sourcePace))"
            }
            return note
        }
        return computed.note
    }

    private static func anchorWorkoutPaceLine(_ workout: WorkoutRecord, paceSecPerKm: Double) -> String {
        let minutes = max(1, Int((workout.trainingDuration / 60).rounded()))
        var line = "\(Format.dayTime(workout.start)) \(workout.sport.title)，\(minutes) 分钟，\(Format.pace(paceSecPerKm))"
        if workout.distanceMeters > 1 {
            line += "，\(Format.kilometers(workout.distanceMeters)) 公里"
        }
        return line
    }

    private static func lthrAnchorNote(
        computed: (value: Double?, candidates: [(id: UUID, contribution: Double)], note: String),
        kept: Double?,
        workouts: [WorkoutRecord]
    ) -> String {
        if kept != nil {
            var lines = [computed.note]
            for candidate in computed.candidates.prefix(5) {
                guard let workout = workouts.first(where: { $0.id == candidate.id }) else { continue }
                lines.append(anchorWorkoutLine(workout, bpm: candidate.contribution))
            }
            return lines.joined(separator: "\n")
        }
        if computed.value != nil {
            return "乳酸阈心率需不低于静息 + 30，且不超过最大心率 − 5"
        }
        return computed.note
    }

    private static func anchorWorkoutLine(_ workout: WorkoutRecord, bpm: Double) -> String {
        let minutes = max(1, Int((workout.trainingDuration / 60).rounded()))
        var line = "\(Format.dayTime(workout.start)) \(workout.sport.title)，\(minutes) 分钟，\(Int(bpm.rounded())) 次/分"
        if workout.distanceMeters > 1 {
            line += "，\(Format.kilometers(workout.distanceMeters)) 公里"
        }
        return line
    }

    /// Reconciles the local avatar with the account service.
    /// - Server has an avatar: it becomes the local copy.
    /// - Server has none and the local copy was never synced: upload it.
    /// - Server has none and the local copy was synced before: it was deleted elsewhere, so clear it.
    /// A failed request, or an avatar change made while it was in flight, leaves local state alone.
    func refreshRemoteAvatar() async {
        guard !SkyAuthConfig.usesLocalDirectory, let accountID = account?.id, let token = try? requireToken() else { return }
        let startedWith = account?.avatarFilename
        let remote: RemoteAvatar?
        do {
            remote = try await SkyAuthClient.getAvatar(token: token)
        } catch {
            return
        }
        guard let current = account, current.id == accountID, current.avatarFilename == startedWith else { return }

        if let remote {
            guard let raw = Data(base64Encoded: remote.imageBase64),
                  let filename = storeImage(raw) else { return }
            setAvatarFile(filename, synced: true, accountID: accountID, expecting: startedWith)
            return
        }

        guard let local = current.avatarFilename else { return }
        if current.avatarSynced {
            setAvatarFile(nil, synced: false, accountID: accountID, expecting: local)
            return
        }
        guard let url = try? AppFiles.file(local),
              let data = try? Data(contentsOf: url),
              let prepared = prepareAvatarJPEG(data) else { return }
        _ = try? await serializeAvatarWrite { () async throws -> Void in
            guard self.account?.id == accountID,
                  self.account?.avatarFilename == local,
                  self.account?.avatarSynced == false else { return }
            try await self.catching {
                try await SkyAuthClient.setAvatar(
                    imageBase64: prepared.jpeg.base64EncodedString(),
                    contentType: "image/jpeg",
                    token: token
                )
            }
            self.setAvatarFile(local, synced: true, accountID: accountID, expecting: local)
        }
    }

    private func setAvatarFile(_ filename: String?, synced: Bool, accountID: UUID, expecting: String?) {
        guard let current = account, current.id == accountID, current.avatarFilename == expecting else { return }
        let previous = current.avatarFilename
        mutate { database in
            guard let index = database.accounts.firstIndex(where: { $0.id == accountID && $0.retiredAt == nil }) else { return }
            database.accounts[index].avatarFilename = filename
            database.accounts[index].avatarSynced = synced
        }
        if let previous, previous != filename {
            removeStoredImage(previous)
        }
    }

    var accountAvatar: UIImage? {
        guard let filename = account?.avatarFilename else { return nil }
        return image(named: filename)
    }

    func prepareReset(email: String) throws {
        let mail = email.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        guard database.accounts.contains(where: { $0.retiredAt == nil && $0.email.lowercased() == mail }) else {
            throw AuthFailure(message: "这个邮箱还没有绑定账号", isInputError: true)
        }
        pendingResetEmail = mail
        verifiedResetEmail = nil
    }

    func verifyReset(email: String, code: String) throws {
        let mail = email.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        guard pendingResetEmail == mail else {
            throw AuthFailure(message: "请先获取验证码")
        }
        guard code.trimmingCharacters(in: .whitespacesAndNewlines) == LocalDemoCode.token else {
            throw AuthFailure(message: "验证码不正确", isInputError: true)
        }
        verifiedResetEmail = mail
    }

    func resetPassword(email: String, password: String, confirm: String) throws {
        let mail = email.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        guard verifiedResetEmail == mail else {
            throw AuthFailure(message: "请先完成验证")
        }
        guard !password.isEmpty, !confirm.isEmpty else {
            throw AuthFailure(message: "请填写新密码和确认密码", isInputError: true)
        }
        guard password == confirm else {
            throw AuthFailure(message: "两次输入的密码不一致", isInputError: true)
        }
        guard let index = database.accounts.firstIndex(where: { $0.retiredAt == nil && $0.email.lowercased() == mail }) else {
            throw AuthFailure(message: "这个邮箱还没有绑定账号", isInputError: true)
        }
        mutate { database in
            database.accounts[index].passwordHash = Self.hash(password)
        }
        pendingResetEmail = nil
        verifiedResetEmail = nil
        SkyTip.show("密码已更新，请登录")
    }

    func setMetricOrder(_ order: [LiveBlock]) {
        mutate { $0.metricOrder = order }
    }

    func session(
        for sport: SportKind,
        route: [GeoPoint],
        teammates: [TeammateProfile],
        sensorSource: LiveSensorSource = .phone,
        liveSessionID: String? = nil
    ) -> LiveSession {
        if let activeSession, activeSession.phase != .finished {
            return activeSession
        }
        if let healthFinishSession {
            SkyTip.show("上一趟还在写入健康，请稍等再开始")
            return healthFinishSession
        }
        let sync: TeammateSync?
        let shares: Bool
        if let liveSessionID,
           let token = database.sessionToken?.trimmingCharacters(in: .whitespacesAndNewlines),
           !token.isEmpty,
           !SkyAuthConfig.usesLocalDirectory {
            sync = HTTPTeammateSync(sessionID: liveSessionID, token: token)
            shares = true
        } else {
            sync = nil
            shares = false
        }
        let created = LiveSession(
            sport: sport,
            plannedRoute: route,
            teammates: teammates,
            sensorSource: sensorSource,
            sync: sync,
            sharesPresence: shares
        )
        activeSession = created
        return created
    }

    func addWorkout(_ record: WorkoutRecord) {
        guard !SampleLibrary.isSeededWorkout(record) else { return }
        mutate { database in
            _ = database.insertWorkout(record)
        }
        if let stored = database.workouts.first(where: { $0.id == record.id }),
           RecordListThumbnailKind.resolve(routeCount: stored.listThumbnailPointCount) != .swatch {
            RecordMapThumbnails.shared.enqueueWarm(
                for: stored.id,
                route: stored.listThumbnailRoute,
                size: CGSize(
                    width: RecordListCardLayout.mapWidth,
                    height: RecordListCardLayout.mapHeight
                )
            )
        }
    }

    /// Health finish, twin fold, and import. The end sheet does not wait on this:
    /// `finishWorkout` on a mirrored watch can sit for tens of seconds, and the
    /// import walks the whole Health history. The local row is already saved.
    func reconcileHealthWrite(session: LiveSession, workoutID: UUID) {
        healthFinishSession = session
        isClosingHealthSession = true
        Task { @MainActor in
            let commit = Task { @MainActor in
                await session.commitHealthWrite()
            }
            // Watch finish is already capped (12s + 8s + 20s) and each phone callback
            // gives up after 8s. This is the backstop if one of those waits still never returns.
            let watchdog = Task { @MainActor in
                try? await Task.sleep(nanoseconds: 70_000_000_000)
                self.releaseHealthFinish(session)
            }
            let healthID = await commit.value
            watchdog.cancel()
            self.releaseHealthFinish(session)
            if let healthID {
                attachHealthKitWrite(workoutID: workoutID, healthKitUUID: healthID)
                guard var anchored = database.workouts.first(where: { $0.id == workoutID }) else { return }
                anchored.healthKitUUID = healthID
                var fold = await foldParallelHealthWorkouts(around: anchored)
                await importFromApple()
                if let latest = database.workouts.first(where: { $0.id == workoutID }) {
                    fold = await foldParallelHealthWorkouts(around: latest)
                }
                noteHealthFold(session: session, fold: fold)
            } else {
                session.abandonHealthWrite()
                await importFromApple()
                let fold = await absorbPendingHealthTwins(workoutID: workoutID, retries: 8)
                noteHealthFold(session: session, fold: fold)
            }
        }
    }

    /// Drops the hold once this session's HealthKit builder has closed.
    /// A later finish must not clear a newer hold.
    private func releaseHealthFinish(_ session: LiveSession) {
        guard healthFinishSession === session else { return }
        healthFinishSession = nil
        isClosingHealthSession = false
    }

    private func noteHealthFold(session: LiveSession, fold: AppleHealth.FoldParallelOutcome) {
        if let warning = session.routeSaveWarning, !warning.isEmpty {
            SkyTip.show(warning)
        } else if !fold.foreignHealthUUIDs.isEmpty {
            SkyTip.show("健身里若有系统自动记录，请在健康 App 删掉，只留 Sky")
        } else if !fold.undeletedOwnedUUIDs.isEmpty {
            SkyTip.show("健身里若有多余的 Sky 记录，请在健康 App 删掉")
        }
    }

    /// Marks a just-saved local row so an in-flight import can reclaim onto it only.
    func markPendingHealthWrite(workoutID: UUID) {
        mutate { database in
            database.markPendingSkyHealthWrite(workoutID)
        }
    }

    func clearPendingHealthWrite(workoutID: UUID) {
        mutate { database in
            database.clearPendingSkyHealthWrite(workoutID)
        }
    }

    /// After Health `finishWorkout`, stamp the local row and register the UUID as Sky-written.
    /// Drops any other list row that already carries the same Health id (import race).
    /// If an in-flight import reclaimed a foreign twin onto this row, that twin is denylisted.
    func attachHealthKitWrite(workoutID: UUID, healthKitUUID: String) {
        guard let id = WorkoutDenylist.healthIdentity(healthKitUUID) else { return }
        mutate { database in
            guard let index = database.workouts.firstIndex(where: { $0.id == workoutID }) else { return }
            let previous = WorkoutDenylist.healthIdentity(database.workouts[index].healthKitUUID)
            if let previous, previous != id {
                database.deletedWorkouts.rememberHealthKitUUID(previous)
                let stale = database.workouts.filter {
                    $0.id != workoutID && WorkoutDenylist.healthIdentity($0.healthKitUUID) == previous
                }
                database.workouts.removeAll {
                    $0.id != workoutID && WorkoutDenylist.healthIdentity($0.healthKitUUID) == previous
                }
                for row in stale {
                    WorkoutTrackStore.delete(filename: row.routeTrackFilename)
                    WorkoutTrackStore.delete(workoutID: row.id)
                    RecordMapThumbnails.shared.forget(id: row.id)
                }
            }
            database.workouts[index].healthKitUUID = id
            database.rememberSkyHealthWrite(id)
            database.clearPendingSkyHealthWrite(workoutID)
            let duplicates = database.workouts.filter {
                $0.id != workoutID && WorkoutDenylist.healthIdentity($0.healthKitUUID) == id
            }
            database.workouts.removeAll {
                $0.id != workoutID && WorkoutDenylist.healthIdentity($0.healthKitUUID) == id
            }
            for row in duplicates {
                WorkoutTrackStore.delete(filename: row.routeTrackFilename)
                WorkoutTrackStore.delete(workoutID: row.id)
                RecordMapThumbnails.shared.forget(id: row.id)
            }
        }
    }

    /// Denylists Health twins that overlap a Sky-written anchor so the list stays one row.
    /// Also sweeps already-imported local twins and deletes Sky-owned Health duplicates.
    @discardableResult
    func foldParallelHealthWorkouts(around anchor: WorkoutRecord) async -> AppleHealth.FoldParallelOutcome {
        guard database.isSkyHealthWrite(anchor.healthKitUUID) else {
            return .empty
        }
        let parallels = await AppleHealth.parallelWorkouts(around: anchor)
        let foreignIDs = parallels.filter { !$0.ownedBySky }.map(\.healthKitUUID)
        // Only delete Sky-authored orphans — never another intentional skyWritten session.
        let deletableOwned = parallels.compactMap { row -> String? in
            guard row.ownedBySky else { return nil }
            if database.isSkyHealthWrite(row.healthKitUUID) { return nil }
            return row.healthKitUUID
        }
        let deletedOwned = await AppleHealth.deleteOwnedWorkouts(uuids: deletableOwned)
        let deletedSet = Set(deletedOwned.compactMap { WorkoutDenylist.healthIdentity($0) })
        let undeletedOwned = deletableOwned.filter {
            guard let id = WorkoutDenylist.healthIdentity($0) else { return true }
            return !deletedSet.contains(id)
        }
        mutate { database in
            var denyIDs = Set(
                (foreignIDs + deletedOwned + undeletedOwned).compactMap { WorkoutDenylist.healthIdentity($0) }
            )
            // Never fold another Sky-written session that we intentionally kept.
            denyIDs = Set(denyIDs.filter { !database.isSkyHealthWrite($0) })
            for row in database.workouts where row.id != anchor.id {
                guard let healthID = WorkoutDenylist.healthIdentity(row.healthKitUUID) else { continue }
                if database.isSkyHealthWrite(healthID) { continue }
                if WorkoutOverlap.isParallel(anchor, row) {
                    denyIDs.insert(healthID)
                }
            }
            guard !denyIDs.isEmpty else { return }
            for healthID in denyIDs {
                database.deletedWorkouts.rememberHealthKitUUID(healthID)
                let removed = database.workouts.filter {
                    WorkoutDenylist.healthIdentity($0.healthKitUUID) == healthID
                }
                database.workouts.removeAll {
                    WorkoutDenylist.healthIdentity($0.healthKitUUID) == healthID
                }
                for row in removed {
                    WorkoutTrackStore.delete(filename: row.routeTrackFilename)
                    WorkoutTrackStore.delete(workoutID: row.id)
                    RecordMapThumbnails.shared.forget(id: row.id)
                }
            }
        }
        return AppleHealth.FoldParallelOutcome(
            foreignHealthUUIDs: foreignIDs,
            deletedOwnedUUIDs: deletedOwned,
            undeletedOwnedUUIDs: undeletedOwned
        )
    }

    /// Finish returned no UUID (watch reply missed, or the phone builder was only a mirror).
    /// Keep one Sky-authored Health sample on the local row and denylist the other twins.
    /// When Health has not synced yet, leave the row pending so the next import can reclaim it.
    @discardableResult
    func absorbPendingHealthTwins(workoutID: UUID, retries: Int = 0) async -> AppleHealth.FoldParallelOutcome {
        guard let local = database.workouts.first(where: { $0.id == workoutID }) else {
            clearPendingHealthWrite(workoutID: workoutID)
            return .empty
        }
        if database.isSkyHealthWrite(local.healthKitUUID) {
            let fold = await foldParallelHealthWorkouts(around: local)
            clearPendingHealthWrite(workoutID: workoutID)
            return fold
        }
        // Import may already have stamped this row. Excluding that id hid a Sky
        // sample from the twin search, so it was never registered as Sky-written.
        if let stamped = WorkoutDenylist.healthIdentity(local.healthKitUUID),
           let sample = await AppleHealth.workout(uuid: stamped),
           AppleHealth.isSkySource(sample) {
            attachHealthKitWrite(workoutID: workoutID, healthKitUUID: stamped)
            if let latest = database.workouts.first(where: { $0.id == workoutID }) {
                return await foldParallelHealthWorkouts(around: latest)
            }
            return .empty
        }
        var twins: [AppleHealth.ParallelWorkout] = []
        let attempts = max(retries, 0)
        for attempt in 0...attempts {
            twins = await AppleHealth.overlappingWorkouts(
                sport: local.sport,
                start: local.start,
                end: local.end,
                excluding: nil
            )
            if twins.contains(where: \.ownedBySky) { break }
            if attempt < attempts {
                try? await Task.sleep(nanoseconds: 500_000_000)
            }
        }
        let choice = HealthTwinPick.choose(twins: twins.map {
            HealthTwinPick.Twin(healthKitUUID: $0.healthKitUUID, ownedBySky: $0.ownedBySky)
        })
        if let keep = choice.keep {
            let extras = twins.compactMap { row -> String? in
                guard row.ownedBySky else { return nil }
                guard WorkoutDenylist.healthIdentity(row.healthKitUUID) != WorkoutDenylist.healthIdentity(keep) else {
                    return nil
                }
                return row.healthKitUUID
            }
            _ = await AppleHealth.deleteOwnedWorkouts(uuids: extras)
            attachHealthKitWrite(workoutID: workoutID, healthKitUUID: keep)
        }
        var deniedForeign: [String] = []
        mutate { database in
            for raw in choice.deny {
                guard let healthID = WorkoutDenylist.healthIdentity(raw) else { continue }
                if database.isSkyHealthWrite(healthID) { continue }
                database.deletedWorkouts.rememberHealthKitUUID(healthID)
                deniedForeign.append(healthID)
                // A pending row may already carry this foreign id from import.
                // Detach it so the row survives and a later Sky sample can reclaim.
                if let index = database.workouts.firstIndex(where: { $0.id == workoutID }),
                   WorkoutDenylist.healthIdentity(database.workouts[index].healthKitUUID) == healthID {
                    database.workouts[index].healthKitUUID = nil
                }
                let removed = database.workouts.filter {
                    $0.id != workoutID && WorkoutDenylist.healthIdentity($0.healthKitUUID) == healthID
                }
                database.workouts.removeAll {
                    $0.id != workoutID && WorkoutDenylist.healthIdentity($0.healthKitUUID) == healthID
                }
                for row in removed {
                    WorkoutTrackStore.delete(filename: row.routeTrackFilename)
                    WorkoutTrackStore.delete(workoutID: row.id)
                    RecordMapThumbnails.shared.forget(id: row.id)
                }
            }
            if HealthTwinPick.clearsPending(keep: choice.keep) {
                database.clearPendingSkyHealthWrite(workoutID)
            }
        }
        guard choice.keep != nil || !twins.isEmpty else { return .empty }
        if let latest = database.workouts.first(where: { $0.id == workoutID }),
           database.isSkyHealthWrite(latest.healthKitUUID) {
            return await foldParallelHealthWorkouts(around: latest)
        }
        return AppleHealth.FoldParallelOutcome(
            foreignHealthUUIDs: deniedForeign,
            deletedOwnedUUIDs: [],
            undeletedOwnedUUIDs: []
        )
    }

    /// Removes the workout from this phone and remembers it so Health import cannot restore it.
    /// Apple Health is left unchanged.
    /// Publishes the list update first, then encodes `phone.json` on the persist queue. Track
    /// sidecars are queued before that write is scheduled, and removed after any successful
    /// persist — confirming delete no longer freezes the feed, and a failed first save still
    /// cleans up once a later flush commits.
    func deleteWorkout(id: UUID) {
        var copy = database
        let removed = copy.deleteWorkout(id: id, deleteSidecars: false)
        guard !removed.isEmpty else { return }
        // Queue before `schedulePersist` snapshots the pending list.
        pendingTrackSidecarDeletes.append(
            contentsOf: removed.map { (id: $0.id, filename: $0.routeTrackFilename) }
        )
        if let credential = SessionContinuity.credential(in: copy) {
            SessionKeychain.store(credential)
        }
        memoryGeneration += 1
        let generation = memoryGeneration
        database = copy
        RecordMapThumbnails.shared.forget(id: id)
        schedulePersist(copy, generation: generation)
    }

    /// Writes cached weather or a start-place name onto one record. Other fields stay.
    func storeWorkoutContext(workoutID: UUID, conditions: WorkoutConditions?, startPlace: WorkoutStartPlace?) {
        guard conditions != nil || startPlace != nil else { return }
        mutate { database in
            guard let index = database.workouts.firstIndex(where: { $0.id == workoutID }) else { return }
            if let conditions {
                database.workouts[index].conditions = WorkoutConditions.merging(
                    database.workouts[index].conditions,
                    with: conditions
                )
            }
            if let startPlace {
                database.workouts[index].startPlace = startPlace
            }
        }
    }

    /// Builds one record from the selected ids, writes its track, then retires the sources.
    @discardableResult
    func mergeWorkouts(ids: [UUID], sport: SportKind, forceLongGap: Bool) -> UUID? {
        guard !isMerging else {
            SkyTip.show("没有合并")
            return nil
        }
        let sources = ids.compactMap { id in database.workouts.first { $0.id == id } }
        guard sources.count == ids.count, sources.count >= 2 else {
            SkyTip.show("没有合并")
            return nil
        }
        isMerging = true
        defer { isMerging = false }
        let built = WorkoutMerge.build(records: sources, sport: sport, forceLongGap: forceLongGap)
        guard var merged = built.record else {
            SkyTip.show(built.blockedReason ?? "没有合并")
            return nil
        }
        if !built.track.isEmpty {
            guard let filename = WorkoutTrackStore.save(built.track, workoutID: merged.id) else {
                SkyTip.show("没有合并")
                return nil
            }
            merged.routeTrackFilename = filename
            merged.routePointCount = built.track.count
            merged.route = WorkoutTrackStore.summarize(built.track)
        }
        var copy = database
        let removed = copy.replaceWorkouts(removing: sources.map(\.id), with: merged)
        guard !removed.isEmpty, copy.workouts.contains(where: { $0.id == merged.id }) else {
            WorkoutTrackStore.delete(workoutID: merged.id)
            SkyTip.show("没有合并")
            return nil
        }
        pendingTrackSidecarDeletes.append(
            contentsOf: removed.map { (id: $0.id, filename: $0.routeTrackFilename) }
        )
        memoryGeneration += 1
        let generation = memoryGeneration
        database = copy
        for row in removed {
            RecordMapThumbnails.shared.forget(id: row.id)
        }
        schedulePersist(copy, generation: generation)
        SkyTip.show("已合并为 1 条记录")
        return merged.id
    }

    func refreshAnalysisRecovery(
        window: StatsWindow,
        anchor: Date,
        earliestWorkout: Date?,
        now: Date = Date()
    ) async {
        analysisRecoveryGeneration += 1
        let generation = analysisRecoveryGeneration
        let range = AnalysisDashboard.bounds(
            window: window,
            anchor: anchor,
            earliestWorkout: earliestWorkout,
            now: now
        )
        let snapshot = await AppleHealth.recoverySnapshot(
            start: range.start,
            end: range.end,
            window: window,
            anchor: anchor,
            earliestWorkout: earliestWorkout,
            now: now
        )
        guard generation == analysisRecoveryGeneration else { return }
        analysisRecovery = snapshot
    }

    /// `userInitiated` reports every failure. Automatic imports report once until one succeeds.
    func importFromApple(userInitiated: Bool = false) async {
        if isMerging { return }
        if userInitiated { healthImportFailure.reset() }
        let task: Task<RecordsRefresh.Outcome, Never>
        if let healthImport {
            task = healthImport.task
        } else {
            let id = UUID()
            let created = Task.detached { @MainActor in
                await self.loadHealthWorkouts()
            }
            healthImport = (id, created)
            task = created
            Task.detached { @MainActor in
                _ = await created.value
                if self.healthImport?.id == id {
                    self.healthImport = nil
                }
            }
        }
        if userInitiated {
            // A joined import may have failed before the reset above.
            Task { @MainActor in
                if await task.value.failed {
                    self.noteHealthImportFailure()
                }
            }
        }
        // Cancellation ends this wait so the spinner stops. The detached import
        // still merges, which is what puts a workout newer than the saved list on screen.
        _ = await RecordsRefresh.waitFor {
            await task.value
        }
    }

    private func noteHealthImportFailure() {
        guard healthImportFailure.take() else { return }
        SkyTip.show("暂时读不到 Apple 健康里的锻炼")
    }

    /// Authorization stays on the main actor so the system sheet can appear.
    /// Query and series work runs off the main thread inside `RecordsRefresh`.
    private func loadHealthWorkouts() async -> RecordsRefresh.Outcome {
        let source = AppleActivitySource()
        do {
            try await source.prepare()
        } catch {
            noteHealthImportFailure()
            return .failure
        }
        // Each pass builds a bounded batch. A full batch of unseen workouts means more history may remain.
        var last = RecordsRefresh.Outcome.empty
        while true {
            let known = Set(database.workouts.compactMap { WorkoutDenylist.healthIdentity($0.healthKitUUID) })
            // Re-read 力量 / 综合 rows that still have no start fix so the list map can appear.
            let prioritize = Set(database.workouts.compactMap { workout -> String? in
                guard workout.sport.listUsesStartLocationMap,
                      workout.startCoordinate == nil else { return nil }
                return WorkoutDenylist.healthIdentity(workout.healthKitUUID)
            })
            let denied = database.deletedWorkouts
            let outcome = await RecordsRefresh.performAsync {
                try await source.importWorkouts(known: known, denied: denied, prioritize: prioritize)
            }
            if outcome.failed {
                noteHealthImportFailure()
                return outcome
            }
            if outcome.cancelled {
                return outcome
            }
            healthImportFailure.reset()
            let unseen = outcome.records.filter {
                guard let id = WorkoutDenylist.healthIdentity($0.healthKitUUID) else { return false }
                return !known.contains(id)
            }.count
            mutate { database in
                WorkoutImport.merge(
                    outcome.records,
                    into: &database.workouts,
                    skipping: &database.deletedWorkouts,
                    skyWritten: Set(database.skyWrittenHealthKitUUIDs),
                    pendingSkyHealthWriteIDs: Set(database.pendingSkyHealthWriteIDs)
                )
                _ = WorkoutTrackStore.migrate(&database.workouts)
            }
            // Warm plates for pin-less strength / mixed rows that just gained a start fix.
            for record in outcome.records where record.sport.listUsesStartLocationMap {
                let importedID = WorkoutDenylist.healthIdentity(record.healthKitUUID)
                guard let stored = database.workouts.first(where: {
                    WorkoutDenylist.healthIdentity($0.healthKitUUID) == importedID
                }),
                      RecordListThumbnailKind.resolve(routeCount: stored.listThumbnailPointCount) != .swatch else {
                    continue
                }
                RecordMapThumbnails.shared.enqueueWarm(
                    for: stored.id,
                    route: stored.listThumbnailRoute,
                    size: CGSize(
                        width: RecordListCardLayout.mapWidth,
                        height: RecordListCardLayout.mapHeight
                    )
                )
            }
            last = outcome
            if unseen < AppleHealth.newBatchSize { break }
        }
        // A finish that never received the watch UUID leaves the row pending.
        // Reclaim now that this import can see the Health samples.
        for id in database.pendingSkyHealthWriteIDs {
            _ = await absorbPendingHealthTwins(workoutID: id, retries: 0)
        }
        await AppleHealth.flushPendingRoutes(attemptsEach: 1)
        return last
    }

    func addPost(from record: WorkoutRecord, text: String, imageData: Data?) {
        let filename = storeImage(imageData)
        let post = SocialPost(
            id: UUID(),
            author: account?.name ?? "我",
            isMine: true,
            createdAt: Date(),
            sport: record.sport,
            distanceMeters: record.distanceMeters,
            duration: record.trainingDuration,
            paceSecPerKm: record.averagePaceSecPerKm,
            energyKilocalories: record.energyKilocalories,
            text: text.trimmingCharacters(in: .whitespacesAndNewlines),
            imageFilename: filename,
            route: WorkoutTrackStore.summarize(routePoints(for: record))
        )
        mutate { $0.posts.insert(post, at: 0) }
    }

    func image(named filename: String) -> UIImage? {
        guard let url = try? AppFiles.file(filename),
              let data = try? Data(contentsOf: url) else { return nil }
        return UIImage(data: data)
    }

    func noteFinished() {
        activeSession = nil
        finishedToken += 1
    }

    func stats(for window: StatsWindow, now: Date = Date()) -> TrainingStats {
        RecordStats.make(workouts: workouts, window: window, now: now)
    }

    private func logout(revokeRemote: Bool) {
        let token = database.sessionToken
        let remote = revokeRemote && !SkyAuthConfig.usesLocalDirectory
        // Immediate persist: Keychain clears inside mutate only after disk matches.
        let saved = mutate(persist: .immediate) { database in
            if let token = database.sessionToken {
                database.authSessions.removeAll { $0.token == token }
            }
            database.sessionToken = nil
            database.sessionAccountID = nil
        }
        friendBook = .empty
        liveInbox = .empty
        socialReads.reset()
        // Only revoke remotely after phone.json and Keychain both committed the logout.
        guard saved,
              remote,
              let token,
              !token.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else { return }
        Task { await SkyAuthClient.logout(token: token) }
    }

    /// Flush a deferred `phone.json` encode before the scene leaves the foreground.
    /// No-op when memory already matches the last successful write.
    func flushPersist() {
        guard memoryGeneration != persistedGeneration else { return }
        persistImmediately(database)
    }

    private func confirmRemoteSession() async {
        guard !SkyAuthConfig.usesLocalDirectory,
              let token = database.sessionToken?.trimmingCharacters(in: .whitespacesAndNewlines),
              !token.isEmpty else { return }
        do {
            _ = try await SkyAuthClient.listIdentities(token: token)
        } catch let error as SkyAPIError where error.code == "not_authenticated" || error.status == 401 {
            logout(revokeRemote: false)
        } catch {
            return
        }
    }

    private func loginRemote(_ body: [String: String]) async throws -> IdentityAuthResult {
        try await catching {
            let payload = try await SkyAuthClient.login(body)
            return try self.applyRemote(payload)
        }
    }

    private func bindRemote(_ body: [String: String]) async throws -> IdentityAuthResult {
        let token = try requireToken()
        return try await catching {
            let payload = try await SkyAuthClient.bind(body, token: token)
            return try self.applyRemote(payload)
        }
    }

    private func wechatAuthorizationCode() async throws -> String {
        guard let appId = SkyAuthConfig.wechatAppId else {
            throw AuthFailure(message: "微信登录还没有配置 AppID")
        }
        let redirect = SkyAuthConfig.wechatRedirectURI
        let state = UUID().uuidString
        guard !redirect.isEmpty, let url = SkyBrowserAuth.wechatURL(appId: appId, redirect: redirect, state: state) else {
            throw AuthFailure(message: "微信登录还没有配置回调地址")
        }
        let callback = try await SkyBrowserAuth.start(url: url, callbackScheme: "skywanderer")
        guard callback.error == nil, let code = callback.code, callback.state == state else {
            throw AuthFailure(message: "微信授权没有完成")
        }
        return code
    }

    private func googleAuthorizationBody() async throws -> [String: String] {
        guard let clientId = SkyAuthConfig.googleClientId else {
            throw AuthFailure(message: "Google 登录还没有配置客户端 ID")
        }
        let redirect = SkyAuthConfig.googleRedirectURI
        let pkce = Pkce.pair()
        let state = UUID().uuidString
        let nonce = UUID().uuidString
        guard !redirect.isEmpty,
              let url = SkyBrowserAuth.googleURL(
                clientId: clientId,
                redirect: redirect,
                state: state,
                nonce: nonce,
                challenge: pkce.challenge
              ) else {
            throw AuthFailure(message: "Google 登录还没有配置回调地址")
        }
        let callback = try await SkyBrowserAuth.start(url: url, callbackScheme: "skywanderer")
        guard callback.error == nil, let code = callback.code, callback.state == state else {
            throw AuthFailure(message: "Google 授权没有完成")
        }
        return [
            "type": "google",
            "authorizationCode": code,
            "codeVerifier": pkce.verifier,
            "redirectUri": redirect,
            "clientId": clientId,
            "nonce": nonce,
        ]
    }

    private func loginByEmail(_ mail: String, password: String) throws {
        let digest = Self.hash(password)
        let known = database.accounts.contains {
            $0.retiredAt == nil && $0.email.lowercased() == mail
        }
        guard known else {
            throw AuthFailure(message: "这个邮箱还没有注册", isInputError: true)
        }
        guard let match = database.accounts.first(where: {
            $0.retiredAt == nil
                && $0.email.lowercased() == mail
                && !$0.passwordHash.isEmpty
                && $0.passwordHash == digest
        }) else {
            throw AuthFailure(message: "密码不正确", isInputError: true)
        }
        mutate { database in
            Self.issueSession(on: &database, accountID: match.id)
        }
    }

    private func currentIdentityResult(created: Bool) throws -> IdentityAuthResult {
        guard let account,
              let token = database.sessionToken,
              let session = database.authSessions.first(where: { $0.token == token }) else {
            throw AuthFailure(message: "登录没有完成")
        }
        return IdentityAuthResult(account: account, session: session, created: created, merged: false)
    }

    private func catching<T>(_ work: () async throws -> T) async throws -> T {
        do {
            return try await work()
        } catch let error as SkyAPIError {
            throw AuthFailure(message: SkyAPIError.localMessage(for: error.code), isInputError: SkyAPIError.isInputError(error.code))
        } catch let error as AuthFailure {
            throw error
        } catch {
            if SkyRequestFailure.isCancellation(error) { throw error }
            // Transport failures arrive as `SkyAPIError` "unreachable".
            throw AuthFailure(message: "操作没有完成，请稍后再试")
        }
    }

    private func requireToken() throws -> String {
        guard let token = database.sessionToken?.trimmingCharacters(in: .whitespacesAndNewlines), !token.isEmpty else {
            throw AuthFailure(message: "请先登录")
        }
        return token
    }

    private func applyRemote(_ payload: RemoteAuthPayload) throws -> IdentityAuthResult {
        guard let userId = UUID(uuidString: payload.user.id),
              let created = SkyTime.parse(payload.user.createdAt),
              let sessionUser = UUID(uuidString: payload.session.userId),
              sessionUser == userId,
              let sessionCreated = SkyTime.parse(payload.session.createdAt),
              !payload.session.token.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else {
            throw AuthFailure(message: "登录没有完成")
        }
        let identities = try payload.identities.map { try makeIdentity($0) }
        var account = Account(
            id: userId,
            name: payload.user.displayName,
            email: payload.user.email,
            passwordHash: database.accounts.first { $0.id == userId }?.passwordHash ?? "",
            createdAt: created,
            uid: payload.user.uid ?? ""
        )
        if let retired = payload.user.retiredAt {
            account.retiredAt = SkyTime.parse(retired)
        }
        if let merged = payload.user.mergedIntoUserId {
            account.mergedIntoUserID = UUID(uuidString: merged)
        }
        account.mergedFromUserIDs = payload.user.mergedFromUserIds.compactMap(UUID.init(uuidString:))
        let session = AuthSession(token: payload.session.token, userId: userId, createdAt: sessionCreated)
        mutate { database in
            if let index = database.accounts.firstIndex(where: { $0.id == userId }) {
                account.passwordHash = database.accounts[index].passwordHash
                account.avatarFilename = database.accounts[index].avatarFilename
                account.avatarSynced = database.accounts[index].avatarSynced
                database.accounts[index] = account
            } else {
                database.accounts.append(account)
            }
            database.identities.removeAll { $0.userId == userId }
            database.identities.append(contentsOf: identities)
            if let previous = database.sessionToken {
                database.authSessions.removeAll { $0.token == previous }
            }
            database.authSessions.removeAll { $0.token == session.token }
            database.authSessions.append(session)
            database.sessionToken = session.token
            database.sessionAccountID = userId
        }
        Task { @MainActor in
            await refreshRemoteAvatar()
            await refreshNotificationConfig()
        }
        return IdentityAuthResult(account: account, session: session, created: payload.created ?? false, merged: payload.merged ?? false)
    }

    private func replaceIdentities(_ remotes: [RemoteIdentity]) throws {
        let identities = try remotes.map { try makeIdentity($0) }
        mutate { database in
            guard let userId = database.sessionAccountID else { return }
            database.identities.removeAll { $0.userId == userId }
            database.identities.append(contentsOf: identities)
        }
    }

    private func makeIdentity(_ remote: RemoteIdentity) throws -> AuthIdentity {
        guard let id = UUID(uuidString: remote.id),
              let userId = UUID(uuidString: remote.userId),
              let created = SkyTime.parse(remote.createdAt),
              let type = IdentityType(rawValue: remote.type) else {
            throw AuthFailure(message: "登录没有完成")
        }
        return AuthIdentity(
            id: id,
            type: type,
            providerSubject: remote.providerSubject,
            email: remote.email,
            phone: remote.phone,
            userId: userId,
            createdAt: created
        )
    }

    private func removeStoredImage(_ name: String) {
        if database.posts.contains(where: { $0.imageFilename == name }) { return }
        if database.accounts.contains(where: { $0.avatarFilename == name }) { return }
        guard let url = try? AppFiles.file(name) else { return }
        try? FileManager.default.removeItem(at: url)
    }

    private func storeImage(_ data: Data?) -> String? {
        guard let prepared = prepareAvatarJPEG(data) else { return nil }
        return storeJPEG(prepared.jpeg)
    }

    private struct PreparedAvatar {
        var jpeg: Data
    }

    /// Downscales for the 200KB account-service limit while keeping a usable local copy.
    private func prepareAvatarJPEG(_ data: Data?) -> PreparedAvatar? {
        guard let data, let image = UIImage(data: data) else { return nil }
        let maxEdge: CGFloat = 512
        let scaled: UIImage
        if max(image.size.width, image.size.height) > maxEdge {
            let ratio = maxEdge / max(image.size.width, image.size.height)
            let size = CGSize(width: image.size.width * ratio, height: image.size.height * ratio)
            let renderer = UIGraphicsImageRenderer(size: size)
            scaled = renderer.image { _ in image.draw(in: CGRect(origin: .zero, size: size)) }
        } else {
            scaled = image
        }
        var quality: CGFloat = 0.82
        var jpeg = scaled.jpegData(compressionQuality: quality)
        while let bytes = jpeg, bytes.count > 180_000, quality > 0.4 {
            quality -= 0.1
            jpeg = scaled.jpegData(compressionQuality: quality)
        }
        guard let jpeg, !jpeg.isEmpty, jpeg.count <= 200_000 else { return nil }
        return PreparedAvatar(jpeg: jpeg)
    }

    private func storeJPEG(_ jpeg: Data) -> String? {
        let name = UUID().uuidString + ".jpg"
        guard let url = try? AppFiles.file(name) else { return nil }
        do {
            try jpeg.write(to: url, options: .atomic)
            return name
        } catch {
            return nil
        }
    }

    private func activeAccount(id: UUID) -> Account? {
        SessionContinuity.liveAccount(in: database, id: id)
    }

    private func ensureSessionToken() throws {
        if database.sessionToken != nil { return }
        guard let id = account?.id else { throw AuthFailure(message: "请先登录") }
        mutate { database in
            Self.issueSession(on: &database, accountID: id)
        }
    }

    private func performIdentity(
        _ work: (inout IdentityDirectory) throws -> IdentityAuthResult
    ) throws -> IdentityAuthResult {
        var directory = IdentityDirectory(
            accounts: database.accounts,
            identities: database.identities,
            sessions: database.authSessions,
            records: database.authRecords,
            currentAccountID: database.sessionAccountID,
            currentToken: database.sessionToken
        )
        let result: IdentityAuthResult
        do {
            result = try work(&directory)
        } catch let error as IdentityAuthError {
            let isInput: Bool
            switch error {
            case .invalidDemoCode, .invalidPhone: isInput = true
            default: isInput = false
            }
            throw AuthFailure(message: error.message, isInputError: isInput)
        }
        mutate { database in
            database.accounts = directory.accounts
            database.identities = directory.identities
            database.authSessions = directory.sessions
            database.authRecords = directory.records
            database.sessionAccountID = directory.currentAccountID
            database.sessionToken = directory.currentToken
        }
        return result
    }

    /// Local demo session. `mutate` also writes the token and account id to the Keychain.
    private static func issueSession(on database: inout Database, accountID: UUID) {
        if let existing = database.sessionToken {
            database.authSessions.removeAll { $0.token == existing }
        }
        let token = UUID().uuidString
        database.sessionToken = token
        database.sessionAccountID = accountID
        database.authSessions.append(AuthSession(token: token, userId: accountID, createdAt: Date()))
    }

    private enum PersistTiming {
        /// Encode off the main thread after UI publishes (favorite taps, renames, …).
        case deferred
        /// Block until `phone.json` matches memory (logout, route delete, scene flush).
        case immediate
    }

    /// Writes the signed-in account's public uid. `mutate` is file-private, so the social extension cannot call it.
    func rememberUID(_ uid: String) {
        guard let accountID = account?.id, account?.uid != uid else { return }
        mutate { database in
            guard let index = database.accounts.firstIndex(where: { $0.id == accountID && $0.retiredAt == nil }) else { return }
            database.accounts[index].uid = uid
        }
    }

    /// Returns whether an immediate persist reached disk. Deferred writes schedule work and return true.
    @discardableResult
    private func mutate(
        persist: PersistTiming = .deferred,
        _ body: (inout Database) -> Void
    ) -> Bool {
        var copy = database
        body(&copy)
        let previousCredential = SessionContinuity.credential(in: database)
        let signingOut = previousCredential != nil
            && SessionContinuity.credential(in: copy) == nil
        memoryGeneration += 1
        let generation = memoryGeneration

        if signingOut {
            // Keychain → disk → memory. A failed write restores Keychain and leaves UI signed in.
            SessionKeychain.store(nil)
            let saved = persistImmediately(copy, generation: generation)
            guard saved else {
                if let previousCredential {
                    SessionKeychain.store(previousCredential)
                }
                return false
            }
            database = copy
            return true
        }

        if let credential = SessionContinuity.credential(in: copy) {
            SessionKeychain.store(credential)
        }
        switch persist {
        case .deferred:
            // Publish first so list chrome (favorite heart, etc.) flips immediately.
            database = copy
            schedulePersist(copy, generation: generation)
            return true
        case .immediate:
            // Destructive / import paths wait for disk so sidecar cleanup sees a real commit.
            let saved = persistImmediately(copy, generation: generation)
            guard saved else { return false }
            database = copy
            return true
        }
    }

    private func schedulePersist(_ snapshot: Database, generation: Int) {
        let name = filename
        let sidecars = pendingTrackSidecarDeletes
        let routeSidecars = pendingRouteSidecarDeletes
        persistQueue.async { [weak self] in
            let ok = AppFiles.save(snapshot, name: name)
            if ok {
                Self.deleteTrackSidecars(sidecars)
                Self.deleteRouteSidecars(routeSidecars)
            }
            DispatchQueue.main.async {
                // Failed encodes must leave memoryGeneration ahead so flushPersist retries.
                guard ok else { return }
                self?.notePersisted(generation)
                self?.clearPendingTrackSidecars(sidecars)
                self?.clearPendingRouteSidecars(routeSidecars)
            }
        }
    }

    /// Encode on the persist queue (never the caller). Main waits via semaphore so
    /// an idle serial queue cannot run `AppFiles.save` on the main thread.
    /// Returns whether the snapshot reached disk.
    @discardableResult
    private func persistImmediately(_ snapshot: Database, generation: Int? = nil) -> Bool {
        let name = filename
        let generation = generation ?? memoryGeneration
        let sidecars = pendingTrackSidecarDeletes
        let routeSidecars = pendingRouteSidecarDeletes
        let done = DispatchSemaphore(value: 0)
        var ok = false
        persistQueue.async {
            ok = AppFiles.save(snapshot, name: name)
            if ok {
                Self.deleteTrackSidecars(sidecars)
                Self.deleteRouteSidecars(routeSidecars)
            }
            done.signal()
        }
        done.wait()
        if ok {
            notePersisted(generation)
            clearPendingTrackSidecars(sidecars)
            clearPendingRouteSidecars(routeSidecars)
        }
        return ok
    }

    private static func deleteTrackSidecars(_ sidecars: [(id: UUID, filename: String?)]) {
        for item in sidecars {
            WorkoutTrackStore.delete(filename: item.filename)
            WorkoutTrackStore.delete(workoutID: item.id)
        }
    }

    private func clearPendingTrackSidecars(_ sidecars: [(id: UUID, filename: String?)]) {
        let ids = Set(sidecars.map(\.id))
        pendingTrackSidecarDeletes.removeAll { ids.contains($0.id) }
    }

    private static func deleteRouteSidecars(
        _ sidecars: [(id: String, gpxFilename: String?, trackFilename: String?)]
    ) {
        for item in sidecars {
            RouteGPXStore.delete(filename: item.gpxFilename)
            RouteTrackStore.delete(filename: item.trackFilename)
        }
    }

    private func clearPendingRouteSidecars(
        _ sidecars: [(id: String, gpxFilename: String?, trackFilename: String?)]
    ) {
        let ids = Set(sidecars.map(\.id))
        pendingRouteSidecarDeletes.removeAll { ids.contains($0.id) }
    }

    private func notePersisted(_ generation: Int) {
        if generation > persistedGeneration {
            persistedGeneration = generation
        }
    }

    /// Local demo hash only. This is not a production password store.
    private static func hash(_ password: String) -> String {
        SHA256.hash(data: Data(password.utf8)).map { String(format: "%02x", $0) }.joined()
    }
}

@MainActor
final class WorkoutDraft: ObservableObject {
    @Published var sport: SportKind = .outdoorRunning
    @Published var routeID = "free"
    @Published var memberIDs: [String] = []
    /// Server room for this start. Nil when training alone.
    @Published var liveSessionID: String?
    /// Route snapshot accepted from the host. It is not saved into the route library.
    @Published var sharedRoutePoints: [GeoPoint]?
    /// The host changed sport or route after opening this start page.
    var routeChanged = false
    @Published var sharedRouteName = ""
    @Published var countdown = false
    @Published var origin = MapOrigin.fallback

    func plannedRoute(saved: [SavedRoute], workouts: [WorkoutRecord]) -> PlannedRoute {
        if let sharedRoutePoints, !sharedRoutePoints.isEmpty {
            let name = sharedRouteName.isEmpty ? "同训路线" : sharedRouteName
            return PlannedRoute(id: "shared-live", name: name, points: sharedRoutePoints)
        }
        return TrainingRouteDraft.planned(routeID: routeID, saved: saved, workouts: workouts)
    }

    func select(route: SavedRoute) {
        sharedRoutePoints = nil
        sharedRouteName = ""
        routeID = TrainingRouteDraft.selecting(route)
    }

    func selectFreeRun() {
        sharedRoutePoints = nil
        sharedRouteName = ""
        routeID = TrainingRouteDraft.freeRunID()
    }

    func members(in book: FriendBook) -> [TeammateProfile] {
        memberIDs.compactMap { id in
            guard let friend = book.friends.first(where: { $0.userId == id }) else { return nil }
            let name = friend.displayName.isEmpty ? "好友" : friend.displayName
            return TeammateProfile(id: id, name: name)
        }
    }
}

@MainActor
final class MeHealth: ObservableObject {
    @Published var heartRate = 72.0
    @Published var sleepHours = 7.4
    @Published var steps = 6420
    @Published var heartIsSample = true
    @Published var sleepIsSample = true
    @Published var stepsAreSample = true
    @Published var note = "下面先显示示例。授权健康数据后会换成设备里的数。"

    func refresh() async {
        guard AppleHealth.available else {
            note = "这台设备没有健康数据，下面是示例。"
            return
        }
        do {
            try await AppleHealth.authorize()
        } catch {
            note = "没有获得健康数据授权，下面是示例。"
            return
        }
        let day = await AppleHealth.today()
        if let heart = day.heartRate, heart > 0 {
            heartRate = heart
            heartIsSample = false
        }
        if let sleep = day.sleepHours, sleep > 0 {
            sleepHours = sleep
            sleepIsSample = false
        }
        if let steps = day.steps {
            self.steps = steps
            stepsAreSample = false
        }
        if heartIsSample && sleepIsSample && stepsAreSample {
            note = "健康里暂时没有这些数，下面是示例。"
        } else if heartIsSample || sleepIsSample || stepsAreSample {
            note = "缺的项目用示例补上，并单独标明。"
        } else {
            note = ""
        }
    }
}
