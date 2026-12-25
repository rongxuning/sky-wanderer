import SwiftUI

/// Map overlay back control. Same 44pt glass circle as the detail pages.
struct SkyMapBackButton: View {
    var action: () -> Void

    var body: some View {
        Button(action: action) {
            Image(systemName: "chevron.left")
                .font(.system(size: 17, weight: .semibold))
                .foregroundStyle(SkyTheme.Color.ink)
                .frame(width: SkyTheme.Spacing.touchMin, height: SkyTheme.Spacing.touchMin)
                .skyMapToolPlate()
                // Plain glass buttons otherwise hit-test only the chevron pixels.
                .contentShape(Circle())
        }
        .buttonStyle(.plain)
        .contentShape(Circle())
        .accessibilityLabel("返回")
    }
}

/// Ink chevron for list and form pages. Liquid Glass stays off these surfaces.
struct SkyPlainBackButton: View {
    var action: () -> Void

    var body: some View {
        Button(action: action) {
            Image(systemName: "chevron.left")
                .font(.system(size: 17, weight: .semibold))
                .foregroundStyle(SkyTheme.Color.ink)
                .frame(width: SkyTheme.Spacing.touchMin, height: SkyTheme.Spacing.touchMin)
                .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .contentShape(Rectangle())
        .accessibilityLabel("返回")
    }
}

/// Custom leading bar for pushed list pages. Height fits the 44pt back target.
struct SkyPushedTopBar<Trailing: View>: View {
    var title: String
    var background: Color
    var onBack: () -> Void
    @ViewBuilder var trailing: () -> Trailing

    var body: some View {
        ZStack {
            if !title.isEmpty {
                Text(title)
                    .font(SkyTheme.Font.headline)
                    .foregroundStyle(SkyTheme.Color.ink)
                    .lineLimit(1)
                    .accessibilityAddTraits(.isHeader)
            }
            HStack(spacing: 0) {
                SkyPlainBackButton(action: onBack)
                Spacer(minLength: 0)
                trailing()
            }
        }
        .padding(.horizontal, SkyTheme.Spacing.related)
        .frame(maxWidth: .infinity)
        .frame(height: SkyTheme.Spacing.touchMin)
        .background(background.ignoresSafeArea(edges: .top))
    }
}

private struct SkyPushedNavigationModifier<Trailing: View>: ViewModifier {
    var title: String
    var background: Color
    @ViewBuilder var trailing: () -> Trailing
    @Environment(\.dismiss) private var dismiss

    func body(content: Content) -> some View {
        content
            .safeAreaInset(edge: .top, spacing: 0) {
                SkyPushedTopBar(title: title, background: background, onBack: { dismiss() }, trailing: trailing)
            }
            .toolbar(.hidden, for: .navigationBar)
            .navigationBarBackButtonHidden(true)
            .navigationBarHidden(true)
            .background {
                InteractivePopGestureEnabler()
                    .frame(width: 0, height: 0)
                    .allowsHitTesting(false)
            }
    }
}

extension View {
    /// Hide the system bar and draw the current light leading back control.
    func skyPushedNavigationBar(
        title: String,
        background: Color = SkyTheme.Color.grouped
    ) -> some View {
        modifier(
            SkyPushedNavigationModifier(title: title, background: background) {
                EmptyView()
            }
        )
    }

    func skyPushedNavigationBar<Trailing: View>(
        title: String,
        background: Color = SkyTheme.Color.grouped,
        @ViewBuilder trailing: @escaping () -> Trailing
    ) -> some View {
        modifier(
            SkyPushedNavigationModifier(title: title, background: background, trailing: trailing)
        )
    }
}

/// Non-home route library still needs a leading back control.
struct RoutesLibraryPushChrome: ViewModifier {
    var embeddedInHome: Bool

    @ViewBuilder
    func body(content: Content) -> some View {
        if embeddedInHome {
            content
        } else {
            content.skyPushedNavigationBar(title: "路线")
        }
    }
}
