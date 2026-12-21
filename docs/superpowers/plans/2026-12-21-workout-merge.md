# 训练记录合并 Implementation Plan

> **For agentic workers:** REQUIRED SUB-SKILL: Use superpowers:subagent-driven-development (recommended) or superpowers:executing-plans to implement this plan task-by-task. Steps use checkbox (`- [ ]`) syntax for tracking.

**Goal:** 在记录列表左侧工具栏加入合并，让用户勾选 2 到 8 条训练，预览后合成一条本地记录，并删除源记录。

**Architecture:** 纯函数 `WorkoutMerge` 负责排序、裁剪、间隔暂停、序列与轨迹拼接，不碰磁盘。`PhoneAppState.mergeWorkouts` 写入新轨迹、插入新记录、再走现有删除路径。列表选择态和预览页只展示 `WorkoutMerge.preview` 的结果，不另写一套算法。

**Tech Stack:** Swift / SwiftUI / MapKit；现有 `swiftc` 命令行 check。Shared 新文件必须能在无 UIKit 下编译。

**Spec:** `docs/superpowers/specs/2026-12-06-workout-merge-design.md`

## Global Constraints

- 方案 B：新建记录，再删除源记录。首版不做撤销。
- 间隔默认记为暂停。间隔大于 2 小时默认阻止合并。间隔只在存活段之间计算。
- 重叠用裁剪。同起点时墙钟更长的记录先占坑。
- 前缀重叠时后到段的有效 `start` 前移，`end` 保持原值。
- 边界时刻和同秒样本都归排序更靠前的存活段。
- 距离用保留窗口上的 `progress(b) - progress(a)`。合并后的 `distanceProgress` 按秒排序，最后一个点的值等于 `distanceMeters`。
- `lapMarks` 写成 `[]`。公里分段走距离曲线。
- `origin` 只能是 `.apple` 或 `.simulated`，禁止 `.sample`。
- 负荷和单次评分分别调用现有 `sessionLoad` 与 `AnalysisScore.session`，读取当前心率区间资料。不相加，不平均。
- 心率恢复只保留合并结束时刻对应的那一条。
- 爬升按存活轨迹段分别调用 `RouteClimb`，再相加。间隔两端不能放进同一次爬升计算。
- 删除源记录时走现有 denylist，并且等 `phone.json` 落盘后再删源轨迹。
- 不写回 Apple 健康。不改手表端列表，不改 Android，不做服务端同步。
- 文案用方案第 3.4 节：`合并`、`已选 N 条`、`预览合并`、`合并为一条`、`已合并为 1 条记录`。
- `gapIgnoreSeconds = 5`，`gapWarnSeconds = 1800`，`gapBlockSeconds = 7200`，选择上限 8。跨运动类型允许，但预览要确认主类型。主类型默认取训练时长最长的一条，并列时取开始更早的一条。

检查命令（后续任务都用这一条，按任务往里加源文件）：

```bash
cd /agent/repos/sky-wanderer
swiftc -swift-version 5 \
  codes/ios/Shared/Models.swift \
  codes/ios/Shared/TrainingEstimate.swift \
  codes/ios/Shared/ZoneDwell.swift \
  codes/ios/Shared/HeartRateZoneProfile.swift \
  codes/ios/Shared/HeartRateZoneMath.swift \
  codes/ios/Shared/HeartRateZoneStore.swift \
  codes/ios/Shared/SampleLibrary.swift \
  codes/ios/Shared/Database.swift \
  codes/ios/Shared/AccountIdentity.swift \
  codes/ios/Shared/Formatting.swift \
  codes/ios/Shared/WorkoutTrackStore.swift \
  codes/ios/Shared/HealthSeries.swift \
  codes/ios/Shared/RouteStats.swift \
  codes/ios/Shared/AnalysisScorePlaceholder.swift \
  codes/ios/Shared/AnalysisScore.swift \
  codes/ios/Shared/AnalysisPeriod.swift \
  codes/ios/Shared/WorkoutMerge.swift \
  codes/ios/workout-merge-check/main.swift \
  -o /tmp/workout-merge-check && /tmp/workout-merge-check
```

`SampleLibrary` 会引用 `MapOrigin.fallback`。check 的 `main.swift` 开头照抄 `workout-delete-check`：

