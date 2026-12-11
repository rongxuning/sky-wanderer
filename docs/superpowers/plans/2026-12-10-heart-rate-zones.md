# 个性化心率区间 Implementation Plan

> **For agentic workers:** REQUIRED SUB-SKILL: Use superpowers:subagent-driven-development (recommended) or superpowers:executing-plans to implement this plan task-by-task. Steps use checkbox (`- [ ]`) syntax for tracking.

**Goal:** 用户可选最大心率% / 心率储备 / Friel 七区乳酸阈；三项锚点可自动或手改；手机与手表设置并同步；详情、运动中、Edwards 负荷按当前配置重算。

**Architecture:** Shared 层新增 `HeartRateZoneProfile` + `HeartRateZoneMath` + `HeartRateAnchorMath`，产出动态 `[ZoneBand]`。`ZoneDwell.shares` 不变。`HeartRateZoneStore` 持久化并用 WC 同步。UI 读 Store；`TrainingEstimate.sessionLoad` / 分析 / 详情 / 运动中注入同一 profile。

**Tech Stack:** Swift / SwiftUI / HealthKit / WatchConnectivity；`swiftc` 命令行 check。

## Global Constraints

- Spec: `docs/superpowers/specs/2026-12-10-heart-rate-zones-design.md`（已拍板）
- 默认方式：`maxHR`；%HRmax Z1 从 50% 起；乳酸阈 Friel 跑步七区；半马均 ×0.95；负荷重算；手机+手表都做
- Edwards 七区权重：`1,2,3,4,5,5,5`
- 配速区间不动；不做账号云端同步 profile
- Shared 新类型须可被无 UIKit 的 `swiftc` check 编译
- 脚注：「训练估计，不是医疗建议。」

---

## File map

| File | Role |
| --- | --- |
| Create `codes/ios/Shared/HeartRateZoneProfile.swift` | method、锚点、Codable、生效值、payload |
| Create `codes/ios/Shared/HeartRateZoneMath.swift` | bands、Edwards 权重、文案、回退 190 |
| Create `codes/ios/Shared/HeartRateAnchorMath.swift` | 静息 / 最大 / LTHR 自动计算 + 溯源 |
| Create `codes/ios/Shared/HeartRateZoneStore.swift` | UserDefaults + `updatedAt` + apply remote |
| Modify `codes/ios/Shared/ZoneDwell.swift` | 生产路径改用 math bands；保留 draft 测例用 |
| Modify `codes/ios/Shared/TrainingEstimate.swift` | `sessionLoad` 吃 profile |
| Modify `codes/ios/Shared/AnalysisScore.swift` | impulse 吃 profile + 七区有氧/无氧切分 |
| Modify `codes/ios/Shared/AppleHealth.swift` | `restingHeartRate` read；查询 API |
| Modify `codes/ios/Shared/RecordListCard.swift` | 负荷说明去 190 |
| Modify `codes/ios/sky-wanderer/DesignSystem/SkyTheme.swift` | 七区 sprintA/B/C |
| Modify `codes/ios/Shared/Theme.swift` | watch 侧七区色若需要 |
| Modify `codes/ios/sky-wanderer/MeView.swift` / `MeScreens.swift` / `SkyWandererApp.swift` / `HomeView.swift` | 心率区间设置页 |
| Modify `codes/ios/sky-wanderer-watch/WatchMeConfigViews.swift` | 手表设置页 |
| Modify `codes/ios/sky-wanderer/WatchWorkoutBridge.swift` + watch companion | WC 同步 profile |
| Modify `codes/ios/sky-wanderer/DetailView.swift` / `LiveWorkoutView.swift` | 动态 bands |
| Modify `codes/ios/sky-wanderer/PhoneAppState.swift` | 持有 store、重算触发 |
| Create `codes/ios/heart-rate-zone-check/main.swift` | 边界与锚点单测 |
| Modify `codes/ios/training-estimate-check/main.swift` | 传入固定 profile |
| Modify `docs/design/sky-design-system.md` | 区间分界说明 |

---

### Task 1: Profile + Math bands + check

