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
near(DetailShareLayout.weatherBlockMaxHeight, 68, "three-reading weather chip fits in 68pt")

near(DetailShareLayout.summaryTopLift(hasWeather: false), 36, "no weather: only the avatar lift")
near(
    DetailShareLayout.summaryTopLift(hasWeather: true),
    68 + 8 + 36,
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
    68 + 8 + 36 + 24,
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

if failures.isEmpty {
    print("detail-share-layout-check: ok")
} else {
    fputs("detail-share-layout-check failed:\n", stderr)
    for failure in failures {
        fputs("- \(failure)\n", stderr)
    }
    exit(1)
}
