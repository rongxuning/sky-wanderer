import Foundation
#if canImport(CoreGraphics)
import CoreGraphics
typealias ChromeLength = CGFloat
#else
typealias ChromeLength = Double
#endif

/// Layout for the training start map. The values are plain numbers so
/// `start-map-chrome-check` can compile this file without SwiftUI.
enum StartMapChrome {
    /// Circular primary button. One per screen.
    static let startDiameter: ChromeLength = 72
    /// Green GPS progress ring sits this much wider than the button.
    static let gpsRingExtra: ChromeLength = 10
    /// Red cancel ring sits this much wider than the green GPS ring.
    static let cancelRingExtra: ChromeLength = 10
    /// Hold GPS/GO this long to unwind back to 开始.
    static let cancelHoldSeconds: TimeInterval = 1.5
    /// Release below this cancel-ring fill still counts as a GO tap (~0.18s).
    static let cancelHoldTapMaxProgress: Double = 0.12

    static var gpsRingDiameter: ChromeLength { startDiameter + gpsRingExtra }
    static var cancelRingDiameter: ChromeLength { gpsRingDiameter + cancelRingExtra }

    /// 0…1 fill for the cancel ring while the finger stays down.
    static func cancelHoldProgress(
        elapsed: TimeInterval,
        duration: TimeInterval = cancelHoldSeconds
    ) -> Double {
        guard duration > 0 else { return 1 }
        return max(0, min(1, elapsed / duration))
    }

    /// True when a release should still fire GO instead of abandoning a cancel hold.
    static func isCancelHoldTap(progress: Double) -> Bool {
        progress < cancelHoldTapMaxProgress
    }

    /// Gap from the bottom edge of Start to the top edge of the glass pill.
    /// An earlier draft used 8; the map needs the extra air.
    static let gapAboveTabBar: ChromeLength = 16
    /// Gap from the bottom of the route-search field to the top of the keyboard.
    static let searchAboveKeyboardGap: ChromeLength = 12

    static let toolDiameter: ChromeLength = 44
    static let toolGap: ChromeLength = 8
    static let toolLeading: ChromeLength = 16
    static let toolCount = 4
    /// Start-map locate. Latitude/longitude delta for a street-level “normal” zoom.
    static let userLocateSpanDegrees: ChromeLength = 0.008
    /// Keep a pinch/zoom only inside this band; continent-scale cameras reset to `userLocateSpanDegrees`.
    static let userSpanPreserveMinDegrees: ChromeLength = 0.0004
    static let userSpanPreserveMaxDegrees: ChromeLength = 0.2

    /// Whether locating / first frame should replace the current camera span.
    /// Continent-scale and tiny spans reset; a normal street/neighborhood span is kept
    /// unless `forceDefault` (first open or the locate button).
    static func shouldResetUserSpan(
        latitudeDelta: Double,
        longitudeDelta: Double,
        forceDefault: Bool
    ) -> Bool {
        if forceDefault { return true }
        let minimum = Double(userSpanPreserveMinDegrees)
        let maximum = Double(userSpanPreserveMaxDegrees)
        let latitudeOK = latitudeDelta > minimum && latitudeDelta < maximum
        let longitudeOK = longitudeDelta > minimum && longitudeDelta < maximum
        return !(latitudeOK && longitudeOK)
    }
    /// Visible width of the collapsed grip. Half of a 32pt capsule sits off the screen edge.
    static let collapsedRailWidth: ChromeLength = 16
    /// Full capsule width before the screen edge clips half of it.
    static var collapsedRailCapsuleWidth: ChromeLength { collapsedRailWidth * 2 }
    /// Shared collapsed-grip height. Matches the reference handle, about 72pt.
    static let collapsedRailHeight: ChromeLength = 72
    static let collapsedRailDotDiameter: ChromeLength = 3
    /// Gap between the three grip dots.
    static let collapsedRailDotSpacing: ChromeLength = 5
    /// Tappable strip wider than the drawn grip so it stays easy to hit.
    static let collapsedRailHitWidth: ChromeLength = 28
    /// User finger-scroll past this offset collapses the left tools into the rail.
    static let collapseScrollThreshold: ChromeLength = 8