**Files:**
- Create: `codes/ios/Shared/HeartRateZoneProfile.swift`
- Create: `codes/ios/Shared/HeartRateZoneMath.swift`
- Create: `codes/ios/heart-rate-zone-check/main.swift`

**Interfaces:**
- Produces:
  - `enum HeartRateZoneMethod: String, Codable, CaseIterable { case maxHR, heartRateReserve, lactateThreshold }`
  - `struct HeartRateAnchor: Codable, Equatable { var auto: Bool; var manual: Double?; var computed: Double?; var note: String }` — `effective` = auto ? computed : manual
  - `struct HeartRateZoneProfile: Codable, Equatable { var method; var resting; var max; var lactateThreshold; var updatedAt: Date }` — `static var draft` 默认 maxHR、三锚点 auto=true 且 computed 空
  - `HeartRateZoneMath.bands(_ profile) -> [ZoneBand]`
  - `HeartRateZoneMath.edwardsWeight(bandIndex:method:) -> Double`
  - `HeartRateZoneMath.methodCopy(_ method) -> (title, body, use)`

- [ ] **Step 1: Write failing checks**

```swift
// heart-rate-zone-check/main.swift
var p = HeartRateZoneProfile.draft
p.max.auto = false
p.max.manual = 198
p.resting.auto = false
p.resting.manual = 54
p.lactateThreshold.auto = false
p.lactateThreshold.manual = 175

p.method = .maxHR
let maxBands = HeartRateZoneMath.bands(p)
check(maxBands.count == 5, "maxHR five bands")
check(maxBands[0].range.contains("50") || maxBands[0].lower == 198*0.5, "Z1 from 50%")
near(maxBands[0].lower, 99, 0.6, "50% of 198") // 99
near(maxBands[4].lower, 178.2, 0.6, "90% of 198")

p.method = .heartRateReserve
let hrrBands = HeartRateZoneMath.bands(p)
near(hrrBands[0].lower, 54 + 0.5*(198-54), 0.6, "HRR 50%")
check(hrrBands.count == 5, "HRR five")

p.method = .lactateThreshold
let friel = HeartRateZoneMath.bands(p)
check(friel.count == 7, "Friel seven")
check(friel.map(\.name) == ["恢复","有氧","节奏","次阈","超阈","最大摄氧","无氧"], "Friel names")
near(friel[1].lower, 175*0.85, 0.6, "Z2 85%")
near(friel[4].lower, 175*1.00, 0.6, "Z5a 100%")
check(HeartRateZoneMath.edwardsWeight(bandIndex: 6, method: .lactateThreshold) == 5, "Z5c weight 5")
check(HeartRateZoneMath.edwardsWeight(bandIndex: 4, method: .maxHR) == 5, "Z5 weight 5")
check(friel[1].contains(148.75), "148.75 is Z2 exact lower")
check(!friel[1].contains(148.74), "just under Z2 stays out")
check(friel[1].range == "149–157" || friel[1].range.hasPrefix("149"), "Z2 label starts at 149 not 148")
```

- [ ] **Step 2: Run — expect compile fail**

```bash
cd /agent/repos/sky-wanderer
swiftc -swift-version 5 \
  codes/ios/Shared/ZoneDwell.swift \
  codes/ios/Shared/HeartRateZoneProfile.swift \
  codes/ios/Shared/HeartRateZoneMath.swift \
  codes/ios/heart-rate-zone-check/main.swift \
  -o /tmp/heart-rate-zone-check && /tmp/heart-rate-zone-check
```

- [ ] **Step 3: Implement profile + math**

`bands` 规则（左闭右开，与 `ZoneBand.contains` 一致）：

- maxHR：cutoffs = HRmax × [0.50, 0.60, 0.70, 0.80, 0.90]；无 HRmax 用 190
- HRR：cutoffs = HRrest + HRR × 同上；缺锚点时回退 maxHR bands
- Friel：LTHR × [0.85, 0.90, 0.95, 1.00, 1.03, 1.06]；Z1 lower=0.001；Z5c upper=∞；缺 LTHR 回退 maxHR

