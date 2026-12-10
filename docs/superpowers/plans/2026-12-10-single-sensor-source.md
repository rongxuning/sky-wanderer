# 训练单数据源（手表优先）Implementation Plan

> **For agentic workers:** REQUIRED SUB-SKILL: Use superpowers:subagent-driven-development (recommended) or superpowers:executing-plans to implement this plan task-by-task. Steps use checkbox (`- [ ]`) syntax for tracking.

**Goal:** 准备期与开练同一时刻只跑一端传感器；手表优先；手表为源时 GPS 推到手机画轨迹；底卡显示数据源；失联仅异常失败才降级。

**Architecture:** 引入共享枚举 `LiveSensorSource`（`watch` / `phone`）。准备门控改为单源就绪；GO 时把源交给 `LiveSession`。手表源下手机不开训练 GPS/计步，轨迹来自 `PhoneWatchSensorPush` 扩展的坐标字段；手机源下沿用手机 `CLLocation`。升级（手机→手表）在确认「采集成功」后停手机传感器；降级仅 `recorder.onFailure` 且会话仍 `running`（非用户结束）。

**Tech Stack:** Swift / SwiftUI / CoreLocation / HealthKit / WatchConnectivity；现有 `swiftc` 命令行 check（`start-gps-check`、`phone-watch-live-check`）。

## Global Constraints

- Spec: `docs/superpowers/specs/2026-12-10-single-sensor-source-design.md`
- iOS only；Android 不动。
- 同一时刻禁止两端同时 `startUpdatingLocation` 用于训练。
- 失联 = 训练进行中手表 workout **异常失败**；不是 WC 断连，也不是用户结束 / `finishWorkout` / teardown。
- 轨迹方案 A：手表为源时手表 GPS 推坐标到手机。
- 不改健康写出主流水线（`2026-12-06-single-health-workout-design.md`），手表源结束仍以手表主会话 finish。
- Shared 新类型须可被 `swiftc` check 无 UIKit 编译；`codes/ios/sky-wanderer/` 与 `Shared/` 由 Xcode synchronized root 拾取，一般不改 `project.pbxproj`。
- 开始页地图可继续用 `LocationPermission` 低开销跟手（UI 例外），**不得**参与 GO 门控、不得写入 `LiveSession` 训练轨迹。

**采集成功（钉死）：**

| 场景 | 门槛 |
| --- | --- |
| 准备期手表路径出 GO | `StartGPSGate.isReady(watchAccuracy)`（室外 25m / 室内 150m），且 `canLaunchWatchApp == true`；HR 预热尽力而为，不挡 GO |
| 训练中手机→手表升级 | `takeOverMirrored` 成功，且在随后 **8 秒**内收到至少一条：水平精度 ≥ 0 的位置推送，或 `heartRate > 0`，或 `distance > 0`。超时则 `discard` 该镜像、保持手机源、可写 `statusText = "手表未就绪，继续用手机"` |

---

## File map

| File | Role |
| --- | --- |
| Modify `codes/ios/Shared/StartGPSGate.swift` | 单源 progress/ready；废弃组合门控语义（可留 deprecated 包装或直接改测例） |
| Modify `codes/ios/Shared/PhoneWatchLiveSync.swift` | `PhoneWatchSensorPush.Reading` 增加 lat/lon/alt/accuracy/course；编解码 |
| Modify `codes/ios/Shared/LiveSession.swift` | `sensorSource`；按源启停；吃手表坐标；升级/降级；距离不再 phone∪watch max（按源） |
| Modify `codes/ios/sky-wanderer/StartGPSController.swift` | 只暖活跃源；发布 `armedSource` |
| Modify `codes/ios/sky-wanderer/StartMapView.swift` | 手表路径不 `location.request()` 做训练预热；GO 把源传入会话工厂 |
| Modify `codes/ios/sky-wanderer/PhoneAppState.swift` | `ensureLiveSession(..., sensorSource:)` |
| Modify `codes/ios/sky-wanderer/WatchWorkoutBridge.swift` (`WatchLink`) | 可选：暴露 reachability 事件给升级探测（不必把断连当失联） |
| Modify `codes/ios/sky-wanderer-watch/WatchCompanionMirror.swift` | 训练期（非仅 warmup）推 GPS |
| Modify `codes/ios/sky-wanderer-watch/SkyWandererWatchApp.swift` | 采集中把 location 并入 `pushSensors` |
| Modify `codes/ios/sky-wanderer/LiveWorkoutView.swift` | 底卡数据源标签 + 可选「暂时无法同步」 |
| Modify `codes/ios/start-gps-check/main.swift` | 单源用例 |
| Modify `codes/ios/phone-watch-live-check/main.swift` | 坐标 payload 往返 |

