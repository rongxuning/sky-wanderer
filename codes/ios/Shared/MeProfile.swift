import Foundation

/// Local rules for the Me screens. Remote password, profile, avatar, and config
/// go through `codes/user` when `SkyAuthConfig` points at the account service.
/// `codes/ios/me-profile-check` exercises the on-device checks.
enum MeProfileRules {
    static let maxNameLength = 24
    static let minPasswordLength = 8

    static func normalizedName(_ raw: String) -> Result<String, MeProfileError> {
        let name = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        if name.isEmpty { return .failure(.emptyName) }
        if name.count > maxNameLength { return .failure(.nameTooLong) }
        return .success(name)
    }

    /// `current` is required only when this account already has a password.
    /// The new password is returned unchanged, including spaces.
    static func validatePasswordChange(
        current: String,
        new: String,
        confirm: String,
        hasExistingPassword: Bool
    ) -> Result<String, MeProfileError> {
        if hasExistingPassword && current.isEmpty {
            return .failure(.currentPasswordRequired)
        }
        if new.count < minPasswordLength {
            return .failure(.passwordTooShort)
        }
        if new != confirm {
            return .failure(.passwordMismatch)
        }
        return .success(new)
    }
}

enum MeProfileError: Error, Equatable {
    case emptyName
    case nameTooLong
    case passwordTooShort
    case passwordMismatch
    case currentPasswordRequired
    case notSignedIn
    case passwordUnavailable

    var message: String {
        switch self {
        case .emptyName:
            return "请填写用户名"
        case .nameTooLong:
            return "用户名最多 \(MeProfileRules.maxNameLength) 个字"
        case .passwordTooShort:
            return "密码至少 \(MeProfileRules.minPasswordLength) 位"
        case .passwordMismatch:
            return "两次输入的密码不一致"
        case .currentPasswordRequired:
            return "请填写当前密码"
        case .notSignedIn:
            return "请先登录"
        case .passwordUnavailable:
            return "当前账号没有邮箱密码，请先用邮箱注册或绑定邮箱"
        }
    }
}

enum MePasswordMode: Equatable {
    case localChange
    case localSet
    case remoteChange
    case remoteUnavailable

    /// `hasPassword` is a local hash for the on-device directory, or an email
    /// identity on the account service.
    static func resolve(usesLocalDirectory: Bool, hasPassword: Bool) -> MePasswordMode {
        if usesLocalDirectory {
            return hasPassword ? .localChange : .localSet
        }
        return hasPassword ? .remoteChange : .remoteUnavailable
    }

    var rowValue: String {
        switch self {
        case .localChange, .remoteChange: return "已设置"
        case .localSet: return "未设置"
        case .remoteUnavailable: return "需邮箱账号"
        }
    }

    var screenNote: String {
        switch self {
        case .localChange:
            return "需要当前密码。新密码至少 \(MeProfileRules.minPasswordLength) 位，只保存在这台手机上。"
        case .localSet:
            return "这个登录方式还没有密码。设置后只保存在这台手机上，至少 \(MeProfileRules.minPasswordLength) 位。"
        case .remoteChange:
            return "需要当前密码。新密码至少 \(MeProfileRules.minPasswordLength) 位，会同步到账号服务。"
        case .remoteUnavailable:
            return "修改密码需要邮箱登录方式。用邮箱注册或绑定邮箱后，才能在这里改密码。"
        }
    }

    var saveTitle: String {
        switch self {
        case .localSet: return "设置密码"
        case .localChange, .remoteChange, .remoteUnavailable: return "保存新密码"
        }
    }

    var showsCurrentField: Bool {
        switch self {
        case .localChange, .remoteChange: return true
        case .localSet, .remoteUnavailable: return false
        }
    }

    var canSave: Bool {
        self != .remoteUnavailable
    }
}

enum MeProfileCopy {
    static func displayNameNote(usesLocalDirectory: Bool) -> String {
        if usesLocalDirectory {
            return "用户名保存在这台手机上。"
        }
        return "用户名会同步到账号服务。"
    }

    static func avatarNote(usesLocalDirectory: Bool) -> String {
        if usesLocalDirectory {
            return "头像只保存在这台手机上，不会上传。选择后可拖动和缩放截选。"
        }
        return "头像会同步到账号服务，并保存在这台手机上。选择后可拖动和缩放截选。"
    }

    static let notificationFootnote = "开关先保存在这台手机上。已登录账号服务时，会同步一份到服务器。推送还没有接通，打开后也不会收到通知。"
}

