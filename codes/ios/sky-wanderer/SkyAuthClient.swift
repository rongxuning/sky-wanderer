import Foundation

struct PhoneCodeTicket: Decodable, Equatable {
    var phone: String
    var expiresInSeconds: Int
    var demoCode: String?

    init(phone: String, expiresInSeconds: Int, demoCode: String?) {
        self.phone = phone
        self.expiresInSeconds = expiresInSeconds
        self.demoCode = demoCode
    }
}

struct SkyAPIError: Error {
    var code: String
    var status: Int

    static func localMessage(for code: String) -> String {
        switch code {
        case "invalid_demo_code", "invalid_sms_code":
            return "验证码不正确"
        case "sms_expired":
            return "验证码已过期，请重新获取"
        case "sms_not_configured":
            return "短信服务还没有配置"
        case "sms_rate_limited":
            return "请稍后再获取验证码"
        case "sms_failed":
            return "短信没有发出"
        case "wechat_not_configured":
            return "微信登录还没有配置"
        case "wechat_exchange_failed":
            return "微信授权没有完成"
        case "google_not_configured":
            return "Google 登录还没有配置"
        case "invalid_id_token":
            return "Google 身份没有通过校验"
        case "not_authenticated":
            return "请先登录"
        case "last_identity":
            return "至少保留一种登录方式"
        case "identity_not_found":
            return "这个登录方式不在当前账号上"
        case "user_missing":
            return "账号不存在"
        case "user_not_found":
            return "没有这个用户"
        case "self_request":
            return "不能添加自己"
        case "already_friends":
            return "已经是好友"
        case "incoming_pending":
            return "对方已经向你发出申请"
        case "not_friend":
            return "只能邀请已添加的好友"
        case "session_busy":
            return "先结束或拒绝当前这场同训"
        case "member_busy":
            return "有好友已经在另一场同训里"
        case "too_many_members":
            return "一场最多 8 人"
        case "forbidden":
            return "没有这场同训的权限"
        case "session_closed":
            return "这场同训已经结束"
        case "invite_locked":
            return "已经有人加入，这场邀请不能再改"
        case "not_found":
            return "没有找到"
        case "invalid_phone":
            return "请填写有效手机号"
        case "invalid_email":
            return "请填写有效邮箱"
        case "email_taken":
            return "这个邮箱已经注册"
        case "email_not_found":
            return "这个邮箱还没有注册"
        case "invalid_password":
            return "密码不正确"
        case "password_too_short":
            return "密码至少 8 位"
        case "password_too_long":
            return "密码过长"
        case "current_password_required":
            return "请填写当前密码"
        case "password_unavailable":
            return "当前账号没有邮箱密码，请先用邮箱注册或绑定邮箱"
        case "invalid_display_name":
            return "请填写有效用户名"
        case "invalid_avatar":
            return "这张照片没法保存"
        case "invalid_config":
            return "配置没有保存"
        case "invalid_subject":
            return "登录信息没有完成"
        case "db_unavailable":
            return "账号服务暂时不可用"
        case "unreachable", "not_configured":
            return "暂时连不上账号服务"
        default:
            return "登录没有完成"
        }
    }

    /// Friend and live-room calls. Codes without their own copy are not login failures.
    static func socialMessage(for code: String) -> String {
        let message = localMessage(for: code)
        return message == "登录没有完成" ? "操作没有完成，请稍后再试" : message
    }

    /// The typed value is wrong. Forms keep these beside the fields.
    static func isInputError(_ code: String) -> Bool {
        switch code {
        case "invalid_demo_code", "invalid_sms_code", "invalid_phone", "invalid_email",
             "email_taken", "email_not_found", "invalid_password", "password_too_short",
             "password_too_long", "current_password_required", "invalid_display_name",
             "user_not_found", "self_request", "already_friends", "incoming_pending":
            return true
        default:
            return false
        }
    }
}

struct RemoteUser: Decodable {
    var id: String
    var uid: String?
    var createdAt: String
    var displayName: String
    var email: String
    var retiredAt: String?
    var mergedIntoUserId: String?
    var mergedFromUserIds: [String]
}

struct RemoteSession: Decodable {
    var token: String
    var userId: String
    var createdAt: String
}

struct RemoteIdentity: Decodable {
    var id: String
    var type: String
    var providerSubject: String
    var email: String?
    var phone: String?
    var userId: String
    var createdAt: String
}

struct RemoteAuthPayload: Decodable {
    var user: RemoteUser
    var session: RemoteSession
    var created: Bool?
    var merged: Bool?
    var identities: [RemoteIdentity]
}

struct RemoteIdentityList: Decodable {
    var identities: [RemoteIdentity]
}

struct RemoteProfilePayload: Decodable {
    var user: RemoteUser
}

struct RemoteAvatarPayload: Decodable {
    var avatar: RemoteAvatar?
}

struct RemoteAvatar: Decodable {
    var imageBase64: String
    var contentType: String?
}

struct RemoteConfigPayload: Decodable {
    var kind: String
    var payload: [String: Bool]
}