---

### Task 1: `LiveSensorSource` + 单源 `StartGPSGate` + check

**Files:**
- Modify: `codes/ios/Shared/StartGPSGate.swift`
- Modify: `codes/ios/start-gps-check/main.swift`

**Interfaces:**
- Produces:
  - `enum LiveSensorSource: String, Equatable { case watch, case phone }`（可放在同文件底部或 `PhoneWatchLiveSync.swift`；本任务放 `StartGPSGate.swift` 文件末尾以便 check 一次编进）
  - `StartGPSGate.progress` / `isReady` / `readyMeters` 保持
  - `StartGPSGate.sourceProgress(accuracyMeters:readyMeters:)` → 同 `progress`（命名澄清）
  - `StartGPSGate.isSourceReady(accuracyMeters:readyMeters:)` → 同 `isReady`
  - 删除或改写 `combinedProgress` / `isCombinedReady`：新语义见下；**测试全部改为单源**，去掉「双端取弱 / 12s 放弃挡 GO」用例
  - 保留 `watchGiveUpSeconds` 仅若仍有别处使用；准备期手表路径**不再**用 12s 放弃改手机——不可关联则一开始就是手机源。实现：删除 `isCombinedReady` 的 give-up 分支；若 watch 路径长时间无精度，环继续转，不出 GO（用户可长按取消）

- [ ] **Step 1: Write failing check cases for exclusive source**

Replace dual-device cases in `start-gps-check/main.swift` with:

```swift
near(
    StartGPSGate.progress(accuracyMeters: 20, readyMeters: 25),
    1,
    0.001,
    "phone-or-watch alone ready fills ring"
)
check(
    StartGPSGate.isReady(accuracyMeters: 20, readyMeters: 25),
    "20m ready outdoors"
)
check(
    !StartGPSGate.isReady(accuracyMeters: 80, readyMeters: 25),
    "80m not ready"
)
check(LiveSensorSource.watch.rawValue == "watch", "source watch raw")
check(LiveSensorSource.phone.rawValue == "phone", "source phone raw")
```

Remove all `combinedProgress` / `isCombinedReady` calls from the check file.

- [ ] **Step 2: Run check — expect compile fail or missing symbols if combined APIs removed first**

```bash
cd /agent/repos/sky-wanderer
swiftc -swift-version 5 codes/ios/Shared/StartGPSGate.swift \
  codes/ios/start-gps-check/main.swift \
  -o /tmp/start-gps-check && /tmp/start-gps-check
```

Expected: fail until Step 3 (or pass if only tests changed and old APIs still exist — then Step 3 deletes them and Step 4 must pass).

- [ ] **Step 3: Implement enum + remove combined gate**

In `StartGPSGate.swift`:

1. Update file header comment to describe exclusive-source arming.
2. Add:

```swift
enum LiveSensorSource: String, Equatable {
    case watch
    case phone

    var displayLabel: String {
        switch self {
        case .watch: return "手表"
        case .phone: return "手机"
        }
    }
}
```

3. Delete `combinedProgress` and `isCombinedReady` (and `watchGiveUpSeconds` if unused).
4. Keep `progress` / `isReady` / `readyMeters` / labels / `PhoneWatchGPSWarmup`.

- [ ] **Step 4: Re-run check**

Same `swiftc` command. Expected: `start-gps-check: ok`

