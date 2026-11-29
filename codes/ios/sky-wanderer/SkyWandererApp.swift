import SwiftUI

@main
struct SkyWandererApp: App {
    @StateObject private var app = PhoneAppState()
    @StateObject private var draft = WorkoutDraft()

    var body: some Scene {
        WindowGroup {
            RootView()
                .environmentObject(app)
                .environmentObject(draft)
                .tint(Color.omniCobalt)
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
        SkyHome()
    }
}
