import Foundation

// swiftc -swift-version 5 codes/ios/Shared/SkyTipPolicy.swift \
//   codes/ios/sky-tip-check/main.swift \
//   -o /tmp/sky-tip-check && /tmp/sky-tip-check

var failures: [String] = []

func check(_ condition: @autoclosure () -> Bool, _ message: String) {
    if !condition() {
        failures.append(message)
    }
}

// Tip copy and timing.
check(SkyTipPolicy.maxLines == 2, "tips show at most two lines")
check(SkyTipPolicy.normalized("  第一行\n\n第二行 ") == "第一行 第二行", "newlines fold into one paragraph")
check(SkyTipPolicy.duration(for: "短") == 2.5, "short tips stay 2.5s")
check(SkyTipPolicy.duration(for: String(repeating: "长", count: 100)) == 4, "long tips leave after 4s")

// Queue.
var queue = SkyTipQueue()
check(queue.admit("  ") == .dropped, "blank tips are dropped")
check(queue.admit("甲") == .show, "first tip shows")
check(queue.admit("甲") == .extend, "the same tip extends")
check(queue.admit("乙") == .queued, "another tip waits")
check(queue.admit("乙") == .dropped, "a waiting tip is not repeated")
_ = queue.admit("丙")
_ = queue.admit("丁")
check(queue.pending == ["丙", "丁"], "the queue keeps the newest tips")
check(queue.advance() == "丙", "tips advance in order")
_ = queue.advance()
check(queue.advance() == nil && queue.current == nil, "the queue drains")

// Retry.
check(SocialFailureState.shouldRetry(unreachable: true, attempt: 0, elapsed: 0.2), "a quick drop retries")
check(!SocialFailureState.shouldRetry(unreachable: true, attempt: 1, elapsed: 0.2), "only one retry")
check(!SocialFailureState.shouldRetry(unreachable: true, attempt: 0, elapsed: 20), "a full timeout is not retried")
check(!SocialFailureState.shouldRetry(unreachable: false, attempt: 0, elapsed: 0.2), "server errors are not retried")

// Social failures.
let offline = "暂时连不上账号服务"
var state = SocialFailureState()
check(state.takeMessage(for: .community) == nil, "nothing to report before a failure")
state.recordFailure(.inbox, message: offline)
check(state.takeMessage(for: .community) == nil, "community reads friends, not the inbox")
state.recordFailure(.friends, message: offline)

state.beginVisit(.community)
check(state.takeMessage(for: .community) == offline, "opening community reports the failure")
state.recordFailure(.friends, message: offline)
check(state.takeMessage(for: .community) == nil, "once per community visit")
state.beginVisit(.team)
check(state.takeMessage(for: .team) == offline, "opening team reports the failure")
check(state.takeMessage(for: .team) == nil, "once per team visit")
state.beginVisit(.community)
check(state.takeMessage(for: .community) == offline, "a later visit reports again")
state.recordSuccess(.friends)
check(state.takeMessage(for: .community) == nil, "recovery clears the failure")
state.recordFailure(.friends, message: offline)
check(state.takeMessage(for: .community) == offline, "a new outage reports again")

state.recordSuccess(.inbox)
check(state.takeMessage(for: .community) == nil, "an inbox success keeps the community latch")
state.reset()
check(state.takeMessage(for: .team) == nil, "logout clears failures")

var latch = SkyFailureLatch()
check(latch.take() && !latch.take(), "latch speaks once")
latch.reset()
check(latch.take(), "latch speaks again after reset")

var team = TeamSyncFailureGate()
check(TeamSyncFailureGate.counts(code: "unreachable", status: 0), "a dropped teammate sync counts")
check(TeamSyncFailureGate.counts(code: "http_502", status: 502), "a server outage counts")
check(!TeamSyncFailureGate.counts(code: "session_closed", status: 409), "a closed room does not count")
check(!team.recordFailure() && !team.recordFailure(), "brief misses stay quiet")
team.recordSuccess()
check(!team.recordFailure() && !team.recordFailure(), "a success restarts the count")
check(team.recordFailure(), "a lasting outage is reported")
team.recordSuccess()
check(!team.recordFailure() && !team.recordFailure() && !team.recordFailure(), "once per workout")

// Wiring.
func source(_ name: String) -> String {
    (try? String(contentsOfFile: "codes/ios/sky-wanderer/\(name).swift", encoding: .utf8)) ?? ""
}

let tip = source("SkyTip")
check(tip.contains(".foregroundStyle(SkyTheme.Color.ink)"), "tip text is black")
check(tip.contains("SkyTheme.Color.card"), "tip fill is white")
check(tip.contains(".lineLimit(SkyTipPolicy.maxLines)"), "tip text is capped")
check(tip.contains("UIWindow.Level.alert"), "tip sits above sheets and covers")
check(tip.contains("isUserInteractionEnabled = false"), "tip lets touches through")
check(tip.contains("canBecomeKey: Bool { false }"), "tip never takes the keyboard")

let feed = source("RecordFeedView")
check(!feed.isEmpty && !feed.contains("app.banner"), "records list has no standing banner")
check(!feed.contains("announceSocialFailure") && !feed.contains("openSocial"), "records list stays quiet about the account service")
check(source("CommunityView").contains("openSocial(.community)"), "community reports failures")
let training = source("StartMapView")
check(training.contains("openSocial(.team)"), "team reports failures")
check(training.components(separatedBy: "openSocial(").count == 2 && !training.contains("announceSocialFailure"), "the training map stays quiet until the user acts")
check(!source("LiveWorkoutView").contains("Text(session.statusText)"), "live status moved to the tip")
check(!source("RoutesView").contains("importError"), "route import errors moved to the tip")
check(!source("DetailView").contains("saveMessage"), "detail errors moved to the tip")

if failures.isEmpty {
    print("sky-tip-check ok")
} else {
    for failure in failures {
        print("FAIL \(failure)")
    }
    exit(1)
}
