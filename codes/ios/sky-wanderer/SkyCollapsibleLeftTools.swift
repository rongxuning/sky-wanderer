import SwiftUI

/// Left-edge tool chrome that starts expanded, collapses to a 5pt vertical rail
/// after the user scrolls the host page by hand, and expands again on a tap of
/// that rail. Programmatic `scrollTo` from tool buttons does not collapse it.
/// Collapsed height is the shared detail-page standard (`StartMapChrome.collapsedRailHeight`).
struct SkyCollapsibleLeftTools<Content: View>: View {
    var expanded: Bool
    /// Map pages glass the collapsed rail. List pages use a light opaque rail.
    var floatsOnMap = false
    var onExpand: () -> Void
    @ViewBuilder var content: () -> Content

    var body: some View {
        Group {
            if expanded {
                content()
            } else {
                let railWidth = CGFloat(StartMapChrome.collapsedRailWidth)
                let drawnHeight = CGFloat(StartMapChrome.collapsedRailHeight)
                let hitWidth = CGFloat(StartMapChrome.collapsedRailHitWidth)
                let hitHeight = max(drawnHeight, CGFloat(StartMapChrome.toolDiameter))
                Button(action: onExpand) {
                    ZStack(alignment: .leading) {
                        Color.clear
                            .frame(width: hitWidth, height: hitHeight)
                        rail
                            .frame(width: railWidth, height: drawnHeight)
                    }
                    .frame(width: hitWidth, height: hitHeight, alignment: .leading)
                    .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .accessibilityLabel("展开工具栏")
            }
        }
        .animation(.easeInOut(duration: 0.22), value: expanded)
    }

    @ViewBuilder
    private var rail: some View {
        if floatsOnMap {
            Capsule(style: .continuous)
                .fill(Color.clear)
                .skyControlGlass(in: Capsule(style: .continuous), fallback: SkyTheme.Color.starryGray)
        } else {
            Capsule(style: .continuous)
                .fill(SkyTheme.Color.card)
                .overlay {
                    Capsule(style: .continuous)
                        .strokeBorder(SkyTheme.Color.cardBorder, lineWidth: 1)
                }
                .shadow(color: Color.black.opacity(0.12), radius: 4, y: 1)
        }
    }
}

extension View {
    /// Collapses left tools once the user drags past the shared threshold.
    /// Animated jumps from tool buttons use scroll phase `.animating`, so they
    /// leave the column expanded until a finger scroll starts.
    func skyCollapseLeftTools(
        expanded: Binding<Bool>,
        threshold: CGFloat = CGFloat(StartMapChrome.collapseScrollThreshold)
    ) -> some View {
        modifier(SkyCollapseLeftToolsModifier(expanded: expanded, threshold: threshold))
    }
}

private struct SkyCollapseLeftToolsModifier: ViewModifier {
    @Binding var expanded: Bool
    var threshold: CGFloat
    @State private var userScrolling = false

    func body(content: Content) -> some View {
        content
            .onScrollPhaseChange { _, phase in
                switch phase {
                case .tracking, .interacting, .decelerating:
                    userScrolling = true
                case .idle, .animating:
                    userScrolling = false
                @unknown default:
                    userScrolling = false
                }
            }
            .onScrollGeometryChange(for: CGFloat.self) { geometry in
                geometry.contentOffset.y
            } action: { _, newOffset in
                guard expanded, userScrolling, newOffset > threshold else { return }
                withAnimation(.easeInOut(duration: 0.22)) {
                    expanded = false
                }
            }
    }
}