/// Health share authorization for the live workout session. Finished Sky workouts are
/// not written into Fitness; read access for imports stays opaque (HealthKit does not report it).
enum MeTrainingShareState: String, Equatable, CaseIterable {
    case unavailable
    case notDetermined
    case denied
    case authorized

    var title: String {
        switch self {
        case .unavailable: return "这台设备没有健康数据"
        case .notDetermined: return "还没有请求授权"
        case .denied: return "系统拒绝健康授权"
        case .authorized: return "已授权健康"
        }
    }

    var detail: String {
        switch self {
        case .unavailable:
            return "训练授权需要健康 App。这台设备上只能先看说明。"
        case .notDetermined:
            return "授权后可用心率等实时数据。训练记录只保存在 Sky，不会写入健身。"
        case .denied:
            return "可以在系统设置的健康里重新打开。读取心率、睡眠和步数的开关也在那里。"
        case .authorized:
            return "可用健康里的实时数据。训练记录只保存在 Sky，不会写入健身。读取心率、睡眠和步数是否打开，要在健康 App 里看，系统不会告诉应用。"
        }
    }
}

enum MeNotificationPreference: String, CaseIterable, Identifiable {
    case workout
    case health
    case team

    var id: String { rawValue }

    var title: String {
        switch self {
        case .workout: return "运动结束"
        case .health: return "健康提醒"
        case .team: return "组队动态"
        }
    }

    var detail: String {
        switch self {
        case .workout: return "一次训练保存后提醒"
        case .health: return "睡眠或步数有更新时提醒"
        case .team: return "队友开始或结束运动时提醒"
        }
    }

    private var key: String { "sky.me.notification." + rawValue }

    func isOn(defaults: UserDefaults = .standard) -> Bool {
        guard defaults.object(forKey: key) != nil else { return false }
        return defaults.bool(forKey: key)
    }

    func setOn(_ on: Bool, defaults: UserDefaults = .standard) {
        defaults.set(on, forKey: key)
    }

    static func payload(defaults: UserDefaults = .standard) -> [String: Bool] {
        Dictionary(uniqueKeysWithValues: allCases.map { ($0.rawValue, $0.isOn(defaults: defaults)) })
    }

    static func apply(payload: [String: Bool], defaults: UserDefaults = .standard) {
        for kind in allCases {
            if let value = payload[kind.rawValue] {
                kind.setOn(value, defaults: defaults)
            }
        }
    }
}

struct MeSDKEntry: Equatable, Identifiable {
    var id: String
    var name: String
    var provider: String
    var purpose: String
    var data: String
    /// False when the app does not link that vendor's binary.
    var shipsBinary: Bool
}

enum MeSDKCatalog {
    static let intro = "这一版没有把第三方 SDK 打进安装包。下面是登录时可能联系的外部服务，以及本机使用的 Apple 框架。"

    static let services: [MeSDKEntry] = [
        MeSDKEntry(
            id: "wechat",
            name: "微信开放平台",
            provider: "深圳市腾讯计算机系统有限公司",
            purpose: "微信登录",
            data: "通过系统浏览器取得授权码。应用内不嵌入微信 SDK。",
            shipsBinary: false
        ),
        MeSDKEntry(
            id: "google",
            name: "Google 账号",
            provider: "Google",
            purpose: "Google 登录",
            data: "通过系统浏览器完成授权。应用内不嵌入 Google SDK。",
            shipsBinary: false
        )
    ]

    static let appleFrameworks: [MeSDKEntry] = [
        MeSDKEntry(
            id: "healthkit",
            name: "HealthKit",
            provider: "Apple",
            purpose: "心率、睡眠、步数；训练会话传感器",
            data: "读取与开启训练会话需要你在系统里授权。Sky 完成的训练不写入健身。",
            shipsBinary: false
        ),
        MeSDKEntry(
            id: "mapkit",
            name: "MapKit",
            provider: "Apple",
            purpose: "地图和轨迹",
            data: "在本机绘制路线。",
            shipsBinary: false
        ),
        MeSDKEntry(
            id: "location",
            name: "Core Location",
            provider: "Apple",
            purpose: "定位",
            data: "运动中的位置，以及当地日出和日落。",
            shipsBinary: false
        ),
        MeSDKEntry(
            id: "auth",
            name: "AuthenticationServices",
            provider: "Apple",
            purpose: "浏览器登录",
            data: "打开微信和 Google 的授权页。",
            shipsBinary: false
        ),
        MeSDKEntry(
            id: "photos",
            name: "PhotosUI",
            provider: "Apple",
            purpose: "选择头像",
            data: "只读取你点选的那张照片。",
            shipsBinary: false
        )
    ]

    static var embedsThirdPartyBinary: Bool {
        services.contains { $0.shipsBinary }
    }
}
