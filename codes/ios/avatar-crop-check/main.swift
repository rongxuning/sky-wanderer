import Foundation

// swiftc -swift-version 5 \
//   codes/ios/Shared/AvatarCrop.swift \
//   codes/ios/avatar-crop-check/main.swift \
//   -o /tmp/avatar-crop-check && /tmp/avatar-crop-check

var failures: [String] = []

func check(_ condition: @autoclosure () -> Bool, _ message: String) {
    if !condition() { failures.append(message) }
}

func near(_ actual: AvatarCropLength, _ expected: AvatarCropLength, _ message: String) {
    let delta = abs(Double(actual) - Double(expected))
    check(delta < 0.001, "\(message): \(actual) !~ \(expected)")
}

let viewport = AvatarCrop.Size(width: 300, height: 300)

// Landscape: cover uses height.
let landscape = AvatarCrop.Size(width: 2000, height: 1000)
near(AvatarCrop.coverBaseScale(imageSize: landscape, viewport: viewport), 0.3, "landscape cover")

let landscapeIdle = AvatarCrop.clamped(
    scale: 1,
    offset: .init(x: 0, y: 0),
    imageSize: landscape,
    viewport: viewport
)
near(landscapeIdle.scale, 1, "landscape idle scale")
near(landscapeIdle.offset.x, 0, "landscape idle offset x")
near(landscapeIdle.offset.y, 0, "landscape idle offset y")

let landscapeCrop = AvatarCrop.cropRectInImage(
    scale: 1,
    offset: .init(x: 0, y: 0),
    imageSize: landscape,
    viewport: viewport
)
near(landscapeCrop.x, 500, "landscape crop x")
near(landscapeCrop.y, 0, "landscape crop y")
near(landscapeCrop.width, 1000, "landscape crop width")
near(landscapeCrop.height, 1000, "landscape crop height")

let landscapeLeft = AvatarCrop.clamped(
    scale: 1,
    offset: .init(x: 999, y: 40),
    imageSize: landscape,
    viewport: viewport
)
near(landscapeLeft.offset.x, 150, "landscape max pan x")
near(landscapeLeft.offset.y, 0, "landscape no vertical slack")
let landscapeLeftCrop = AvatarCrop.cropRectInImage(
    scale: landscapeLeft.scale,
    offset: landscapeLeft.offset,
    imageSize: landscape,
    viewport: viewport
)
near(landscapeLeftCrop.x, 0, "landscape pan left crop x")

let landscapeRight = AvatarCrop.clamped(
    scale: 1,
    offset: .init(x: -999, y: 0),
    imageSize: landscape,
    viewport: viewport
)
near(landscapeRight.offset.x, -150, "landscape min pan x")
let landscapeRightCrop = AvatarCrop.cropRectInImage(
    scale: landscapeRight.scale,
    offset: landscapeRight.offset,
    imageSize: landscape,
    viewport: viewport
)
near(landscapeRightCrop.x, 1000, "landscape pan right crop x")

// Portrait: cover uses width.
let portrait = AvatarCrop.Size(width: 1000, height: 2000)
near(AvatarCrop.coverBaseScale(imageSize: portrait, viewport: viewport), 0.3, "portrait cover")
let portraitCrop = AvatarCrop.cropRectInImage(
    scale: 1,
    offset: .init(x: 0, y: 0),
    imageSize: portrait,
    viewport: viewport
)
near(portraitCrop.x, 0, "portrait crop x")
near(portraitCrop.y, 500, "portrait crop y")
near(portraitCrop.width, 1000, "portrait crop side")

// Square already covers 1:1 at unit scale.
let square = AvatarCrop.Size(width: 300, height: 300)
near(AvatarCrop.coverBaseScale(imageSize: square, viewport: viewport), 1, "square cover")

// Scale floor / ceiling.
let under = AvatarCrop.clamped(
    scale: 0.2,
    offset: .init(x: 0, y: 0),
    imageSize: landscape,
    viewport: viewport
)
near(under.scale, AvatarCrop.minScale, "scale floor")
let over = AvatarCrop.clamped(
    scale: 99,
    offset: .init(x: 0, y: 0),
    imageSize: landscape,
    viewport: viewport
)
near(over.scale, AvatarCrop.maxScale, "scale ceiling")

// Zoomed-in pan room grows with scale.
let zoomed = AvatarCrop.clamped(
    scale: 2,
    offset: .init(x: 10_000, y: 10_000),
    imageSize: landscape,
    viewport: viewport
)
near(zoomed.scale, 2, "zoom scale")
// display = 2000*0.3*2 × 1000*0.3*2 = 1200 × 600; maxX = 450, maxY = 150
near(zoomed.offset.x, 450, "zoomed max x")
near(zoomed.offset.y, 150, "zoomed max y")
let zoomedCrop = AvatarCrop.cropRectInImage(
    scale: zoomed.scale,
    offset: zoomed.offset,
    imageSize: landscape,
    viewport: viewport
)
near(zoomedCrop.width, 500, "zoomed crop side")
near(zoomedCrop.height, 500, "zoomed crop square")
near(zoomedCrop.x, 0, "zoomed crop left edge")
near(zoomedCrop.y, 0, "zoomed crop top edge")

check(AvatarCrop.minScale == 1, "minScale is cover")
check(AvatarCrop.maxScale >= 4, "maxScale room")

if failures.isEmpty {
    print("ok")
} else {
    for failure in failures {
        fputs("FAIL \(failure)\n", stderr)
    }
    exit(1)
}
