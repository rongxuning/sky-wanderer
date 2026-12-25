import Foundation

// swiftc -swift-version 5 codes/ios/sky-wanderer/StartMapChrome.swift \
//   codes/ios/start-map-chrome-check/main.swift \
//   -o /tmp/start-map-chrome-check && /tmp/start-map-chrome-check

var failures: [String] = []

func check(_ condition: @autoclosure () -> Bool, _ message: String) {
    if !condition() {
        failures.append(message)
    }
}

func near(_ actual: ChromeLength, _ expected: ChromeLength, _ message: String) {
    let delta = abs(Double(actual) - Double(expected))
    check(delta < 0.001, "\(message): \(actual) !~ \(expected)")
}

// MARK: - Left column, first button top on the 35% line

near(StartMapChrome.toolColumnHeight, 200, "four 44pt buttons and three 8pt gaps are 200pt")
near(StartMapChrome.toolColumnTopFraction, 0.35, "first button top is 35% of screen height")
near(StartMapChrome.toolColumnOriginY(screenHeight: 852), 852 * 0.35, "column top on an 852pt phone")
near(
    StartMapChrome.toolColumnOriginY(screenHeight: 852) + StartMapChrome.toolColumnHeight,
    852 * 0.35 + 200,
    "column bottom on an 852pt phone"
)
near(
    StartMapChrome.toolColumnMidY(screenHeight: 852),
    852 * 0.35 + 100,
    "tool column midline is origin + half of 200pt height"
)
near(StartMapChrome.toolLeading, 16, "column sits 16pt from the leading edge")
near(StartMapChrome.toolDiameter, 44, "each map button is a 44pt target")
near(StartMapChrome.toolGap, 8, "buttons are 8pt apart")
near(StartMapChrome.collapsedRailWidth, 16, "collapsed grip shows a 16pt strip on screen")
near(StartMapChrome.collapsedRailCapsuleWidth, 32, "collapsed grip is a 32pt capsule clipped by the screen edge")
near(StartMapChrome.collapsedRailHeight, 72, "collapsed grip is 72pt tall")
near(StartMapChrome.collapsedRailDotDiameter, 3, "collapsed grip dots are 3pt")
near(StartMapChrome.collapsedRailDotSpacing, 5, "collapsed grip dots are 5pt apart")
near(StartMapChrome.collapsedRailHitWidth, 28, "collapsed rail hit strip is wider than the drawn rail")
near(StartMapChrome.collapsedRailCenterX, 14, "collapsed rail centers on half the hit strip")
near(StartMapChrome.collapseScrollThreshold, 8, "tools collapse after 8pt of user scroll")
near(
    StartMapChrome.leftToolColumnHeight(toolCount: 2),
    44 * 2 + 8,
    "two left tools are 96pt tall"
)
near(
    StartMapChrome.leftToolColumnTop(screenHeight: 852, columnHeight: 96),
    852 * 0.35,
    "left tools prefer the shared 35% line"
)
near(
    StartMapChrome.leftToolColumnTop(
        screenHeight: 852,
        columnHeight: 200,
        minimumTop: 120,
        bottomLimit: 500
    ),
    292,
    "left tools lift above a bottom card and stay below the floor"
)
check(StartMapChrome.toolCount == 4, "one vertical column of four buttons")
near(StartMapChrome.userLocateSpanDegrees, 0.008, "locate restores a street-level span")
near(StartMapChrome.userSpanPreserveMinDegrees, 0.0004, "preserve band starts above a tiny delta")
near(StartMapChrome.userSpanPreserveMaxDegrees, 0.2, "preserve band stops before continent scale")
check(
    StartMapChrome.shouldResetUserSpan(latitudeDelta: 40, longitudeDelta: 40, forceDefault: false),
    "continent-scale first open resets to street level"
)
check(
    StartMapChrome.shouldResetUserSpan(latitudeDelta: 0.008, longitudeDelta: 0.008, forceDefault: false) == false,
    "a normal neighborhood span is kept while following"
)
check(
    StartMapChrome.shouldResetUserSpan(latitudeDelta: 0.008, longitudeDelta: 0.008, forceDefault: true),
    "locate / first frame always restores the default span"
)

