# 高驰（COROS）手表与手机训练同步 — 后续观察

日期：2026-12-21（Asia/Shanghai）  
状态：只收集方案，不进入当前 Apple 主路径的实现。  
名称：需求里的「高池」按国内常用名 **高驰 COROS** 整理。若其实指博能 Polar，文末附了一句对照。

星标取自 2026-12-21。

---

## 1. 官方产品怎么同步

COROS 手表自己完成 GPS、心率、配速记录。手机上的 **COROS App** 是伴侣，不是第二套传感器。

常见路径：

1. **蓝牙实时**：训练中手表经 BLE 连着手机，App 在后台也能收位置、心率、配速。Live Tracking 要求设备和手机保持连接，且 COROS App 在后台运行。见 [How to Use Live Tracking](https://support.coros.com/hc/en-us/articles/51716258730772-How-to-Use-Live-Tracking)。  
2. **赛后同步**：训练结束后，记录经 BLE 到 App，再上传 COROS 云。部分表也可 Wi-Fi 直传。  
3. **配件**：手表还可连心率带、COROS POD 等 BLE 配件。那是表到传感器，不是表到第三方手机 App。

和 Apple Watch 的差别：

- 没有 WatchConnectivity，也没有 HealthKit mirrored session。  
- 第三方 App 不能像 Watch App 那样装进手表当一等公民（没有面向公众的 watchOS 式 SDK）。  
- 实时 GPS / 心率要走厂商 BLE 协议或官方合作接口。

公开的安全研究（SySS，PACE 3）描述的结构是：手表 BLE 广播 → COROS App 连接并做认证 → App 再用 HTTPS 连云。见 [Watch Out! Bluetooth Analysis of the COROS PACE 3](https://blog.syss.com/posts/bluetooth-analysis-coros-pace-3/)。

---

## 2. 官方给开发者的接口

| 入口 | 能做什么 | 限制 |
| --- | --- | --- |
| [COROS Partner API](https://support.coros.com/hc/en-us/articles/53181766856724-Partner-API-Access) | OAuth、训练记录、FIT、路线、webhook | 要申请；偏云端赛后，不是手机上的实时蓝牙 |
| [COROS Open API 文档仓库](https://github.com/coroslab/coros-open-api) | 开放接口说明 | 星标很少，以官方帮助中心为准 |
| [coroslab/COROS-MCP](https://github.com/coroslab/COROS-MCP) | 用 MCP 读运动与健康数据、改计划 | 107 星；云端数据，不是 live GPS |
| [coroslab/CRSPartnerBLESDK-iOS](https://github.com/coroslab/CRSPartnerBLESDK-iOS) | 合作方 iOS BLE SDK | 1 星；合作向，需确认授权范围 |
| [coroslab/CRSPartnerBLESDK-Android](https://github.com/coroslab/CRSPartnerBLESDK-Android) | 合作方 Android BLE SDK | 2 星 |

实时训练若要进 Sky 手机页，优先问 COROS 合作 BLE SDK 是否提供训练中的位置、心率、配速。云端 API 只能做赛后导入。

---

## 3. GitHub 与社区项目

按「和手表–手机同步的相关程度」排，不是按能不能直接进 Sky 来排。

| 仓库 | 星标 | 许可 | 观察价值 |
| --- | --- | --- | --- |
| [JunAkerBuilds/CorosLink](https://github.com/JunAkerBuilds/CorosLink) | 257 | MIT | 非官方桌面伴侣。训练分析、FIT 导出；实验性本地 BLE 从 PACE 等表拉活动、心率。不是 iOS 实时训练 UI |
| [coroslab/COROS-MCP](https://github.com/coroslab/COROS-MCP) | 107 | 官方 | 云端数据，适合赛后，不适合开练中的定位 |
| [rowlando/coros-workout-mcp](https://github.com/rowlando/coros-workout-mcp) | 30 | MIT | Training Hub 力量课，不是 live sync |
| [futoshita/Coros-Training-Hub-Exporter](https://github.com/futoshita/Coros-Training-Hub-Exporter) | 23 | MIT | 导出 Training Hub 活动 |
| [gandroz/coros_data_extractor](https://github.com/gandroz/coros_data_extractor) | 13 | MIT | Training Hub 原始数据 |
| [coderang-gk/Laps](https://github.com/coderang-gk/Laps) | 见仓库 | 开源 Android 伴侣 | 小组件、表盘 BLE 写入；不是完整 live workout 协议栈 |
| [COROS PACE 3 协议笔记](https://codeberg.org/ADHDesign/coros-pace3-protocol) | Codeberg | 社区文档 | 非官方 BLE 帧格式、认证、历史下载、live heart rate。Gadgetbridge 方向 |

Gadgetbridge 本体在 GitHub 上已归档（[Freeyourgadget/Gadgetbridge](https://github.com/Freeyourgadget/Gadgetbridge)，约 4628 星），开发在 [Codeberg](https://codeberg.org/Freeyourgadget/Gadgetbridge)。它是 Android 上多家手环/手表的开源伴侣，可观察「第三方 App 如何用 BLE 取代官方 App」，不能直接用于 iPhone。

非官方协议随时会随固件断开，不能当产品方案。

---

## 4. 若以后要接到 Sky

建议顺序：

1. 赛后：Partner API 或用户导出 FIT/GPX，导入现有记录。  
2. 训练中只读：评估 Partner BLE SDK 是否提供实时心率、配速、坐标。  
3. 由 Sky 从手机发起高驰手表上的训练：目前没有对等 `startWatchApp` 的公开能力，需要厂商确认。  
4. 不要把社区 BLE 逆向协议写进正式客户端。

当前 Sky 的实时训练只实现了 Apple Watch。高驰观察结论：官方伴侣是「表记录 + BLE 到 COROS App + 云」；第三方要实时数据，取决于合作 SDK，而不是 HealthKit。

---

## 5. 若「高池」其实是 Polar

博能 Polar 的公开方案和 COROS 不同：官方有成熟的 BLE SDK，手机直接连表或心率带。

- [polarofficial/polar-ble-sdk](https://github.com/polarofficial/polar-ble-sdk) — **785** 星，官方 SDK 与示例，开发者页 [polar.com/developers](https://polar.com/en/developers)

Polar 适合「手机当主机、表或心率带当传感器」。COROS 适合「表当主机、官方 App 当伴侣」。两者都不是 Apple 的双 App 镜像模型。确认品牌后再决定要不要单开 Polar 文档。
