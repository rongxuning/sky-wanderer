import Foundation

// swiftc -swift-version 5 codes/ios/Shared/DetailShareLayout.swift \
//   codes/ios/Shared/DetailCustomShareCanvas.swift \
//   codes/ios/custom-share-canvas-check/main.swift \
//   -o /tmp/custom-share-canvas-check && /tmp/custom-share-canvas-check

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

near(
    DetailCustomShareCanvas.aspect(photoWidth: 3000, photoHeight: 4000),
    0.75,
    "a 3:4 photo keeps its own aspect"
)
near(
    DetailCustomShareCanvas.aspect(photoWidth: 0, photoHeight: 100),
    DetailCustomShareCanvas.fallbackAspect,
    "a missing photo size falls back to 0.8"
)

let portrait = DetailCustomShareCanvas.size(photoWidth: 3000, photoHeight: 4000, width: 390)
near(portrait.width, 390, "export width stays 390")
near(portrait.height, 520, "a 3:4 photo exports at 390×520, not a cropped 4:5 plate")

let landscape = DetailCustomShareCanvas.size(photoWidth: 4000, photoHeight: 3000, width: 390)
near(landscape.height, 292.5, "a 4:3 photo exports shorter than it is wide")

let matched = DetailCustomShareCanvas.fitRect(
    imageWidth: 3000,
    imageHeight: 4000,
    canvasWidth: 390,
    canvasHeight: 520
)
near(matched.x, 0, "matching aspects start at the canvas origin")
near(matched.y, 0, "matching aspects start at the canvas origin")
near(matched.width, 390, "matching aspects fill the canvas width")
near(matched.height, 520, "matching aspects fill the canvas height")

let letterbox = DetailCustomShareCanvas.fitRect(
    imageWidth: 3000,
    imageHeight: 4000,
    canvasWidth: 390,
    canvasHeight: 390 / 0.8
)
near(letterbox.width, 365.625, "a 3:4 photo on a 4:5 plate shrinks to keep both side edges")
near(letterbox.height, 487.5, "a 3:4 photo on a 4:5 plate keeps the full height")
near(letterbox.x, 12.1875, "the fitted photo is centered horizontally")
check(letterbox.y == 0, "the fitted photo is not cropped at the top or bottom")
check(
    letterbox.width <= 390 && letterbox.height <= 487.5,
    "fit never draws past the canvas"
)

let origin = DetailCustomShareCanvas.overlayOrigin(
    center: DetailCustomSharePoint(x: 10, y: 10),
    overlay: DetailCustomShareSize(width: 40, height: 30),
    canvas: DetailCustomShareSize(width: 200, height: 200)
)
near(origin.x, 0, "a chip near the corner stays inside the canvas")
near(origin.y, 0, "a chip near the corner stays inside the canvas")

let horizontal = DetailCustomSharePlacement.defaultNormalizedCenters(count: 3, layout: .horizontal)
check(horizontal.count == 3, "horizontal placement returns one center per metric")
near(horizontal[0].y, 0.82, "horizontal chips sit on the same row")
near(horizontal[1].y, 0.82, "horizontal chips sit on the same row")
near(horizontal[2].y, 0.82, "horizontal chips sit on the same row")
check(horizontal[0].x < horizontal[1].x && horizontal[1].x < horizontal[2].x, "horizontal chips run left to right")

let vertical = DetailCustomSharePlacement.defaultNormalizedCenters(count: 3, layout: .vertical)
check(vertical.count == 3, "vertical placement returns one center per metric")
near(vertical[0].x, 0.82, "vertical chips share one column")
near(vertical[2].x, 0.82, "vertical chips share one column")
check(vertical[0].y < vertical[1].y && vertical[1].y < vertical[2].y, "vertical chips run top to bottom")

let canvas = DetailCustomShareSize(width: 200, height: 300)
let chip = DetailCustomShareSize(width: 40, height: 30)
let other = DetailCustomShareSnap.Item(
    center: DetailCustomSharePoint(x: 80, y: 90),
    size: chip
)

let snapCenter = DetailCustomShareSnap.snap(
    proposedCenter: DetailCustomSharePoint(x: 104, y: 180),
    movingSize: chip,
    others: [],
    canvas: canvas
)
near(snapCenter.center.x, 100, "dragging near the photo midline snaps to horizontal center")
near(snapCenter.verticalGuide ?? -1, 100, "the vertical guide sits on the photo midline")
check(snapCenter.horizontalGuide == nil, "a y far from the midline does not snap")
near(snapCenter.center.y, 180, "an unsnapped y stays at the drag position")

let snapPeer = DetailCustomShareSnap.snap(
    proposedCenter: DetailCustomSharePoint(x: 84, y: 94),
    movingSize: chip,
    others: [other],
    canvas: canvas
)
near(snapPeer.center.x, 80, "dragging near another chip snaps to the same column")
near(snapPeer.center.y, 90, "dragging near another chip snaps to the same row")
near(snapPeer.verticalGuide ?? -1, 80, "column snap draws a vertical guide")
near(snapPeer.horizontalGuide ?? -1, 90, "row snap draws a horizontal guide")

let free = DetailCustomShareSnap.snap(
    proposedCenter: DetailCustomSharePoint(x: 40, y: 50),
    movingSize: chip,
    others: [other],
    canvas: canvas
)
near(free.center.x, 40, "a drag outside the threshold stays where the finger left it")
near(free.center.y, 50, "a drag outside the threshold stays where the finger left it")
check(free.verticalGuide == nil && free.horizontalGuide == nil, "no guide appears without a snap")

let offered = DetailCustomShareMetricKind.available(
    distanceMeters: 16_690,
    paceSecPerKm: 733,
    trainingDuration: 12_224,
    energyKilocalories: 980,
    climbMeters: 120,
    heartRate: 148,
    paceText: "12'13\"",
    heartRateText: "148"
)
check(
    offered == [.distance, .pace, .time, .energy, .climb, .heartRate],
    "a full record offers every named metric"
)

let sparse = DetailCustomShareMetricKind.available(
    distanceMeters: 0,
    paceSecPerKm: 0,
    trainingDuration: 1800,
    energyKilocalories: 0,
    climbMeters: 0,
    heartRate: 0,
    paceText: "—",
    heartRateText: "—"
)
check(sparse == [.time], "missing readings are not offered")
check(
    DetailCustomShareMetricKind.energy.chipTitle == "消耗",
    "the energy chip uses 消耗"
)

if failures.isEmpty {
    print("custom-share-canvas-check: ok")
} else {
    fputs("custom-share-canvas-check failed:\n", stderr)
    for failure in failures {
        fputs("- \(failure)\n", stderr)
    }
    exit(1)
}
