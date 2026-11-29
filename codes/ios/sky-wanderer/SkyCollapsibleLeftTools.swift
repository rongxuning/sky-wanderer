import SwiftUI

/// Left-edge tool chrome that starts expanded, collapses to a 5pt vertical rail
/// after the host page scrolls, and expands again on a tap of that rail.
/// Collapsed height is the shared detail-page standard (`StartMapChrome.collapsedRailHeight`).
struct SkyCollapsibleLeftTools<Content: View>: View {
    var expanded: Bool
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
                        Capsule(style: .continuous)
                            .fill(SkyTheme.Color.starryGray)
                            .frame(width: railWidth, height: drawnHeight)
                            .shadow(color: Color.black.opacity(0.12), radius: 4, y: 1)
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
}

extension View {
    /// Collapses left tools once vertical scroll passes the shared threshold.
    func skyCollapseLeftTools(
        expanded: Binding<Bool>,
        threshold: CGFloat = CGFloat(StartMapChrome.collapseScrollThreshold)
    ) -> some View {
        onScrollGeometryChange(for: CGFloat.self) { geometry in
            geometry.contentOffset.y
        } action: { _, newOffset in
            guard expanded.wrappedValue, newOffset > threshold else { return }
            withAnimation(.easeInOut(duration: 0.22)) {
                expanded.wrappedValue = false
            }
        }
    }
}