```swift
enum MapOrigin {
    static let fallback = GeoPoint(latitude: 31.24, longitude: 121.49, altitude: 12, timestamp: nil)
}
```

期望输出：`workout-merge-check: ok`。失败时打印每条 `check` 的说明并以非零退出。

---

## File Structure

| 文件 | 职责 |
| --- | --- |
| `codes/ios/Shared/WorkoutMerge.swift` | 常量、预览模型、存活段、拼接、`preview` / `build` |
| `codes/ios/workout-merge-check/main.swift` | 无界面断言 |
| `codes/ios/Shared/Models.swift` | 可选字段 `mergedFromIDs`，旧文件缺省为 `nil` |
| `codes/ios/sky-wanderer/PhoneAppState.swift` | `isMerging`、`mergeWorkouts`、导入门闩 |
| `codes/ios/sky-wanderer/RecordFeedView.swift` | 左栏合并按钮、选择态、底栏 |
| `codes/ios/sky-wanderer/WorkoutMergePreviewView.swift` | 预览页 |
| `codes/ios/sky-wanderer/RecordSwipeCard`（现位于 `RecordFeedView.swift`） | 选择态下关闭左滑删除 |

`Shared/` 与 `sky-wanderer/` 由 Xcode synchronized root 收录，不改 `project.pbxproj`。

---

### Task 1: 排序、裁剪、存活段

**Files:**
- Create: `codes/ios/Shared/WorkoutMerge.swift`
- Create: `codes/ios/workout-merge-check/main.swift`

**Interfaces:**
- Produces:
  - `WorkoutMerge.gapIgnoreSeconds`、`gapWarnSeconds`、`gapBlockSeconds`、`selectionLimit`
  - `WorkoutMerge.Survivor`：`sourceID`、`start`、`end`、`keptDistanceMeters`、`keptTrainingSeconds`
  - `WorkoutMerge.survivors(of records: [WorkoutRecord]) -> [Survivor]`
  - 排序键：`start` 升序，`elapsedDuration` 降序，`trainingDuration` 降序，`id.uuidString` 升序

- [ ] **Step 1: 写失败检查**

在 `main.swift` 放入构造器 `record(id:start:end:distance:)`，它生成一条户外跑，`trainingDurationSeconds` 等于墙钟时长，`distanceProgress` 为 `[0, distance]`。然后断言：

```swift
let a = record(id: idA, start: t0, end: t0.addingTimeInterval(1800), distance: 5000)
let b = record(id: idB, start: t0.addingTimeInterval(1200), end: t0.addingTimeInterval(3000), distance: 4000)
let kept = WorkoutMerge.survivors(of: [b, a])
check(kept.count == 2, "prefix overlap keeps two survivors")
check(kept[1].start == a.end, "later survivor start moves to the earlier end")
check(kept[1].end == b.end, "later survivor keeps its end")
check(kept[0].end <= kept[1].start, "survivors do not overlap")
```

再加三条：

- 短记录完全落在长记录内时，存活段只有长记录。
- 两条记录 `start` 相同、时长不同时，长记录占坑。
- 裁剪后训练时长小于 30 秒且距离小于 1 米时，该条不进入存活段，也不挡住后面那条记录的完整窗口。

- [ ] **Step 2: 编译，确认失败**

Run: 上面的 `swiftc` 命令，此时还不要把尚不存在的文件写进命令以外的占位。  
Expected: 编译失败，`WorkoutMerge` 未定义。

- [ ] **Step 3: 实现 `survivors`**

按方案第 4.0、4.2、4.3 节实现闭区间差。忽略判定通过后才写入占用集合。距离增量先用 `distanceProgress` 插值；没有曲线时按保留训练时长比例估算。本任务不写暂停，也不改 `WorkoutRecord`。

- [ ] **Step 4: 再跑检查**

Expected: 上述断言通过。若 `main.swift` 末尾在 `failures.isEmpty` 时打印 `workout-merge-check: ok`，此时就应看到这行。

- [ ] **Step 5: Commit**

```bash
git add codes/ios/Shared/WorkoutMerge.swift codes/ios/workout-merge-check/main.swift
git commit -m "feat: keep non-overlapping workout spans for merge"
```

---

### Task 2: 间隔暂停与阻止条件

**Files:**
- Modify: `codes/ios/Shared/WorkoutMerge.swift`
- Modify: `codes/ios/workout-merge-check/main.swift`

