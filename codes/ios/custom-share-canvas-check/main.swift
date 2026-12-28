import Foundation

// swiftc -swift-version 5 codes/ios/Shared/DetailShareLayout.swift \
//   codes/ios/Shared/DetailCustomShareCanvas.swift \
//   codes/ios/Shared/DetailCustomShareTrack.swift \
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

let tall = DetailCustomShareCanvas.size(photoWidth: 1000, photoHeight: 20_000, width: 390)
near(tall.height, DetailCustomShareCanvas.maxCanvasEdge, "a long screenshot caps the export long edge")
check(tall.width < 390, "capping a long screenshot shrinks width with height so the photo still fits")
near(tall.width / tall.height, 1000 / 20_000, "a capped canvas keeps the photo aspect")
near(
    DetailCustomShareCanvas.overlayScale(canvasWidth: 390),
    1,
    "a normal export keeps overlay size"
)
near(
    DetailCustomShareCanvas.overlayScale(canvasWidth: tall.width),
    tall.width / 390,
    "a capped export shrinks overlays with the plate"
)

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

let packCanvas = DetailCustomShareSize(width: 390, height: 520)
let chipSize = DetailCustomShareSize(width: 76, height: 52)
let sixSizes = Array(repeating: chipSize, count: 6)

func chipRect(_ center: DetailCustomSharePoint, size: DetailCustomShareSize, canvas: DetailCustomShareSize) -> DetailCustomShareRect {
    DetailCustomShareRect(
        x: center.x * canvas.width - size.width / 2,
        y: center.y * canvas.height - size.height / 2,
        width: size.width,
        height: size.height
    )
}

func overlaps(_ a: DetailCustomShareRect, _ b: DetailCustomShareRect) -> Bool {
    a.x < b.x + b.width && a.x + a.width > b.x && a.y < b.y + b.height && a.y + a.height > b.y
}

func assertNoOverlap(_ centers: [DetailCustomSharePoint], _ message: String) {
    let rects = centers.map { chipRect($0, size: chipSize, canvas: packCanvas) }
    for i in rects.indices {
        for j in rects.indices where j > i {
            check(!overlaps(rects[i], rects[j]), message)
        }
        check(rects[i].x >= -0.001 && rects[i].y >= -0.001, "\(message): chip stays on canvas")
        check(
            rects[i].x + rects[i].width <= packCanvas.width + 0.001
                && rects[i].y + rects[i].height <= packCanvas.height + 0.001,
            "\(message): chip stays on canvas"
        )
    }
}

let horizontal = DetailCustomSharePlacement.defaultNormalizedCenters(
    count: 3,
    layout: .horizontal,
    canvas: packCanvas,
    sizes: Array(repeating: chipSize, count: 3)
)
check(horizontal.count == 3, "horizontal placement returns one center per metric")
near(horizontal[0].y, horizontal[1].y, "three horizontal chips sit on the same row")
near(horizontal[1].y, horizontal[2].y, "three horizontal chips sit on the same row")
check(horizontal[0].x < horizontal[1].x && horizontal[1].x < horizontal[2].x, "horizontal chips run left to right")
assertNoOverlap(horizontal, "three horizontal chips do not overlap")

let sixHorizontal = DetailCustomSharePlacement.defaultNormalizedCenters(
    count: 6,
    layout: .horizontal,
    canvas: packCanvas,
    sizes: sixSizes
)
check(sixHorizontal.count == 6, "six horizontal chips still get a center each")
assertNoOverlap(sixHorizontal, "six horizontal chips wrap instead of overlapping")

let vertical = DetailCustomSharePlacement.defaultNormalizedCenters(
    count: 3,
    layout: .vertical,
    canvas: packCanvas,
    sizes: Array(repeating: chipSize, count: 3)
)
check(vertical.count == 3, "vertical placement returns one center per metric")
near(vertical[0].x, vertical[1].x, "three vertical chips share one column")
near(vertical[1].x, vertical[2].x, "three vertical chips share one column")
check(vertical[0].y < vertical[1].y && vertical[1].y < vertical[2].y, "vertical chips run top to bottom")
assertNoOverlap(vertical, "three vertical chips do not overlap")