- [ ] **Step 5: Commit**

```bash
git add codes/ios/Shared/StartGPSGate.swift codes/ios/start-gps-check/main.swift
git commit -m "iOS: StartGPSGate 改为单源就绪，增加 LiveSensorSource"
```

---

### Task 2: 手表→手机位置字段（`PhoneWatchSensorPush`）+ check

**Files:**
- Modify: `codes/ios/Shared/PhoneWatchLiveSync.swift`
- Modify: `codes/ios/phone-watch-live-check/main.swift`

**Interfaces:**
- Consumes: existing `PhoneWatchSensorPush`
- Produces: `Reading` 新增可选：
  - `latitude: Double?`
  - `longitude: Double?`
  - `altitude: Double?`
  - `horizontalAccuracy: Double?`
  - `courseDegrees: Double?`
  - Keys: `lat`, `lon`, `altM`, `accM`, `course` under `sky.sensor.v1`
  - `message` / `parse` round-trip；空 Reading 仍发空字典
  - Helper: `Reading.locationFix: CLLocation?` 可不加（LiveSession 用 GeoPoint）；提供:

```swift
var hasLocation: Bool {
    guard let latitude, let longitude,
          latitude.isFinite, longitude.isFinite else { return false }
    return true
}
```

- [ ] **Step 1: Extend Reading + encode/decode**

In `PhoneWatchSensorPush`:

```swift
static let latitudeKey = "lat"
static let longitudeKey = "lon"
static let altitudeKey = "altM"
static let accuracyKey = "accM"
static let courseKey = "course"
static let locationTimestampKey = "locTs"
static let locationTrailKey = "locTrail"

struct Reading: Equatable {
    var heartRate: Double? = nil
    var distance: Double? = nil
    // ... existing fields ...
    var latitude: Double? = nil
    var longitude: Double? = nil
    var altitude: Double? = nil
    var horizontalAccuracy: Double? = nil
    var courseDegrees: Double? = nil
    var locationTimestamp: TimeInterval? = nil
    var locationTrail: [[Double]]? = nil // [lat,lon,alt,acc,course,ts]

    var hasLocation: Bool {
        guard let latitude, let longitude,
              latitude.isFinite, longitude.isFinite else { return false }
        return true
    }
}
```

In `message(_:)` write finite lat/lon/alt/acc/course/`locTs`/`locTrail` when present.  
In `parse` read them; treat reading as non-nil if **any** field including location is set (update the empty-guard).

- [ ] **Step 2: Add check**

In `phone-watch-live-check/main.swift`:

```swift
let withFix = PhoneWatchSensorPush.Reading(
    heartRate: 150,
    latitude: 31.24,
    longitude: 121.49,
    altitude: 12,
    horizontalAccuracy: 8,
    courseDegrees: 90
)
let encoded = PhoneWatchSensorPush.message(withFix)
let decoded = PhoneWatchSensorPush.parse(encoded)
check(decoded?.hasLocation == true, "location round-trip present")
near(decoded?.latitude ?? -1, 31.24, 0.0001, "lat")
near(decoded?.longitude ?? -1, 121.49, 0.0001, "lon")
near(decoded?.horizontalAccuracy ?? -1, 8, 0.001, "acc")
```

- [ ] **Step 3: Run check**

```bash
swiftc -swift-version 5 \
  codes/ios/Shared/Models.swift \
  codes/ios/Shared/RouteStats.swift \
  codes/ios/Shared/StartGPSGate.swift \
  codes/ios/Shared/PhoneWatchLiveSync.swift \
  codes/ios/phone-watch-live-check/main.swift \
  -o /tmp/phone-watch-live-check && /tmp/phone-watch-live-check
```

Expected: `phone-watch-live-check: ok`  
（若 `Models`/`RouteStats` 依赖有变，按文件头注释补源文件。）

- [ ] **Step 4: Commit**

```bash
git add codes/ios/Shared/PhoneWatchLiveSync.swift codes/ios/phone-watch-live-check/main.swift
git commit -m "iOS: PhoneWatchSensorPush 携带手表 GPS 坐标"
```