**Interfaces:**
- Consumes: `WorkoutMerge.survivors(of:)`
- Produces:
  - `WorkoutMerge.Preview`：`survivors`、`gapSeconds`、`warnings`、`blockedReason`、`sportConflict`、`suggestedSport`
  - `WorkoutMerge.preview(records:forceLongGap:) -> Preview`
  - 间隔暂停只根据相邻存活段生成，秒数相对 `merged.start`

- [ ] **Step 1: 写失败检查**

```swift
let gap = WorkoutMerge.preview(records: [first, secondWithTenMinuteGap], forceLongGap: false)
check(gap.blockedReason == nil, "a ten minute gap can merge")
check(gap.pauseIntervals.contains { $0.endSecond - $0.startSecond == 600 }, "the gap becomes a pause")

let blocked = WorkoutMerge.preview(records: [first, secondThreeHoursLater], forceLongGap: false)
check(blocked.blockedReason != nil, "a gap over two hours is blocked")

let contained = WorkoutMerge.preview(records: [long, shortInside, later], forceLongGap: false)
check(!contained.pauseIntervals.contains { $0.startSecond == shortInside.end offset }, "a dropped record does not create a pause")
```

`secondWithTenMinuteGap.start` 比 `first.end` 晚 600 秒。包含用例里，短记录的结束时间不能变成暂停起点。

- [ ] **Step 2: 跑检查，确认新断言失败**

- [ ] **Step 3: 实现 preview 的时间部分**

间隔 `<= 5` 秒忽略。`5` 秒到 `1800` 秒写入暂停，预览带「中间空档约 M 分钟，将记为暂停」。`1800` 秒到 `7200` 秒仍暂停，并标记强提示。超过 `7200` 秒且 `forceLongGap == false` 时写入 `blockedReason`。存活段少于 2 条时同样阻止。

- [ ] **Step 4: 跑检查通过**

- [ ] **Step 5: Commit**

```bash
git commit -am "feat: turn merge gaps into pauses after overlap clipping"
```

---

### Task 3: 距离曲线、序列、分段

**Files:**
- Modify: `codes/ios/Shared/WorkoutMerge.swift`
- Modify: `codes/ios/workout-merge-check/main.swift`

**Interfaces:**
- Consumes: 存活段、间隔暂停
- Produces: `WorkoutMerge.build(records:sport:forceLongGap:id:) -> WorkoutMerge.Result`
- `Result` 含 `record: WorkoutRecord`、`track: [GeoPoint]`，失败时含 `blockedReason`
- 合并记录的 `lapMarks == []`，`distanceProgress.last?.value == distanceMeters`，且 `second` 单调不减

- [ ] **Step 1: 写失败检查**

前缀重叠用例：后一条的 `distanceProgress` 终点是整段累计值。断言合并距离等于前一条距离加上 `progress(end) - progress(keptStart)`，而不是两条终点之和。

再断言：

```swift
check(merged.lapMarks.isEmpty, "merged laps are cleared")
check(merged.distanceProgress.map(\.second) == merged.distanceProgress.map(\.second).sorted(), "distance curve stays ordered")
check(merged.distanceProgress.last?.value == merged.distanceMeters, "curve end matches distance")
check(!merged.resolvedSplits.isEmpty, "splits come from the merged distance curve")
```

同秒心率样本保留排序更靠前的来源。后到段在边界时刻的原始心率不进入结果。

- [ ] **Step 2: 跑检查，确认失败**

- [ ] **Step 3: 实现拼接**

每个保留片段写入两端距离锚点，再写入窗口内部点。全部点汇总后按 `second` 排序，同秒时锚点优先。其它序列只保留归属该存活段的点，时间改成相对合并 `start` 的秒。源暂停先裁进该源的保留窗口，窗口外的丢掉，跨边界的截断，再平移到合并时间轴，并与间隔暂停一起交给 `WorkoutPause.merged`。检查里放一条「后一段的暂停落在被裁掉的前缀里」，断言合并后的 `pauseIntervals` 不含这段，且前一段的 `resolvedSplits` 不因此变短。用 `HealthSeries.splits` 重算 `splits`，调用时 `laps` 传空数组。

