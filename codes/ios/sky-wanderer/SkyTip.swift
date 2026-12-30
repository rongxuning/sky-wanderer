import SwiftUI
import UIKit

/// The one way to tell the user something went wrong: a small white tip in the
/// middle of the screen that leaves on its own.
///
/// It lives in its own pass-through window above the app window, so sheets,
/// full-screen covers, and alerts never hide it, and it survives the page that
/// raised it being dismissed.
enum SkyTip {
    /// Callable from anywhere. Tips appear in call order on the next main-queue turn.
    static func show(_ message: String) {
        DispatchQueue.main.async {
            MainActor.assumeIsolated {
                SkyTipPresenter.shared.show(message)
            }
        }
    }
}

private struct SkyTabVisibleKey: EnvironmentKey {
    static let defaultValue = true
}

extension EnvironmentValues {
    /// False for pages mounted in a home tab that is not on screen.
    var skyTabVisible: Bool {
        get { self[SkyTabVisibleKey.self] }
        set { self[SkyTabVisibleKey.self] = newValue }
    }
}

@MainActor
private final class SkyTipModel: ObservableObject {
    @Published var message: String?
}

@MainActor
private final class SkyTipPresenter {
    static let shared = SkyTipPresenter()

    private let model = SkyTipModel()
    private var queue = SkyTipQueue()
    private var window: UIWindow?
    private var timer: Task<Void, Never>?
    private var activeObserver: NSObjectProtocol?
    private var waitingForActive = false

    func show(_ message: String) {
        let admission = queue.admit(message)
        guard admission != .dropped else { return }
        if waitingForActive { return }
        switch admission {
        case .show, .extend:
            present()
        case .queued, .dropped:
            break
        }
    }

    private func present() {
        guard let message = queue.current else { return }
        // A tip raised in the background (Health write after a watch finish) waits for the user.
        guard let scene = Self.activeScene() else {
            waitForActive()
            return
        }
        let window = overlayWindow(in: scene)
        window.isHidden = false
        withAnimation(.easeOut(duration: 0.18)) {
            model.message = message
        }
        UIAccessibility.post(notification: .announcement, argument: message)
        timer?.cancel()
        let seconds = SkyTipPolicy.duration(for: message)
        timer = Task { @MainActor [weak self] in
            try? await Task.sleep(for: .seconds(seconds))
            guard !Task.isCancelled, let self else { return }
            self.finish()
        }
    }

    private func finish() {
        if queue.advance() != nil {
            present()
            return
        }
        withAnimation(.easeIn(duration: 0.18)) {
            model.message = nil
        }
        timer = Task { @MainActor [weak self] in
            try? await Task.sleep(for: .seconds(0.25))
            guard !Task.isCancelled, let self, self.queue.current == nil else { return }
            self.window?.isHidden = true
            self.window = nil
        }
    }

    private func waitForActive() {
        waitingForActive = true
        guard activeObserver == nil else { return }
        activeObserver = NotificationCenter.default.addObserver(
            forName: UIScene.didActivateNotification,
            object: nil,
            queue: .main
        ) { _ in
            Task { @MainActor in
                let presenter = SkyTipPresenter.shared
                guard presenter.waitingForActive else { return }
                presenter.waitingForActive = false
                presenter.present()
            }
        }
    }

    private func overlayWindow(in scene: UIWindowScene) -> UIWindow {
        if let window, window.windowScene === scene { return window }
        window?.isHidden = true
        let host = SkyTipHostController(rootView: SkyTipLayer(model: model))
        host.safeAreaRegions = []
        host.view.backgroundColor = .clear
        let created = SkyTipWindow(windowScene: scene)
        created.windowLevel = UIWindow.Level(rawValue: UIWindow.Level.alert.rawValue + 1)
        created.backgroundColor = .clear
        created.isOpaque = false
        created.isUserInteractionEnabled = false
        created.overrideUserInterfaceStyle = .light
        created.rootViewController = host
        window = created
        return created
    }

    private static func activeScene() -> UIWindowScene? {
        UIApplication.shared.connectedScenes
            .compactMap { $0 as? UIWindowScene }
            .first { $0.activationState == .foregroundActive }
    }
}

/// Never takes key status, so a focused search field keeps its keyboard.
private final class SkyTipWindow: UIWindow {
    override var canBecomeKey: Bool { false }
}

/// The app is light-only; keep the status bar dark while this window is up.
private final class SkyTipHostController: UIHostingController<SkyTipLayer> {
    override var preferredStatusBarStyle: UIStatusBarStyle { .darkContent }
}

private struct SkyTipLayer: View {
    @ObservedObject var model: SkyTipModel

    var body: some View {
        ZStack {
            Color.clear
            if let message = model.message {
                Text(message)
                    .font(SkyTheme.Font.subheadline)
                    .foregroundStyle(SkyTheme.Color.ink)
                    .multilineTextAlignment(.center)
                    .lineLimit(SkyTipPolicy.maxLines)
                    .truncationMode(.tail)
                    .minimumScaleFactor(0.8)
                    .padding(.horizontal, SkyTheme.Spacing.cardPadding)
                    .padding(.vertical, 12)
                    .background(
                        SkyTheme.Color.card,
                        in: RoundedRectangle(cornerRadius: SkyTheme.Radius.chip, style: .continuous)
                    )
                    .shadow(
                        color: SkyTheme.Shadow.card.color.opacity(0.12),
                        radius: SkyTheme.Shadow.card.radius,
                        y: SkyTheme.Shadow.card.y
                    )
                    .frame(maxWidth: CGFloat(SkyTipPolicy.maxWidth))
                    .padding(.horizontal, 32)
                    .transition(.opacity)
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .ignoresSafeArea()
        .allowsHitTesting(false)
    }
}