---

### Task 3: 准备期单源臂装（`StartGPSController` + `StartMapView` + 会话注入）

**Files:**
- Modify: `codes/ios/sky-wanderer/StartGPSController.swift`
- Modify: `codes/ios/sky-wanderer/StartMapView.swift`
- Modify: `codes/ios/sky-wanderer/PhoneAppState.swift`

**Interfaces:**
- Consumes: `LiveSensorSource`, `StartGPSGate.isReady`, `WatchLink.canLaunchWatchApp`, `beginGPSWarmup`, `WatchWorkoutBridge.prewarmTraining`
- Produces:
  - `StartGPSController.armedSource: LiveSensorSource?`（`@Published`；idle 时 `nil`；acquiring/ready 时非 nil）
  - `begin(outdoor:sport:phoneAccuracyMeters:)`：先异步 `canLaunchWatchApp`；手表 → 只暖手表；手机 → 只记手机 accuracy
  - `PhoneAppState.ensureLiveSession`（或现有创建路径）增加 `sensorSource: LiveSensorSource` 参数，传入 `LiveSession` 初始化（Task 4 接住；本任务可先加参数默认 `.phone` 再在 Task 4 用真源）

- [ ] **Step 1: Rewrite `StartGPSController.begin`**

逻辑：

```swift
@Published private(set) var armedSource: LiveSensorSource?

func begin(outdoor: Bool, sport: SportKind, phoneAccuracyMeters: Double? = nil) {
    cancel(notifyWatch: false)
    WatchWorkoutBridge.resetForNewArming()
    WatchLink.shared.endPrewarmHeartListen(clearBPM: true)
    self.outdoor = outdoor
    self.sport = sport
    phase = .acquiring
    progress = 0
    heartRecognized = false
    phoneAccuracy = phoneAccuracyMeters
    watchAccuracy = nil
    armedSource = nil
    startedAt = Date()
    startTicking()
    armingTask = Task { @MainActor in
        let hasWatch = await WatchLink.shared.canLaunchWatchApp()
        guard !Task.isCancelled, self.phase == .acquiring || self.phase == .ready else { return }
        if hasWatch {
            self.armedSource = .watch
            WatchLink.shared.beginGPSWarmup { [weak self] accuracy, _ in
                Task { @MainActor in
                    self?.watchAccuracy = accuracy
                    self?.recompute()
                }
            }
            WatchLink.shared.beginPrewarmHeartListen { [weak self] _ in
                self?.heartRecognized = true
            }
            WatchWorkoutBridge.prewarmTraining(for: self.sport)
        } else {
            self.armedSource = .phone
        }
        self.recompute()
    }
}

func notePhoneAccuracy(_ meters: Double?) {
    phoneAccuracy = meters
    guard phase == .acquiring, armedSource == .phone else { return }
    recompute()
}
```

`recompute`：

```swift
guard phase == .acquiring else { return }
guard let source = armedSource else {
    // still resolving watch — soft crawl only
    progress = livingProgress(measured: 0, elapsed: ...)
    return
}
let readyMeters = StartGPSGate.readyMeters(outdoor: outdoor)
let accuracy = (source == .watch) ? watchAccuracy : phoneAccuracy
let measured = StartGPSGate.progress(accuracyMeters: accuracy, readyMeters: readyMeters)
if StartGPSGate.isReady(accuracyMeters: accuracy, readyMeters: readyMeters) {
    phase = .ready
    progress = 1
    tickTask?.cancel()
    return
}
progress = livingProgress(measured: measured, elapsed: ...)
```

`cancel` clears `armedSource`.

- [ ] **Step 2: Wire `StartMapView.start()`**

