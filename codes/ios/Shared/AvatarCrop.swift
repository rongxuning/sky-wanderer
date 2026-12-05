import Foundation
#if canImport(CoreGraphics)
import CoreGraphics
typealias AvatarCropLength = CGFloat
#else
typealias AvatarCropLength = Double
#endif

/// Pan / zoom math for the Me avatar crop screen.
/// `scale` is relative to cover (1 = just fills the square viewport).
/// `offset` is in viewport coordinates, relative to the viewport center.
/// `codes/ios/avatar-crop-check` exercises the clamps without UIKit.
enum AvatarCrop {
    static let minScale: AvatarCropLength = 1
    static let maxScale: AvatarCropLength = 4

    struct Size: Equatable {
        var width: AvatarCropLength
        var height: AvatarCropLength
    }

    struct Point: Equatable {
        var x: AvatarCropLength
        var y: AvatarCropLength
    }

    struct Rect: Equatable {
        var x: AvatarCropLength
        var y: AvatarCropLength
        var width: AvatarCropLength
        var height: AvatarCropLength
    }

    struct Transform: Equatable {
        var scale: AvatarCropLength
        var offset: Point
    }

    /// Smallest scale that covers the viewport with the image (cover fit).
    static func coverBaseScale(imageSize: Size, viewport: Size) -> AvatarCropLength {
        guard imageSize.width > 0, imageSize.height > 0,
              viewport.width > 0, viewport.height > 0 else {
            return 1
        }
        return max(viewport.width / imageSize.width, viewport.height / imageSize.height)
    }

    /// Clamps `scale` into `[minScale, maxScale]` and keeps the image covering the viewport.
    static func clamped(
        scale: AvatarCropLength,
        offset: Point,
        imageSize: Size,
        viewport: Size
    ) -> Transform {
        let s = min(maxScale, max(minScale, scale))
        let effective = coverBaseScale(imageSize: imageSize, viewport: viewport) * s
        let displayW = imageSize.width * effective
        let displayH = imageSize.height * effective
        let maxX = max(0, (displayW - viewport.width) / 2)
        let maxY = max(0, (displayH - viewport.height) / 2)
        return Transform(
            scale: s,
            offset: Point(
                x: min(maxX, max(-maxX, offset.x)),
                y: min(maxY, max(-maxY, offset.y))
            )
        )
    }

    /// Square (or viewport-shaped) crop in image coordinates, after clamping.
    static func cropRectInImage(
        scale: AvatarCropLength,
        offset: Point,
        imageSize: Size,
        viewport: Size
    ) -> Rect {
        let t = clamped(scale: scale, offset: offset, imageSize: imageSize, viewport: viewport)
        let effective = coverBaseScale(imageSize: imageSize, viewport: viewport) * t.scale
        guard effective > 0 else {
            return Rect(x: 0, y: 0, width: 0, height: 0)
        }
        let displayW = imageSize.width * effective
        let displayH = imageSize.height * effective
        return Rect(
            x: (displayW / 2 - viewport.width / 2 - t.offset.x) / effective,
            y: (displayH / 2 - viewport.height / 2 - t.offset.y) / effective,
            width: viewport.width / effective,
            height: viewport.height / effective
        )
    }
}
