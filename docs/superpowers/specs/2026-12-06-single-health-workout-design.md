# Sky 先存本机再回写健康，并按写出登记去重 — 方案

> 状态：产品已拍板，本 PR 落地实现  
> 日期：2026-12-06（Asia/Shanghai）  
> 变更史：回写+折叠 → 曾改为不回写 → **现改为：先 Sky、再回写苹果、登记写出、导入去重**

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
attachHealthKitWrite  // 补 UUID + skyWritten 登记
foldParallel…         // 查同窗他源 → denylist，清已误导入行
```

所有权**禁止**用 `origin == .apple`。只认 `skyWrittenHealthKitUUIDs`（及刚写出的 UUID）。

---

## 3. 去重规则

锚点：已存行且 `healthKitUUID ∈ skyWritten`（或本会话刚 attach 的那条）。

他源并行（需同时满足）：

- 同运动族（跑族：户外跑 / 室内跑 / 越野；走与跑不互认；**`.other` 不参与折叠**）  
- `|startA − startB| ≤ 3 分钟`  
- `overlap / min(duration) ≥ 0.70`  
- UUID ≠ 锚点

动作：UUID 进 `deletedWorkouts`；本机若已有该 UUID 则移除。导入 `WorkoutImport.merge` 遇此类直接跳过并记 denylist。

竞态：`finishWorkout` 与 `attachHealthKitWrite` 之间若导入抢先——`merge` 把样本**收回**到尚无 Health id 的本机并行行；`attach` 再清掉同 UUID 的多余行。路线写入失败时手机用 `banner` 提示（与手表 alert 对齐）。

---

## 4. 验收

1. 完成户外跑 → Sky 列表一条（有轨迹）。  
2. 健康里有带 Sky 图标的一条。  
3. 若系统另有并行条：健康里可能仍两条；**Sky 列表仍一条**。  
4. 下拉导入不会把并行他源复活。
