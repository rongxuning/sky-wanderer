# 佳明（Garmin）手表与手机训练同步 — 后续观察

日期：2026-12-21（Asia/Shanghai）  
状态：只收集方案，不进入当前 Apple 主路径的实现。  
星标取自 2026-12-21。

---

## 1. 官方产品怎么同步

佳明手表自己记录 GPS、心率、配速。手机上的 **Garmin Connect** 是伴侣 App。

常见路径：

1. **训练中**：表可以独立跑完。若 Connect App 在附近且蓝牙连着，部分实时数据可以到手机；LiveTrack 一类功能依赖表与手机连接，再由手机上传。  
2. **赛后**：蓝牙把活动同步到 Garmin Connect，再进云。也可 USB / Wi-Fi（视型号）。  
3. **Connect IQ**：第三方可在表上跑 Monkey C 应用、表盘、数据字段。手机伴侣通过 Connect IQ Mobile SDK 和表上的 CIQ App 通信。  
4. **传感器**：心率带、功率计走 ANT+ / BLE，连的是表，不是第三方手机训练页。

和 Apple Watch 的差别：

- 没有 WatchConnectivity，没有 HealthKit 镜像会话。  
- 第三方 iOS App 要实时数据，走 Connect IQ 消息，或申请 Garmin Health SDK。  
- 表上的正式活动记录仍由佳明固件或 CIQ 活动 API 负责。

---

## 2. 三条官方开发路径

### 2.1 Connect IQ + Mobile SDK（公开，适合「表上有我们的 App」）

表上跑 Monkey C 应用或 data field，手机用 Companion SDK 发消息。

- 文档：[Mobile SDK for iOS](https://developer.garmin.com/connect-iq/core-topics/mobile-sdk-for-ios/)  
- iOS SDK：[garmin/connectiq-companion-app-sdk-ios](https://github.com/garmin/connectiq-companion-app-sdk-ios) — **83** 星  
- iOS 示例：[garmin/connectiq-companion-app-example-ios](https://github.com/garmin/connectiq-companion-app-example-ios) — **34** 星，Apache-2.0  
- Android SDK：[garmin/connectiq-android-sdk](https://github.com/garmin/connectiq-android-sdk) — **82** 星，Apache-2.0  
- 官方 CIQ 示例集：[garmin/connectiq-apps](https://github.com/garmin/connectiq-apps) — **599** 星，Apache-2.0  

限制：用户要安装你们的 CIQ App；消息经 Garmin Connect Mobile 中转；不能直接接管手表正在跑的官方跑步活动，除非做成 data field 去读当前活动。

社区里接近「训练实时遥测」的例子：

- [jakobevangelista/runsync](https://github.com/jakobevangelista/runsync) — Forerunner 965 的 CIQ data field 把跑步遥测推到 iOS 伴侣  
- [chrisdfennell/SentryKey](https://github.com/chrisdfennell/SentryKey) — CIQ + iOS/Android 伴侣，演示 BLE 同步，但业务是验证码不是训练

中文 CIQ 笔记：[Likenttt/garmin-connectiq-samples-brief-explanations](https://github.com/Likenttt/garmin-connectiq-samples-brief-explanations) — **145** 星，MIT。

### 2.2 Garmin Health SDK（合作授权，适合「读表上的实时传感器」）

[Garmin Health SDK](https://developer.garmin.com/health-sdk) 分两种，都要向 Garmin 申请许可，二进制不在公开 GitHub 上：

| SDK | 用途 |
| --- | --- |
| Companion SDK | 与 Garmin Connect 共存，订实时心率、步数、压力等流 |
| Standard SDK | 由你们的 App 接管设备，不依赖 Connect；可拿全天与活动数据 |

问答页写明传输是 BLE，支持 Android 和 iOS：[Health SDK Q&A](https://developer.garmin.com/health-sdk/questions-answers/)。

公开 GitHub 上能看到的多半是集成说明，而不是 SDK 本身。例如 Flutter 插件文档会写：没有许可证时 Garmin 实时流不可用。

### 2.3 云端与 FIT（赛后）

训练结束后的活动文件是 FIT。官方解析库：

| 仓库 | 星标 | 说明 |
| --- | --- | --- |
| [garmin/fit-python-sdk](https://github.com/garmin/fit-python-sdk) | 177 | 官方 FIT Python |
| [garmin/fit-javascript-sdk](https://github.com/garmin/fit-javascript-sdk) | 82 | 官方 FIT JS |
| [garmin/fit-sdk-tools](https://github.com/garmin/fit-sdk-tools) | 62 | FIT 工具 |
| [garmin/fit-java-sdk](https://github.com/garmin/fit-java-sdk) | 38 | 官方 FIT Java |
| [garmin/fit-objective-c-sdk](https://github.com/garmin/fit-objective-c-sdk) | 35 | 官方 FIT Objective-C |
| [garmin/fit-swift-sdk](https://github.com/garmin/fit-swift-sdk) | 26 | 官方 FIT Swift |
| [garmin/connect-personal-api-python](https://github.com/garmin/connect-personal-api-python) | 156 | 非官方风格的 Connect 个人 API 客户端，赛后拉活动 |

这些解决导入和导出，不解决开练中的实时定位。

---

## 3. 其他可观察的开源项目

| 仓库 | 星标 | 说明 |
| --- | --- | --- |
| [warmsound/crystal-face](https://github.com/warmsound/crystal-face) | 470 | CIQ 表盘，说明 Monkey C 工程形态，不是同步 |
| [klimeryk/garmodoro](https://github.com/klimeryk/garmodoro) | 111 | CIQ 应用示例 |
| [Freeyourgadget/Gadgetbridge](https://github.com/Freeyourgadget/Gadgetbridge) | 4628（GitHub 已归档） | Android 开源伴侣；佳明支持有限，主战场已到 Codeberg |

高星表盘项目不能当成训练同步方案。

---

## 4. 若以后要接到 Sky

建议顺序：

1. 赛后：FIT 导入现有记录流水线。  
2. 训练中只读官方活动：Connect IQ data field + Mobile SDK，把当前心率、配速、坐标推到 iPhone。用户需装 CIQ 字段，且 Garmin Connect 在手机上。  
3. 更深的设备控制或实时传感器：申请 Health SDK。  
4. 由 Sky 在佳明表上发起一趟与 Apple Watch 对等的训练：没有 `startWatchApp` + mirrored session。最多用 CIQ 打开自家活动，或让用户在表上开始、手机只显示。

当前 Sky 实时训练只做了 Apple Watch。佳明观察结论：公开可做的是 CIQ 伴侣消息；实时传感器的产品级接口在需授权的 Health SDK；赛后数据走 FIT / Connect。
