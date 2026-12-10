import SwiftUI

@main
struct SkyWandererApp: App {
    @Environment(\.scenePhase) private var scenePhase
    @StateObject private var app = PhoneAppState()
    @StateObject private var draft = WorkoutDraft()

    init() {
        LaunchSplash.prepare()
    }

    var body: some Scene {
        WindowGroup {
            RootView()
                .environmentObject(app)
                .environmentObject(draft)
                .tint(Color.omniCobalt)
                .onChange(of: scenePhase) { _, phase in
                    // Deferred phone.json encodes must land before suspension / kill.
                    // flushPersist no-ops when memory already matches disk.
                    guard phase == .inactive || phase == .background else { return }
                    app.flushPersist()
                }
        }
    }
}

enum TrainRoute: Hashable {
    case start
    case team
    case live
    case layout
    /// Training route picker → hand-drawn course. Drawing tools still TBD.
    case createRoute
}

enum RecordRoute: Hashable {
    case detail(UUID)
}

enum MeRoute: Hashable {
    case avatar
    case username
    case password
    case health
    case heartRateZones
    case trainingAuthorization
    case notifications
    case sdkList
}

enum MapRoute: Hashable {
    case editor
    case detail(String)
}

struct RootView: View {
    var body: some View {
        LaunchSplashGate {
            SkyHome()
        }
    }
}
