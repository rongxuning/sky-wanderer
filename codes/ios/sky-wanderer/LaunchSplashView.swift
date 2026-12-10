import SwiftUI

/// Cold-launch cover: one of the splash stills, random each open, edge-to-edge.
struct LaunchSplashView: View {
    private static let images = [
        "LaunchSplashCypress",
        "LaunchSplashCanopy",
        "LaunchSplashGoats",
    ]

    /// Picked once when the view is created so the still does not flicker.
    @State private var imageName = images.randomElement() ?? "LaunchSplashCypress"

    var body: some View {
        GeometryReader { proxy in
            Image(imageName)
                .resizable()
                .scaledToFill()
                .frame(width: proxy.size.width, height: proxy.size.height)
                .clipped()
        }
        .ignoresSafeArea()
        .accessibilityHidden(true)
    }
}

/// Holds the splash over the home root until the short load window ends.
struct LaunchSplashGate<Content: View>: View {
    @State private var showsSplash = true
    @ViewBuilder var content: () -> Content

    /// Visible long enough to read as a load screen without delaying first use.
    private let holdSeconds: Double = 1.4
    private let fadeSeconds: Double = 0.28

    var body: some View {
        ZStack {
            if showsSplash {
                LaunchSplashView()
                    .transition(.opacity)
            } else {
                content()
                    .transition(.opacity)
            }
        }
        .task {
            try? await Task.sleep(nanoseconds: UInt64(holdSeconds * 1_000_000_000))
            withAnimation(.easeOut(duration: fadeSeconds)) {
                showsSplash = false
            }
        }
    }
}