只有平均心率的保留训练时段，按方案 §7.1 补点，间隔不超过 15 秒，暂停里不补。加密在每次拼接后都做，不要求先发生补点。一段密采样、一段稀释序列时也要加密稀释段。心率按 §7.1 的中位数上限，超过上限的掉线不插值。步频若全部间隔都超过 30 秒，加密该段所有不跨越暂停的间隔，不用中位数上限。

检查：

- 前一段有序列、后一段只有平均心率 160。合并后 `sessionLoad` 大于「只按前一段序列计算」的负荷，且 `resolvedAverageHeartRate` 落在两段心率之间。
- 前一段心率点距 45 秒，后一段心率点距 5 秒，两段都有序列。合并后前一段的区时间仍大于 0。
- 前一段步频间隔为 35 秒、40 秒、90 秒，后一段步频点距 5 秒。合并后 `resolvedAverageCadence` 计入前一段的样本。
- 前一段常规点距 45 秒，中间插入一段 5 分钟无样本、且没有暂停记录的掉线。合并后这段掉线不增加负荷。
- 前一段有步频序列、后一段只有平均步频。`resolvedAverageCadence` 大于「只用不完整序列、按合并后的训练时长重算」得到的值。

- [ ] **Step 4: 跑检查通过**

- [ ] **Step 5: Commit**

```bash
git commit -am "feat: stitch merged distance, series, and splits"
```

---

### Task 4: 标量、恢复、爬升、来源

**Files:**
- Modify: `codes/ios/Shared/WorkoutMerge.swift`
- Modify: `codes/ios/Shared/Models.swift`
- Modify: `codes/ios/workout-merge-check/main.swift`

**Interfaces:**
- `WorkoutRecord.mergedFromIDs: [UUID]?`，解码缺省 `nil`，编码时仅非空才写入
- `build` 写入方案第 5.1 节的全部标量
- 轨迹按存活段过滤后拼接，间隔处不插点
- 每段轨迹调用 `RouteClimb.choose` 和 `RouteClimb.totals`，爬升相加

- [ ] **Step 1: 写失败检查**

```swift
check(merged.healthKitUUID == nil, "merged record is not one Health sample")
check(merged.origin == .simulated, "mixed origins stay local")
check(!SampleLibrary.isSeededWorkout(merged), "merged record is not a seeded sample")
check(merged.mergedFromIDs == [first.id, second.id], "source ids are kept for audit")
check(merged.heartRateRecovery == last.heartRateRecovery, "recovery belongs to the merged end")
check(merged.elevationGainMeters == climbA + climbB, "climb is the sum of per-segment RouteClimb")
```

另备一条「最后一段结束被裁掉」的用例：`heartRateRecovery` 为空，`aerobicRecoveryHeartRate == 0`。

全是 `.apple` 时，`origin == .apple`。

负荷检查传入显式 profile，不读 `UserDefaults`：

```swift
let profile = HeartRateZoneProfile.draft
check(
    merged.sessionLoad(profile: profile) == TrainingEstimate.sessionLoad(
        trainingDuration: merged.trainingDuration,
        heartRate: merged.heartRate,
        averageHeartRate: merged.resolvedAverageHeartRate,
        profile: profile
    ),
    "merged load uses the same profile path as the list"
)
```

再构造两条记录：各 600 秒，没有心率序列，平均心率分别是 100 和 160。草稿资料下它们落在不同区。合并后若仍无序列，负荷按合并训练时长和合并平均心率重算。把这个手算整数写进断言，并断言它等于 `merged.sessionLoad(profile: .draft)`。不要断言它等于两段负荷之和。

单次评分：

```swift
let mergedScore = AnalysisScore.session(merged).composite
let sourceSum = AnalysisScore.session(first).composite + AnalysisScore.session(second).composite
check(mergedScore > 0, "merged session score is computed")
check(mergedScore != sourceSum, "session score is not the sum of source scores")
```

若这组数据的和碰巧相等，把第二条的训练时长改成 40 分钟后再断言。

- [ ] **Step 2: 跑检查，确认失败**

- [ ] **Step 3: 实现字段与 Codable**

`Models.swift` 的 `WorkoutRecord`、`CodingKeys`、`init(from:)`、`encode(to:)` 都加上 `mergedFromIDs`。`thresholdPaceMarked` 按方案第 5.1 节：全部存活源运动类型相同、用户没有改主类型、且至少一条为真时才保留。跨类型或用户改了主类型则为假。`conditions` 用 `WorkoutConditions.merging` 从早到晚折叠。`plannedRouteID` 仅在存活源全部相同且非空时保留。

