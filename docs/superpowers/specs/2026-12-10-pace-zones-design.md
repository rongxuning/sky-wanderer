# 个性化配速区间（对照三套心率算法）

日期：2026-12-10  
范围：iOS 配速区间卡、运动中配速区占比、「我的」中与心率方式联动的配速边界；手机与手表与心率 profile 同步  
状态：产品算法已确认；心率区间已合入 `main`（PR #279）；实现分支 `cursor/pace-zones-impl-db9a`  
依赖：`docs/superpowers/specs/2026-12-10-heart-rate-zones-design.md`（`HeartRateZoneMethod` / `HeartRateZoneProfile`）

## 背景

现状配速区间写死在 `WorkoutDetailMath.paceBands` / `ZoneScale.pace`：固定秒/公里（≥7'00" … &lt;5'00"），与个人能力无关。

心率侧将支持三选一：最大心率% / 心率储备 / Friel 乳酸阈七区。配速侧需同一套方式下给出对应配速尺子，锚在 **阈配速 FTPa**，不再用固定 7'/6'/5'30 草稿。

## 已确认（本会话）

| 项 | 决定 |
| --- | --- |
| 配速锚点 | **FTPa**（秒/公里）：优先 30 分钟全力测 thr 的全程平均配速；否则 `半马平均配速 × 0.97` |
| 对照最大心率% | **五区**配速 = Friel 配速百分比压成五区（Z5a/b/c 合成 Z5） |
| 对照心率储备 | **与上相同的五区配速表**（切法不因储备改变；变的是心率对照） |
| 对照 Friel 乳酸阈 | **Friel 跑步七区配速**（%FTPa） |
| 与心率方式联动 | 用户在「心率区间」里选的 `HeartRateZoneMethod` 同时决定配速区数与切法 |
| 验收夹具 | 半马 21.22 km / 2:09:18，均配 **6'06"**，均心率 175 → FTPa ≈ **5'55"** |

## 非目标（本轮）

- 不单独再做一个与心率方式无关的第四套配速算法。
- 不做 Daniels VDOT 查表（可用日后 P2）；本轮百分比表固定为 Friel 系。
- 不改触地 / 步频等其他 `ZoneScale` 草稿。

## 依赖与开工条件

1. ~~等待心率合入~~ → **已满足**：`HeartRateZoneMethod`、`HeartRateZoneProfile`、`HeartRateZoneStore` 在 `main`。
2. 「我的 → 心率区间」方式切换已存在；配速只读同一 `method`，不另做配速方式选择器。
3. 实现分支：`cursor/pace-zones-impl-db9a`（计划见 `docs/superpowers/plans/2026-12-10-pace-zones.md`）。

## 算法钉死

### 共同锚点 FTPa

```
若存在「乳酸阈配速」手动值或 30 分钟测 thr 标记 → 用该平均配速（秒/公里）
否则若半马类努力（跑步族，时长 50…150 分钟）→ FTPa = 该次平均配速 × 0.97
否则若有其它可用跑步记录启发式（实现计划钉死）→ …
否则回退：沿用当前固定草稿 paceBands，设置/说明标「待阈配速」
```

配速越大越慢。`ZoneBand` 对秒/公里左闭右开；展示整数分秒规则对齐心率区间（下界 ceil、开区间上界 floor−eps 的配速文案版，实现时单测）。

### 五区（method = maxHR | heartRateReserve）

相对 FTPa 的时间百分比（越大越慢）：

| 区 | 名称（与五区心率同名） | %FTPa（秒/公里） |
| --- | --- | --- |
| Z1 | 有氧基础 | ≥ 129% |
| Z2 | 有氧耐力 | 114–129% |
| Z3 | 乳酸阈值 | 106–113% |
| Z4 | 速度耐力 | 99–105% |
| Z5 | 冲刺能力 | &lt; 99% |

`区秒 = FTPa秒 × 百分比`。

夹具 FTPa=5'55"（355 s）：

| 区 | 配速 |
| --- | --- |
| Z1 | ≥ 7'38" |
| Z2 | 6'45"–7'38" |
| Z3 | 6'16"–6'41" |
| Z4 | 5'51"–6'13" |
| Z5 | &lt; 5'51" |

### 七区（method = lactateThreshold，Friel）

| 区 | 名称 | %FTPa |
| --- | --- | --- |
| Z1 | 恢复 | ≥ 129% |
| Z2 | 有氧 | 114–129% |
| Z3 | 节奏 | 106–113% |
| Z4 | 次阈 | 99–105% |
| Z5a | 超阈 | 97–100% |
| Z5b | 最大摄氧 | 90–96% |
| Z5c | 无氧 | &lt; 90% |

夹具：

| 区 | 配速 |
| --- | --- |
| Z1 | ≥ 7'38" |
| Z2 | 6'45"–7'38" |
| Z3 | 6'16"–6'41" |
| Z4 | 5'51"–6'13" |
| Z5a | 5'44"–5'55" |
| Z5b | 5'20"–5'41" |
| Z5c | &lt; 5'20" |

### 与心率区对照（课）

| 课 | 五区配速 | 七区配速 |
| --- | --- | --- |
| 有氧磨脂肪 | Z2 | Z2 |
| 马拉松配速 | Z3 | Z3 |
| 节奏跑 | Z4 | Z4–Z5a |
| 中长间歇 | Z5 | Z5b |
| 短间歇 | Z5 | Z5c |

## 数据与 UI

- `PaceZoneMath.bands(profile: HeartRateZoneProfile, thresholdPaceSecPerKm: Double?) -> [ZoneBand]`
- FTPa 可作为 profile 第四锚点，或并列 `PaceAnchor`（自动/手动开关，与静息/最大/LTHR 同交互）；推荐：**第四锚点「阈配速」**，自动来自半马×0.97 / 测 thr，关则手改分秒。
- 详情「配速区间」、运动中配速区列表：动态 5 或 7 行；色标与心率七区 sprintA/B/C 对齐。
- 「我的」：在心率区间页展示「当前配速边界」表，或同页「阈配速」锚点；不另开互斥的配速算法选择。

## 影响面（实现时）

| 模块 | 变化 |
| --- | --- |
| `ZoneScale.pace` / `WorkoutDetailMath.paceBands` | 改读 `PaceZoneMath` |
| `LivePaceZones.bands` | 同上 |
| `DetailView` / `LiveWorkoutView` 配速卡 | 动态行数 |
| `HeartRateZoneProfile` 或并列 store | FTPa 锚点 |
| check | `pace-zone-check`；夹具半马 6'06" → FTPa 5'55" |

## 成功标准

- 切换心率三方式时，配速区数与边界随 method 切换（五↔七）。
- 半马夹具下边界与上表一致（允许 ±1 秒展示圆整）。
- 无 FTPa 时回退旧草稿并明示。
- 不阻塞、不改写心率区间已拍板逻辑。