```swift
case .idle:
    gps.begin(
        outdoor: draft.sport.usesOutdoorLocation,
        sport: draft.sport,
        phoneAccuracyMeters: location.horizontalAccuracyMeters
    )
    // Map-only: keep existing location.request() for puck IF already used for map.
    // Do NOT treat map fixes as training arming when armedSource becomes .watch
    // (notePhoneAccuracy already ignores non-phone source).
    location.request()
case .ready:
    launching = true
    let source = gps.armedSource ?? .phone
    if source == .watch {
        WatchWorkoutBridge.kickoffTraining(for: draft.sport)
    }
    gps.cancel(notifyWatch: false)
    WatchLink.shared.endGPSWarmup()
    app.prepareLiveSession(sensorSource: source) // exact name: match PhoneAppState API you add
    path.append(TrainRoute.live)
```

- [ ] **Step 3: `PhoneAppState` 传入源**

Find `LiveSession(sport:plannedRoute:teammates:)` 创建处，改为：

```swift
func ensureActiveSession(sensorSource: LiveSensorSource) -> LiveSession {
    if let activeSession, activeSession.phase != .finished {
        return activeSession
    }
    let created = LiveSession(
        sport: sport,
        plannedRoute: route,
        teammates: teammates,
        sensorSource: sensorSource
    )
    activeSession = created
    return created
}
```

（对齐现有方法名；不要另起一套会话生命周期。）

- [ ] **Step 4: Commit**

```bash
git add codes/ios/sky-wanderer/StartGPSController.swift \
  codes/ios/sky-wanderer/StartMapView.swift \
  codes/ios/sky-wanderer/PhoneAppState.swift
git commit -m "iOS: 准备期按手表优先单源臂装，并把源传入 LiveSession"
```

---

### Task 4: `LiveSession` 单源运行 + 吃手表坐标 + 距离按源

**Files:**
- Modify: `codes/ios/Shared/LiveSession.swift`

**Interfaces:**
- Consumes: `LiveSensorSource`, `PhoneWatchSensorPush.Reading.hasLocation`
- Produces:
  - `init(..., sensorSource: LiveSensorSource)`
  - `@Published private(set) var sensorSource: LiveSensorSource`
  - `@Published private(set) var watchSyncStale: Bool`（可选；WC 不可达且源为 watch 时 true）
  - `start()`：`sensorSource == .watch` → 不 `startLocation()` / 不 `startPedometer()`；`startHeartProbe` + `adoptWatchAtStartIfNeeded`（仅 watch 源才 `adoptMirroredWatch`）；`sensorSource == .phone` → 手机路径，**不**在 GO 时 launch 手表（升级监视器稍后处理）
  - `applySensorPush`：若 `sensorSource == .watch`，先消费 `locationTrail`（按时间序），再对最新点用 `locationTimestamp` 构造 `CLLocation`，走 `applyTrainingFix`
  - `refreshDistance()`：
    - `.watch` → `distanceMeters = healthDistance`（手表 distance 推送 / HK reading）
    - `.phone` → `distanceMeters = max(gpsDistance, healthDistance)`（同端手机 GPS 与手机 HK；双源并存时手表源禁止混入手机 GPS）

- [ ] **Step 1: Add stored source + init param**

```swift
@Published private(set) var sensorSource: LiveSensorSource
@Published private(set) var watchSyncStale = false

init(sport: SportKind, plannedRoute: [GeoPoint], teammates: [TeammateProfile], sensorSource: LiveSensorSource = .phone) {
    self.sport = sport
    self.plannedRoute = plannedRoute
    self.memberProfiles = teammates
    self.sensorSource = sensorSource
    // ...
}
```

WatchOS `LiveSession` 创建处保持默认 `.phone` 或显式传入（手表目标若自跑会话，按现有 watch 路径；companion 模式不建手机式 GPS）。

- [ ] **Step 2: Gate `startLocation` / `startPedometer` / `resume` / `catchUp`**

In `start()` after auth:

```swift
installLateMirrorHandler()
async let watchMirror = adoptWatchAtStartIfNeeded() // false immediately when phone-sourced
try await AppleHealth.authorize()
startHeartProbe()
if sensorSource == .phone {
    startPedometer()
    startLocation()
    startAltimeter()
}
// watch source: altimeter optional; prefer altitude from watch pushes
```

