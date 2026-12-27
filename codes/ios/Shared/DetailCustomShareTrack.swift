import Foundation

/// Projects a workout track into a transparent sticker box.
/// Shared so the Linux check can compile without MapKit.
enum DetailCustomShareTrackPath {
    /// East/north meters fitted into `width` × `height`, y down, with `inset` padding.
    static func projected(
        latitudes: [Double],
        longitudes: [Double],
        width: DetailShareLength,
        height: DetailShareLength,
        inset: DetailShareLength
    ) -> [DetailCustomSharePoint] {
        guard latitudes.count >= 2, latitudes.count == longitudes.count, width > 1, height > 1 else {
            return []
        }
        let firstLat = latitudes[0]
        let firstLon = longitudes[0]
        var latitudeSum = 0.0
        for latitude in latitudes {
            latitudeSum += latitude
        }
        let midLatitude = latitudeSum / Double(latitudes.count)
        let cosLat = max(cos(midLatitude * .pi / 180), 0.2)
        var east: [DetailShareLength] = []
        var north: [DetailShareLength] = []
        east.reserveCapacity(latitudes.count)
        north.reserveCapacity(latitudes.count)
        var minX = DetailShareLength.greatestFiniteMagnitude
        var maxX = -DetailShareLength.greatestFiniteMagnitude
        var minY = DetailShareLength.greatestFiniteMagnitude
        var maxY = -DetailShareLength.greatestFiniteMagnitude
        for index in latitudes.indices {
            let easting = DetailShareLength((longitudes[index] - firstLon) * 111_320 * cosLat)
            let northing = DetailShareLength((latitudes[index] - firstLat) * 111_320)
            east.append(easting)
            north.append(northing)
            minX = min(minX, easting)
            maxX = max(maxX, easting)
            minY = min(minY, northing)
            maxY = max(maxY, northing)
        }
        let pad = max(inset, 0)
        let boxWidth = max(width - pad * 2, 1)
        let boxHeight = max(height - pad * 2, 1)
        let spanX = max(maxX - minX, 1)
        let spanY = max(maxY - minY, 1)
        let scale = min(boxWidth / spanX, boxHeight / spanY)
        let usedWidth = spanX * scale
        let usedHeight = spanY * scale
        let originX = pad + (boxWidth - usedWidth) / 2
        let originY = pad + (boxHeight - usedHeight) / 2
        return zip(east, north).map { easting, northing in
            DetailCustomSharePoint(
                x: originX + (easting - minX) * scale,
                y: originY + (maxY - northing) * scale
            )
        }
    }
}

/// Default sticker size and placement for the custom-share map and track.
enum DetailCustomShareSticker {
    static let mapSideFraction: DetailShareLength = 0.42
    static let trackSideFraction: DetailShareLength = 0.36
    static let minSide: DetailShareLength = 88
    static let defaultMapCenter = DetailCustomSharePoint(x: 0.28, y: 0.24)
    static let defaultTrackCenter = DetailCustomSharePoint(x: 0.72, y: 0.24)

    static func side(
        canvas: DetailCustomShareSize,
        fraction: DetailShareLength
    ) -> DetailShareLength {
        let scale = canvas.width / max(DetailCustomShareCanvas.exportWidth, 1)
        let proposed = max(minSide * scale, canvas.width * fraction)
        let limit = max(min(canvas.width, canvas.height), 1)
        return min(proposed, limit)
    }

    static func mapSize(canvas: DetailCustomShareSize) -> DetailCustomShareSize {
        let side = side(canvas: canvas, fraction: mapSideFraction)
        return DetailCustomShareSize(width: side, height: side)
    }

    static func trackSize(canvas: DetailCustomShareSize) -> DetailCustomShareSize {
        let side = side(canvas: canvas, fraction: trackSideFraction)
        return DetailCustomShareSize(width: side, height: side)
    }
}
