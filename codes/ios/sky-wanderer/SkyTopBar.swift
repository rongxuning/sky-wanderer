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

/// Solid fill outside a pictured solar term. During a term that has a banner,
/// the image fills this region and is cropped; a wash of `fallback` keeps ink readable.
struct SkyTopBarBackground: View {
    var fallback: Color

    var body: some View {
        TimelineView(.periodic(from: .now, by: 60)) { context in
            let asset = SolarTermCalendar.bannerAssetName(at: context.date)
            GeometryReader { geo in
                ZStack {
                    fallback
                    if let asset {
                        Image(asset)
                            .resizable()
                            .scaledToFill()
                            .frame(width: geo.size.width, height: geo.size.height)
                            .clipped()
                        fallback.opacity(0.58)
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
