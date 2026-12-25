import SwiftUI

/// Liquid Glass for the home tab bar, the avatar, and controls that float on a map.
/// List left tools stay opaque light plates. The analysis period control, cards,
/// charts, and rows also stay opaque.
private struct SkyControlGlassModifier<S: Shape>: ViewModifier {
    var shape: S
    var fallback: Color
    @Environment(\.accessibilityReduceTransparency) private var reduceTransparency

    func body(content: Content) -> some View {
        if reduceTransparency {
            content.background(fallback, in: shape)
        } else {
            content.glassEffect(.regular.interactive(), in: shape)
        }
    }
}

extension View {
    /// Regular Liquid Glass. Reduce Transparency falls back to an opaque plate.
    func skyControlGlass<S: Shape>(
        in shape: S,
        fallback: Color = SkyTheme.Color.card
    ) -> some View {
        modifier(SkyControlGlassModifier(shape: shape, fallback: fallback))
    }

    /// Circular map tool. A solid fill is for an active or destructive state.
    @ViewBuilder
    func skyMapToolPlate(fill: Color? = nil) -> some View {
        if let fill {
            background(fill, in: Circle())
                .shadow(color: Color.black.opacity(0.12), radius: 8, y: 2)
        } else {
            skyControlGlass(in: Circle())
        }
    }

    /// Opaque light circle for list-page left tools. Glass stays on map overlays.
    func skyListToolPlate() -> some View {
        background(SkyTheme.Color.card, in: Circle())
            .overlay {
                Circle()
                    .strokeBorder(SkyTheme.Color.cardBorder, lineWidth: 1)
            }
            .shadow(color: Color.black.opacity(0.12), radius: 8, y: 2)
    }
}

/// Logged-out avatar. Day and night artwork replace the geometric hill placeholder.
struct LoggedOutAvatar: View {
    var body: some View {
        TimelineView(.periodic(from: .now, by: 60)) { context in
            let day = SolarClock.isDaylight(
                at: context.date,
                latitude: SolarClock.shanghaiLatitude,
                longitude: SolarClock.shanghaiLongitude,
                timeZone: TimeZone(identifier: "Asia/Shanghai")
                    ?? TimeZone(secondsFromGMT: 8 * 3600)
                    ?? .gmt
            )
            Image(day ? "SkyAvatarDay" : "SkyAvatarNight")
                .resizable()
                .scaledToFill()
        }
        .clipShape(Circle())
        .accessibilityHidden(true)
    }
}
