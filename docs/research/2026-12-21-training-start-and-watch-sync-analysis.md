# 训练开练自动开始、手表同步中断 — 问题分析

日期：2026-12-21（Asia/Shanghai）  
范围：iOS 训练准备页（`StartMapView` / `StartGPSController`）与实时训练（`LiveSession` / Watch companion）  
状态：主因已按第 4 节改代码；真机仍要核对 GO 之后的推送  
环境：本仓库的 Apple 工程不能在这台 Linux 环境编译或上真机，结论来自代码路径核对。

产品约定：训练页点「开始」→ 按钮进入 GPS 加载 → 就绪后变成 **GO** → 用户再点一次才进入实时训练。有可用 Apple Watch 时，准备期只暖手表，开练后轨迹、配速、心率以手表为源。

---

## 1. GPS 加载后没有停在 GO，而是自动开始

### 1.1 主因（代码路径已经闭合）

有手表时，点「开始」会立刻 `startWatchApp` 预热。手表收到配置后马上开 `HKWorkoutSession`、`beginCollection`，并在每条 builder 回调里推：

```swift
push.sessionActive = true
```

手机侧 `WatchLink.ingestWatchPayload` 的规则是：

- `LiveSession` 已经把 `onSensorReading` 接上 → 交给当前训练
- 否则只要 `sessionActive == true` → 走 `onUnownedWatchWorkout`

`onUnownedWatchWorkout` 接到的是 `PhoneAppState.resumeWatchWorkout`。这条路径本来是给「手机进程被杀、手表还在记」用的。准备期手机还没有 live session，`onSensorReading` 仍是 `nil`，于是手表第一条带心率/距离的推送就会：

1. `session(..., sensorSource: .watch)` 建出会话  
2. `joinRunningWatch` 把会话标成 running  
3. `resumeWorkoutToken += 1`  
4. `HomeView` 把训练栈推进 `TrainRoute.live`

用户看到的就是：GPS 还在转，或者刚要变成 GO，页面已经进了实时训练。GO 确认被整段跳过。

对应文件：

| 步骤 | 位置 |
| --- | --- |
| 点开始后预热手表 | `StartGPSController.begin` → `WatchWorkoutBridge.prewarmTraining` |
| 手表立刻开练并推 `sessionActive` | `SkyWandererWatchApp.swift` `handle(_:)` / `workoutBuilder(_:didCollectDataOf:)` |
| 准备期推送被当成无主训练 | `WatchWorkoutBridge.swift` `ingestWatchPayload` |
| 自动打开实时页 | `PhoneAppState.resumeWatchWorkout`、`HomeView` `onChange(of: app.resumeWorkoutToken)` |

没有手表、走手机 GPS 时，不会 `startWatchApp`，这条自动开练链不会触发。所以这个问题和「已配对且装着 Sky Watch App」绑在一起。

### 1.2 连带：自动开练后，开始页消失会把手表预热掐掉

自动推进实时页时，`StartMapView.launching` 仍是 `false`（用户没点 GO）。`onDisappear` 会走 `cancelArming()`，里面是 `gps.cancel()`，默认 `notifyWatch: true`：

- `WatchLink.endGPSWarmup()` 让手表停预热定位  
- `WatchWorkoutBridge.cancelPrewarm()` 结束尚未被 `LiveSession` 接管的手表 workout  

恢复路径 `joinRunningWatch` **不会**走 `WatchMirrorGate.awaitMirror`，`adoptedSession` 仍是空。`cancelPrewarm` 因此会把刚拉起来的手表训练 `stopRemote`。

手表侧此时 `phoneJoinedLive == false`（手机还没推 live snapshot），镜像一断就按 `WatchRemoteEndPolicy` **discard**，采集停掉。

这会把问题 1 直接接到问题 2：页面已经在训练中，手表采集却被准备页的取消逻辑拆掉。

### 1.3 其他仍要核对的可能性

按可能性从高到低：

1. **准备期 `sessionActive` 误触发恢复开练**（上面 1.1，主因）。  
2. **自动进实时页后 `cancelPrewarm` 拆掉手表会话**（上面 1.2，会放大成同步失败）。  
3. **手表在 GPS 阶段已经进入训练 UI**。`notePhoneLaunch` 会把 `showingPhoneWorkout = true`。即使用户还停在手机 GO 页，手表已经像开练了。这是预热实现和「GO 才开始记录」的产品语义不一致。  
4. **同一次点击被当成两次**。`endStartPress` 用按下时的 phase；若手指按住期间 GPS 已经就绪，松开时 `startPressPhase` 仍是 `.idle`，会再调一次 `start()`，而此时 `gps.phase` 已是 `.ready`，就会直接开练。需要「按住不放直到 GPS 就绪」才会中。普通点一下再等 GO，对不上这次描述，列为次因。  
5. **`start()` 发现已有 running session 就直接推进 live**。自动恢复一旦发生，再点开始会走进这条捷径。它是结果，不是第一下的起因。  
6. **无手表的手机路径**。`StartGPSController` 在手机精度达标后只把按钮改成 GO，没有自动 `start()`。若无表仍自动开练，要另查手势或导航，目前代码对不上。

### 1.4 建议的真机核对

1. 戴表，训练页点开始，不要点 GO。看是否在 GPS 阶段就进入实时页。  
2. 同一时刻看手表是否已经进入训练界面、心率是否开始跳。  
3. 进实时页后立刻看手表训练是否被结束或丢弃。  
4. 摘表或关掉手表 App，只走手机源，重复点开始，确认会停在 GO。