    /// Horizontal center for `.position` when the left tools are collapsed.
    static var collapsedRailCenterX: ChromeLength { collapsedRailHitWidth / 2 }

    /// `SkyGlassTabBar` pads 2pt above and below a 44pt item. Dynamic Type can
    /// grow the item; the start button then uses the measured pill top.
    static let tabBarVerticalPadding: ChromeLength = 2
    static let tabBarItemMinHeight: ChromeLength = 44
    /// Padding under the pill inside the home safe-area inset.
    static let tabBarBottomPadding: ChromeLength = 4

    static var tabBarPillHeight: ChromeLength {
        tabBarItemMinHeight + tabBarVerticalPadding * 2
    }

    static var toolColumnHeight: ChromeLength {
        ChromeLength(toolCount) * toolDiameter + ChromeLength(toolCount - 1) * toolGap
    }

    /// Screen-height fraction for the top edge of the first left-tool button.
    /// Use the 35% line from the top.
    static let toolColumnTopFraction: ChromeLength = 0.35

    /// Top edge of the first left-tool button on a screen of `screenHeight`.
    /// On an 852pt phone this is 298.2; a 200pt four-button column then runs to 498.2.
    static func toolColumnOriginY(screenHeight: ChromeLength) -> ChromeLength {
        max(0, screenHeight * toolColumnTopFraction)
    }

    /// Height of a left-tool column. `extraHeight` covers chrome above the first button.
    static func leftToolColumnHeight(
        toolCount: Int,
        extraHeight: ChromeLength = 0
    ) -> ChromeLength {
        guard toolCount > 0 else { return extraHeight }
        let tools = ChromeLength(toolCount)
        return tools * toolDiameter + (tools - 1) * toolGap + extraHeight
    }

    /// Top of the left-tool column. The first button prefers the 35% line, then
    /// stays below `minimumTop` and above `bottomLimit`.
    /// `leadingChromeHeight` shifts the column up so that first button stays put.
    static func leftToolColumnTop(
        screenHeight: ChromeLength,
        columnHeight: ChromeLength,
        leadingChromeHeight: ChromeLength = 0,
        minimumTop: ChromeLength = 0,
        bottomLimit: ChromeLength? = nil,
        clearance: ChromeLength = 8
    ) -> ChromeLength {
        let ideal = toolColumnOriginY(screenHeight: screenHeight) - leadingChromeHeight
        var top = max(minimumTop, ideal)
        if let bottomLimit {
            top = max(minimumTop, min(top, bottomLimit - columnHeight - clearance))
        }
        return top
    }

    /// Horizontal midline of the left tool column.
    static func toolColumnMidY(screenHeight: ChromeLength) -> ChromeLength {
        toolColumnOriginY(screenHeight: screenHeight) + toolColumnHeight / 2
    }

    /// Center of the top「类型」tool while docked in the left column.
    static func typeToolHomeCenter(screenHeight: ChromeLength) -> (x: ChromeLength, y: ChromeLength) {
        (
            toolLeading + toolDiameter / 2,
            toolColumnOriginY(screenHeight: screenHeight) + toolDiameter / 2
        )
    }

    /// Records-page filter tool while docked. Top edge shares the 35% line with
    /// the training column’s first button.
    static func filterToolHomeCenter(screenHeight: ChromeLength) -> (x: ChromeLength, y: ChromeLength) {
        (
            toolLeading + toolDiameter / 2,
            toolColumnOriginY(screenHeight: screenHeight) + toolDiameter / 2
        )
    }

    /// Screen center — where「类型」lands before the roulette opens.
    static func typeToolScreenCenter(
        screenWidth: ChromeLength,
        screenHeight: ChromeLength
    ) -> (x: ChromeLength, y: ChromeLength) {
        (screenWidth / 2, screenHeight / 2)
    }

