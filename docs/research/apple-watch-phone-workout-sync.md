# Apple Watch 与 iPhone 训练同步

日期：2026-12-21（Asia/Shanghai）  
用途：整理 Apple 官方方案和 GitHub 上可对照的开源实现，给 Sky 的手表优先训练做参照。  
星标：下列 GitHub 数字取自 2026-12-21 的仓库接口，会变。

Apple 没有公开「健身」App 的源码。能直接对照的是 HealthKit 镜像会话、WatchConnectivity，以及 Apple 自己的示例工程。第三方跑步 App（Nike Run Club、Strava 的 Watch App）是成熟产品，但是闭源，只能看交互，不能抄传输层。

---

## 1. 官方方案：三层一起用

Apple 手表和手机之间，训练同步通常拆成三层。少一层就会出现「能开练但手机没心率」或「手机有数字但会话状态不同步」。

### 1.1 拉起手表：`HKHealthStore.startWatchApp`

手机在用户确认开始后调用 `startWatchApp(with:)` / `startWatchApp(toHandle:)`，系统启动配对的 Watch App，并把 `HKWorkoutConfiguration` 交给 `WKApplicationDelegate.handle(_:)`。

文档：[startWatchApp(with:completion:)](https://developer.apple.com/documentation/healthkit/hkhealthstore/startwatchapp(with:completion:))

要点：

- 这是「开始一趟新训练」，不是后台随便唤醒。  
- 手表 delegate 里应创建 `HKWorkoutSession`。  
- Sky 现在在 GPS 预热阶段就调用它，手表会立刻进入正式采集。这和「GO 之后才开始」冲突，也是当前自动开练的入口。

### 1.2 会话镜像：HealthKit mirrored workout session

watchOS 10 / iOS 17 起，手表上的 session 是 **primary**，手机上的是 **mirrored**。

手表：

1. `HKWorkoutSession(healthStore:configuration:)`  
2. `associatedWorkoutBuilder()` + `HKLiveWorkoutDataSource`  
3. `startMirroringToCompanionDevice()`  
4. `startActivity` + `beginCollection`

手机：

1. 启动时设置 `HKHealthStore.workoutSessionMirroringStartHandler`  
2. 收到 mirrored `HKWorkoutSession` 后握住引用  
3. 用 session delegate 看 running / paused / ended  

HealthKit 负责两边状态同步：手表暂停，手机镜像也会暂停。镜像开始时，如果手机 App 没在跑，系统会在后台把它拉起来，并给大约 10 秒去接住 session、拉起 Live Activity。

文档与视频：

- [Building a multidevice workout app](https://developer.apple.com/documentation/healthkit/building-a-multidevice-workout-app)  
- [WWDC23：Build a multidevice workout app](https://developer.apple.com/videos/play/wwdc2023/10023/)

镜像会话解决的是 **生命周期**：开始、暂停、结束、失败。心率、距离的 HealthKit 统计在手机上可能合并、延迟，所以实时 UI 通常还要第三条通道。

### 1.3 实时量：WatchConnectivity

[Watch Connectivity](https://developer.apple.com/documentation/watchconnectivity) 在配对的 iPhone App 和 Watch App 之间传小包、上下文和文件。

| API | 适合 | 训练里的用法 |
| --- | --- | --- |
| `sendMessage` | 两边都醒着、要低延迟 | 心率、配速、当前坐标 |
| `updateApplicationContext` | 只保留最新一份状态 | GPS 预热精度、是否在训练 |
| `transferUserInfo` | 排队、可在后台送达 | 心率区间、结束后的补传 |
| `transferFile` | 大块数据 | 完整轨迹、GPX |

`applicationContext` 每个方向只有一份字典，后写覆盖先写。训练中的高频点不要只靠它。`sendMessage` 要求 `isReachable`；失败时再降到 context 或 userInfo。

WatchConnectivity **不会**替你跑 `HKWorkoutSession`。它只传你们自己的 payload。

### 1.4 传感器本身在手表上

- 光学心率、步数、跑步动态：手表 `HKLiveWorkoutBuilder`  
- 户外轨迹：手表 `CLLocationManager`（Watch App 要有定位权限和 workout background mode）  
- 手机实时页：消费手表推过来的点，或消费 mirrored builder 的统计  

手机自己的 GPS 可以留作无表时的源，或只做进程保活。Sky 当前的单数据源设计与此一致：手表为源时，训练轨迹只接受手表推送。

---

## 2. 推荐的开练时序

和 Sky 产品约定对齐后的顺序：

```
手机训练页点「开始」
  → 只做 GPS / 心率预热（可唤醒手表，但不要把预热标成正式训练）
  → 精度就绪，按钮变 GO，等待用户确认

用户点 GO
  → 手机 startWatchApp（若预热已拉起，则复用）
  → 手表创建 primary session，开始镜像
  → 手机接住 mirrored session
  → 手表用 sendMessage 推心率、距离、坐标
  → 手机实时页画点、算配速

结束
  → 一边发结束，另一边跟状态
  → 只让 primary 做一次 finishWorkout
```

准备期和开练期必须能区分。否则手机的「进程被杀后续上」逻辑会把预热当成已经开练。

Sky 里对应的恢复入口是 `PhoneAppState.resumeWatchWorkout`，它看到 `sessionActive == true` 就会开实时页。预热推送不能带这个标记，或者准备期必须忽略它。

---

## 3. 成熟产品怎么做（闭源，只作对照）

| 产品 | 手表角色 | 手机角色 | 可借鉴 |
| --- | --- | --- | --- |
| Apple 健身 / 体能训练 | 独立完成采集和保存 | 可看实时、可从手机开始 | GO 前手表可显示准备，正式记录从开始动作算 |
| Nike Run Club Watch | 手表可独立跑 | 手机看进度、赛后同步 | 手表是记录端 |
| Strava Apple Watch | 手表记录 | 手机记录或赛后同步 | 两端都能记，但一趟只有一个主记录 |

这些产品都把「准备 / 锁定 GPS」和「开始记录」分成两步。GPS 就绪后出现开始，而不是就绪后自动开跑。

---

## 4. GitHub 库与示例

优先官方示例和星标更高、仍能说明传输模型的仓库。Apple 示例的权威副本在 developer.apple.com，GitHub 上多为镜像，星标不高，但仍是对照实现的第一选择。

### 4.1 官方与准官方

| 仓库 / 文档 | 星标 | 说明 |
| --- | --- | --- |
| [Building a multidevice workout app](https://developer.apple.com/documentation/healthkit/building-a-multidevice-workout-app) | 官方文档 | 镜像会话完整示例，需真机 |
| [gromb57/ios-wwdc23__BuildingAMultideviceWorkoutApp](https://github.com/gromb57/ios-wwdc23__BuildingAMultideviceWorkoutApp) | 镜像 | WWDC23 示例的 GitHub 副本 |
| [Watch Connectivity](https://developer.apple.com/documentation/watchconnectivity) | 官方文档 | `WCSession` 三种投递方式 |
| [Transferring data with Watch Connectivity](https://developer.apple.com/documentation/watchconnectivity/transferring-data-with-watch-connectivity) | 官方示例 | 消息、context、userInfo、文件 |

### 4.2 开源训练与心率

| 仓库 | 星标 | 许可 | 和 Sky 的关系 |
| --- | --- | --- | --- |
| [timfraedrich/OutRun](https://github.com/timfraedrich/OutRun) | 886 | GPL-3.0 | iOS 户外记录、Health 同步、Live Activity。偏手机记录，可对照轨迹与 Health 写出 |
| [coolioxlr/watchOS-3-heartrate](https://github.com/coolioxlr/watchOS-3-heartrate) | 147 | 未标 | 手表 workout session + 心率流到手机。年代较早，模型仍清楚 |
| [coolioxlr/watchOS-2-heartrate](https://github.com/coolioxlr/watchOS-2-heartrate) | 341 | 未标 | 同上，watchOS 2 |
| [msimms/OpenWorkoutTracker](https://github.com/msimms/OpenWorkoutTracker) | 87 | Other | iPhone + Watch companion，BLE 传感器，Health 集成 |
| [kitasuke/Cardio](https://github.com/kitasuke/Cardio) | 81 | 未标 | watchOS HealthKit workout 薄封装 |
| [ischys-app/Ischys](https://github.com/ischys-app/Ischys) | 34 | 开源 | iPhone + Apple Watch 力量训练记录 |

`watchOS-2-heartrate` 星标高于 watchOS 3 版，但是更老的系统。看心率从手表流到手机时，两份都可以读；会话镜像仍以 Apple 2023 示例为准。

### 4.3 WatchConnectivity 封装

这些库不负责 HealthKit 训练，只降低 `WCSession` 样板代码。Sky 已经直接用 `WCSession`，不必为了换库而换；对照消息重试和可达性处理时可以看。

| 仓库 | 星标 | 许可 | 说明 |
| --- | --- | --- | --- |
| [KaneCheshire/Communicator](https://github.com/KaneCheshire/Communicator) | 160 | MIT | 目前星标最高的 WatchConnectivity 封装之一 |
| [tareksabry1337/WatchLink](https://github.com/tareksabry1337/WatchLink) | 78 | MIT | WatchConnectivity + HTTP 双通道 |
| [Rexios80/watch_connectivity](https://github.com/Rexios80/watch_connectivity) | 42 | 见仓库 | Flutter 侧 WatchConnectivity / Wearable 包装 |
| [MilanistaDev/WatchConnectivitySampleForSwiftUI](https://github.com/MilanistaDev/WatchConnectivitySampleForSwiftUI) | 34 | 见仓库 | SwiftUI 示例 |
| [nickromano/WatchSync](https://github.com/nickromano/WatchSync) | 22 | 见仓库 | 带类型的消息包装 |

### 4.4 明确不要当成 Apple 方案的仓库

- [OpenTracksApp/OpenTracks](https://github.com/OpenTracksApp/OpenTracks)（约 1400 星，已迁到 Codeberg）：Android 记录器，不是 Apple Watch 镜像。  
- 只做 Health 导入、不做 live session 的同步工具：解决的是赛后数据，不是训练中的定位和心率。

---

## 5. 对照 Sky 现状

| Apple 建议 | Sky 现在 |
| --- | --- |
| 用户确认开始后再 `startWatchApp` | GPS 预热阶段就 `startWatchApp` 并 `beginCollection` |
| 手表 primary，手机 mirrored | 已做镜像，同时用 WC 推传感器 |
| 准备期与正式训练分开 | 预热推送带 `sessionActive = true`，手机当成已开练 |
| 实时点走 `sendMessage`，context 只留最新状态 | 已优先 `sendMessage`；预热状态仍写 context |
| 手机进程被杀后续上仍在跑的手表训练 | 有 `resumeWatchWorkout`，但准备期会误触发 |

当前两个 bug 的代码分析见 [训练开练与手表同步问题分析](./2026-12-21-training-start-and-watch-sync-analysis.md)。

---

## 6. 后续观察（高驰、佳明）

Apple 这条链是 Sky 现在的主路径。高驰、佳明没有 WatchConnectivity，也没有 HealthKit 镜像会话，要另做 BLE / 厂商 SDK。先放在观察文档里，不和这次 Apple 修复绑在一起：

- [高驰](./coros-watch-phone-workout-sync.md)  
- [佳明](./garmin-watch-phone-workout-sync.md)