let sixVertical = DetailCustomSharePlacement.defaultNormalizedCenters(
    count: 6,
    layout: .vertical,
    canvas: packCanvas,
    sizes: sixSizes
)
assertNoOverlap(sixVertical, "six vertical chips stay readable on a portrait canvas")

let shortCanvas = DetailCustomShareSize(width: 390, height: 220)
let sixOnShort = DetailCustomSharePlacement.defaultNormalizedCenters(
    count: 6,
    layout: .vertical,
    canvas: shortCanvas,
    sizes: sixSizes
)
let shortRects = sixOnShort.map { chipRect($0, size: chipSize, canvas: shortCanvas) }
for i in shortRects.indices {
    for j in shortRects.indices where j > i {
        check(!overlaps(shortRects[i], shortRects[j]), "six vertical chips wrap on a short landscape canvas")
    }
}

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

let wideChip = DetailCustomShareSize(width: 80, height: 30)
let edgePeer = DetailCustomShareSnap.Item(
    center: DetailCustomSharePoint(x: 28, y: 90),
    size: DetailCustomShareSize(width: 40, height: 30)
)
let edgeSnap = DetailCustomShareSnap.snap(
    proposedCenter: DetailCustomSharePoint(x: 30, y: 90),
    movingSize: wideChip,
    others: [edgePeer],
    canvas: canvas
)
near(edgeSnap.center.x, 40, "a wide chip near the edge is clamped fully onto the canvas")
check(edgeSnap.verticalGuide == nil, "a clamp that breaks the snap drops the vertical guide")
near(edgeSnap.center.y, 90, "the unclamped axis still snaps to the peer row")
near(edgeSnap.horizontalGuide ?? -1, 90, "the row guide stays when the chip still shares that row")

let leftEdge = DetailCustomShareSnap.snap(
    proposedCenter: DetailCustomSharePoint(x: 24, y: 150),
    movingSize: chip,
    others: [],
    canvas: canvas
)
near(leftEdge.center.x, 20, "dragging near the left canvas edge snaps the chip to that edge")
near(leftEdge.verticalGuide ?? -1, 0, "the left-edge guide sits on the canvas edge")

let rightEdge = DetailCustomShareSnap.snap(
    proposedCenter: DetailCustomSharePoint(x: 176, y: 150),
    movingSize: chip,
    others: [],
    canvas: canvas
)
near(rightEdge.center.x, 180, "dragging near the right canvas edge snaps the chip to that edge")
near(rightEdge.verticalGuide ?? -1, 200, "the right-edge guide sits on the canvas edge")

let topEdge = DetailCustomShareSnap.snap(
    proposedCenter: DetailCustomSharePoint(x: 40, y: 18),
    movingSize: chip,
    others: [],
    canvas: canvas
)
near(topEdge.center.y, 15, "dragging near the top canvas edge snaps the chip to that edge")
near(topEdge.horizontalGuide ?? -1, 0, "the top-edge guide sits on the canvas edge")

let bottomEdge = DetailCustomShareSnap.snap(
    proposedCenter: DetailCustomSharePoint(x: 40, y: 282),
    movingSize: chip,
    others: [],
    canvas: canvas
)
near(bottomEdge.center.y, 285, "dragging near the bottom canvas edge snaps the chip to that edge")
near(bottomEdge.horizontalGuide ?? -1, 300, "the bottom-edge guide sits on the canvas edge")

