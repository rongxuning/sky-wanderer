import Foundation

/// Filters and ranks the routes library. Empty query keeps the full ordered list.
enum RouteListSearch {
    /// Favorites first (newest favorite on top), then the rest by import time newest first.
    static func ordered(_ routes: [SavedRoute]) -> [SavedRoute] {
        routes.sorted(by: listOrder)
    }

    static func apply(_ query: String, to routes: [SavedRoute]) -> [SavedRoute] {
        let trimmed = query.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return routes }
        return routes.filter { matches($0.name, query: trimmed) }
    }

    static func listOrder(_ lhs: SavedRoute, _ rhs: SavedRoute) -> Bool {
        switch (lhs.favoritedAt, rhs.favoritedAt) {
        case let (left?, right?):
            if left != right { return left > right }
            return importOrder(lhs, rhs)
        case (_?, nil):
            return true
        case (nil, _?):
            return false
        case (nil, nil):
            return importOrder(lhs, rhs)
        }
    }

    private static func importOrder(_ lhs: SavedRoute, _ rhs: SavedRoute) -> Bool {
        (lhs.importedAt ?? .distantPast) > (rhs.importedAt ?? .distantPast)
    }

    /// Case- and diacritic-insensitive. Prefer substring; otherwise require the
    /// query characters to appear in order (simple fuzzy).
    static func matches(_ name: String, query: String) -> Bool {
        let haystack = normalize(name)
        let needle = normalize(query)
        guard !needle.isEmpty else { return true }
        if haystack.localizedStandardContains(needle) { return true }
        return subsequence(haystack, contains: needle)
    }

    private static func normalize(_ text: String) -> String {
        text
            .folding(options: [.diacriticInsensitive, .caseInsensitive], locale: .current)
            .trimmingCharacters(in: .whitespacesAndNewlines)
    }

    private static func subsequence(_ haystack: String, contains needle: String) -> Bool {
        var index = haystack.startIndex
        for character in needle {
            guard let found = haystack[index...].firstIndex(of: character) else {
                return false
            }
            index = haystack.index(after: found)
        }
        return true
    }
}