---

## 2. 开练后实时定位、配速、心率都没有

手表为源时，手机**故意不开**训练用 `CLLocation`。实时点、距离、配速、心率都靠手表经 WatchConnectivity 推 `PhoneWatchSensorPush`。推送一停，三项会一起空。配速还依赖距离：距离不涨，实时配速也不会出来。

### 2.1 主因（和问题 1 同一条链）

自动开练 → 开始页 `cancelPrewarm` → 手表 workout 被 discard → 不再推 GPS / 心率 / 距离。  
手机此时 `sensorSource == .watch`，`apply(_:)` 直接丢掉手机定位。保活用的 `startWatchKeepAlive` 精度是百米级，而且回调里 `guard sensorSource == .phone`，这些点不会进轨迹。

结果就是：实时定位没有、配速没有、心率没有。

### 2.2 即便用户赶到 GO 再开练，仍可能断流的点

这些还没有真机日志，先列出来，修完主因后再逐项排：

1. **GO 时 `endGPSWarmup` 与手表 `liveCollecting` 的时序**。手表 `endGPSWarmup` 在 `liveCollecting == false` 时会 `stopUpdatingLocation`。预热路径里 `begin()` 会先 `beginLiveLocation()`，正常应能撑住；若 `startWatchApp` 失败或晚到，GO 取消预热可能把定位停掉。  
2. **镜像等待 20 秒超时**。`WatchMirrorGate` 超时后手机 `adoptWatchAtStartIfNeeded` 失败，会 `demoteWatchToPhone`。若降级没真正拉起手机 GPS，也会表现为没定位。  
3. **`applicationContext` 只有一份**。GPS 预热状态、传感器推送、结束 UUID 都可能写 context。后写覆盖先写。实时传感器优先 `sendMessage`；不可达时才退回 context。蓝牙闪断时，手机可能只看到最后一份 context。  
4. **手表点时间戳早于手机 GO**。`applyTrainingFix` 丢掉 `timestamp < startedAt - 5s` 的户外点。预热阶段的点本来就不该进轨迹；若手表时钟或 `startedAt` 对不齐，开练后的点也可能被丢。地图 `userFix` 也进不来。  
5. **手表点精度门是 80 m**。室内或刚出楼，精度差时点不进轨迹；`userFix` 仍会更新。若连 `userFix` 都没有，更像推送没到，而不是滤波。  
6. **`PhoneWatchSensorPush.parse` 丢掉非正心率**。心率为 0 的样本不会出现在 `heartRate` 字段。光学心率还没出来时，界面会空一段时间，这是预期；一直空才是推送断了。  
7. **WC 暂时不可达**。设计上不断连就降级。手机应保留最后快照。若实现把不可达当成失败并停采集，会整段空白。  
8. **HealthKit 授权或手表锁屏**。`startWatchApp` 后手表要授权、解锁。预热失败时 GO 仍可能进训练，随后镜像接不上。  
9. **手机源路径**。无表时应走手机 GPS。若底卡显示「手表」但实际没表数据，是源选错了。

### 2.3 建议的真机核对

1. 先确认问题 1：是否未经 GO 就进了实时页。  
2. 实时页看底卡数据源是「手表」还是「手机」。  
3. 看手表训练是否还在跑、心率是否还在采。  
4. 用 Console 看手机是否还收到 `sky.sensor.v1`。  
5. 修好自动开练后，再测：停在 GO → 点 GO → 走一段，确认定位、配速、心率一起动。

---

## 3. 和 Apple 官方方案的差距（修的时候对齐）

Apple 的多设备训练模型是：

- 用户确认开始后，手机才 `startWatchApp`  
- 手表创建 **primary** `HKWorkoutSession`，`startMirroringToCompanionDevice`  
- 手机拿 **mirrored** session，状态由 HealthKit 同步  
- WatchConnectivity 只补 HealthKit 镜像不够快的实时量（本仓库已经在做）

当前 Sky 在 **GO 之前**就 `startWatchApp` 并 `beginCollection`，手表已经进入正式训练；手机却还把这些推送当成「无主训练」去恢复。准备期和开练期没有分开，是这两个 bug 的共同根。

更完整的 Apple / 高驰 / 佳明对照见：

- [Apple Watch 与 iPhone 训练同步](./apple-watch-phone-workout-sync.md)  
- [高驰手表与手机同步（后续观察）](./coros-watch-phone-workout-sync.md)  
- [佳明手表与手机同步（后续观察）](./garmin-watch-phone-workout-sync.md)

---

## 4. 已做的修复

1. 手表预热仍会 `startWatchApp` 并采集心率、GPS，但 `sessionActive` 只在手机 GO 后推来 live snapshot 时才标上。手表也不再在预热时打开训练封面。  
2. 手机在准备期收到 `sessionActive` 时，按仍在进行的手表训练恢复。预热样本不带这个标记，所以不会自己进实时页。进程被杀后，即使用户先点了开始，仍能接回手表上的训练。  
3. 开始页消失时，若正在 GO，或手机已经有进行中的训练，不再 `cancelPrewarm`。  
4. 手表把 GO 加入记在当前这次启动上。训练结束、启动失败、或迟到的 live snapshot，都不会把下一次预热标成已开练。`begin` 进行中又来一次 `startWatchApp` 时，若第一次失败，会重放这次启动。  
5. `phone-watch-live-check` 覆盖准备期不得恢复；`start-gps-check` 覆盖开始页消失时是否保留手表会话。  
6. GO 之后的推送、时间戳和降级仍按 2.2 在真机上查。