let wideMover = DetailCustomShareSize(width: 60, height: 30)
let leftPeer = DetailCustomShareSnap.snap(
    proposedCenter: DetailCustomSharePoint(x: 88, y: 160),
    movingSize: wideMover,
    others: [other],
    canvas: canvas
)
near(leftPeer.center.x, 90, "dragging near another chip snaps the left edges together")
near(leftPeer.verticalGuide ?? -1, 60, "the left-edge guide sits on the other chip’s left edge")

let offered = DetailCustomShareMetricKind.available(
    distanceMeters: 16_690,
    paceSecPerKm: 733,
    trainingDuration: 12_224,
    energyKilocalories: 980,
    climbMeters: 120,
    heartRate: 148,
    paceText: "12'13\"",
    heartRateText: "148",
    weatherCode: 2,
    temperatureCelsius: 18.7,
    windSpeedKmh: 14
)
check(
    offered == [.distance, .pace, .time, .energy, .climb, .heartRate, .weather, .temperature, .wind],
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
    DetailCustomShareMetricKind.available(
        distanceMeters: 0,
        paceSecPerKm: 0,
        trainingDuration: 0,
        energyKilocalories: 0,
        climbMeters: 0,
        heartRate: 0,
        paceText: "—",
        heartRateText: "—",
        weatherCode: 0,
        temperatureCelsius: 0,
        windSpeedKmh: 0
    ) == [.weather, .temperature, .wind],
    "clear sky, zero celsius, and calm wind are real readings"
)
check(
    DetailCustomShareMetricKind.energy.chipTitle == "消耗",
    "the energy chip uses 消耗"
)

let projected = DetailCustomShareTrackPath.projected(
    latitudes: [31.2, 31.21, 31.205],
    longitudes: [121.5, 121.5, 121.51],
    width: 120,
    height: 120,
    inset: 8
)
check(projected.count == 3, "a three-point track projects one spot per fix")
check(
    projected.allSatisfy { $0.x >= 8 - 0.001 && $0.x <= 112 + 0.001 && $0.y >= 8 - 0.001 && $0.y <= 112 + 0.001 },
    "projected track stays inside the sticker inset"
)
near(
    DetailCustomShareSticker.mapSize(
        canvas: DetailCustomShareSize(width: 390, height: 520)
    ).width,
    390 * 0.42,
    "the map sticker is 42% of the canvas width"
)
near(
    DetailCustomShareSticker.mapSize(
        canvas: DetailCustomShareSize(width: 390, height: 120)
    ).width,
    120,
    "a wide short canvas shrinks the map sticker to the canvas height"
)
let cappedTall = DetailCustomShareCanvas.size(photoWidth: 1000, photoHeight: 20_000, width: 390)
near(
    DetailCustomShareSticker.mapSize(canvas: cappedTall).width / cappedTall.width,
    0.42,
    "a capped long screenshot keeps the map sticker’s share of the canvas"
)
let referenceTall = DetailCustomShareSize(
    width: 390,
    height: 390 / (1000 / 20_000)
)
near(
    DetailCustomShareSticker.mapRenderSide(canvas: cappedTall),
    DetailCustomShareSticker.mapSize(canvas: referenceTall).width,
    "a capped export still paints the map at the 390pt reference side"
)
near(
    DetailCustomShareSticker.scaledTrackLineWidth(canvasWidth: cappedTall.width)
        / DetailCustomShareSticker.trackSize(canvas: cappedTall).width,
    DetailCustomShareSticker.trackLineWidth
        / DetailCustomShareSticker.trackSize(canvas: referenceTall).width,
    "a capped export keeps the track stroke’s share of the sticker"
)
near(
    DetailCustomShareSticker.scaledTrackInset(canvasWidth: cappedTall.width)
        / DetailCustomShareSticker.trackSize(canvas: cappedTall).width,
    DetailCustomShareSticker.trackInset
        / DetailCustomShareSticker.trackSize(canvas: referenceTall).width,
    "a capped export keeps the track inset’s share of the sticker"
)
near(
    DetailCustomShareSticker.mapRenderSide(
        canvas: DetailCustomShareSize(width: 350, height: 350 / (1000 / 20_000))
    ),
    DetailCustomShareSticker.mapRenderSide(canvas: cappedTall),
    "preview and capped export paint the map at the same reference side"
)
check(
    DetailCustomShareTrackPath.projected(
        latitudes: [31.2],
        longitudes: [121.5],
        width: 120,
        height: 120,
        inset: 8
    ).isEmpty,
    "a single fix does not draw a track"
)