    /// `progress` 0 = docked in the tool column, 1 = screen center.
    static func typeToolPosition(
        progress: ChromeLength,
        screenWidth: ChromeLength,
        screenHeight: ChromeLength
    ) -> (x: ChromeLength, y: ChromeLength) {
        let t = max(0, min(1, progress))
        let home = typeToolHomeCenter(screenHeight: screenHeight)
        let center = typeToolScreenCenter(screenWidth: screenWidth, screenHeight: screenHeight)
        return (
            home.x + (center.x - home.x) * t,
            home.y + (center.y - home.y) * t
        )
    }

    /// Records filter flight: docked on the 35% line → screen center.
    static func filterToolPosition(
        progress: ChromeLength,
        screenWidth: ChromeLength,
        screenHeight: ChromeLength
    ) -> (x: ChromeLength, y: ChromeLength) {
        let t = max(0, min(1, progress))
        let home = filterToolHomeCenter(screenHeight: screenHeight)
        let center = typeToolScreenCenter(screenWidth: screenWidth, screenHeight: screenHeight)
        return (
            home.x + (center.x - home.x) * t,
            home.y + (center.y - home.y) * t
        )
    }

    /// Route-list search chrome. Docked: search (first button) top sits on the
    /// shared 35% line. Searching: the search row’s bottom sits 12pt above
    /// `keyboardTop`, measured in the same space as `screenHeight`.
    /// Without a keyboard frame, it rests 12pt above the view’s bottom edge.
    static func routeSearchChromeTop(
        searchExpanded: Bool,
        screenHeight: ChromeLength,
        keyboardTop: ChromeLength?
    ) -> ChromeLength {
        guard searchExpanded else {
            return toolColumnOriginY(screenHeight: screenHeight)
        }
        let bottomEdge = keyboardTop ?? screenHeight
        return bottomEdge - searchAboveKeyboardGap - toolDiameter
    }

    /// Hide companions → fly type to center → open roulette.
    static let rouletteOpenCompanionFade: ChromeLength = 0.22
    static let rouletteOpenFly: ChromeLength = 0.42
    /// Close roulette → fly type home → restore companions.
    static let rouletteCloseFade: ChromeLength = 0.18
    static let rouletteCloseFly: ChromeLength = 0.42

    struct Tool: Equatable {
        var symbol: String
        var label: String
    }

    /// Top to bottom. Labels are the accessibility labels; the buttons draw no captions.
    static let tools: [Tool] = [
        Tool(symbol: "figure.run", label: "类型"),
        Tool(symbol: "point.topleft.down.to.point.bottomright.curvepath", label: "路线"),
        Tool(symbol: "person.2", label: "组队"),
        Tool(symbol: "location.fill", label: "定位"),
    ]

    static var typeTool: Tool { tools[0] }
    static var companionTools: [Tool] { Array(tools.dropFirst()) }

    /// Bottom padding that puts Start 16pt above the pill.
    /// `mapMaxY` and `tabBarMinY` share one coordinate space (global).
    /// Returns nil when the pill frame is not a believable clearance, so the
    /// caller can use `fallbackStartBottomPadding` instead.
    static func startBottomPadding(mapMaxY: ChromeLength, tabBarMinY: ChromeLength) -> ChromeLength? {
        let clearance = mapMaxY - tabBarMinY
        guard clearance > 20, clearance < 400 else { return nil }
        return clearance + gapAboveTabBar
    }

    /// Used until the pill's frame is measured.
    /// `safeAreaBottom` on this map is the device inset. It does not include the
    /// custom glass pill, which is why `safeAreaBottom + 10` slides under the bar.
    static func fallbackStartBottomPadding(safeAreaBottom: ChromeLength) -> ChromeLength {
        safeAreaBottom + tabBarBottomPadding + tabBarPillHeight + gapAboveTabBar
    }
}