In `resume()` / `catchUp()`：仅 `sensorSource == .phone` 时重启手机定位。  
In `pause()` / `stop()`：现有 stop 保持；`stop()` 开头设 `leavingApple`/`phase` 使得后续 `onFailure` 不降级。

- [ ] **Step 3: Apply watch location from sensor push**

```swift
// applySensorPush → applyWatchLocationPush(reading)
// 1) apply locationTrail rows oldest→newest (watch GPS timestamp)
// 2) apply latest lat/lon with locationTimestamp (not Date())
applyWatchLocationPush(reading)
```

Payload adds `locTs` + optional `locTrail` (`[[lat,lon,alt,acc,course,ts],...]`). Watch buffers live fixes and drains a short trail on each push so leave-phone-behind reconnect can fill gaps.

When `preferWatchMetrics` / watch source，距离：

```swift
private func refreshDistance() {
    switch sensorSource {
    case .watch:
        distanceMeters = healthDistance
    case .phone:
        distanceMeters = max(gpsDistance, healthDistance)
    }
    // pace fallback unchanged
}
```

Ensure watch distance updates still set `healthDistance` from push/HK.

- [ ] **Step 4: Commit**

```bash
git add codes/ios/Shared/LiveSession.swift
git commit -m "iOS: LiveSession 按单源启停传感器并消费手表 GPS"
```

---

### Task 5: 手表端训练期推 GPS

**Files:**
- Modify: `codes/ios/sky-wanderer-watch/WatchCompanionMirror.swift`
- Modify: `codes/ios/sky-wanderer-watch/SkyWandererWatchApp.swift`（`WatchMirroredWorkout`）

**Interfaces:**
- Consumes: `PhoneWatchSensorPush.Reading` location fields
- Produces: 当 mirrored workout `collecting` 时，`CLLocationManager` 持续更新并并入 `pushSensors`；warmup 仍用 `PhoneWatchGPSWarmup`；GO 后 `endGPSWarmup` 可停 warmup flag，但 **live 路径另开** `startUpdatingLocation`（或同一 manager 在 `collecting` 时保持）

- [ ] **Step 1: Live location on companion / mirrored workout**

Preferred: in `WatchMirroredWorkout`（已有 builder 回调处）持有或复用 location manager：

```swift
// When collecting becomes true:
locationManager.requestWhenInUseAuthorization()
locationManager.desiredAccuracy = kCLLocationAccuracyBest
locationManager.startUpdatingLocation()

// On each builder sensor push, merge last location:
var reading = PhoneWatchSensorPush.Reading(
    heartRate: ...,
    distance: ...,
    // ...
)
if let fix = lastLocation, fix.horizontalAccuracy >= 0 {
    reading.latitude = fix.coordinate.latitude
    reading.longitude = fix.coordinate.longitude
    reading.altitude = fix.altitude
    reading.horizontalAccuracy = fix.horizontalAccuracy
    if fix.course >= 0 { reading.courseDegrees = fix.course }
}
WatchCompanionMirror.shared.pushSensors(reading)
```

On session end / discard: `stopUpdatingLocation()`.

Do **not** stop live GPS merely because phone called `endGPSWarmup` after GO — that only ends arming warmup.

- [ ] **Step 2: Commit**

```bash
git add codes/ios/sky-wanderer-watch/WatchCompanionMirror.swift \
  codes/ios/sky-wanderer-watch/SkyWandererWatchApp.swift
git commit -m "watchOS: 训练采集中推送 GPS 坐标到手机"
```

---

### Task 6: 训练中升级（手机→手表）与降级（异常失败→手机）

**Files:**
- Modify: `codes/ios/Shared/LiveSession.swift`
- Modify: `codes/ios/sky-wanderer/WatchWorkoutBridge.swift`（若需 `onWatchBecomeAvailable` 钩子）