名称：五区用「有氧基础…冲刺能力」；七区用上表。`ZoneBand.lower/upper` 用精确 Double；`range` 整数文案按 spec「区间展示与判定一致」：下界 `ceil`、开区间上界末整数 `floor(upper - eps)`，禁止对下界 `floor`（148.75 → 展示 149，不是 148）。

- [ ] **Step 4: Run check — pass**

- [ ] **Step 5: Commit**

```bash
git add codes/ios/Shared/HeartRateZoneProfile.swift \
  codes/ios/Shared/HeartRateZoneMath.swift \
  codes/ios/heart-rate-zone-check/main.swift
git commit -m "iOS: add heart-rate zone profile and Friel/HRR/maxHR band math"
```

---

### Task 2: Anchor auto-calc + HealthKit resting

**Files:**
- Create: `codes/ios/Shared/HeartRateAnchorMath.swift`
- Modify: `codes/ios/Shared/AppleHealth.swift`（`readTypes` + `restingHeartRateSamples` / median helper）
- Modify: `codes/ios/heart-rate-zone-check/main.swift`

**Interfaces:**
- Produces:
  - `struct HeartRateAnchorSources` — resting samples summary, max peak workout id, LTHR candidates
  - `HeartRateAnchorMath.computeResting(dailyResting: [Double]) -> (value: Double?, note: String)`
  - `HeartRateAnchorMath.computeMax(workouts: [WorkoutRecord], now: Date) -> (value: Double?, workoutID: UUID?, note: String)`
  - `HeartRateAnchorMath.computeLTHR(workouts:now:maxHR:) -> (value: Double?, candidates: [(id, contribution)], note: String)` — 标记测 thr 优先；未标记须稳态 ≥85% HRmax；无硬努力则空
  - 半马：`50...150` 分钟跑步族，`resolvedAverageHeartRate * 0.95`
  - 测 thr 型：`25..<50` 分钟（不含 50），后 20 分钟序列平均（或整次平均）
  - 正好 50 分钟只走半马路径，禁止两条候选同时产生

- [ ] **Step 1: Failing checks for LTHR ×0.95 and max peak filter**

```swift
let half = // WorkoutRecord fixture: outdoorRunning, trainingDuration 7200, averageHeartRate 175, heartRate sparse
let r = HeartRateAnchorMath.computeLTHR(workouts: [half], now: half.start.addingTimeInterval: 86400)
near(r.value ?? 0, 175*0.95, 0.6, "half marathon 0.95")

let short = // 8 min workout with peak 200 — must be ignored (<10 min)
let tall = // 40 min, avg 150, peak 198
let m = HeartRateAnchorMath.computeMax(workouts: [short, tall], now: ...)
near(m.value ?? 0, 198, 0.6, "max from tall only")
```

- [ ] **Step 2: Implement math + HK resting read**

`AppleHealth.readTypes` 加入 `.restingHeartRate`。新增 `static func recentRestingHeartRates(days: Int) async -> [Double]`。

- [ ] **Step 3: Check pass + commit**

```bash
git commit -m "iOS: compute resting, max, and LTHR anchors from workouts and HealthKit"
```

---

### Task 3: Store + WC sync payload

**Files:**
- Create: `codes/ios/Shared/HeartRateZoneStore.swift`
- Modify: `codes/ios/Shared/PhoneWatchLiveSync.swift`（或新建小文件）增加 profile 键与编解码
- Modify: check

**Interfaces:**
- `HeartRateZoneStore`：`load()` / `save(_:)` / `profile`；UserDefaults key `sky.hrZone.profile`
- `payload(profile) -> [String: Any]` 与 `parse(message) -> HeartRateZoneProfile?`
- 合并：远端 `updatedAt` 更新则覆盖本地

- [ ] Implement + unit test round-trip Codable and last-write-wins
- [ ] Commit: `iOS: persist and encode heart-rate zone profile for phone-watch sync`

---

### Task 4: Wire Edwards + analysis + list copy

**Files:**
- Modify: `TrainingEstimate.swift`, `AnalysisScore.swift`, `Models.swift`（`sessionLoad` 若需 profile 参数）
- Modify: `RecordListCard.swift` 负荷说明
- Modify: `training-estimate-check` / `analysis-score-check`

