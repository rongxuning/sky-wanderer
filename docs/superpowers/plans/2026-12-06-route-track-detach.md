# 路线轨迹从 phone.json 拆出 Implementation Plan

> **For agentic workers:** REQUIRED SUB-SKILL: Use superpowers:subagent-driven-development (recommended) or superpowers:executing-plans to implement this plan task-by-task. Steps use checkbox (`- [ ]`) syntax for tracking.

**Goal:** 把 `SavedRoute.points` 的完整轨迹从 `phone.json` 拆到侧车文件，列表只留摘要点，消除收藏等小写入时整库编码全部轨迹点的卡顿。

**Architecture:** 镜像已有的 `WorkoutTrackStore`：新建 `RouteTrackStore`，完整点写入 Application Support `route-tracks/<id>.json`；`SavedRoute.points` 只保留最多 64 个均匀采样点供缩略图；列表距离/爬升改读拆分时写入的缓存字段（摘要点不能再算真实里程）。详情、海拔、检查点、训练选用路线一律通过 `RouteTrackStore.points(for:)` 取完整轨迹。原始 `gpx/<id>.gpx` 不动。

**Tech Stack:** Swift / Foundation，Shared 层 + phone / watch 读取路径，`route-track-store-check` 命令行校验。

## Global Constraints

- 行为与 `WorkoutTrackStore` 对齐：短轨迹（≤ `summaryLimit`）可留在 `phone.json`；长轨迹必须拆出。
- 旧 `phone.json` 无侧车字段时必须可解码；启动时一次性 `migrate`。
- 侧车写失败时保留完整 `points` 在 `phone.json`（与 workout 一致），不得丢轨迹。
- 删除路线时先更新库再删侧车（与当前 `deleteRoute` + GPX 顺序一致：立即落盘后再删文件）。
- 不改 GPX 原文；`RouteGPXStore` 职责不变。

---

## 现状与动机

| 数据类型 | 现状 |
| --- | --- |
| 训练完整轨迹 | `workout-tracks/<id>.json`，`phone.json` 只留 ≤64 点摘要 |
| 导入路线完整轨迹 | **整段嵌在 `SavedRoute.points` → `phone.json`** |
| 原始 GPX | `gpx/<id>.gpx`（仅原文，不替代内存点） |

每次 `mutate`（含收藏）都要 `JSONEncoder` 编码整个 `routes` 数组，长 GPX 会把主线程拖慢。目标是让 `phone.json` 里的路线行与训练记录一样轻。

## 目标数据形状

`SavedRoute` 新增（命名与 workout 对称）：

```swift
/// 完整轨迹相对 Application Support 路径，如 `route-tracks/<id>.json`。Nil = 仍嵌在 `points` 或短轨迹。
var trackFilename: String? = nil
/// 完整轨迹点数。侧车存在时以侧车为准；列表/无障碍可用。
var pointCount: Int = 0
/// 拆分时用完整点算好的列表指标。摘要 `points` 不得再用于距离/爬升。
var trackDistanceMeters: Double = 0
var trackAscentMeters: Double = 0
```

`points`：列表缩略图用的摘要（≤64）；或短轨迹的全量。

侧车文件：`[GeoPoint]` 的 JSON，iso8601 日期，与 `WorkoutTrackStore` 相同编码策略。

## 文件职责

| 文件 | 职责 |
| --- | --- |
| Create `codes/ios/Shared/RouteTrackStore.swift` | save/load/delete/summarize/detach/migrate/`points(for:)` |
| Modify `codes/ios/Shared/Models.swift` | `SavedRoute` 新字段 + Codable 默认值 |
| Modify `codes/ios/sky-wanderer/PhoneAppState.swift` | 启动 migrate；import/delete/replacePreset 走 store；对外 `routePoints(for:)` |
| Modify 所有读 `route.points` 的 UI / Shared 调用点 | 需要完整轨迹处改为 `RouteTrackStore.points(for:)` 或 app 封装 |
| Modify 列表卡片距离/爬升 | 改用 `trackDistanceMeters` / `trackAscentMeters` |
| Create `codes/ios/route-track-store-check/main.swift` | 镜像 `workout-track-store-check` |
| Modify watch 读路线处 | 同 phone：完整点走 store |

## 调用点改造原则

- **只要摘要形状（缩略图）**：可用 `route.points`（迁移后已是摘要）。
- **要真实几何（详情地图、海拔、分段、公里点、训练 draft、距离/爬升精度）**：必须 `RouteTrackStore.points(for: route)`。
- **列表数字**：用缓存的 `trackDistanceMeters` / `trackAscentMeters`，不要对摘要点跑 `RouteStats`。

主要排查目录：`RoutesView.swift`、`RouteFactEditSheet.swift`、`RouteCheckpointListSheet.swift`、`StartMapView.swift`、`PlannedRouteProgress.swift`、`RouteStats.swift` 调用方、`sky-wanderer-watch/WatchRoutesViews.swift`。

---

### Task 1: RouteTrackStore + 模型字段 + 校验

**Files:**
- Create: `codes/ios/Shared/RouteTrackStore.swift`
- Modify: `codes/ios/Shared/Models.swift`（`SavedRoute`）
- Create: `codes/ios/route-track-store-check/main.swift`
- Test: 同 check 目标

**Interfaces:**
- Produces: `RouteTrackStore.folder`, `summaryLimit`, `filename(for:)`, `save`, `load`, `delete`, `summarize`, `points(for:)`, `detach(_:)`, `migrate(_:)`
- Produces: `SavedRoute.trackFilename`, `pointCount`, `trackDistanceMeters`, `trackAscentMeters`