**Interfaces:**
- Consumes: existing `installLateMirrorHandler` / `takeOverMirrored` / `recorder.onFailure`
- Produces:
  - Phone-source background: while `phase == .running && sensorSource == .phone && !leavingApple`，每 15s 或 `WCSession` 激活/可达时尝试 `WatchWorkoutBridge.mirroredSession` / `prewarm` + await；成功且 **8s 内采集成功** → `promoteToWatch()`
  - `promoteToWatch()`：`sensorSource = .watch`；`stopLocationUpdates()`；`pedometer.stopUpdates()`；`preferWatchMetrics = true`；清空 `statusText` 或设短暂提示
  - `onFailure` 降级：

```swift
if self.sensorSource == .watch {
    guard self.phase == .running, !self.leavingApple else { return }
    self.sensorSource = .phone
    self.preferWatchMetrics = false
    self.statusText = "手表锻炼中断，已改用手机"
    self.startPedometer()
    self.startLocation()
    return
}
```

  - **禁止**在 `stop()` / `phase == .finished` / `leavingApple == true` 时降级。
  - WC unreachable：`watchSyncStale = true`；**不**改 `sensorSource`。

- [ ] **Step 1: Implement `promoteToWatch` + confirmation window**

```swift
private var watchPromoteTask: Task<Void, Never>?
private static let watchPromoteConfirmSeconds: TimeInterval = 8

private func promoteToWatch(session: HKWorkoutSession) async {
    promotionConfirmed = false
    awaitingPromoteConfirm = true
    defer { awaitingPromoteConfirm = false }
    let ok = await takeOverMirrored(session)
    guard ok else { return }
    let deadline = Date().addingTimeInterval(Self.watchPromoteConfirmSeconds)
    while Date() < deadline {
        if promotionConfirmed {
            sensorSource = .watch
            stopLocationUpdates()
            pedometer.stopUpdates()
            preferWatchMetrics = true
            statusText = ""
            cancelWatchPromoteMonitor()
            return
        }
        try? await Task.sleep(nanoseconds: 200_000_000)
    }
    // timeout: discard watch; restart phone HK builder that takeOverMirrored discarded
    recorder.discard()
    preferWatchMetrics = false
    statusText = "手表未就绪，继续用手机"
    if sensorSource == .phone {
        startPedometer()
        startLocation()
        await restartPhoneHealthRecorder()
    }
}
```

Use a `promotionConfirmed` flag set inside `applySensorPush` when `hasLocation || heart > 0 || distance > 0` during the window.

Reuse late-mirror path: when phone-sourced and late mirror arrives, call `promoteToWatch` instead of bare `takeOverMirrored` without stopping GPS.

- [ ] **Step 2: Start upgrade monitor only for phone source**

```swift
private func startWatchUpgradeMonitor() {
    watchPromoteTask?.cancel()
    guard sensorSource == .phone else { return }
    watchPromoteTask = Task { @MainActor in
        while !Task.isCancelled, phase == .running, sensorSource == .phone, !leavingApple {
            if await WatchLink.shared.canLaunchWatchApp() {
                WatchWorkoutBridge.kickoffTraining(for: sport)
                if let mirrored = await WatchWorkoutBridge.mirroredSession(for: sport) {
                    await promoteToWatch(session: mirrored)
                    if sensorSource == .watch { return } // only exit on success; retry after failure
                }
            }
            try? await Task.sleep(nanoseconds: 15_000_000_000)
        }
    }
}
```

Call from `start()` when initial source is `.phone`. Cancel on `stop()` / promote success.

- [ ] **Step 3: Harden `onFailure` against teardown**

Ensure `stop()` sets `leavingApple = true` **before** finishing recorder so failure callbacks no-op for downgrade.

- [ ] **Step 4: Commit**

```bash
git add codes/ios/Shared/LiveSession.swift codes/ios/sky-wanderer/WatchWorkoutBridge.swift
git commit -m "iOS: 训练中手机升手表与异常失败降级（断连不降级）"
```

---

### Task 7: 底卡数据源 UI

**Files:**
- Modify: `codes/ios/sky-wanderer/LiveWorkoutView.swift`（`LiveSummarySheet`）

