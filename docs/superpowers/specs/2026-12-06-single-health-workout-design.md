# Sky 训练「只留一条」并回写健康 — 方案

> 状态：设计稿，待确认后拆实现计划  
> 范围：iPhone 完成训练 → 本机一条 `WorkoutRecord` + 回写一条 `HKWorkout`；Sky 记录列表不出现并行第二条  
> 日期：2026-12-06（Asia/Shanghai）  
> 关联：用户实测健康里同日两条「户外跑步」（Sky 0.58 km / 系统侧 0.61 km）；记录合并方案见 `2026-12-06-workout-merge-design.md`（人为多段合并，问题不同）

---

## 1. 目标

训练在 Sky 内完成时：

1. **本机只保存一条**训练记录（含轨迹、序列、负荷所需字段）。
2. **回写 Apple 健康一条** `HKWorkout`（带 Sky 来源；有轨迹时挂 `HKWorkoutRoute`）。
3. **Sky 记录列表只出现这一条**，不再把同一次出门的「手表/系统自动记录」再导成第二条。

非目标（首版）：

- 保证「健康 App」界面也永远只显示一条（见 §2 约束）。
- 把用户其它 App（Nike、Keep 等）的合法锻炼误吞掉。
- 替代 [#234](https://github.com/rongxuning/sky-wanderer/pull/234) 的多段手动合并（中途重启、先走后跑等）。

---

## 2. 约束（必须写进实现）

| 约束 | 含义 |
| --- | --- |
| HealthKit 只能删**本 App 写入**的样本 | Sky **不能**删除手表/系统写出的那条 `HKWorkout` |
| 用户要求「回写健康」 | 不能改成「只读健康、自己不 finish」来回避双写 |
| 去重键现状只有 `healthKitUUID` | 两条不同 UUID 会并排入库；必须加**时间窗重叠**规则 |
| 镜像会话理想上一趟一条 | 若手表「体能训练自动检测」仍另记一条，健康里仍可能看到两条 |

结论：

- **Sky 列表「只一条」= 产品可承诺。**
- **健康 App「只一条」= 尽力（会话层）+ 无法 100%（系统可另写）。** UI 需诚实。

---

## 3. 现状与根因（对照实测）

完成路径今日行为：

```
LiveSession.stop()
  → recorder.finishWorkout + 可选 finishRoute   // 健康里出现「Sky」那条
  → addWorkout(本机记录)                        // 列表先有一条
  → 回记录页 importFromApple()
       → WorkoutImport.merge 仅按 healthKitUUID // 系统那条 UUID 不同 → 再插一条
```

健康截图对照：

| 条目 | 图标 | 距离 | 含义 |
| --- | --- | --- | --- |
| 上 | Sky | 0.58 km | Sky `finishWorkout` 写入 |
| 下 | 无第三方图标 | 0.61 km | 手表/系统侧另记 |

距离差来自算法不同（Sky：`max(GPS 折线, 会话距离)` + 噪声过滤；系统：手表 GPS/步态），**不是写库算错**。保留策略以 **Sky 本条为准**。

---

## 4. 推荐总体方案：三层防御

```
L1 会话：尽量只产生一条 HKWorkout（Sky 写）
L2 完成瞬间：识别同窗「非 Sky」并行样本 → 记入 denylist
L3 导入：重叠折叠，Sky 源优先；列表永不展示被折叠 UUID
```

### 4.1 L1 — 会话层（减少健康双写）

| 做法 | 说明 |
| --- | --- |
| 有可用手表时优先镜像会话 | 沿用 / 强化 `WatchWorkoutBridge` + `takeOverMirrored`；手机 builder 在接管前 `discard`，禁止双 finish |
| 手表 companion 只 `endCollection` | 现状已如此；回归测试锁死「手表不得 `finishWorkout`」 |
| 手机独录时仍正常 `finish` | 满足「回写健康」；无法阻止手表自动检测时，靠 L2/L3 |

不在首版做：要求用户改手表设置（可作为帮助文案，不作硬依赖）。

### 4.2 L2 — 完成瞬间折叠（核心）

在 `completeWorkout` / `addWorkout` 成功且拿到本条 `healthKitUUID` 之后：

1. 查询健康中与本条**时间窗重叠**的其它 `HKWorkout`（同运动族：跑/走/越野等）。
2. 判定为「同一次出门的并行样本」则：
   - **不**删健康里的系统样本（删不了 / 不该删）；
   - 把其 UUID 写入现有 `WorkoutDenylist.healthKitUUIDs`；
   - 若列表已误导入，按现有删除路径从本机去掉（denylist 记住，后续导入不复活）。
3. 本机只保留 Sky 刚写入的那条（轨迹、距离以本条为准）。

**重叠判定（建议常量，可调）：**

```text
same sport family（户外跑 / 越野 / 室内跑 可互认；走与跑默认不互认）
overlapSeconds / min(durationA, durationB) ≥ 0.70
|startA − startB| ≤ 3 分钟
排除：UUID == 本条；已 denylist；来源 bundle == Sky
```

「来源」：读 `HKWorkout.sourceRevision.source.bundleIdentifier`（或 `HKSource`）。Sky 自己的样本永不 denylist。

### 4.2.1 何谓「Sky 本条」（所有权，禁止误用 `origin`）

**禁止**用 `WorkoutOrigin.apple` 判定「本 App 写出」。今日所有真实会话与健康导入都是 `.apple`，用它做锚会把普通导入当成 Sky 会话，从而误折叠后来的合法导入。

所有权只认下面两类信号（实现任选或并用，须可单测）：

| 信号 | 何时成立 | 用途 |
| --- | --- | --- |
| **写出登记** | `finishWorkout` 成功拿到 UUID 后，记入本机「Sky 已写健康 UUID」集合（建议 `Database.skyWrittenHealthKitUUIDs`，或记录上显式 `wroteHealthKit: Bool`，缺省 `false`） | L2/L3 折叠锚点；仅这些 UUID 可触发对并行样本的 denylist |
| **健康 bundle** | 查询/导入时读 `sourceRevision.source.bundleIdentifier ==` Sky 的 bundle | 完成瞬间识别「勿 denylist 自己」；导入时区分他源 |

规则：

- 折叠锚点 = **写出登记**命中的已存行（或本会话刚 `addWorkout` 的那条）。  
- 纯健康导入、无写出登记的行：**绝不当锚**，彼此即使时间重叠也不自动 denylist（避免两趟第三方跑被误并）。  
- `origin` 继续只表示样本语义（`.apple` / `.simulated` / `.sample`），**不参与**并行折叠判定。

### 4.3 L3 — 导入层（兜底）

`WorkoutImport.merge` 增补：

- 除 UUID 精确合并外，对**新导入**记录：仅当库中已有满足 §4.2.1「写出登记」的 Sky 本条，且新记录与之满足 §4.2 重叠、且新记录 bundle ≠ Sky → **跳过 append**，并把该 UUID 记入 denylist。  
- 无 Sky 写出锚点时：导入行为与今日一致（照常入库）。  
- 已存「他源条」、后到带写出登记的 Sky 本条：用 Sky 本条替换展示（或删他源本机行 + denylist），不以他源距离覆盖 Sky。

与 [#234](https://github.com/rongxuning/sky-wanderer/pull/234) 手动合并的边界：

| | 本方案 | 合并功能 |
| --- | --- | --- |
| 场景 | 同一次训练双源并行 | 用户主动拼多段 |
| 动作 | 自动丢弃/折叠系统并行条 | 用户勾选生成新条 |
| `healthKitUUID` | 保留 Sky 写出那条 | 清空并 denylist 全部源 |

二者可并存，互不替代。

---

## 5. 数据与 API 落点（实现时）

| 模块 | 变更 |
| --- | --- |
| `Shared/` 新纯函数 | `WorkoutOverlap`：时间窗、运动族、是否并行 |
| `Database` / `WorkoutRecord` | Sky 写出登记（UUID 集合或 `wroteHealthKit`）；导入可选存 `healthSourceBundle` |
| `AppleHealth` | `findParallelWorkouts(around:excluding:)` 只读查询；导入带出 bundle |
| `PhoneAppState` | `finish` 成功后登记 UUID；`addWorkout` 后或 `completeWorkout` 末尾调用折叠 |
| `WorkoutImport.merge` | 仅相对写出锚点重叠跳过 + denylist |
| `*-check` | 重叠阈值、无锚不折叠、Sky 源不被折叠、导入不复活 |

不改 Android 首版。

---

## 6. 用户可见行为

| 场景 | 期望 |
| --- | --- |
| Sky 完成户外跑，健康里只有 Sky 一条 | 列表一条；正常 |
| Sky 完成，健康里 Sky + 系统两条 | **列表仍一条**（Sky）；健康 App 仍可能两条 |
| 用户只从健康导入、无 Sky 会话 | 行为不变，照常入库 |
| 用户删除 Sky 列表中的本条 | 现有 denylist；不自动删健康 Sky 样本（与今日一致） |
| 两趟真跑，间隔 10 分钟 | 不折叠（达不到重叠阈值） |

可选轻提示（完成回列表后一次）：「已保存训练；若健康中还有手表自动记录，Sky 列表只保留本条。」默认关或仅检测到并行样本时出现。

---

## 7. 方案对比（为何选这个）

| 方案 | 健康只一条 | 列表只一条 | 回写健康 | 风险 |
| --- | --- | --- | --- | --- |
| A. 不写健康，只导入 | 看系统 | 看系统 | ❌ | 违背需求 |
| B. 写健康并尝试删除系统条 | 理想 | 理想 | ✅ | **API 不允许删他源** |
| C. 仅会话镜像优化 | 尽力 | 不足 | ✅ | 自动检测仍双写 |
| **D. L1+L2+L3（推荐）** | 尽力 | **可承诺** | ✅ | 折叠阈值需防误伤 |
| E. 只做手动合并 | 否 | 否 | ✅ | 每次要用户点 |

---

## 8. 分期

| 期 | 交付 | 验收 |
| --- | --- | --- |
| **P0** | `WorkoutOverlap` + 完成瞬间 denylist + import 跳过 | 复现双写后 Sky 列表恒为 1；check 覆盖阈值 |
| **P1** | 会话镜像回归（禁止双 finish） | 手表 companion 路径专项测试 |
| **P2** | 检测到并行样本时一次性文案 | 文案可关 |

P0 即可满足「Sky 内只一条 + 仍回写健康」。P1 降低健康双写概率。

---

## 9. 待确认

1. **健康 App 仍可能显示两条**：是否接受「列表保证一条，健康尽力」？  
2. **跑 / 走是否互认重叠**：建议默认**不**互认，避免误伤真·走+跑。  
3. **重叠阈值** 70% / 3 分钟是否合适？  
4. **检测到并行样本是否弹提示**，还是静默折叠？  

确认后拆 `docs/superpowers/plans/` 实现计划再改代码。