enum SkyTime {
    static func parse(_ value: String) -> Date? {
        let fractional = ISO8601DateFormatter()
        fractional.formatOptions = [.withInternetDateTime, .withFractionalSeconds]
        if let date = fractional.date(from: value) { return date }
        return ISO8601DateFormatter().date(from: value)
    }
}

enum SkyAuthClient {
    static func sendPhoneCode(phone: String) async throws -> PhoneCodeTicket {
        try await request(path: "v1/auth/phone/send-code", method: "POST", body: ["phone": phone], token: nil)
    }

    static func login(_ body: [String: String]) async throws -> RemoteAuthPayload {
        try await request(path: "v1/auth/login", method: "POST", body: body, token: nil)
    }

    static func register(_ body: [String: String]) async throws -> RemoteAuthPayload {
        try await request(path: "v1/auth/register", method: "POST", body: body, token: nil)
    }

    static func bind(_ body: [String: String], token: String) async throws -> RemoteAuthPayload {
        try await request(path: "v1/auth/bind", method: "POST", body: body, token: token)
    }

    static func listIdentities(token: String) async throws -> [RemoteIdentity] {
        let list: RemoteIdentityList = try await request(path: "v1/auth/identities", method: "GET", body: nil, token: token)
        return list.identities
    }

    static func unbind(type: String, providerSubject: String, token: String) async throws -> [RemoteIdentity] {
        let list: RemoteIdentityList = try await request(
            path: "v1/auth/identities",
            method: "DELETE",
            body: ["type": type, "providerSubject": providerSubject],
            token: token
        )
        return list.identities
    }

    static func logout(token: String) async {
        _ = try? await send(path: "v1/auth/logout", method: "POST", body: nil, token: token)
    }

    static func updateProfile(displayName: String, token: String) async throws -> RemoteUser {
        let payload: RemoteProfilePayload = try await request(
            path: "v1/auth/profile",
            method: "PATCH",
            json: ["displayName": displayName],
            token: token
        )
        return payload.user
    }

    static func changePassword(currentPassword: String, newPassword: String, token: String) async throws {
        _ = try await send(
            path: "v1/auth/password",
            method: "POST",
            json: [
                "currentPassword": currentPassword,
                "newPassword": newPassword
            ],
            token: token
        )
    }

    static func getAvatar(token: String) async throws -> RemoteAvatar? {
        let payload: RemoteAvatarPayload = try await request(
            path: "v1/auth/avatar",
            method: "GET",
            json: nil,
            token: token
        )
        return payload.avatar
    }

    static func setAvatar(imageBase64: String, contentType: String, token: String) async throws {
        _ = try await send(
            path: "v1/auth/avatar",
            method: "PUT",
            json: [
                "imageBase64": imageBase64,
                "contentType": contentType
            ],
            token: token
        )
    }

    static func clearAvatar(token: String) async throws {
        _ = try await send(path: "v1/auth/avatar", method: "DELETE", json: nil, token: token)
    }

    static func getConfig(kind: String, token: String) async throws -> [String: Bool] {
        let payload: RemoteConfigPayload = try await request(
            path: "v1/auth/config/\(kind)",
            method: "GET",
            json: nil,
            token: token
        )
        return payload.payload
    }

    static func putConfig(kind: String, payload: [String: Bool], token: String) async throws {
        _ = try await send(
            path: "v1/auth/config/\(kind)",
            method: "PUT",
            json: ["payload": payload],
            token: token
        )
    }

    static func friendBook(token: String) async throws -> FriendBook {
        try await request(path: "v1/friends", method: "GET", json: nil, token: token)
    }

    static func requestFriend(uid: String, token: String) async throws -> FriendRequestCard {
        try await request(path: "v1/friends/requests", method: "POST", json: ["uid": uid], token: token)
    }

    static func acceptFriend(requestID: String, token: String) async throws {
        _ = try await send(path: "v1/friends/requests/\(requestID)/accept", method: "POST", json: [:], token: token)
    }

    static func declineFriend(requestID: String, token: String) async throws {
        _ = try await send(path: "v1/friends/requests/\(requestID)/decline", method: "POST", json: [:], token: token)
    }

    static func deleteFriend(userID: String, token: String) async throws {
        _ = try await send(path: "v1/friends/\(userID)", method: "DELETE", json: nil, token: token)
    }

    static func liveInbox(token: String) async throws -> LiveInbox {
        try await request(path: "v1/live-sessions/inbox", method: "GET", json: nil, token: token)
    }

    static func createLiveSession(
        sport: String,
        routeName: String,
        route: [LiveRoutePoint],
        friendIDs: [String],
        token: String
    ) async throws -> LiveRoom {
        var body: [String: Any] = [
            "sport": sport,
            "routeName": routeName,
            "friendIds": friendIDs
        ]
        if !route.isEmpty {
            body["route"] = route.map { ["latitude": $0.latitude, "longitude": $0.longitude] }
        }
        let box: LiveSessionBox = try await request(path: "v1/live-sessions", method: "POST", json: body, token: token)
        return box.session
    }

