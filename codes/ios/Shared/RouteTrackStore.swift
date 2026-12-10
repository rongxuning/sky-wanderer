import Foundation

/// Full GPS track for one saved route, under Application Support `route-tracks/<id>.json`.
///
/// `phone.json` keeps a short polyline for list thumbnails. Detail, elevation, checkpoints,
/// and training reuse call `points(for:)` to read the full file.
enum RouteTrackStore {
    static let folder = "route-tracks"
    /// Max points kept inside `SavedRoute.points` for list cards and thumbnails.
    static let summaryLimit = 64

    private final class CachedPoints: NSObject {
        let value: [GeoPoint]
        init(_ value: [GeoPoint]) { self.value = value }
    }

    /// Detail / elevation / checkpoints may call `points(for:)` many times in one render.
    private static let cache = NSCache<NSString, CachedPoints>()

    static func filename(for routeID: String) -> String {
        "\(folder)/\(safeID(routeID)).json"
    }

    /// Writes the full track. Returns the relative filename, or nil if the write fails.
    @discardableResult
    static func save(_ points: [GeoPoint], routeID: String) -> String? {
        guard !points.isEmpty else { return nil }
        let name = filename(for: routeID)
        guard let url = try? url(forRelative: name) else { return nil }
        do {
            try FileManager.default.createDirectory(
                at: url.deletingLastPathComponent(),
                withIntermediateDirectories: true
            )
            let encoder = JSONEncoder()
            encoder.dateEncodingStrategy = .iso8601
            let data = try encoder.encode(points)
            try data.write(to: url, options: .atomic)
            cache.setObject(CachedPoints(points), forKey: name as NSString)
            return name
        } catch {
            return nil
        }
    }

    static func load(filename: String?) -> [GeoPoint]? {
        guard let filename, !filename.isEmpty else { return nil }
        if let hit = cache.object(forKey: filename as NSString) {
            return hit.value
        }
        guard let url = try? url(forRelative: filename) else { return nil }
        guard let data = try? Data(contentsOf: url) else { return nil }
        let decoder = JSONDecoder()
        decoder.dateDecodingStrategy = .iso8601
        guard let decoded = try? decoder.decode([GeoPoint].self, from: data) else { return nil }
        cache.setObject(CachedPoints(decoded), forKey: filename as NSString)
        return decoded
    }

    static func delete(filename: String?) {
        if let filename, !filename.isEmpty {
            cache.removeObject(forKey: filename as NSString)
        }
        guard let url = try? url(forRelative: filename) else { return }
        try? FileManager.default.removeItem(at: url)
    }

    static func delete(routeID: String) {
        delete(filename: filename(for: routeID))
    }

    /// Evenly samples so the list polyline stays small. Keeps endpoints.
    static func summarize(_ points: [GeoPoint], limit: Int = summaryLimit) -> [GeoPoint] {
        guard limit > 1, points.count > limit else { return points }
        let lastIndex = points.count - 1
        var result: [GeoPoint] = []
        result.reserveCapacity(limit)
        var seen = Set<Int>()
        for slot in 0..<limit {
            let index = Int((Double(slot) * Double(lastIndex) / Double(limit - 1)).rounded())
            if seen.insert(index).inserted {
                result.append(points[index])
            }
        }
        return result
    }

    /// Full track when a side file exists; otherwise the in-record polyline.
    static func points(for route: SavedRoute) -> [GeoPoint] {
        if let loaded = load(filename: route.trackFilename), !loaded.isEmpty {
            return loaded
        }
        return route.points
    }

