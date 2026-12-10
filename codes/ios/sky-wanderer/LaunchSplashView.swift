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

    /// The asset as authored. Do not swap in `preparingForDisplay()` — that can
    /// change the point size, and the cover must use the same pixels as the storyboard.
    static let image: UIImage = UIImage(named: imageName) ?? UIImage()

    /// Decode while the system launch screen is still up, so the first frame is this still.
    static func prepare() {
        _ = image.cgImage
    }

    /// Portrait screen. The storyboard image view is pinned to these edges.
    static var screenBounds: CGSize {
        let scenes = UIApplication.shared.connectedScenes.compactMap { $0 as? UIWindowScene }
        let bounds = scenes.first?.screen.bounds.size ?? CGSize(width: 390, height: 844)
        return CGSize(width: min(bounds.width, bounds.height), height: max(bounds.width, bounds.height))
    }
}

struct LaunchSplashView: View {
    var body: some View {
        LaunchSplashImage()
            .frame(width: LaunchSplash.screenBounds.width, height: LaunchSplash.screenBounds.height)
            .clipped()
            .ignoresSafeArea()
            .accessibilityHidden(true)
    }
}

/// Aspect-fills the still into the screen. The photo is 1800×2400pt; using that
/// as the view size clips the center and reads as a zoomed-in second frame.
private struct LaunchSplashImage: UIViewRepresentable {
    func makeUIView(context: Context) -> LaunchCoverView {
        LaunchCoverView(image: LaunchSplash.image)
    }

    func updateUIView(_ uiView: LaunchCoverView, context: Context) {
        uiView.image = LaunchSplash.image
    }

    func sizeThatFits(_ proposal: ProposedViewSize, uiView: LaunchCoverView, context: Context) -> CGSize? {
        proposal.replacingUnspecifiedDimensions(by: LaunchSplash.screenBounds)
    }
}

final class LaunchCoverView: UIView {
    private let imageView = UIImageView()

    init(image: UIImage) {
        super.init(frame: .zero)
        clipsToBounds = true
        backgroundColor = .black
        isUserInteractionEnabled = false
        imageView.image = image
        imageView.contentMode = .scaleAspectFill
        imageView.clipsToBounds = true
        imageView.isUserInteractionEnabled = false
        imageView.autoresizingMask = [.flexibleWidth, .flexibleHeight]
        addSubview(imageView)
    }

    required init?(coder: NSCoder) {
        nil
    }

    var image: UIImage? {
        get { imageView.image }
        set { imageView.image = newValue }
    }

    override var intrinsicContentSize: CGSize {
        CGSize(width: UIView.noIntrinsicMetric, height: UIView.noIntrinsicMetric)
    }

    override func layoutSubviews() {
        super.layoutSubviews()
        imageView.frame = bounds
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
