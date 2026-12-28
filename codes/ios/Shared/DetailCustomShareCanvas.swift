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
    /// Longest export edge in points. Keeps a tall screenshot inside the share bitmap budget.
    static let maxCanvasEdge: DetailShareLength = 4096

    /// Width divided by height. Invalid sizes fall back to `fallbackAspect`.
    static func aspect(photoWidth: DetailShareLength, photoHeight: DetailShareLength) -> DetailShareLength {
        guard photoWidth > 1, photoHeight > 1 else { return fallbackAspect }
        return photoWidth / photoHeight
    }

    /// Export plate: `width` wide, height from the photo aspect.
    /// A very tall or wide photo shrinks as a whole so the long edge stays inside `maxCanvasEdge`.
    /// The full photo still fits; nothing is cropped.
    static func size(
        photoWidth: DetailShareLength,
        photoHeight: DetailShareLength,
        width: DetailShareLength = exportWidth
    ) -> DetailCustomShareSize {
        let canvasWidth = max(width, 1)
        let ratio = aspect(photoWidth: photoWidth, photoHeight: photoHeight)
        var canvasHeight = canvasWidth / ratio
        var fittedWidth = canvasWidth
        let longEdge = max(fittedWidth, canvasHeight)
        if longEdge > maxCanvasEdge {
            let scale = maxCanvasEdge / longEdge
            fittedWidth *= scale
            canvasHeight *= scale
        }
        return DetailCustomShareSize(width: fittedWidth, height: canvasHeight)
    }

    /// Overlay size on the export plate relative to the 390pt reference canvas.
    /// A capped long screenshot shrinks the plate, so chips and stickers shrink with it.
    static func overlayScale(
        canvasWidth: DetailShareLength,
        referenceWidth: DetailShareLength = exportWidth
    ) -> DetailShareLength {
        guard canvasWidth > 1, referenceWidth > 1 else { return 1 }
        return canvasWidth / referenceWidth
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
    static let gap: DetailShareLength = 8
    static let margin: DetailShareLength = 16
    /// Used before the editor has measured each chip.
    static let estimatedChip = DetailCustomShareSize(width: 76, height: 52)

    static func defaultNormalizedCenters(
        count: Int,
        layout: DetailCustomShareLayout,
        canvas: DetailCustomShareSize = DetailCustomShareSize(width: 390, height: 520),
        sizes: [DetailCustomShareSize] = []
    ) -> [DetailCustomSharePoint] {
        guard count > 0 else { return [] }
        let chipSizes = (0..<count).map { index in
            index < sizes.count && sizes[index].width > 1 && sizes[index].height > 1
                ? sizes[index]
                : estimatedChip
        }
        switch layout {
        case .horizontal:
            return packHorizontal(sizes: chipSizes, canvas: canvas)
        case .vertical:
            return packVertical(sizes: chipSizes, canvas: canvas)
        }
    }

    private static func packHorizontal(
        sizes: [DetailCustomShareSize],
        canvas: DetailCustomShareSize
    ) -> [DetailCustomSharePoint] {
        let limit = max(canvas.width - margin * 2, 1)
        var rows: [[Int]] = []
        var current: [Int] = []
        var rowWidth: DetailShareLength = 0
        for index in sizes.indices {
            let next = current.isEmpty ? sizes[index].width : rowWidth + gap + sizes[index].width
            if !current.isEmpty, next > limit {
                rows.append(current)
                current = [index]
                rowWidth = sizes[index].width
            } else {
                current.append(index)
                rowWidth = next
            }
        }
        if !current.isEmpty { rows.append(current) }

        var centers = Array(repeating: DetailCustomSharePoint(x: 0.5, y: 0.82), count: sizes.count)
        var rowBottom = canvas.height - margin
        for row in rows.reversed() {
            let rowHeight = row.map { sizes[$0].height }.max() ?? estimatedChip.height
            let totalWidth = row.reduce(DetailShareLength(0)) { $0 + sizes[$1].width }
                + gap * DetailShareLength(max(row.count - 1, 0))
            var x = max(margin, (canvas.width - totalWidth) / 2)
            let centerY = rowBottom - rowHeight / 2
            for index in row {
                centers[index] = normalized(
                    DetailCustomSharePoint(x: x + sizes[index].width / 2, y: centerY),
                    canvas: canvas
                )
                x += sizes[index].width + gap
            }
            rowBottom -= rowHeight + gap
        }
        return centers
    }

    private static func packVertical(
        sizes: [DetailCustomShareSize],
        canvas: DetailCustomShareSize
    ) -> [DetailCustomSharePoint] {
        let limit = max(canvas.height - margin * 2, 1)
        var columns: [[Int]] = []
        var current: [Int] = []
        var columnHeight: DetailShareLength = 0
        for index in sizes.indices {
            let next = current.isEmpty ? sizes[index].height : columnHeight + gap + sizes[index].height
            if !current.isEmpty, next > limit {
                columns.append(current)
                current = [index]
                columnHeight = sizes[index].height
            } else {
                current.append(index)
                columnHeight = next
            }
        }
        if !current.isEmpty { columns.append(current) }

        var centers = Array(repeating: DetailCustomSharePoint(x: 0.82, y: 0.62), count: sizes.count)
        var columnRight = canvas.width - margin
        for column in columns {
            let columnWidth = column.map { sizes[$0].width }.max() ?? estimatedChip.width
            let totalHeight = column.reduce(DetailShareLength(0)) { $0 + sizes[$1].height }
                + gap * DetailShareLength(max(column.count - 1, 0))
            var y = max(margin, (canvas.height - totalHeight) / 2)
            let centerX = columnRight - columnWidth / 2
            for index in column {
                centers[index] = normalized(
                    DetailCustomSharePoint(x: centerX, y: y + sizes[index].height / 2),
                    canvas: canvas
                )
                y += sizes[index].height + gap
            }
            columnRight -= columnWidth + gap
        }
        return centers
    }

    /// Place a chip near `preferred` without covering occupied rects.
    static func vacantNormalizedCenter(
        chipSize: DetailCustomShareSize,
        occupied: [DetailCustomShareRect],
        canvas: DetailCustomShareSize,
        preferred: DetailCustomSharePoint
    ) -> DetailCustomSharePoint {
        let size = chipSize.width > 1 && chipSize.height > 1 ? chipSize : estimatedChip
        let start = DetailCustomSharePoint(
            x: preferred.x * canvas.width,
            y: preferred.y * canvas.height
        )
        if let free = firstFreeCenter(from: start, size: size, occupied: occupied, canvas: canvas) {
            return normalized(free, canvas: canvas)
        }
        return preferred
    }

    private static func firstFreeCenter(
        from preferred: DetailCustomSharePoint,
        size: DetailCustomShareSize,
        occupied: [DetailCustomShareRect],
        canvas: DetailCustomShareSize
    ) -> DetailCustomSharePoint? {
        let stepX = size.width + gap
        let stepY = size.height + gap
        var candidates = [preferred]
        for step in 1...16 {
            let deltaX = stepX * DetailShareLength(step)
            let deltaY = stepY * DetailShareLength(step)
            candidates.append(DetailCustomSharePoint(x: preferred.x, y: preferred.y - deltaY))
            candidates.append(DetailCustomSharePoint(x: preferred.x, y: preferred.y + deltaY))
            candidates.append(DetailCustomSharePoint(x: preferred.x - deltaX, y: preferred.y))
            candidates.append(DetailCustomSharePoint(x: preferred.x + deltaX, y: preferred.y))
        }
        var y = margin + size.height / 2
        while y <= canvas.height - margin - size.height / 2 + 0.001 {
            var x = margin + size.width / 2
            while x <= canvas.width - margin - size.width / 2 + 0.001 {
                candidates.append(DetailCustomSharePoint(x: x, y: y))
                x += stepX
            }
            y += stepY
        }
        for candidate in candidates {
            let origin = DetailCustomShareCanvas.overlayOrigin(
                center: candidate,
                overlay: size,
                canvas: canvas
            )
            let rect = DetailCustomShareRect(
                x: origin.x,
                y: origin.y,
                width: size.width,
                height: size.height
            )
            if occupied.allSatisfy({ !rectsOverlap(rect, $0, gap: gap) }) {
                return DetailCustomSharePoint(
                    x: origin.x + size.width / 2,
                    y: origin.y + size.height / 2
                )
            }
        }
        return nil
    }

    private static func rectsOverlap(
        _ a: DetailCustomShareRect,
        _ b: DetailCustomShareRect,
        gap: DetailShareLength
    ) -> Bool {
        a.x < b.x + b.width + gap
            && a.x + a.width + gap > b.x
            && a.y < b.y + b.height + gap
            && a.y + a.height + gap > b.y
    }

    private static func normalized(
        _ point: DetailCustomSharePoint,
        canvas: DetailCustomShareSize
    ) -> DetailCustomSharePoint {
        DetailCustomSharePoint(
            x: point.x / max(canvas.width, 1),
            y: point.y / max(canvas.height, 1)
        )
    }
}

