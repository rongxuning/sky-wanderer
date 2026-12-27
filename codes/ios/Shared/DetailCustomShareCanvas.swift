import Foundation

/// Horizontal or vertical restack for custom-share metrics.
/// Free placement is the default after the editor opens; choosing a layout
/// only restacks the metrics that are currently selected.
enum DetailCustomShareLayout: String, CaseIterable, Identifiable {
    case horizontal
    case vertical

    var id: Self { self }

    var title: String {
        switch self {
        case .horizontal: return "水平"
        case .vertical: return "垂直"
        }
    }
}

/// Point in canvas space. Shared so the Linux check can compile without UIKit.
struct DetailCustomSharePoint: Equatable {
    var x: DetailShareLength
    var y: DetailShareLength
}

struct DetailCustomShareSize: Equatable {
    var width: DetailShareLength
    var height: DetailShareLength
}

struct DetailCustomShareRect: Equatable {
    var x: DetailShareLength
    var y: DetailShareLength
    var width: DetailShareLength
    var height: DetailShareLength
}

/// Canvas that matches the source photo, so preview and export show every edge.
enum DetailCustomShareCanvas {
    /// Fallback width : height when the photo has no usable size.
    static let fallbackAspect: DetailShareLength = 0.8
    static let exportWidth: DetailShareLength = 390

    /// Width divided by height. Invalid sizes fall back to `fallbackAspect`.
    static func aspect(photoWidth: DetailShareLength, photoHeight: DetailShareLength) -> DetailShareLength {
        guard photoWidth > 1, photoHeight > 1 else { return fallbackAspect }
        return photoWidth / photoHeight
    }

    /// Export plate: `width` wide, height from the photo aspect.
    static func size(
        photoWidth: DetailShareLength,
        photoHeight: DetailShareLength,
        width: DetailShareLength = exportWidth
    ) -> DetailCustomShareSize {
        let canvasWidth = max(width, 1)
        let ratio = aspect(photoWidth: photoWidth, photoHeight: photoHeight)
        return DetailCustomShareSize(width: canvasWidth, height: canvasWidth / ratio)
    }

    /// Largest rect that keeps the whole image inside `canvas`, centered.
    /// Matching aspects fill the canvas. A mismatch letterboxes; nothing is cropped.
    static func fitRect(
        imageWidth: DetailShareLength,
        imageHeight: DetailShareLength,
        canvasWidth: DetailShareLength,
        canvasHeight: DetailShareLength
    ) -> DetailCustomShareRect {
        guard imageWidth > 1, imageHeight > 1, canvasWidth > 1, canvasHeight > 1 else {
            return DetailCustomShareRect(x: 0, y: 0, width: canvasWidth, height: canvasHeight)
        }
        let scale = min(canvasWidth / imageWidth, canvasHeight / imageHeight)
        let width = imageWidth * scale
        let height = imageHeight * scale
        return DetailCustomShareRect(
            x: (canvasWidth - width) / 2,
            y: (canvasHeight - height) / 2,
            width: width,
            height: height
        )
    }

    /// Top-left of a chip whose center is `center`, kept fully inside the canvas.
    static func overlayOrigin(
        center: DetailCustomSharePoint,
        overlay: DetailCustomShareSize,
        canvas: DetailCustomShareSize
    ) -> DetailCustomSharePoint {
        var origin = DetailCustomSharePoint(
            x: center.x - overlay.width / 2,
            y: center.y - overlay.height / 2
        )
        origin.x = min(max(0, origin.x), max(0, canvas.width - overlay.width))
        origin.y = min(max(0, origin.y), max(0, canvas.height - overlay.height))
        return origin
    }
}

/// Default chip centers as fractions of the canvas (0…1).
enum DetailCustomSharePlacement {
    static func defaultNormalizedCenters(
        count: Int,
        layout: DetailCustomShareLayout
    ) -> [DetailCustomSharePoint] {
        guard count > 0 else { return [] }
        switch layout {
        case .horizontal:
            let y: DetailShareLength = 0.82
            if count == 1 { return [DetailCustomSharePoint(x: 0.5, y: y)] }
            let inset: DetailShareLength = 0.16
            return (0..<count).map { index in
                let t = DetailShareLength(index) / DetailShareLength(count - 1)
                return DetailCustomSharePoint(x: inset + t * (1 - 2 * inset), y: y)
            }
        case .vertical:
            let x: DetailShareLength = 0.82
            if count == 1 { return [DetailCustomSharePoint(x: x, y: 0.62)] }
            let top: DetailShareLength = 0.36
            let bottom: DetailShareLength = 0.78
            return (0..<count).map { index in
                let t = DetailShareLength(index) / DetailShareLength(count - 1)
                return DetailCustomSharePoint(x: x, y: top + t * (bottom - top))
            }
        }
    }
}

