import Foundation

// swiftc -swift-version 5 codes/ios/Shared/DetailShareLayout.swift \
//   codes/ios/detail-share-layout-check/main.swift \
//   -o /tmp/detail-share-layout-check && /tmp/detail-share-layout-check

var failures: [String] = []

func check(_ condition: @autoclosure () -> Bool, _ message: String) {
    if !condition() {
        failures.append(message)
    }
}

func near(_ actual: DetailShareLength, _ expected: DetailShareLength, _ message: String) {
    let delta = abs(Double(actual) - Double(expected))
    check(delta < 0.001, "\(message): \(actual) !~ \(expected)")
}

near(DetailShareLayout.avatarDiameter, 72, "share avatar matches the on-screen 72pt hero")
near(DetailShareLayout.avatarLift, 36, "half the avatar sits above the card")
near(DetailShareLayout.weatherAboveAvatarGap, 8, "weather stack clears the avatar by 8pt")
near(DetailShareLayout.weatherRowHeight, 18, "share weather rows use an 18pt footnote box")
near(DetailShareLayout.weatherRowSpacing, 4, "weather rows are 4pt apart")
near(DetailShareLayout.weatherVerticalPadding, 12, "weather chip vertical padding is 12pt")
// 3×18 + 2×4 + 12 + 6 buffer = 80
near(DetailShareLayout.weatherBlockMaxHeight, 80, "three-reading weather chip reserve is 80pt")
check(
    DetailShareLayout.weatherBlockMaxHeight > 3 * 18 + 2 * 4 + 12,
    "reserve is taller than the bare three-row stack so the sheet radius still tucks"
)

near(DetailShareLayout.summaryTopLift(hasWeather: false), 36, "no weather: only the avatar lift")
near(
    DetailShareLayout.summaryTopLift(hasWeather: true),
    80 + 8 + 36,
    "with weather: chip + gap + avatar lift"
)

// Sheet radius matches SkyTheme.Radius.sheet (24). Overlap must exceed the old
// Radius.sheet-only value so the canvas gap above the card disappears.
let sheetRadius: DetailShareLength = 24
near(
    DetailShareLayout.mapAssembleOverlap(hasWeather: false, sheetRadius: sheetRadius),
    36 + 24,
    "no weather: avatar lift + sheet corner under the map"
)
near(
    DetailShareLayout.mapAssembleOverlap(hasWeather: true, sheetRadius: sheetRadius),
    80 + 8 + 36 + 24,
    "with weather: full chrome + sheet corner under the map"
)
check(
    DetailShareLayout.mapAssembleOverlap(hasWeather: false, sheetRadius: sheetRadius) > sheetRadius,
    "overlap must be larger than sheet radius alone (fixes the white gap)"
)
near(
    DetailShareLayout.mapAssembleOverlap(hasWeather: false, sheetRadius: 0),
    36,
    "zero sheet radius still covers the avatar lift"
)
near(
    DetailShareLayout.mapAssembleOverlap(hasWeather: false, sheetRadius: -4),
    36,
    "negative sheet radius clamps to the avatar lift"
)

// Assembling must keep the full layout overlap on a short plate. The old 45%
// cap would shrink 148pt to ~90pt on a 200pt summary and reopen the canvas gap.
let weatherOverlap = DetailShareLayout.mapAssembleOverlap(hasWeather: true, sheetRadius: sheetRadius)
near(weatherOverlap, 148, "weather overlap is 148pt with a 24pt sheet radius")
near(
    DetailShareLayout.clampedAssembleOverlap(
        requested: weatherOverlap,
        mapHeight: 600,
        summaryHeight: 200
    ),
    weatherOverlap,
    "short summary keeps the full weather overlap (no 45% cut)"
)
near(
    DetailShareLayout.clampedAssembleOverlap(
        requested: weatherOverlap,
        mapHeight: 100,
        summaryHeight: 200
    ),
    100,
    "overlap cannot exceed the map height"
)
near(
    DetailShareLayout.clampedAssembleOverlap(
        requested: weatherOverlap,
        mapHeight: 600,
        summaryHeight: 120
    ),
    120,
    "overlap cannot exceed the summary height"
)
near(
    DetailShareLayout.clampedAssembleOverlap(requested: -10, mapHeight: 600, summaryHeight: 200),
    0,
    "negative requested overlap clamps to zero"
)

// A normal full page stays at the phone's 3×. Dropping it to 1× is what made
// the saved photo soft. Only a page whose 3× long edge passes 16384px steps down.
near(DetailShareBitmap.renderScale(pointSize: 800, screenScale: 3), 3, "a short plate keeps 3x")
near(DetailShareBitmap.renderScale(pointSize: 3000, screenScale: 3), 3, "a 3000pt full share stays at 3x")
near(DetailShareBitmap.renderScale(pointSize: 5000, screenScale: 3), 3, "a 5000pt full share stays at 3x")
near(DetailShareBitmap.renderScale(pointSize: 6000, screenScale: 3), 2, "a 6000pt share steps down to 2x")
near(DetailShareBitmap.renderScale(pointSize: 10000, screenScale: 3), 1, "a 10000pt share uses 1x")
near(
    DetailShareBitmap.renderScale(pointSize: 20000, screenScale: 3),
    DetailShareLength(16384) / 20000,
    "an extreme share scales below 1x instead of going black"
)
let fullPage: DetailShareLength = 3600
let fullScale = DetailShareBitmap.renderScale(pointSize: fullPage, screenScale: 3)
check(fullPage * fullScale <= DetailShareBitmap.maxPixelLength, "full share pixels stay inside 16384")
near(fullScale, 3, "a typical full share stays at screen scale")

let slices = DetailShareBitmap.sliceHeights(contentHeight: 3000, maxSlice: 700)
check(slices.count == 5, "3000pt splits into five strips")
near(slices.reduce(0, +), 3000, "strips cover the full height")
check(slices.allSatisfy { $0 <= 700 }, "no strip is taller than the on-screen slice")
check(slices.dropLast().allSatisfy { abs(Double($0) - 700) < 0.001 }, "leading strips use the full slice")
near(slices.last ?? 0, 200, "the last strip is the remainder")
near(
    DetailShareBitmap.sliceHeights(contentHeight: 500, maxSlice: 700).first ?? 0,
    500,
    "a short plate is one strip"
)
let tail = DetailShareBitmap.sliceHeights(contentHeight: 718, maxSlice: 717)
check(tail.count == 1, "a 1pt tail stays on the previous strip")
near(tail.first ?? 0, 718, "the 1pt tail is included in the strip height")
let splitTail = DetailShareBitmap.sliceHeights(contentHeight: 1435, maxSlice: 717)
check(splitTail.count == 2, "a page just over two slices is two strips")
check(splitTail.allSatisfy { $0 > 1 }, "no strip is the 1pt tail capture would reject")
near(splitTail.reduce(0, +), 1435, "folded strips still cover the full height")
near(
    DetailShareBitmap.maxSlicePoints(screenHeight: 844, pixelScale: 3),
    floor(DetailShareLength(844) * 85 / 100),
    "a phone slice stays inside the screen"
)
near(
    DetailShareBitmap.maxSlicePoints(screenHeight: 844, pixelScale: 1, maxPixel: 100),
    100,
    "the slice also respects the pixel budget"
)

if failures.isEmpty {
    print("detail-share-layout-check: ok")
} else {
    fputs("detail-share-layout-check failed:\n", stderr)
    for failure in failures {
        fputs("- \(failure)\n", stderr)
    }
    exit(1)
}