let occupiedDefault = chipRect(horizontal[1], size: chipSize, canvas: packCanvas)
let vacant = DetailCustomSharePlacement.vacantNormalizedCenter(
    chipSize: chipSize,
    occupied: [occupiedDefault],
    canvas: packCanvas,
    preferred: horizontal[1]
)
let vacantRect = chipRect(vacant, size: chipSize, canvas: packCanvas)
check(!overlaps(vacantRect, occupiedDefault), "a late chip does not cover an occupied default slot")
check(
    vacantRect.x >= -0.001 && vacantRect.y >= -0.001
        && vacantRect.x + vacantRect.width <= packCanvas.width + 0.001
        && vacantRect.y + vacantRect.height <= packCanvas.height + 0.001,
    "a late chip stays on canvas"
)
let preferredCenter = DetailCustomSharePoint(
    x: horizontal[1].x * packCanvas.width,
    y: horizontal[1].y * packCanvas.height
)
let vacantCenter = DetailCustomSharePoint(
    x: vacant.x * packCanvas.width,
    y: vacant.y * packCanvas.height
)
let nearbyLimit = chipSize.width + chipSize.height
check(
    hypot(vacantCenter.x - preferredCenter.x, vacantCenter.y - preferredCenter.y) <= nearbyLimit,
    "a late chip stays near its preferred slot instead of jumping to a free corner"
)
let freePreferred = DetailCustomSharePlacement.vacantNormalizedCenter(
    chipSize: chipSize,
    occupied: [occupiedDefault],
    canvas: packCanvas,
    preferred: horizontal[0]
)
near(freePreferred.x, horizontal[0].x, "a free preferred slot stays put")
near(freePreferred.y, horizontal[0].y, "a free preferred slot stays put")

let tightCanvas = DetailCustomShareSize(width: 240, height: 240)
let tightChip = DetailCustomShareSize(width: 40, height: 30)
let hole = DetailCustomShareRect(x: 84, y: 93, width: 72, height: 54)
let blocked = [
    DetailCustomShareRect(x: 0, y: 0, width: 240, height: 93),
    DetailCustomShareRect(x: 0, y: 147, width: 240, height: 93),
    DetailCustomShareRect(x: 0, y: 93, width: 84, height: 54),
    DetailCustomShareRect(x: 156, y: 93, width: 84, height: 54),
]
let foundHole = DetailCustomSharePlacement.vacantNormalizedCenter(
    chipSize: tightChip,
    occupied: blocked,
    canvas: tightCanvas,
    preferred: DetailCustomSharePoint(x: 0.2, y: 0.2)
)
let foundRect = chipRect(foundHole, size: tightChip, canvas: tightCanvas)
check(
    foundRect.x >= hole.x - 0.001
        && foundRect.y >= hole.y - 0.001
        && foundRect.x + foundRect.width <= hole.x + hole.width + 0.001
        && foundRect.y + foundRect.height <= hole.y + hole.height + 0.001,
    "vacant search finds a free slot between coarse samples, got \(foundRect.x),\(foundRect.y)"
)
check(blocked.allSatisfy { !overlaps(foundRect, $0) }, "the found slot does not cover occupied space")

if failures.isEmpty {
    print("custom-share-canvas-check: ok")
} else {
    fputs("custom-share-canvas-check failed:\n", stderr)
    for failure in failures {
        fputs("- \(failure)\n", stderr)
    }
    exit(1)
}