    static func reviseLiveSession(
        id: String,
        sport: String,
        routeName: String,
        route: [LiveRoutePoint],
        friendIDs: [String],
        replaceRoute: Bool,
        token: String
    ) async throws -> LiveRoom {
        var body: [String: Any] = [
            "sport": sport,
            "routeName": routeName,
            "friendIds": friendIDs,
            "replaceRoute": replaceRoute
        ]
        if replaceRoute && !route.isEmpty {
            body["route"] = route.map { ["latitude": $0.latitude, "longitude": $0.longitude] }
        }
        let box: LiveSessionBox = try await request(
            path: "v1/live-sessions/\(id)/revise",
            method: "POST",
            json: body,
            token: token
        )
        return box.session
    }

    static func joinLiveSession(id: String, acceptRoute: Bool, token: String) async throws -> LiveRoom {
        let box: LiveSessionBox = try await request(
            path: "v1/live-sessions/\(id)/join",
            method: "POST",
            json: ["acceptRoute": acceptRoute],
            token: token
        )
        return box.session
    }

    static func declineLiveSession(id: String, token: String) async throws {
        _ = try await send(path: "v1/live-sessions/\(id)/decline", method: "POST", json: [:], token: token)
    }

    static func finishLiveSession(id: String, token: String) async {
        try? await endLiveSession(id: id, token: token)
    }

    static func endLiveSession(id: String, token: String) async throws {
        _ = try await send(path: "v1/live-sessions/\(id)/finish", method: "POST", json: [:], token: token)
    }

    static func publishPresence(
        sessionID: String,
        snapshot: AthleteSnapshot,
        token: String
    ) async throws -> [LivePeer] {
        var body: [String: Any] = [
            "state": snapshot.paused ? "paused" : "running",
            "latitude": snapshot.latitude,
            "longitude": snapshot.longitude
        ]
        if snapshot.paceSecPerKm > 0 { body["paceSecPerKm"] = snapshot.paceSecPerKm }
        if snapshot.heartRate > 0 { body["heartRate"] = snapshot.heartRate }
        if snapshot.cadence > 0 { body["cadence"] = snapshot.cadence }
        let box: LivePeerBox = try await request(
            path: "v1/live-sessions/\(sessionID)/presence",
            method: "POST",
            json: body,
            token: token
        )
        return box.peers
    }

    private static func request<T: Decodable>(
        path: String,
        method: String,
        body: [String: String]?,
        token: String?
    ) async throws -> T {
        try await request(path: path, method: method, json: body, token: token)
    }

    private static func request<T: Decodable>(
        path: String,
        method: String,
        json: Any?,
        token: String?
    ) async throws -> T {
        let data = try await send(path: path, method: method, json: json, token: token)
        do {
            return try JSONDecoder().decode(T.self, from: data)
        } catch {
            throw SkyAPIError(code: "invalid_response", status: 200)
        }
    }

    private static func send(path: String, method: String, body: [String: String]?, token: String?) async throws -> Data {
        try await send(path: path, method: method, json: body, token: token)
    }

    private static func send(path: String, method: String, json: Any?, token: String?) async throws -> Data {
        guard let url = SkyAuthConfig.endpoint(path) else {
            throw SkyAPIError(code: "not_configured", status: 0)
        }
        var request = URLRequest(url: url)
        request.httpMethod = method
        request.timeoutInterval = 20
        request.setValue("application/json", forHTTPHeaderField: "accept")
        if let token, !token.isEmpty {
            request.setValue("Bearer \(token)", forHTTPHeaderField: "authorization")
        }
        if let json {
            request.setValue("application/json", forHTTPHeaderField: "content-type")
            request.httpBody = try JSONSerialization.data(withJSONObject: json)
        }
        let data: Data
        let response: URLResponse
        do {
            (data, response) = try await URLSession.shared.data(for: request)
        } catch {
            // Leaving the training tab cancels the in-flight refresh. That is not a dropped connection.
            if SkyRequestFailure.isCancellation(error) {
                throw error
            }
            throw SkyAPIError(code: "unreachable", status: 0)
        }
        let status = (response as? HTTPURLResponse)?.statusCode ?? 0
        if status == 204 { return Data("{}".utf8) }
        guard (200 ... 299).contains(status) else {
            if let parsed = try? JSONDecoder().decode(APIErrorBody.self, from: data) {
                throw SkyAPIError(code: parsed.error.code, status: status)
            }
            throw SkyAPIError(code: "http_\(status)", status: status)
        }
        return data
    }
}

enum SkyRequestFailure {
    static func isCancellation(_ error: Error) -> Bool {
        if error is CancellationError { return true }
        if let urlError = error as? URLError, urlError.code == .cancelled { return true }
        let bridged = error as NSError
        if bridged.domain == NSURLErrorDomain, bridged.code == NSURLErrorCancelled { return true }
        return false
    }
}

private struct APIErrorBody: Decodable {
    struct Item: Decodable {
        var code: String
        var message: String
    }

    var error: Item
}