爬升：有海拔的段用 `RouteClimb`。无海拔且未裁剪的段用源 `elevationGainMeters`。无海拔且被裁剪的段，按保留训练时长 / 源训练时长缩小源爬升。检查里让后一段与前一段重叠，后一段没有海拔，断言合并爬升小于「前一段爬升 + 后一段未缩小的源爬升」。

- [ ] **Step 4: 跑检查通过，并跑旧解码检查**

```bash
swiftc -swift-version 5 \
  codes/ios/Shared/Models.swift codes/ios/Shared/TrainingEstimate.swift \
  codes/ios/Shared/ZoneDwell.swift \
  codes/ios/Shared/HeartRateZoneProfile.swift \
  codes/ios/Shared/HeartRateZoneMath.swift \
  codes/ios/Shared/HeartRateZoneStore.swift \
  codes/ios/Shared/SampleLibrary.swift codes/ios/Shared/HealthSeries.swift \
  codes/ios/Shared/Formatting.swift codes/ios/Shared/Database.swift \
  codes/ios/Shared/AccountIdentity.swift codes/ios/Shared/WorkoutTrackStore.swift \
  codes/ios/health-series-check/main.swift -o /tmp/health-series-check && /tmp/health-series-check
```

Expected: 原有 health-series-check 仍通过。旧 JSON 没有 `mergedFromIDs` 时解码成功。

- [ ] **Step 5: Commit**

```bash
git add codes/ios/Shared/Models.swift codes/ios/Shared/WorkoutMerge.swift codes/ios/workout-merge-check/main.swift
git commit -m "feat: fill merged workout fields, recovery, and climb"
```

---

### Task 5: 本机写入与删除源记录

**Files:**
- Modify: `codes/ios/sky-wanderer/PhoneAppState.swift`
- Modify: `codes/ios/workout-merge-check/main.swift`
- Test: 数据库部分放进 `workout-merge-check`，因为它可以编译 `Database.swift`

**Interfaces:**
- `PhoneAppState.isMerging`
- `PhoneAppState.mergeWorkouts(ids: [UUID], sport: SportKind, forceLongGap: Bool) -> UUID?`
- 成功时返回新 id，并设置 banner `已合并为 1 条记录`
- `importFromApple` 在 `isMerging` 时直接返回

数据库步骤可以先做成 `Database` 上的纯操作，供 check 调用，再由 `PhoneAppState` 包一层持久化：

```swift
mutating func replaceWorkouts(removing ids: [UUID], with merged: WorkoutRecord) -> [WorkoutRecord]
```

它插入合并记录，并对每个源 id 调用 `deleteWorkout(id:deleteSidecars: false)`，返回被移除的行。源轨迹此时仍在磁盘上。

- [ ] **Step 1: 写失败检查**

构造两条带 `routeTrackFilename` 的记录，调用替换函数。断言库里只剩合并记录，健康 UUID 和本地 id 已进入 denylist，且源轨迹文件还在。检查结束时自行删除测试文件。

- [ ] **Step 2: 跑检查，确认失败**

- [ ] **Step 3: 实现替换和 `PhoneAppState.mergeWorkouts`**

顺序固定为：

1. `WorkoutMerge.build` 失败则返回 `nil`，不改库。
2. 合并轨迹至少有 1 个点时调用 `WorkoutTrackStore.save`，并把这些点写入 `route`。一个点都没有时跳过保存，`route` 为空，`routeTrackFilename` 为 `nil`，合并继续。点数组非空但保存失败时返回，源记录不动。
3. 内存中插入合并记录，删除源记录，把源轨迹排入现有 `pendingTrackSidecarDeletes`。
4. 调用与 `deleteWorkout` 相同的持久化路径。落盘成功后由现有清理删除源轨迹。
5. 新记录插入失败时，若写过新轨迹文件则删除它。

检查里合并两条没有轨迹点的室内跑，断言成功且新记录的 `route` 为空。再合并两条只有起点的力量记录，断言新记录的 `route` 仍有这个起点。

