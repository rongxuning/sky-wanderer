import Foundation

// swiftc -swift-version 5 codes/ios/Shared/FriendListSearch.swift \
//   codes/ios/friend-list-search-check/main.swift \
//   -o /tmp/friend-list-search-check && /tmp/friend-list-search-check

var failures: [String] = []

func check(_ condition: @autoclosure () -> Bool, _ message: String) {
    if !condition() {
        failures.append(message)
    }
}

let ning = FriendListSearch.Person(
    userId: "a1b2c3d4-e5f6-4789-abcd-ef1234567890",
    uid: "3819204756",
    displayName: "阿宁"
)
let lin = FriendListSearch.Person(
    userId: "00112233-4455-4677-8899-aabbccddeeff",
    uid: "1029384756",
    displayName: "小林"
)
let people = [ning, lin]

check(FriendListSearch.apply("", to: people).count == 2, "empty query keeps every friend")
check(FriendListSearch.apply("阿宁", to: people).map(\.userId) == [ning.userId], "name substring isolates one friend")
check(FriendListSearch.apply("宁阿", to: people).isEmpty, "name fuzzy rejects out-of-order characters")
check(FriendListSearch.apply("小", to: people).map(\.displayName) == ["小林"], "one character still matches the name")
check(
    FriendListSearch.matches(uid: ning.uid, displayName: ning.displayName, query: "3819"),
    "uid substring matches the front"
)
check(
    FriendListSearch.matches(uid: ning.uid, displayName: ning.displayName, query: "2047"),
    "uid substring matches the middle"
)
check(
    FriendListSearch.matches(uid: ning.uid, displayName: ning.displayName, query: "3920"),
    "uid fuzzy keeps digits in order"
)
check(
    !FriendListSearch.matches(uid: ning.uid, displayName: ning.displayName, query: ning.userId),
    "the internal account id is not a search field"
)
check(
    !FriendListSearch.matches(uid: ning.uid, displayName: ning.displayName, query: "zzzz"),
    "unrelated query matches neither uid nor name"
)
check(FriendListSearch.apply("没有这个人", to: people).isEmpty, "no match returns an empty list")
check(
    FriendListSearch.apply("  小林  ", to: people).map(\.userId) == [lin.userId],
    "surrounding space is ignored"
)

if failures.isEmpty {
    print("friend-list-search-check: ok")
} else {
    for failure in failures {
        print("FAIL \(failure)")
    }
    exit(1)
}
