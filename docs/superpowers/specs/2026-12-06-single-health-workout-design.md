# Sky 先存本机再回写健康，并按写出登记去重 — 方案

> 状态：产品已拍板  
> 日期：2026-12-06（Asia/Shanghai）  
> 变更史：回写+折叠 → 曾改为不回写 → 先 Sky、再回写苹果、登记写出、导入去重 → 放宽并行窗 → **健身侧只留 Sky 写出（删自有重复 + 图标元数据；他源仍无法 API 删除）**

---

## 1. 目标

1. 完成训练时**先**把 `WorkoutRecord` 写入 Sky 本机。  
2. **再**把同一趟会话 `finishWorkout`（含路线）回写苹果健康 / 健身。  
3. 本机登记「由 Sky 写出」的 `healthKitUUID`（`Database.skyWrittenHealthKitUUIDs`）。  
4. Sky 列表：相对写出锚点折叠同窗他源，只保留本条。  
5. 苹果健身：尽量只显示 **Sky 写出的一条**，并用 **Sky App Icon**（`IndoorWorkout` + 完整 App Icon + `WorkoutBrandName`）。

平台硬限制：HealthKit **不能删除**他源（手表 / 健身自动检测）样本。若手表在 Sky 会话之外仍自动记了一条，只能用户在健康 App 里删，或关掉手表「训练 → 开始提醒」。

---

## 2. 完成流水线

```
stopLocal()           // 停传感器；保留 HK builder；本机记录 healthKitUUID = nil
addWorkout(本机)       // 先落 Sky
commitHealthWrite()   // 镜像：手表 primary 只 finishWorkout 一次；手机 discard，不 finish
                      // 手表 12 秒内没回 UUID：手机发 abort，再等手表重发 UUID、busy 或确认已丢弃
                      // 只有明确丢弃才由手机镜像 finish。busy 继续等。静默不保存镜像
                      // 无手表：手机 primary finishWorkout
                      // 写出前 stamp IndoorWorkout + BrandName（失败再写一次）
attachHealthKitWrite  // 补 UUID + skyWritten；若曾误贴他源 UUID → denylist
foldParallel…         // 查同窗：删 Sky 自有重复；他源 denylist；扫本机列表
importFromApple()     // 再拉一次
foldParallel…         // 再折一次；若仍有他源 → banner 提示去健康删除
// commit 没有 UUID：导入后 absorbPendingHealthTwins
//   只在绑上 Sky 来源后清 pending；仅他源时拆掉误贴的 UUID，行继续等 Sky 样本
```

所有权**禁止**用 `origin == .apple`。只认 `skyWrittenHealthKitUUIDs`（及刚写出的 UUID）。

---

## 3. 去重规则

锚点：已存行且 `healthKitUUID ∈ skyWritten`（或本会话刚 attach 的那条）。

他源并行（需同时满足）：

- 同运动族（跑族：户外跑 / 室内跑 / 越野；走与跑不互认；**`.other` 不参与折叠**）  
- `overlap / min(duration) ≥ 0.70`，且  
  - `|startA − startB| ≤ 15 分钟`，或  
  - 重叠比 ≥ 0.90 且起始偏差 ≤ 30 分钟  
- 较短的一段不超过 3 分钟时，起始偏差 ≤ 2 分钟且重叠比 ≥ 0.40 也算同一趟（一两分钟的试跑否则对不齐）  
- UUID ≠ 锚点

动作：

- **Sky 自有且不在 `skyWritten`** 的并行 UUID → `HKHealthStore.delete`（误双写）；删失败则 denylist + banner  
- **他源** UUID → 进 `deletedWorkouts`（Sky 列表不再导入）；健康 / 健身里可能仍可见  
- fold **永不** delete / denylist 其他已登记的 `skyWritten` 会话

竞态：`pendingSkyHealthWriteIDs`。导入可以把同窗样本先贴到这条 pending 行上，但只有绑上 Sky 来源才清 pending。仅看到他源时拆掉误贴的 UUID 并 denylist，行继续等手表同步。`attach` 覆盖误贴他源 UUID 时 denylist 旧 id。

图标：写出的那一条在采集前和 finish 前写入 `HKMetadataKeyIndoorWorkout` + `HKMetadataKeyWorkoutBrandName = Sky`。健身「训练与练习」读的是来源 App 的小尺寸图标，不会从单张 1024 现切。手机目录要有 20/29/40/60pt，手表目录要有 companion settings（29pt）和各表盘 launcher。缺这些尺寸时，列表左侧是蓝色圆圈占位，摘要仍可能画出雪羊。摘要能显示山羊而列表是蓝圈，是因为手机镜像又 finish 了一次、那条没有带上这些元数据，或小尺寸图标不在目录里。

---

## 4. 验收

1. 完成户外跑 → Sky 列表一条（有轨迹）。  
2. 健身「训练与练习」→ Sky 写出的一条，左侧为雪羊 App Icon（不是蓝色圆圈占位）。  
3. 若手表系统仍自动记了一条：Sky 列表仍一条；健身可能仍两条 → banner 提示；关掉开始提醒后新训练应只有 Sky。  
4. 下拉导入不会把已 denylist 的他源复活。  
5. Sky 自有误双写会被 delete，健身不留第二条 Sky。