**规则：**
- `sessionLoad(..., profile: HeartRateZoneProfile = .draft)` 用 `HeartRateZoneMath.bands` + `edwardsWeight`
- 七区有氧：index 0..<3；无氧：3..<7
- 列表文案去掉「参考最大心率 190」，改为「区间来自『我的 → 心率区间』」

- [ ] Update checks with fixture profile (rest 54, max 198, LTHR 175)
- [ ] Commit: `iOS: score session load from the user's heart-rate zone profile`

---

### Task 5: Theme seven-zone colors + design doc

**Files:**
- Modify: `SkyTheme.swift` Zone.ordered → 支持 7：`[base, endurance, threshold, speed, sprintA, sprintB, sprintC]`；五区调用方继续用 `orderedFive` 或 `ordered.prefix(5)`
- Modify: `docs/design/sky-design-system.md` 区间分界段
- 配速仍五色

建议 hex：sprintA `#E53935`，sprintB `#C62828`，sprintC `#8E0000`（标签色相应加深可读）。

- [ ] Commit: `iOS: add Friel seven-zone colors to Sky theme`

---

### Task 6: Phone Me settings screen

**Files:**
- Modify: `MeRoute` + `MeView` + `HomeView` destination + `MeScreens.swift` 新 `MeHeartRateZonesScreen`
- Modify: `PhoneAppState` 持有 `HeartRateZoneStore`，保存时 `objectWillChange` + 触发 WC 推送 + 可选 `sync` 到对端

UI：
1. 三选一方式 + 说明/用途
2. 当前边界表（ForEach bands）
3. 三锚点：Toggle 自动；关则 TextField/Stepper；开则只读 + 展开 note；按钮「重新计算」调 AnchorMath + HK
4. 脚注两句

- [ ] Manual smoke: 切换方式边界表行数 5↔7
- [ ] Commit: `iOS: add heart-rate zones settings on phone Me`

---

### Task 7: Watch Me settings + WC sync

**Files:**
- Modify: `WatchMeConfigViews.swift` — `WatchMePush.heartRateZones` + 设置页（List）
- Modify: `WatchWorkoutBridge` / `WatchCompanionMirror` / `WatchAppState`：收发 profile applicationContext 或 message
- 手表改完 save + push；手机收到 apply 若更新

- [ ] Commit: `iOS: heart-rate zones settings on watch with phone sync`

---

### Task 8: Detail + live charts use profile

**Files:**
- Modify: `DetailView.swift` — `heartBands` from store；`ZoneSeriesCard` 色用 `ordered` 按 bands.count
- Modify: `LiveWorkoutView.swift` — 删除分叉「区间 1…5」；`LiveHeartZones` 改用 `ZoneDwell.shares` + profile bands（与详情一致，含抽稀后备）
- `ZoneScale.heart`：若仍有调用，改为读 profile 或标为仅图表草稿并改调用点

- [ ] Commit: `iOS: detail and live heart zones follow user profile`

---

### Task 9: Self-review gate + PR update

- [ ] Run: `heart-rate-zone-check`, `training-estimate-check`, `analysis-score-check`（及相关）
- [ ] Grep 仓库：`190` 在心率区间文案 / `ZoneDwell.heartBands` 生产路径应消失或仅 draft
- [ ] Update PR title/body：实现说明 + 链到 spec；保留人工编辑过的有效内容
- [ ] Push branch

---

## Spec coverage

| Spec | Task |
| --- | --- |
| 三算法 + Friel 七区 | 1 |
| 默认 maxHR、50% Z1、×0.95、权重 5,5,5 | 1–2 |
| 锚点自动/手动 | 2, 6, 7 |
| HK resting | 2 |
| 负荷重算 | 4 |
| 手机设置 | 6 |
| 手表设置 + 同步 | 3, 7 |
| 详情/运动中 | 8 |
| 七区色 + 设计文档 | 5 |

## Execution

Plan complete. After save: implement with subagent-driven-development (recommended) or executing-plans inline.
