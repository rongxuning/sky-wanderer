import SwiftUI

/// Side-edge tool chrome that starts expanded, collapses to a grip after the
/// user scrolls the host page by hand, and expands again on a tap of that grip.
/// Programmatic `scrollTo` from tool buttons does not collapse it.
/// The collapsed grip is a capsule clipped by the screen edge, with three dots
/// stacked in the visible half.
struct SkyCollapsibleLeftTools<Content: View>: View {
    var expanded: Bool
    var onExpand: () -> Void
    @ViewBuilder var content: () -> Content

    var body: some View {
        Group {
            if expanded {
                content()
            } else {
                let visibleWidth = CGFloat(StartMapChrome.collapsedRailWidth)
                let drawnHeight = CGFloat(StartMapChrome.collapsedRailHeight)
                let hitWidth = CGFloat(StartMapChrome.collapsedRailHitWidth)
                let hitHeight = max(drawnHeight, CGFloat(StartMapChrome.toolDiameter))
                Button(action: onExpand) {
                    ZStack(alignment: .leading) {
                        Color.clear
                            .frame(width: hitWidth, height: hitHeight)
                        rail
                            .frame(width: visibleWidth, height: drawnHeight, alignment: .leading)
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

    private var rail: some View {
        let visibleWidth = CGFloat(StartMapChrome.collapsedRailWidth)
        let capsuleWidth = CGFloat(StartMapChrome.collapsedRailCapsuleWidth)
        let drawnHeight = CGFloat(StartMapChrome.collapsedRailHeight)
        let dot = CGFloat(StartMapChrome.collapsedRailDotDiameter)
        return ZStack(alignment: .leading) {
            Capsule(style: .continuous)
                .fill(SkyTheme.Color.secondary)
                .frame(width: capsuleWidth, height: drawnHeight)
                .offset(x: -visibleWidth)
            VStack(spacing: CGFloat(StartMapChrome.collapsedRailDotSpacing)) {
                ForEach(0..<3, id: \.self) { _ in
                    Circle()
                        .fill(SkyTheme.Color.onPrimary)
                        .frame(width: dot, height: dot)
                }
            }
            .frame(width: visibleWidth, height: drawnHeight)
        }
        // The capsule is wider than this strip. Leading alignment keeps the
        // visible half and the dots on the screen edge; a centered frame would
        // shift the overflowing stack left.
        .frame(width: visibleWidth, height: drawnHeight, alignment: .leading)
        .clipped()
        .accessibilityHidden(true)
    }
}

/// List tools stay opaque. Map tools keep Liquid Glass.
enum SkyLeftToolSurface {
    case list
    case map
}

/// One circular left-tool button. Pages supply the glyph and action.
struct SkyLeftToolButton: View {
    enum Glyph {
        case symbol(String)
        case asset(String)
        case text(String)
    }

    var surface: SkyLeftToolSurface
    var glyph: Glyph
    var label: String
    var hint: String? = nil
    var active = false
    /// Solid plate. Nil keeps the list plate or the map glass.
    var fill: Color? = nil
    var foreground: Color? = nil
    var action: () -> Void

    var body: some View {
        let diameter = CGFloat(StartMapChrome.toolDiameter)
        let ink = foreground ?? (active ? SkyTheme.Color.onPrimary : SkyTheme.Color.ink)
        Button(action: action) {
            glyphView
                .foregroundStyle(ink)
                .frame(width: diameter, height: diameter)
                .modifier(SkyLeftToolPlate(surface: surface, fill: fill ?? (active ? SkyTheme.Color.primary : nil)))
        }
        .buttonStyle(.plain)
        .contentShape(Circle())
        .accessibilityLabel(label)
        .modifier(SkyLeftToolHint(hint: hint))
        .accessibilityAddTraits(active ? .isSelected : [])
    }

    @ViewBuilder
    private var glyphView: some View {
        switch glyph {
        case .symbol(let name):
            Image(systemName: name)
                .font(.system(size: 17, weight: .semibold))
        case .asset(let name):
            Image(name)
                .renderingMode(.template)
                .resizable()
                .scaledToFit()
                .frame(width: 22, height: 22)
        case .text(let title):
            Text(title)
                .font(.system(size: 11, weight: .bold))
                .monospacedDigit()
                .lineLimit(1)
                .minimumScaleFactor(0.5)
                .allowsTightening(true)
        }
    }
}

private struct SkyLeftToolHint: ViewModifier {
    var hint: String?

    func body(content: Content) -> some View {
        if let hint, !hint.isEmpty {
            content.accessibilityHint(hint)
        } else {
            content
        }
    }
}

private struct SkyLeftToolPlate: ViewModifier {
    var surface: SkyLeftToolSurface
    var fill: Color?

    func body(content: Content) -> some View {
        switch surface {
        case .list:
            content.skyListToolPlate()
        case .map:
            content.skyMapToolPlate(fill: fill)
        }
    }
}

/// Shared left navigation. Placement, collapse, and button chrome stay here.
/// Each page only fills `tools`.
struct SkyLeftNavigation<Tools: View>: View {
    var expanded: Bool
    /// Training start map keeps its tools open. Other pages collapse after scroll.
    var collapses = true
    var screenSize: CGSize
    var toolCount: Int
    var extraHeight: CGFloat = 0
    /// Chrome drawn above the first button, such as the route zoom slider.
    var leadingChromeHeight: CGFloat = 0
    var minimumTop: CGFloat = 0
    var bottomLimit: CGFloat? = nil
    /// Overrides the docked center while a tool flies to the roulette.
    var expandedCenter: CGPoint? = nil
    var onExpand: () -> Void
    @ViewBuilder var tools: () -> Tools

    var body: some View {
        let columnHeight = CGFloat(
            StartMapChrome.leftToolColumnHeight(
                toolCount: toolCount,
                extraHeight: ChromeLength(extraHeight + leadingChromeHeight)
            )
        )
        let top = CGFloat(
            StartMapChrome.leftToolColumnTop(
                screenHeight: ChromeLength(screenSize.height),
                columnHeight: ChromeLength(columnHeight),
                leadingChromeHeight: ChromeLength(leadingChromeHeight),
                minimumTop: ChromeLength(minimumTop),
                bottomLimit: bottomLimit.map { ChromeLength($0) }
            )
        )
        let midY = top + columnHeight / 2
        let showExpanded = !collapses || expanded
        let docked = CGPoint(
            x: CGFloat(StartMapChrome.toolLeading + StartMapChrome.toolDiameter / 2),
            y: midY
        )
        let collapsed = CGPoint(
            x: CGFloat(StartMapChrome.collapsedRailCenterX),
            y: midY
        )
        let center = showExpanded ? (expandedCenter ?? docked) : collapsed
        return SkyCollapsibleLeftTools(expanded: showExpanded, onExpand: onExpand) {
            VStack(spacing: CGFloat(StartMapChrome.toolGap)) {
                tools()
            }
        }
        // Position expands into the page overlay. Do not add a full-screen
        // frame here; that would swallow map and list taps.
        .position(x: center.x, y: center.y)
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