- [ ] **Step 1: 写失败校验骨架**（文件夹名、filename、summarize 首尾、短轨迹不拆、长轨迹 detach 后 `points.count ≤ 64` 且侧车可读、指标缓存与完整点一致）

```swift
check(RouteTrackStore.folder == "route-tracks", "folder name")
check(RouteTrackStore.summaryLimit == 64, "summary limit matches workouts")
// detach long route → trackFilename set, points summarized, metrics match RouteStats on full
```

- [ ] **Step 2: 实现 `RouteTrackStore`**（直接参照 `WorkoutTrackStore`；`detach` 内用完整点写 `trackDistanceMeters` / `trackAscentMeters`）

- [ ] **Step 3: 扩展 `SavedRoute` Codable**（`decodeIfPresent` 默认 nil/0；旧档兼容）

- [ ] **Step 4: 跑 `route-track-store-check` 至通过**

- [ ] **Step 5: Commit** `iOS：新增 RouteTrackStore 与 SavedRoute 侧车字段`

---

### Task 2: 启动迁移与 PhoneAppState 读写

**Files:**
- Modify: `codes/ios/sky-wanderer/PhoneAppState.swift`
- Modify: `codes/ios/sky-wanderer-watch/WatchAppState.swift`（若 watch 也 load `Database`）

**Interfaces:**
- Consumes: `RouteTrackStore.migrate`, `detach`, `points(for:)`, `delete`
- Produces: `PhoneAppState.routePoints(for: SavedRoute) -> [GeoPoint]`（对称 `routePoints(for: WorkoutRecord)`）

- [ ] **Step 1: `init` 在现有 `WorkoutTrackStore.migrate` 旁调用 `RouteTrackStore.migrate(&loaded.routes)`，有变更再 save**

- [ ] **Step 2: `addGPXRoutes`：先组完整 `SavedRoute`，再 `detach`，再 append；缩略图 warm 用完整点（detach 前或 `points(for:)`）**

- [ ] **Step 3: `deleteRoute`：在立即落盘后 `RouteTrackStore.delete`（与删 GPX 同级）**

- [ ] **Step 4: `replacePresetRunning`：改点后重新 `detach` 该 preset**

- [ ] **Step 5: 增加 `routePoints(for: SavedRoute)` 供 UI 使用**

- [ ] **Step 6: Commit** `iOS：启动迁移路线轨迹并接入导入/删除`

---

### Task 3: UI / Shared 改为读完整点与缓存指标

**Files:**
- Modify: `codes/ios/sky-wanderer/RoutesView.swift`（列表距离/爬升；详情与海拔用完整点）
- Modify: 其它 `route.points` 全量几何调用点（见上表）
- Modify: watch 对应视图（若有全量几何）

**Interfaces:**
- Consumes: `app.routePoints(for:)` 或 `RouteTrackStore.points(for:)`
- Consumes: `route.trackDistanceMeters`, `route.trackAscentMeters`, `route.pointCount`

- [ ] **Step 1: `RouteSummaryCard` 距离/爬升改缓存字段；缩略图可继续用 `route.points`；`points.count >= 2` 判断改 `pointCount >= 2` 或 `points.count`**

- [ ] **Step 2: `RouteDetailView` / 海拔 / 分段 / 公里点：入口处 `let points = RouteTrackStore.points(for: route)`，下游不再读嵌入全量**

- [ ] **Step 3: 训练选线、`PlannedRouteProgress`、事实编辑等路径同样替换**

- [ ] **Step 4: 手动或 check：旧长路线启动后 `phone.json` 体积明显下降；收藏切换不再卡在编码全轨迹**

- [ ] **Step 5: Commit** `iOS：路线列表与详情改为侧车完整轨迹`

---

### Task 4: 回归与收尾

**Files:**
- Modify: `codes/ios/route-checkpoint-check/main.swift`（旧 JSON 无新字段仍通过；可选 round-trip `trackFilename`）
- Modify: `docs/superpowers/plans/2026-12-06-route-track-detach.md`（勾选完成项）

- [ ] **Step 1: 扩展 checkpoint decode 断言：缺字段时 `trackFilename == nil`，`pointCount == 0`**

- [ ] **Step 2: 跑 `route-track-store-check`、`route-checkpoint-check`、`training-route-check`**

- [ ] **Step 3: PR：说明迁移行为、列表改用缓存里程、与 workout-tracks 对称**

---

## 非目标（本计划不做）

- 不把完整轨迹改成「每次从 GPX 解析」（侧车 JSON 点列更适合随机读）。
- 不合并 `gpx/` 与 `route-tracks/`（原文 GPX 与运行时点列职责不同）。
- 不在本计划内继续改 `mutate` 异步策略（可与收藏性能 PR 并行，但轨迹拆分本身即可大幅缩小编码体积）。

## 风险与缓解

| 风险 | 缓解 |
| --- | --- |
| 列表用摘要点算距离变小 | 强制用 `trackDistanceMeters` / `trackAscentMeters` |
| 迁移中途杀进程 | `detach` 先写侧车成功再改内存字段；失败则保持嵌入全量 |
| 详情打开多一次磁盘读 | 可接受；必要时再加内存缓存（本计划不强制） |
| Watch / 扩展共用模型 | Shared store + 同步 migrate |

## 建议落地顺序

1. Task 1（可独立合入，行为未切换）
2. Task 2 + 3（同一 PR，避免半迁移 UI）
3. Task 4 校验与说明

预计侵入面：Shared 模型 + 一处新 store + PhoneAppState + 路线相关视图；模式已有 `WorkoutTrackStore` 可抄，风险可控。