**Interfaces:**
- Consumes: `session.sensorSource.displayLabel`, `session.watchSyncStale`, `session.statusText`

- [ ] **Step 1: Add source chip in sheet header**

Below the time/distance row (or beside status）：

```swift
HStack(spacing: 8) {
    Text(session.sensorSource.displayLabel)
        .font(SkyTheme.Font.caption)
        .fontWeight(.semibold)
        .foregroundStyle(SkyTheme.Color.primary)
        .accessibilityLabel("数据源 \(session.sensorSource.displayLabel)")
    if session.sensorSource == .watch, session.watchSyncStale {
        Text("暂时无法同步")
            .font(SkyTheme.Font.footnote)
            .foregroundStyle(SkyTheme.Color.onRecordTrackMuted)
    }
}
```

Keep existing `statusText` for failure / promote messages；不要用数据源标签替代。

Wire `watchSyncStale`：在 `WatchLink` / `LiveSession` 用 `WCSession.isReachable` 轮询或 delegate（可选轻量：`publishLive` 时采样）；不可达且源为 watch → `true`。

- [ ] **Step 2: Commit**

```bash
git add codes/ios/sky-wanderer/LiveWorkoutView.swift codes/ios/Shared/LiveSession.swift
git commit -m "iOS: 实时训练底卡展示数据源与同步中断提示"
```

---

### Task 8: 回归 check + 手工验收清单

**Files:**
- Modify checks only if prior tasks left gaps
- No product code unless a check fails

- [ ] **Step 1: Run both checks**

```bash
swiftc -swift-version 5 codes/ios/Shared/StartGPSGate.swift \
  codes/ios/start-gps-check/main.swift \
  -o /tmp/start-gps-check && /tmp/start-gps-check

swiftc -swift-version 5 \
  codes/ios/Shared/Models.swift \
  codes/ios/Shared/RouteStats.swift \
  codes/ios/Shared/StartGPSGate.swift \
  codes/ios/Shared/PhoneWatchLiveSync.swift \
  codes/ios/phone-watch-live-check/main.swift \
  -o /tmp/phone-watch-live-check && /tmp/phone-watch-live-check
```

Expected: both print `ok`.

- [ ] **Step 2: Device / simulator manual matrix**（真机优先）

| # | 场景 | 期望 |
| --- | --- | --- |
| 1 | 配对手表可用 | 准备期只暖手表；GO 后底卡「手表」；手机训练 GPS 关闭 |
| 2 | 无手表 | 全程手机；底卡「手机」 |
| 3 | 手机开练后戴表进入范围 | 升手表；手机定位停；底卡「手表」 |
| 4 | 手表源，手机留起点跑开 | 不降级；底卡仍「手表」；可「暂时无法同步」；回连后点位续上 |
| 5 | 手表 workout 异常失败 | 降级手机；底卡「手机」 |
| 6 | 用户正常结束手表源 | 不降级、不开手机 GPS；健康一条手表主会话 |

- [ ] **Step 3: Final commit if check tweaks needed**

```bash
git add codes/ios/start-gps-check/main.swift codes/ios/phone-watch-live-check/main.swift
git commit -m "test: 单数据源门控与传感器坐标回归"
```

---

## Spec coverage (self-review)

| Spec 要求 | Task |
| --- | --- |
| 准备期手表可用只激手表 | 3 |
| 不可关联只用手机 | 3 |
| GO 后单源 + 底卡标签 | 4, 7 |
| 方案 A 手表 GPS 推手机 | 2, 5, 4 |
| 手机→手表升级并停手机 | 6 |
| 异常失败才降级；结束不降级 | 6 |
| 手机放起点 / WC 断连不降级 | 6, 7 |
| 距离按单源 | 4 |
| start-gps / phone-watch checks | 1, 2, 8 |
| 采集成功门槛 | Global + Task 3 GO / Task 6 promote |

## Placeholder scan

无 TBD/TODO；采集成功与 8s 窗口已钉死；`PhoneAppState` 方法名以实现时现有符号为准（Step 写明对齐现有 API）。
