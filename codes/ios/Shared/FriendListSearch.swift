import Foundation

/// Filters the community list by public uid and display name.
/// Empty query keeps the incoming order. Matching follows `RouteListSearch`:
/// case-insensitive substring, then in-order characters when that misses.
enum FriendListSearch {
    struct Person: Equatable {
        var userId: String
        var uid: String
        var displayName: String
    }

    static func apply(_ query: String, to people: [Person]) -> [Person] {
        let trimmed = query.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return people }
        return people.filter { matches(uid: $0.uid, displayName: $0.displayName, query: trimmed) }
    }

    static func matches(uid: String, displayName: String, query: String) -> Bool {
        let needle = normalize(query)
        guard !needle.isEmpty else { return true }
        return field(uid, contains: needle) || field(displayName, contains: needle)
    }

    private static func field(_ value: String, contains needle: String) -> Bool {
        let haystack = normalize(value)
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
