# 个性化配速区间 Implementation Plan

> **For agentic workers:** REQUIRED SUB-SKILL: Use superpowers:subagent-driven-development (recommended) or superpowers:executing-plans to implement this plan task-by-task. Steps use checkbox (`- [ ]`) syntax for tracking.

**Goal:** 按已确认的三套配速模型（五区压缩 Friel / 同表对照储备 / Friel 七区）替换固定秒/公里草稿，并与 `HeartRateZoneMethod` 联动。

**Architecture:** `PaceZoneMath` 读同一 `HeartRateZoneProfile.method` + FTPa 锚点，产出 `[ZoneBand]`；详情/运动中配速卡与现有 `ZoneDwell.shares` 复用。

**Tech Stack:** Swift / SwiftUI；依赖心率区间 Shared 已合入 `main`（PR #279）。

## Global Constraints

- Spec: `docs/superpowers/specs/2026-12-10-pace-zones-design.md`
- FTPa = 30 分钟测 thr 平均配速，否则半马均配 × 0.97；无锚点时回退固定草稿并明示
- 五区 %FTPa：≥129 / 114–129 / 106–113 / 99–105 / &lt;99
- 七区 %FTPa：≥129 / 114–129 / 106–113 / 99–105 / 97–100 / 90–96 / &lt;90
- 夹具：半马 6'06"（366 s）→ FTPa 5'55"（355 s）；边界见 design 表（允许 ±1 秒展示圆整）
- 不另做配速算法选择器；跟随心率 `method`
- 配速越大越慢；`ZoneBand.contains` 对秒/公里左闭右开
- 展示分秒：下界 `ceil`、开区间上界 `floor(upper − eps)` 的配速文案版（对齐心率区间规则）

## Status

- [x] 产品算法确认
- [x] 心率区间合入 main（PR #279）
- [x] 细任务展开
- [ ] 实现（本分支 `cursor/pace-zones-impl-db9a`）

## File map

| File | Role |
| --- | --- |
| Create `codes/ios/Shared/PaceZoneMath.swift` | `bands(profile:ftpa:)` / 回退草稿 / 分秒 range |
| Create `codes/ios/Shared/PaceAnchorMath.swift` | 半马×0.97 / 测 thr 启发式 |
| Modify `codes/ios/Shared/HeartRateZoneProfile.swift` | 第四锚点 `thresholdPace`（秒/公里） |
| Modify `codes/ios/Shared/HeartRateZoneStore.swift` | 编解码兼容缺省 FTPa |
| Create `codes/ios/pace-zone-check/main.swift` | 夹具单测 |
| Modify `DetailView` / `LiveWorkoutView` / `ZoneScale.pace` / `RouteStats` 配速色 | 动态 bands |
| Modify `MeScreens` / watch Me | 阈配速锚点 + 当前配速边界表 |
| Modify design system note | 配速分界由 FTPa 生成 |

## Tasks

### Task 0: Unblock gate — DONE

- [x] Confirm `HeartRateZoneMethod` / `HeartRateZoneProfile` / store on `main`
- [x] Expand plan into TDD tasks
- [x] Branch `cursor/pace-zones-impl-db9a` from updated `main`

---

### Task 1: PaceZoneMath + fixture check

**Files:**
- Create: `codes/ios/Shared/PaceZoneMath.swift`
- Create: `codes/ios/pace-zone-check/main.swift`
- Modify (minimal): `HeartRateZoneProfile.swift` only if needed for compile (prefer Task 2 for FTPa field)

**Contract:**

```swift
enum PaceZoneMath {
    /// Draft fallback (same as today's fixed bands) when FTPa missing.
    static let draftBands: [ZoneBand]

    /// Five-zone table for `.maxHR` / `.heartRateReserve`; seven for `.lactateThreshold`.
    /// `ftpaSecPerKm` nil → `draftBands` (caller may still show「待阈配速」).
    static func bands(method: HeartRateZoneMethod, ftpaSecPerKm: Double?) -> [ZoneBand]

    static func bands(_ profile: HeartRateZoneProfile) -> [ZoneBand]
}
```

Five-zone cutoffs as **upper bounds of slower edge** expressed as multiples of FTPa (sec/km, larger = slower):

| Zone | lower (sec/km) | upper |
| --- | --- | --- |
| Z1 | `ftpa * 1.29` | ∞ |
| Z2 | `ftpa * 1.14` | `ftpa * 1.29` |
| Z3 | `ftpa * 1.06` | `ftpa * 1.14` wait — design says 106–113% for Z3 and 114–129 for Z2. Use exclusive upper of next slower edge: Z3 upper = 1.14*ftpa, Z3 lower = 1.06*ftpa; Z4 lower = 0.99*ftpa upper = 1.06*ftpa; Z5 lower = 0.001 upper = 0.99*ftpa. |

Seven-zone adds Z5a `[0.97, 1.00)`, Z5b `[0.90, 0.97)`, Z5c `[0.001, 0.90)` of FTPa; Z4 becomes `[0.99, 1.06)` and Z5a starts at 0.97 overlapping design table — **follow design table exactly**:

七区 %FTPa：Z1 ≥129, Z2 114–129, Z3 106–113, Z4 99–105, Z5a 97–100, Z5b 90–96, Z5c &lt;90