check(
    StartMapChrome.tools.map(\.label) == ["类型", "路线", "组队", "定位"],
    "top to bottom: 类型, 路线, 组队, 定位"
)
check(
    StartMapChrome.tools.map(\.symbol) == [
        "figure.run",
        "point.topleft.down.to.point.bottomright.curvepath",
        "person.2",
        "location.fill",
    ],
    "symbols are run, path, two people, locate"
)
check(StartMapChrome.typeTool.label == "类型", "type tool is the first column item")
check(
    StartMapChrome.companionTools.map(\.label) == ["路线", "组队", "定位"],
    "companions are the three tools under 类型"
)

let home = StartMapChrome.typeToolHomeCenter(screenHeight: 852)
near(home.x, 16 + 22, "type tool home x is column center")
near(home.y, 852 * 0.35 + 22, "type tool home y is top button center on the 35% line")
let screenCenter = StartMapChrome.typeToolScreenCenter(screenWidth: 393, screenHeight: 852)
near(screenCenter.x, 196.5, "type tool screen center x")
near(screenCenter.y, 426, "type tool screen center y")
let midFlight = StartMapChrome.typeToolPosition(progress: 0.5, screenWidth: 393, screenHeight: 852)
near(midFlight.x, (home.x + screenCenter.x) / 2, "mid-flight x lerps home to center")
near(midFlight.y, (home.y + screenCenter.y) / 2, "mid-flight y lerps home to center")
let docked = StartMapChrome.typeToolPosition(progress: 0, screenWidth: 393, screenHeight: 852)
near(docked.x, home.x, "progress 0 stays at home x")
near(docked.y, home.y, "progress 0 stays at home y")
let arrived = StartMapChrome.typeToolPosition(progress: 1, screenWidth: 393, screenHeight: 852)
near(arrived.x, screenCenter.x, "progress 1 reaches screen center x")
near(arrived.y, screenCenter.y, "progress 1 reaches screen center y")

// Records filter: top edge on the shared 35% line (same as training first button).
let filterHome = StartMapChrome.filterToolHomeCenter(screenHeight: 852)
near(filterHome.x, 16 + 22, "filter tool home x matches the left column")
near(filterHome.y, 852 * 0.35 + 22, "filter tool center sits on the first-button 35% line")
near(
    filterHome.y,
    StartMapChrome.typeToolHomeCenter(screenHeight: 852).y,
    "filter tool home matches the training first-button center"
)
let filterDocked = StartMapChrome.filterToolPosition(progress: 0, screenWidth: 393, screenHeight: 852)
near(filterDocked.x, filterHome.x, "filter progress 0 stays at home x")
near(filterDocked.y, filterHome.y, "filter progress 0 stays at home y")
let filterArrived = StartMapChrome.filterToolPosition(progress: 1, screenWidth: 393, screenHeight: 852)
near(filterArrived.x, screenCenter.x, "filter progress 1 reaches screen center x")
near(filterArrived.y, screenCenter.y, "filter progress 1 reaches screen center y")

// Route search: docked on the 35% line; searching rides 12pt above the keyboard.
near(StartMapChrome.searchAboveKeyboardGap, 12, "search field clears the keyboard by 12pt")
near(
    StartMapChrome.routeSearchChromeTop(searchExpanded: false, screenHeight: 852, keyboardTop: nil),
    852 * 0.35,
    "docked search top sits on the shared 35% line"
)
near(
    StartMapChrome.routeSearchChromeTop(searchExpanded: true, screenHeight: 852, keyboardTop: 516),
    516 - 12 - 44,
    "searching top puts the field bottom 12pt above the keyboard top"
)
near(
    StartMapChrome.routeSearchChromeTop(searchExpanded: true, screenHeight: 852, keyboardTop: nil),
    852 - 12 - 44,
    "without a keyboard frame, searching rests 12pt above the view bottom"
)

// MARK: - Start button 16pt above the measured pill

