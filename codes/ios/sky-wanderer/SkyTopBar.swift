import SwiftUI

/// Shared top chrome. Each page puts its own title and tools in `content`.
/// Height is fixed at `RecordListCardLayout.headerBarHeight` (48).
struct SkyTopBar<Content: View>: View {
    static var height: CGFloat { CGFloat(RecordListCardLayout.headerBarHeight) }

    var fallback: Color = SkyTheme.Color.grouped
    @ViewBuilder var content: () -> Content

    var body: some View {
        content()
            .frame(maxWidth: .infinity)
            .frame(height: Self.height, alignment: .center)
            .background {
                SkyTopBarBackground(fallback: fallback)
                    .ignoresSafeArea(edges: .top)
            }
    }
}

/// Solid fill when the current solar term has no banner. A pictured term
/// shows only the cropped image.
struct SkyTopBarBackground: View {
    var fallback: Color

    var body: some View {
        TimelineView(.periodic(from: .now, by: 60)) { context in
            let asset = SkySkinCatalog.backgroundAssetName(for: .topBar, at: context.date)
            GeometryReader { geo in
                Group {
                    if let asset {
                        Image(asset)
                            .resizable()
                            .scaledToFill()
                            .frame(width: geo.size.width, height: geo.size.height)
                            .clipped()
                    } else {
                        fallback
                    }
                }
                .frame(width: geo.size.width, height: geo.size.height)
                .clipped()
            }
        }
        .allowsHitTesting(false)
        .accessibilityHidden(true)
    }
}
