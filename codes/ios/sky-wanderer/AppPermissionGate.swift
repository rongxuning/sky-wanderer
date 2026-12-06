import CoreLocation
import CoreMotion
import SwiftUI
import UIKit

/// Launch-time audit of location, precise location, background refresh, health, and motion.
@MainActor
final class AppPermissionGate: NSObject, ObservableObject, CLLocationManagerDelegate {
    static let precisePurposeKey = "FullAccuracy"

    @Published private(set) var missing: [Item] = []
    @Published var showsPrompt = false

    private let location = CLLocationManager()
    private var locationWaiter: CheckedContinuation<Void, Never>?

    enum Item: String, Identifiable, Equatable {
        case location
        case preciseLocation
        case backgroundRefresh
        case health
        case motion

        var id: String { rawValue }

        var title: String {
            switch self {
            case .location: return "定位"
            case .preciseLocation: return "精确定位"
            case .backgroundRefresh: return "后台 App 刷新"
            case .health: return "健康与健身"
            case .motion: return "运动与健身"
            }
        }

        var detail: String {
            switch self {
            case .location:
                return "开始运动、记录轨迹和日出日落需要定位。"
            case .preciseLocation:
                return "精确定位让轨迹和开始按钮的 GPS 更准。"
            case .backgroundRefresh:
                return "后台刷新让系统在合适时机更新训练相关数据。请在系统设置里打开。"
            case .health:
                return "读取心率和步数、开启训练会话需要健康授权。训练记录只保存在 Sky。"
            case .motion:
                return "步频估算需要运动与健身权限。"
            }
        }

        /// Opens Settings when the system dialog cannot be shown again.
        var needsSettings: Bool {
            switch self {
            case .backgroundRefresh:
                return true
            case .location:
                let status = CLLocationManager().authorizationStatus
                return status == .denied || status == .restricted
            case .preciseLocation:
                return false
            case .health:
                return AppleHealth.workoutShareAuthorization() == .denied
            case .motion:
                let status = CMPedometer.authorizationStatus()
                return status == .denied || status == .restricted
            }
        }
    }

    override init() {
        super.init()
        location.delegate = self
        location.desiredAccuracy = kCLLocationAccuracyBest
    }

    /// Re-scan and present the sheet when anything is still off.
    func refresh(presentIfNeeded: Bool = true) {
        missing = Self.audit()
        if presentIfNeeded {
            showsPrompt = !missing.isEmpty
        } else if missing.isEmpty {
            showsPrompt = false
        }
    }

    static func audit() -> [Item] {
        var items: [Item] = []
        let manager = CLLocationManager()
        switch manager.authorizationStatus {
        case .authorizedAlways, .authorizedWhenInUse:
            if manager.accuracyAuthorization != .fullAccuracy {
                items.append(.preciseLocation)
            }
        case .notDetermined:
            items.append(.location)
            items.append(.preciseLocation)
        case .denied, .restricted:
            items.append(.location)
        @unknown default:
            items.append(.location)
        }

        switch UIApplication.shared.backgroundRefreshStatus {
        case .denied:
            items.append(.backgroundRefresh)
        case .restricted, .available:
            break
        @unknown default:
            break
        }

        switch AppleHealth.workoutShareAuthorization() {
        case .authorized, .unavailable:
            break
        case .notDetermined, .denied:
            items.append(.health)
        }

        if CMPedometer.isStepCountingAvailable() {
            switch CMPedometer.authorizationStatus() {
            case .authorized:
                break
            case .notDetermined, .denied, .restricted:
                items.append(.motion)
            @unknown default:
                items.append(.motion)
            }
        }

        return items
    }