`addWorkout` 会拒绝 `.sample`，合并结果不得使用该 origin。合并期间 `isMerging = true`，`importFromApple` 开头若已在合并则返回。

- [ ] **Step 4: 跑 `workout-merge-check` 与 `workout-delete-check`**

`workout-delete-check` 的编译命令见 `codes/ios/workout-delete-check/main.swift` 文件头。Expected: 两个检查都通过。

- [ ] **Step 5: Commit**

```bash
git commit -am "feat: persist a merged workout and retire the sources"
```

---

### Task 6: 列表选择态

**Files:**
- Modify: `codes/ios/sky-wanderer/RecordFeedView.swift`

**Interfaces:**
- 左栏在筛选按钮下方增加合并按钮，直径用 `StartMapChrome.toolDiameter`
- 选择态：`mergeSelecting`、`selectedWorkoutIDs`
- 少于 2 条记录时按钮不可用
- 选择态关闭左滑删除；点卡片切换勾选，不进入详情

- [ ] **Step 1: 加入口**

`filterToolChrome` 现在只放筛选按钮。改成纵向两个按钮：筛选在上，合并在下，间距用现有工具间距。合并按钮的 accessibility label 为 `合并`。记录少于 2 条时 `disabled`。

- [ ] **Step 2: 选择态**

进入选择态后，卡片左侧显示勾选。已选满 8 条时，再点未选卡片不增加选择。底栏显示 `已选 N 条`、`预览合并`、`取消`。`N < 2` 时 `预览合并` 不可用。取消时清空选择并退出选择态。

- [ ] **Step 3: 手势**

选择态下 `RecordSwipeCard` 不响应左滑，也不打开删除确认。筛选罗盘在选择态中保持关闭。

- [ ] **Step 4: 在模拟器或真机走一遍**

打开记录列表，确认筛选仍可用，合并能进入和退出选择态，左滑删除在选择态中不会出现。

- [ ] **Step 5: Commit**

```bash
git commit -am "feat: select record cards for merge from the list tool rail"
```

---

### Task 7: 预览与确认

**Files:**
- Create: `codes/ios/sky-wanderer/WorkoutMergePreviewView.swift`
- Modify: `codes/ios/sky-wanderer/RecordFeedView.swift`

**Interfaces:**
- 预览页只读 `WorkoutMerge.preview`
- 确认时调用 `app.mergeWorkouts(ids:sport:forceLongGap:)`
- 主类型默认值来自 `preview.suggestedSport`，用户可改

- [ ] **Step 1: 预览布局**

自上而下：

1. 各源记录的开始、结束，以及相邻存活段的间隔或重叠说明
2. 合并后的运动类型、距离、训练时长、经过时长、负荷、单次评分
3. 轨迹预览：保留段画实线，间隔两端画虚线
4. 风险文案：间隔、重叠裁剪、被忽略的记录、跨类型、部分无轨迹
5. `合并为一条` 与 `取消`

被阻止时禁用主按钮，并显示 `blockedReason`。超过 2 小时间隔的强制合并开关首版不做，预览只说明原因。

- [ ] **Step 2: 确认**

成功后关闭预览和选择态，列表出现新记录，源记录消失。失败时留在预览页，banner 说明没有合并。

- [ ] **Step 3: 手工核对**

- 两段首尾相接，合并后距离和训练时长为两段之和
- 中间空档在预览里显示为暂停
- 两条没有轨迹的室内记录可以合并
- 两条只有起点的力量记录合并后，列表仍显示起点
- 合并后打开详情，轨迹、分段、负荷、评分与列表一致
- 下拉刷新后，被删的健康记录和本地记录都不会回来
- 修改「我的 → 心率区间」后，合并记录的负荷随之变化

- [ ] **Step 4: Commit**

```bash
git add codes/ios/sky-wanderer/WorkoutMergePreviewView.swift codes/ios/sky-wanderer/RecordFeedView.swift
git commit -m "feat: preview and confirm a merged workout"
```

---

### Task 8: 回归

- [ ] 再跑 `workout-merge-check`、`workout-delete-check`、`health-series-check`、`training-estimate-check`、`analysis-score-check`
- [ ] 确认没有把合并算法写进 `RecordFeedView`
- [ ] 推送并更新 PR

首版到此结束。预览地图以外的详情回放虚线、疑似可合并提示、撤销，留在方案的阶段 2 和阶段 3。