near(StartMapChrome.startDiameter, 72, "Start is a 72pt circle")
near(StartMapChrome.gapAboveTabBar, 16, "the gap above the pill is 16pt")
check(StartMapChrome.gapAboveTabBar != 8, "the retired 8pt gap stays retired")

// iPhone with a 34pt home indicator. The pill is 48pt and sits on 4pt of padding
// above that indicator, so its top is 86pt from the physical bottom.
let screen: ChromeLength = 852
let homeInset: ChromeLength = 34
let pillTopFromBottom = homeInset + StartMapChrome.tabBarBottomPadding + StartMapChrome.tabBarPillHeight
near(StartMapChrome.tabBarPillHeight, 48, "default pill is 2 + 44 + 2")
near(pillTopFromBottom, 86, "default pill top is 86pt from the screen bottom")

let mapMaxY = screen
let tabBarMinY = screen - pillTopFromBottom
let padding = StartMapChrome.startBottomPadding(mapMaxY: mapMaxY, tabBarMinY: tabBarMinY)
near(padding ?? -1, pillTopFromBottom + 16, "measured padding clears the pill by 16pt")
near((padding ?? 0) - pillTopFromBottom, 16, "the gap itself is 16pt")
near(
    StartMapChrome.fallbackStartBottomPadding(safeAreaBottom: homeInset),
    padding ?? -1,
    "before the first measurement, the same 16pt gap still clears the pill"
)

// The TestFlight 60 bug: padding by the device inset plus 10 stops inside the pill.
let oldPadding = homeInset + 10
check(oldPadding < pillTopFromBottom, "safeAreaInsets.bottom + 10 leaves Start under the pill")

// A nonsense pill frame falls back instead of pinning Start to the screen edge.
check(
    StartMapChrome.startBottomPadding(mapMaxY: screen, tabBarMinY: 0) == nil,
    "a pill reported at the top of the screen is ignored"
)
check(
    StartMapChrome.startBottomPadding(mapMaxY: screen, tabBarMinY: screen) == nil,
    "a pill reported flush with the map bottom is ignored"
)

// MARK: - GPS/GO cancel hold ring

near(StartMapChrome.gpsRingExtra, 10, "green GPS ring is 10pt wider than the button")
near(StartMapChrome.cancelRingExtra, 10, "red cancel ring is 10pt wider than the green ring")
near(StartMapChrome.gpsRingDiameter, 82, "GPS ring diameter is 72 + 10")
near(StartMapChrome.cancelRingDiameter, 92, "cancel ring diameter is 82 + 10")
check(StartMapChrome.cancelHoldSeconds == 1.5, "cancel hold lasts one and a half seconds")
near(
    ChromeLength(StartMapChrome.cancelHoldProgress(elapsed: 0)),
    0,
    "cancel ring starts empty"
)
near(
    ChromeLength(StartMapChrome.cancelHoldProgress(elapsed: 0.75)),
    0.5,
    "cancel ring is half full at 0.75s"
)
near(
    ChromeLength(StartMapChrome.cancelHoldProgress(elapsed: 1.5)),
    1,
    "cancel ring closes at 1.5s"
)
near(
    ChromeLength(StartMapChrome.cancelHoldProgress(elapsed: 2)),
    1,
    "cancel progress clamps at 1"
)
near(
    ChromeLength(StartMapChrome.cancelHoldProgress(elapsed: -1)),
    0,
    "negative elapsed stays empty"
)
check(
    StartMapChrome.isCancelHoldTap(progress: 0.05),
    "a quick release still counts as a GO tap"
)
check(
    !StartMapChrome.isCancelHoldTap(progress: StartMapChrome.cancelHoldTapMaxProgress),
    "reaching the tap ceiling abandons cancel without starting"
)
check(
    !StartMapChrome.isCancelHoldTap(progress: 0.5),
    "a half-finished cancel hold is not a GO tap"
)

if failures.isEmpty {
    print("start-map-chrome-check: ok")
} else {
    for failure in failures {
        print("FAIL \(failure)")
    }
    exit(1)
}