    /// Moves a long in-record track into its side file and leaves a list summary.
    /// Writes cached distance / ascent from the full track for list cards.
    /// Returns true when the route changed.
    @discardableResult
    static func detach(_ route: inout SavedRoute) -> Bool {
        // Already externalized: do not reload the full file on every launch.
        if let filename = route.trackFilename, !filename.isEmpty {
            var changed = false
            if route.points.count > summaryLimit {
                route.points = summarize(route.points)
                changed = true
            }
            if route.pointCount <= 0 {
                if let loaded = load(filename: filename), !loaded.isEmpty {
                    route.pointCount = loaded.count
                    applyMetrics(&route, full: loaded)
                    changed = true
                } else if route.pointCount != route.points.count {
                    route.pointCount = route.points.count
                    applyMetrics(&route, full: route.points)
                    changed = true
                }
            } else if route.trackDistanceMeters <= 0, let loaded = load(filename: filename), !loaded.isEmpty {
                if applyMetrics(&route, full: loaded) {
                    changed = true
                }
            }
            if route.climbMethod == nil, let loaded = load(filename: filename), loaded.count >= 2 {
                if applyMetrics(&route, full: loaded) {
                    changed = true
                }
            }
            return changed
        }

        let full = route.points
        guard !full.isEmpty else {
            var changed = false
            if route.pointCount != 0 {
                route.pointCount = 0
                changed = true
            }
            if route.trackDistanceMeters != 0 || route.trackAscentMeters != 0 || route.climbMethod != nil {
                route.trackDistanceMeters = 0
                route.trackAscentMeters = 0
                route.climbMethod = nil
                changed = true
            }
            return changed
        }

        // Short tracks stay in phone.json; no side file needed.
        if full.count <= summaryLimit {
            var changed = false
            if route.pointCount != full.count {
                route.pointCount = full.count
                changed = true
            }
            let beforeDistance = route.trackDistanceMeters
            let beforeAscent = route.trackAscentMeters
            let beforeMethod = route.climbMethod
            applyMetrics(&route, full: full)
            if route.trackDistanceMeters != beforeDistance
                || route.trackAscentMeters != beforeAscent
                || route.climbMethod != beforeMethod {
                changed = true
            }
            return changed
        }

        guard let filename = save(full, routeID: route.id) else {
            // Keep the full polyline in phone.json when the side file cannot be written.
            var changed = false
            if route.pointCount != full.count {
                route.pointCount = full.count
                changed = true
            }
            let beforeDistance = route.trackDistanceMeters
            let beforeAscent = route.trackAscentMeters
            let beforeMethod = route.climbMethod
            applyMetrics(&route, full: full)
            if route.trackDistanceMeters != beforeDistance
                || route.trackAscentMeters != beforeAscent
                || route.climbMethod != beforeMethod {
                changed = true
            }
            return changed
        }

        let summary = summarize(full)
        var changed = false
        if route.trackFilename != filename {
            route.trackFilename = filename
            changed = true
        }
        if route.pointCount != full.count {
            route.pointCount = full.count
            changed = true
        }
        applyMetrics(&route, full: full)
        if route.points != summary {
            route.points = summary
            changed = true
        }
        return changed
    }

    /// Detaches every route that still embeds a long track. Returns whether any row changed.
    @discardableResult
    static func migrate(_ routes: inout [SavedRoute]) -> Bool {
        var changed = false
        for index in routes.indices {
            if detach(&routes[index]) {
                changed = true
            }
        }
        return changed
    }

    /// Writes list caches. Returns whether distance, ascent, or the climb method changed.
    /// A non-zero published total stays. A zero cache is filled, including after a preset
    /// replace clears it while an override is still present.
    @discardableResult
    private static func applyMetrics(_ route: inout SavedRoute, full: [GeoPoint]) -> Bool {
        let beforeDistance = route.trackDistanceMeters
        let beforeAscent = route.trackAscentMeters
        let beforeMethod = route.climbMethod
        if route.climbMethod == nil {
            route.climbMethod = RouteClimb.choose(along: full)
        }
        let method = route.climbMethod ?? .step
        if route.trackDistanceMeters <= 0 || route.factOverrides?.totals?.distanceMeters == nil {
            route.trackDistanceMeters = RouteStats.distance(full)
        }
        if route.trackAscentMeters <= 0 || route.factOverrides?.totals?.ascentMeters == nil {
            route.trackAscentMeters = RouteStats.ascent(full, method: method)
        }
        return route.trackDistanceMeters != beforeDistance
            || route.trackAscentMeters != beforeAscent
            || route.climbMethod != beforeMethod
    }

    private static func url(forRelative name: String?) throws -> URL {
        guard let name, !name.isEmpty else { throw CocoaError(.fileNoSuchFile) }
        let file = URL(fileURLWithPath: name).lastPathComponent
        guard file.hasSuffix(".json"), file != ".json", !file.contains("..") else {
            throw CocoaError(.fileReadInvalidFileName)
        }
        let stored = "\(folder)/\(file)"
        guard name == stored || name == file else { throw CocoaError(.fileReadInvalidFileName) }
        let directory = try AppFiles.directory().appendingPathComponent(folder, isDirectory: true)
        return directory.appendingPathComponent(file)
    }

    private static func safeID(_ routeID: String) -> String {
        let cleaned = String(routeID.map { character -> Character in
            if character.isLetter || character.isNumber || character == "-" { return character }
            return "-"
        })
        return cleaned.isEmpty ? "route" : cleaned
    }
}