Map to left-closed bands (upper exclusive = next slower zone's lower, or design open top):

- Z1: `[1.29*ftpa, ∞)`
- Z2: `[1.14*ftpa, 1.29*ftpa)`
- Z3: `[1.06*ftpa, 1.14*ftpa)` — design upper 113% → exclusive upper at 1.14 (114%) so integer labels can show through 6'41" style; match fixture ±1s
- Z4: `[0.99*ftpa, 1.06*ftpa)`
- Z5a: `[0.97*ftpa, 1.00*ftpa)`  // note design Z4 ends 105% and Z5a starts 97% — gap 105–97% of FTPa around threshold is intentional per Friel (Z4 99–105, Z5a 97–100 overlaps 97–100). **Use Friel as written: Z4 upper exclusive 1.06? Design says Z4 99–105 → upper exclusive should be 1.06 of next, but 105% means exclusive 1.06 would include 105.x. Prefer cutoffs array `[1.29, 1.14, 1.06, 0.99, 0.97, 0.90]` for seven-zone edges from slow→fast, with Z5a spanning `[0.97, 1.00)` and Z4 `[0.99, 1.06)` as design — accept Friel overlap of 0.97–0.99 belonging to Z5a when checking from fast bands first, OR assign overlap to Z4. Spec success: fixture labels. Implement `contains` by walking slow→fast and taking first match so Z4 claims `[0.99,1.06)` first; Z5a then only gets `[0.97,0.99)`. Document this in code comment.**

**Names:** five-zone uses same Chinese names as five-zone HR; seven-zone uses Friel names 恢复/有氧/节奏/次阈/超阈/最大摄氧/无氧.

**Fixture checks (FTPa = 355):**

| Method | Expect |
| --- | --- |
| maxHR / HRR | 5 bands; Z1.lower ≈ 458 (±2); Z5.upper ≈ 351 (±2) |
| LTHR | 7 bands; Z5a.lower ≈ 344; Z5c.upper ≈ 320 |

Also: `bands(method:, ftpa: nil) == draftBands`.

- [x] Write failing `pace-zone-check` with fixture asserts
- [x] Implement `PaceZoneMath`
- [x] Run:

```bash
swiftc -swift-version 5 \
  codes/ios/Shared/ZoneDwell.swift \
  codes/ios/Shared/HeartRateZoneProfile.swift \
  codes/ios/Shared/PaceZoneMath.swift \
  codes/ios/pace-zone-check/main.swift \
  -o /tmp/pace-zone-check && /tmp/pace-zone-check
```

(Adjust Shared deps as needed for compile.)

- [ ] Commit: `iOS: PaceZoneMath five/seven bands from FTPa`

---

### Task 2: FTPa anchor on profile + auto heuristic

**Files:**
- Modify: `HeartRateZoneProfile.swift` — add `thresholdPace: HeartRateAnchor` (sec/km)
- Create: `PaceAnchorMath.swift` — `computeFTPa(workouts:now:)` 
  - Prefer marked 25…&lt;50 min hard effort avg pace (align LTHR 25…&lt;50 window), else 50…150 min running avg pace × 0.97
  - Return `(value: Double?, note: String, workoutID: UUID?)`
- Modify: store encode/decode defaults `thresholdPace` to empty auto when missing
- Modify: `PhoneAppState.recalculateHeartRateZones` / watch equivalent to fill `thresholdPace.computed`
- Extend: `pace-zone-check` for ×0.97 and draft fallback
- Wire: `PaceZoneMath.bands(_ profile)` uses `profile.thresholdPace.effective`

- [x] Failing checks for HM 366 → 355 and nil → draft
- [x] Implement
- [x] Commit: `iOS: FTPa anchor from half-marathon pace × 0.97`

---

### Task 3: Detail + live + ZoneScale wiring

**Files:**
- Modify: `DetailView` `WorkoutDetailMath.paceBands` → function of current profile FTPa/method
- Modify: `LivePaceZones.bands` similarly (read store / injected profile)
- Modify: `ZoneScale.pace` to map via dynamic bands when profile available; keep draft when not
- Modify: `RouteStats` pace zone palette if it duplicates draft edges
- Keep `ZoneDwell.shares` API; only pass new bands

- [x] Grep for `420,` / `≥7'00` draft literals in production paths; replace with `PaceZoneMath`
- [x] Commit: `iOS: detail and live pace zones follow FTPa profile`

---

### Task 4: Me settings — 阈配速 + 配速边界表

**Files:**
- Modify: `MeScreens.swift` `MeHeartRateZonesScreen` — fourth anchor row「阈配速」auto/manual; show current pace boundary table from `PaceZoneMath.bands(profile)`
- Modify: watch `WatchMeConfigViews` same surface (compact)
- Sync: existing phone↔watch profile payload must include `thresholdPace` (Codable on profile)

- [x] Manual off → edit pace string; auto on → show note from heuristic
- [x] Commit: `iOS: Me threshold-pace anchor and pace boundary table`

---

### Task 5: Design note + self-review + PR

- [ ] Update `docs/design/sky-design-system.md` / tokens note: pace cutoffs from FTPa
- [ ] Update design spec status: 实现中 → 已实现（本 PR）
- [ ] Run: `pace-zone-check`, `heart-rate-zone-check`, related checks that compile Shared
- [ ] Push + update PR body

---

## Spec coverage

| Spec | Task |
| --- | --- |
| FTPa 锚点 + ×0.97 | 2 |
| 五区对照 maxHR/HRR | 1 |
| Friel 七区配速 | 1 |
| 跟随 method | 1, 3, 4 |
| 半马夹具 | 1 |
| 无 FTPa 回退草稿 | 1, 2 |
| Detail/Live | 3 |
| Me 阈配速 | 4 |

## Execution

After this plan lands on the branch: implement with subagent-driven-development (fresh implementer per task + review). Do not touch heart-rate zone math contracts except adding `thresholdPace` to the profile.