/// Snap a dragged chip to photo midlines, canvas edges, and other chips’
/// centers and edges.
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

    private enum AxisHold: Equatable {
        case center
        case minEdge
        case maxEdge
    }

    private struct AxisTarget {
        var center: DetailShareLength
        var guide: DetailShareLength
        var hold: AxisHold
    }

    static func snap(
        proposedCenter: DetailCustomSharePoint,
        movingSize: DetailCustomShareSize,
        others: [Item],
        canvas: DetailCustomShareSize,
        threshold: DetailShareLength = threshold
    ) -> Result {
        let snappedX = nearest(
            proposedCenter.x,
            targets: verticalTargets(movingSize: movingSize, others: others, canvas: canvas),
            threshold: threshold
        )
        let snappedY = nearest(
            proposedCenter.y,
            targets: horizontalTargets(movingSize: movingSize, others: others, canvas: canvas),
            threshold: threshold
        )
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
        let heldX = holds(
            center: center.x,
            size: movingSize.width,
            guide: snappedX.guide,
            hold: snappedX.hold
        )
        let heldY = holds(
            center: center.y,
            size: movingSize.height,
            guide: snappedY.guide,
            hold: snappedY.hold
        )
        return Result(
            center: center,
            verticalGuide: heldX ? snappedX.guide : nil,
            horizontalGuide: heldY ? snappedY.guide : nil
        )
    }

    private static func verticalTargets(
        movingSize: DetailCustomShareSize,
        others: [Item],
        canvas: DetailCustomShareSize
    ) -> [AxisTarget] {
        var targets = [
            AxisTarget(center: canvas.width / 2, guide: canvas.width / 2, hold: .center),
            AxisTarget(center: movingSize.width / 2, guide: 0, hold: .minEdge),
            AxisTarget(center: canvas.width - movingSize.width / 2, guide: canvas.width, hold: .maxEdge),
        ]
        for other in others {
            targets.append(AxisTarget(center: other.center.x, guide: other.center.x, hold: .center))
            let left = other.center.x - other.size.width / 2
            let right = other.center.x + other.size.width / 2
            targets.append(AxisTarget(center: left + movingSize.width / 2, guide: left, hold: .minEdge))
            targets.append(AxisTarget(center: right - movingSize.width / 2, guide: right, hold: .maxEdge))
        }
        return targets
    }

    private static func horizontalTargets(
        movingSize: DetailCustomShareSize,
        others: [Item],
        canvas: DetailCustomShareSize
    ) -> [AxisTarget] {
        var targets = [
            AxisTarget(center: canvas.height / 2, guide: canvas.height / 2, hold: .center),
            AxisTarget(center: movingSize.height / 2, guide: 0, hold: .minEdge),
            AxisTarget(center: canvas.height - movingSize.height / 2, guide: canvas.height, hold: .maxEdge),
        ]
        for other in others {
            targets.append(AxisTarget(center: other.center.y, guide: other.center.y, hold: .center))
            let top = other.center.y - other.size.height / 2
            let bottom = other.center.y + other.size.height / 2
            targets.append(AxisTarget(center: top + movingSize.height / 2, guide: top, hold: .minEdge))
            targets.append(AxisTarget(center: bottom - movingSize.height / 2, guide: bottom, hold: .maxEdge))
        }
        return targets
    }

    private static func nearest(
        _ value: DetailShareLength,
        targets: [AxisTarget],
        threshold: DetailShareLength
    ) -> (value: DetailShareLength, guide: DetailShareLength?, hold: AxisHold?) {
        var best: AxisTarget?
        var bestDelta = threshold
        for target in targets {
            let delta = abs(value - target.center)
            if delta < bestDelta || (best == nil && delta <= bestDelta) {
                bestDelta = delta
                best = target
            }
        }
        if let best {
            return (best.center, best.guide, best.hold)
        }
        return (value, nil, nil)
    }

    private static func holds(
        center: DetailShareLength,
        size: DetailShareLength,
        guide: DetailShareLength?,
        hold: AxisHold?
    ) -> Bool {
        guard let guide, let hold else { return false }
        switch hold {
        case .center:
            return abs(center - guide) < 0.5
        case .minEdge:
            return abs((center - size / 2) - guide) < 0.5
        case .maxEdge:
            return abs((center + size / 2) - guide) < 0.5
        }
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
    case weather
    case temperature
    case wind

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
        case .weather: return "天气"
        case .temperature: return "气温"
        case .wind: return "风力"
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
        case .weather: return "天气"
        case .temperature: return "°C"
        case .wind: return "级"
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
        heartRateText: String,
        weatherCode: Int? = nil,
        temperatureCelsius: Double? = nil,
        windSpeedKmh: Double? = nil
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
            case .weather:
                return weatherCode != nil
            case .temperature:
                return temperatureCelsius?.isFinite == true
            case .wind:
                guard let windSpeedKmh else { return false }
                return windSpeedKmh.isFinite && windSpeedKmh >= 0
            }
        }
    }
}
