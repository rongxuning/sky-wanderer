# Sky 先存本机再回写健康，并按写出登记去重 — 方案

> 状态：产品已拍板，本 PR 落地实现  
> 日期：2026-12-06（Asia/Shanghai）  
> 变更史：回写+折叠 → 曾改为不回写 → 先 Sky、再回写苹果、登记写出、导入去重 → **放宽并行窗 / pending 锚 / attach 覆盖登记（修仍两条）**

---

## 1. 目标

1. 完成训练时**先**把 `WorkoutRecord` 写入 Sky 本机。  
2. **再**把同一趟会话 `finishWorkout`（含路线）回写苹果健康 / 健身。  
3. 本机登记「由 Sky 写出」的 `healthKitUUID`（`Database.skyWrittenHealthKitUUIDs`）。  
4. 导入与完成瞬间：相对这些写出锚点，把时间重叠的他源锻炼 **denylist + 不进列表**，Sky 列表只保留本条。

非目标：删除健康里他源样本（API 不允许）；关掉健康导入。

---

## 2. 完成流水线

```
stopLocal()           // 停传感器；保留 HK builder；本机记录 healthKitUUID = nil
addWorkout(本机)       // 先落 Sky
commitHealthWrite()   // finishWorkout (+ route)；失败则 discard 残余
attachHealthKitWrite  // 补 UUID + skyWritten；若曾误贴他源 UUID → denylist
foldParallel…         // Health 查询 + 本机列表扫同窗他源
importFromApple()     // 再拉一次，吃掉刚落地的手表/系统条
foldParallel…         // 再折一次
```

所有权**禁止**用 `origin == .apple`。只认 `skyWrittenHealthKitUUIDs`（及刚写出的 UUID）。

---

## 3. 去重规则

锚点：已存行且 `healthKitUUID ∈ skyWritten`（或本会话刚 attach 的那条）。

他源并行（需同时满足）：

- 同运动族（跑族：户外跑 / 室内跑 / 越野；走与跑不互认；**`.other` 不参与折叠**）  
- `overlap / min(duration) ≥ 0.70`，且  
  - `|startA − startB| ≤ 15 分钟`，或  
  - 重叠比 ≥ 0.90 且起始偏差 ≤ 30 分钟（覆盖更早启动的自动检测）  
- UUID ≠ 锚点

动作：UUID 进 `deletedWorkouts`；本机若已有该 UUID 则移除。导入 `WorkoutImport.merge` 遇此类直接跳过并记 denylist。完成路径还会扫本机列表并再 `importFromApple` 一次。

竞态：本机保存后记入 `pendingSkyHealthWriteIDs`；仅这些行可在 `attach` 前被导入**收回**。任意历史无 UUID 行不得吞掉健康样本。`attach` 清 pending、去同 UUID 重复行；若收回的是他源 UUID 再被 Sky UUID 覆盖，他源进 denylist，随后 fold 清掉已 append 的他源行。路线写入失败时手机用 `banner` 提示。

---

## 4. 验收

1. 完成户外跑 → Sky 列表一条（有轨迹）。  
2. 健康里有带 Sky 图标的一条。  
3. 若系统另有并行条：健康里可能仍两条；**Sky 列表仍一条**。  
4. 下拉导入不会把并行他源复活。