/// Snap a dragged chip to photo midlines and to other chips’ centers.
enum DetailCustomShareSnap {
    static let threshold: DetailShareLength = 10

    struct Item: Equatable {
        var center: DetailCustomSharePoint
        var size: DetailCustomShareSize
    }

    struct Result: Equatable {
        var center: DetailCustomSharePoint
        /// Canvas x of a vertical guide, when the chip snapped on x.
        var verticalGuide: DetailShareLength?
        /// Canvas y of a horizontal guide, when the chip snapped on y.
        var horizontalGuide: DetailShareLength?
    }

    static func snap(
        proposedCenter: DetailCustomSharePoint,
        movingSize: DetailCustomShareSize,
        others: [Item],
        canvas: DetailCustomShareSize,
        threshold: DetailShareLength = threshold
    ) -> Result {
        let verticalTargets = [canvas.width / 2] + others.map(\.center.x)
        let horizontalTargets = [canvas.height / 2] + others.map(\.center.y)
        let snappedX = nearest(proposedCenter.x, targets: verticalTargets, threshold: threshold)
        let snappedY = nearest(proposedCenter.y, targets: horizontalTargets, threshold: threshold)
        let origin = DetailCustomShareCanvas.overlayOrigin(
            center: DetailCustomSharePoint(
                x: snappedX.value,
                y: snappedY.value
            ),
            overlay: movingSize,
            canvas: canvas
        )
        let center = DetailCustomSharePoint(
            x: origin.x + movingSize.width / 2,
            y: origin.y + movingSize.height / 2
        )
        return Result(
            center: center,
            verticalGuide: snappedX.guide,
            horizontalGuide: snappedY.guide
        )
    }

    private static func nearest(
        _ value: DetailShareLength,
        targets: [DetailShareLength],
        threshold: DetailShareLength
    ) -> (value: DetailShareLength, guide: DetailShareLength?) {
        var best: DetailShareLength?
        var bestDelta = threshold
        for target in targets {
            let delta = abs(value - target)
            if delta <= bestDelta {
                bestDelta = delta
                best = target
            }
        }
        if let best {
            return (best, best)
        }
        return (value, nil)
    }
}

/// Metrics the custom share editor can offer for one record.
enum DetailCustomShareMetricKind: String, CaseIterable, Identifiable {
    case distance
    case pace
    case time
    case energy
    case climb
    case heartRate

    var id: String { rawValue }

    /// Chip label in the 数据 row.
    var chipTitle: String {
        switch self {
        case .distance: return "距离"
        case .pace: return "配速"
        case .time: return "时间"
        case .energy: return "消耗"
        case .climb: return "爬升"
        case .heartRate: return "心率"
        }
    }

    /// Caption burned under the value on the photo.
    var overlayUnit: String {
        switch self {
        case .distance: return "公里"
        case .pace: return "配速"
        case .time: return "时间"
        case .energy: return "千卡"
        case .climb: return "米"
        case .heartRate: return "次/分"
        }
    }

    /// Kinds this record can show. A missing reading is left out.
    static func available(
        distanceMeters: Double,
        paceSecPerKm: Double,
        trainingDuration: TimeInterval,
        energyKilocalories: Double,
        climbMeters: Double,
        heartRate: Double,
        paceText: String,
        heartRateText: String
    ) -> [DetailCustomShareMetricKind] {
        allCases.filter { kind in
            switch kind {
            case .distance:
                return distanceMeters > 1
            case .pace:
                return paceSecPerKm > 0 && paceText != "—"
            case .time:
                return trainingDuration > 0
            case .energy:
                return energyKilocalories > 0
            case .climb:
                return climbMeters > 0
            case .heartRate:
                return heartRate > 0 && heartRateText != "—"
            }
        }
    }
}