    /// Request every missing capability that still has a system dialog.
    func requestMissing() async {
        let snapshot = missing
        var askedLocation = false
        for item in snapshot {
            switch item {
            case .location, .preciseLocation:
                guard !askedLocation else { continue }
                askedLocation = true
                await requestLocationAndPrecise()
            case .health:
                try? await AppleHealth.authorize()
            case .motion:
                await requestMotion()
            case .backgroundRefresh:
                break
            }
        }
        refresh(presentIfNeeded: false)
        if missing.contains(where: \.needsSettings) {
            openSettings()
        }
        if missing.isEmpty {
            showsPrompt = false
        }
    }

    func openSettings() {
        guard let url = URL(string: UIApplication.openSettingsURLString) else { return }
        UIApplication.shared.open(url)
    }

    private func requestLocationAndPrecise() async {
        let status = location.authorizationStatus
        if status == .notDetermined {
            await withCheckedContinuation { (continuation: CheckedContinuation<Void, Never>) in
                locationWaiter = continuation
                location.requestWhenInUseAuthorization()
            }
        }
        if location.authorizationStatus == .authorizedWhenInUse
            || location.authorizationStatus == .authorizedAlways,
           location.accuracyAuthorization != .fullAccuracy {
            await withCheckedContinuation { (continuation: CheckedContinuation<Void, Never>) in
                location.requestTemporaryFullAccuracyAuthorization(
                    withPurposeKey: Self.precisePurposeKey
                ) { _ in
                    continuation.resume()
                }
            }
        }
    }

    private func requestMotion() async {
        guard CMPedometer.isStepCountingAvailable() else { return }
        let pedometer = CMPedometer()
        await withCheckedContinuation { (continuation: CheckedContinuation<Void, Never>) in
            pedometer.queryPedometerData(
                from: Date().addingTimeInterval(-60),
                to: Date()
            ) { _, _ in
                continuation.resume()
            }
        }
    }

    func locationManagerDidChangeAuthorization(_ manager: CLLocationManager) {
        let waiter = locationWaiter
        locationWaiter = nil
        waiter?.resume()
        if showsPrompt {
            refresh(presentIfNeeded: false)
        }
    }
}

struct StartupPermissionSheet: View {
    @ObservedObject var gate: AppPermissionGate

    var body: some View {
        VStack(alignment: .leading, spacing: SkyTheme.Spacing.section) {
            Text("需要这些权限")
                .font(SkyTheme.Font.title2)
                .foregroundStyle(SkyTheme.Color.ink)
            Text("训练定位、轨迹和健康数据依赖系统权限。未开启的项会先列在这里。")
                .font(SkyTheme.Font.subheadline)
                .foregroundStyle(SkyTheme.Color.secondary)
                .fixedSize(horizontal: false, vertical: true)

            VStack(alignment: .leading, spacing: SkyTheme.Spacing.related) {
                ForEach(gate.missing) { item in
                    VStack(alignment: .leading, spacing: 4) {
                        Text(item.title)
                            .font(SkyTheme.Font.headline)
                            .foregroundStyle(SkyTheme.Color.ink)
                        Text(item.detail)
                            .font(SkyTheme.Font.footnote)
                            .foregroundStyle(SkyTheme.Color.secondary)
                            .fixedSize(horizontal: false, vertical: true)
                    }
                    .frame(maxWidth: .infinity, alignment: .leading)
                }
            }

            MeCapsuleButton(title: primaryTitle, action: {
                Task { await gate.requestMissing() }
            })
            Button("稍后再说") {
                gate.showsPrompt = false
            }
            .font(SkyTheme.Font.headline)
            .foregroundStyle(SkyTheme.Color.primary)
            .frame(maxWidth: .infinity, minHeight: SkyTheme.Spacing.touchMin)
            .buttonStyle(.plain)
        }
        .padding(SkyTheme.Spacing.screenInset)
        .frame(maxWidth: .infinity, alignment: .leading)
        .presentationDetents([.medium, .large])
        .presentationDragIndicator(.visible)
    }

    private var primaryTitle: String {
        gate.missing.contains(where: \.needsSettings) && gate.missing.allSatisfy(\.needsSettings)
            ? "打开设置"
            : "开启"
    }
}
