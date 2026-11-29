import SwiftUI

/// Left-edge tool chrome that starts expanded, collapses to a 4pt vertical rail
/// after the host page scrolls, and expands again on a tap of that rail.
struct SkyCollapsibleLeftTools<Content: View>: View {
    var expanded: Bool
    var railHeight: CGFloat
    var onExpand: () -> Void
    @ViewBuilder var content: () -> Content

    var body: some View {
        Group {
            if expanded {
                content()
            } else {
                Button(action: onExpand) {
                    Capsule(style: .continuous)
                        .fill(SkyTheme.Color.starryGray)
                        .frame(
                            width: CGFloat(StartMapChrome.collapsedRailWidth),
                            height: max(railHeight, CGFloat(StartMapChrome.toolDiameter))
                        )
                        .shadow(color: Color.black.opacity(0.12), radius: 4, y: 1)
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
