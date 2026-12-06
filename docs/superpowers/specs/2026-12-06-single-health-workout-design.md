# Sky 训练不回写苹果健身 — 方案

> 状态：产品已拍板，本 PR 落地实现  
> 范围：iPhone / Watch 在 Sky 内完成训练 → **只写本机** `WorkoutRecord`；**不** `finishWorkout` / 不写 `HKWorkoutRoute`  
> 日期：2026-12-06（Asia/Shanghai）  
> 变更说明：此前「回写健康 + 重叠折叠」方案**不通过**；改为不回写。

---

## 1. 目标

1. Sky 完成训练后，**本机保存一条**记录（轨迹、序列等不变）。  
2. **不回写** Apple 健康 / 健身：结束会话时 `discardWorkout`，不调用 `finishWorkout`。  
3. 因此健康里不再出现带 Sky 图标的那条；手表/系统若仍自动记一条，与 Sky 无关。

非目标：

- 删除或屏蔽手表自动检测写入的健康样本（HealthKit 不能删他源）。  
- 关掉记录页「从健康导入」其它锻炼。  
- 训练过程中停用 HealthKit 实时会话（心率等仍可走现有 builder / 镜像；只是结束时丢弃）。

---

## 2. 行为对照

| | 旧 | 新 |
| --- | --- | --- |
| 结束 | `recorder.finish(route:)` → 健康多一条 Sky | `recorder.discard()` → 健康无 Sky 样本 |
| 本机 | `addWorkout`，带 `healthKitUUID` | `addWorkout`，`healthKitUUID == nil` |
| 路线进健康 | `finishRoute` | 无 |
| 「路线没有写入健康」提示 | 可能出现 | 不再出现（本就不写） |

---

## 3. 实现要点

| 位置 | 改动 |
| --- | --- |
| `LiveSession.stop()` | `usedApple` 时改为 `recorder.discard()`，不再 `finish`；`makeRecord(healthID: nil, …)` |
| `AppleWorkoutRecorder.finish` | 可保留供将来；完成路径不再调用 |
| 「我的」训练授权文案 | 改为：授权用于实时传感器；记录不写入健身 |
| 启动权限说明 | 同步去掉「写入锻炼」表述 |

训练中仍 `requestAuthorization(toShare:…)`：`HKLiveWorkoutBuilder` 开会话需要 share；与「结束不落库」不矛盾。

---

## 4. 残留说明（诚实）

- 若用户开启手表「体能训练自动检测」，健康里**仍可能**有一条系统户外跑；Sky **不会**再贡献第二条。  
- 该系统条若被「从健康导入」拉进 Sky，列表可能多一条他源记录（无 Sky 轨迹）。是否要按时间窗跳过导入，**另开需求**，不在本变更范围。

---

## 5. 验收

1. Sky 完成一次户外跑 → 本机列表一条、有轨迹。  
2. 打开健康 → **没有**带 Sky 图标的新锻炼。  
3. 完成流程不再出现「路线没有写入健康」。  
4. 「我的 → 训练授权」文案与不回写一致。
