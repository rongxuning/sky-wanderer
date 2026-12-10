import SwiftUI
import UIKit

/// Cold-launch cover.
///
/// iOS paints `LaunchScreen.storyboard` before this process exists. That screen
/// is a static storyboard, so it cannot pick a different still on each open.
/// The generated empty launch screen was white; this storyboard fills the
/// screen with `imageName` instead. The in-app cover continues that same asset
/// — a second, random still here would cut from one picture to another.
enum LaunchSplash {
    /// Must match the image view in `LaunchScreen.storyboard`.
    static let imageName = "LaunchSplashCypress"

    static let image: UIImage = {
        guard let image = UIImage(named: imageName) else { return UIImage() }
        return image.preparingForDisplay() ?? image
    }()

    /// Decode while the system launch screen is still up, so the first frame is this still.
    static func prepare() {
        _ = image
    }
}

struct LaunchSplashView: View {
    var body: some View {
        GeometryReader { proxy in
            LaunchSplashImage()
                .frame(width: proxy.size.width, height: proxy.size.height)
        }
        .background(Color.black)
        .ignoresSafeArea()
        .accessibilityHidden(true)
    }
}

/// Same crop as the launch storyboard: a full-bleed `UIImageView` in `.scaleAspectFill`.
private struct LaunchSplashImage: UIViewRepresentable {
    func makeUIView(context: Context) -> UIImageView {
        let view = UIImageView(image: LaunchSplash.image)
        view.contentMode = .scaleAspectFill
        view.clipsToBounds = true
        view.backgroundColor = .black
        view.isUserInteractionEnabled = false
        return view
    }

    func updateUIView(_ uiView: UIImageView, context: Context) {}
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
