import Foundation

// swiftc -swift-version 5 \
//   codes/ios/Shared/Models.swift \
//   codes/ios/Shared/Formatting.swift \
//   codes/ios/Shared/FriendLive.swift \
//   codes/ios/friend-live-check/main.swift \
//   -o /tmp/friend-live-check && /tmp/friend-live-check

var failures: [String] = []

func check(_ condition: @autoclosure () -> Bool, _ message: String) {
    if !condition() {
        failures.append(message)
    }
}

let inboxJSON = """
{"invites":[{"sessionId":"s1","hostUserId":"h","hostName":"小林","sport":"running","routeName":"外滩","createdAt":"2026-12-11T00:00:00.000Z"}],"current":null}
""".data(using: .utf8)!
let inbox = try JSONDecoder().decode(LiveInbox.self, from: inboxJSON)
check(inbox.invites.count == 1, "one invite")
check(inbox.invites[0].hostName == "小林", "host name")
check(inbox.invites[0].sportTitle == "户外跑步", "sport title")
check(inbox.invites[0].hasRoute, "named route")
check(inbox.current == nil, "no current room")

let roomJSON = """
{"id":"s2","sport":"hiking","routeName":"山路","hostUserId":"h","route":[{"latitude":31.2,"longitude":121.4}],"members":[],"createdAt":"2026-12-11T00:00:00.000Z","expiresAt":"2026-12-11T12:00:00.000Z"}
""".data(using: .utf8)!
let room = try JSONDecoder().decode(LiveRoom.self, from: roomJSON)
check(room.sharedPoints.count == 1, "snapshot point")
check(room.sharedPoints[0].latitude == 31.2, "snapshot latitude")

let peerJSON = """
{"userId":"g","displayName":"阿宁","state":"paused","latitude":31.24,"longitude":121.49,"paceSecPerKm":340,"heartRate":null,"cadence":176,"updatedAt":"2026-12-11T00:00:10.000Z","stale":true}
""".data(using: .utf8)!
let peer = try JSONDecoder().decode(LivePeer.self, from: peerJSON)
let mate = peer.teammate()
check(mate.presence == .stale, "stale wins over paused")
check(mate.heartRate == 0, "missing heart")
check(mate.cadence == 176, "cadence")
check(TeammateMarkerText.label(for: mate) == "阿宁 失联 5'40\" 176", "stale label \(TeammateMarkerText.label(for: mate))")

var running = mate
running.presence = .running
running.heartRate = 150
check(TeammateMarkerText.label(for: running) == "阿宁 5'40\" 150 176", "running label \(TeammateMarkerText.label(for: running))")

var gate = PresenceThrottle(interval: 10)
let start = Date(timeIntervalSince1970: 1_000)
check(gate.shouldSend(at: start), "first send")
check(!gate.shouldSend(at: start.addingTimeInterval(9.9)), "inside 10s")
check(gate.shouldSend(at: start.addingTimeInterval(10)), "at 10s")

if failures.isEmpty {
    print("friend-live-check ok")
} else {
    for failure in failures {
        print("FAIL \(failure)")
    }
    exit(1)
}
