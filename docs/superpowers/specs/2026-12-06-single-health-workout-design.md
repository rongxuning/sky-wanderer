# Sky 先存本机再回写健康，并按写出登记去重 — 方案

> 状态：产品已拍板  
> 日期：2026-12-06（Asia/Shanghai）  
> 变更史：回写+折叠 → 曾改为不回写 → 先 Sky、再回写苹果、登记写出、导入去重 → 放宽并行窗 → 健身侧只留 Sky 写出（删自有重复 + 图标元数据；他源仍无法 API 删除）→ **行标题用类型名，无轨迹也画雪羊**

---

## 1. 目标

1. 完成训练时**先**把 `WorkoutRecord` 写入 Sky 本机。  
2. **再**把同一趟会话 `finishWorkout`（含路线）回写苹果健康 / 健身。  
3. 本机登记「由 Sky 写出」的 `healthKitUUID`（`Database.skyWrittenHealthKitUUIDs`）。  
4. Sky 列表：相对写出锚点折叠同窗他源，只保留本条。  
5. 苹果健身：尽量只显示 **Sky 写出的一条**。行标题是 Sky 的运动类型名（`WorkoutBrandName`），左侧是雪羊 App Icon。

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
                      // 写出前 stamp：标题用运动类型名；无轨迹的户外也要能画出 App Icon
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

图标与标题：写出的那一条在采集前和 finish 前写入 `HKMetadataKeyIndoorWorkout` + `HKMetadataKeyWorkoutBrandName`。手机开练、接管镜像，以及镜像断开后手表另开的接续 builder，都要在采集前写同一组元数据。没写 `IndoorWorkout` 时列表图标会空白；没写品牌名时标题会落回系统类型名。品牌名是 Sky 的类型名（户外跑步、越野跑、力量训练……），不是 App 名「Sky」。健身「训练与练习」读的是来源 App 里**已分配**的小尺寸图标，不会从单张 1024 现切。手机目录用 `iphone` 20/29/40/60pt 加 `ios-marketing`，手表目录用 companion settings、各表盘 launcher 和 `watch-marketing`。单尺寸 `universal` 1024 会让这些槽位落成未分配，列表左侧仍是蓝色圆圈占位，摘要仍可能画出雪羊。没有轨迹的户外训练即使带了 `IndoorWorkout = false`，列表也不画图标；这时把 `IndoorWorkout` 写成 true 让健身画出 App Icon，并写 `SkyWandererOutdoor = true`。导入看到这个标记就仍按户外，不把它收成室内。

---

## 4. 验收

1. 完成户外跑 → Sky 列表一条（有轨迹）。  
2. 健身「训练与练习」→ Sky 写出的一条，标题是这次的运动类型名，左侧为雪羊 App Icon（不是蓝色圆圈，也不是空白）。没有轨迹时同样是雪羊。  
3. 若手表系统仍自动记了一条：Sky 列表仍一条；健身可能仍两条 → banner 提示；关掉开始提醒后新训练应只有 Sky。  
4. 下拉导入不会把已 denylist 的他源复活。  
5. Sky 自有误双写会被 delete，健身不留第二条 Sky。
