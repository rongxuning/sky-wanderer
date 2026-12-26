# 皮肤系统

> 状态：基本框架已落地；当前只覆盖顶栏背景。24 个节气都有顶栏图。  
> 日期：2026-12-26（Asia/Shanghai）

## 1. 要做什么

皮肤是一套可替换的外观，不改业务数据和导航结构。当前这一套是 **24 节气皮肤**：按 Asia/Shanghai 的节气区间切换。后续可以加别的皮肤类型，覆盖范围也可以从顶栏扩到记录卡片、底栏和侧栏导航。

没有对应素材时，界面保持现在的实心样式。

## 2. 当前范围

| 项目 | 现在 |
| --- | --- |
| 皮肤类型 | 仅 24 节气 |
| 已覆盖表面 | 共用顶栏 `SkyTopBar` 的背景 |
| 已有素材 | 24 个节气各一张顶栏图 |
| 无图时 | 用该页原来的底色，例如列表页 `grouped`、登录页白底。当前 24 节气都有图 |
| 有图时 | 图铺满顶栏区域并裁切，不再盖一层底色 |
| 顶栏高度 | 固定 48 |
| 训练首页 | 本来没有顶栏，皮肤不加一条 |

节气按交节算：当前节气从本气交节起，到下一气交节前。冬至从冬至交节起，到小寒交节前。时区 Asia/Shanghai。

## 3. 框架怎么拆

判定和素材分开。

- `SolarTermCalendar` 只回答现在是哪个节气、交节在何时。
- `SkySkinCatalog` 回答当前用哪一类皮肤、各个表面用哪张图。
- 页面不直接问节气图。顶栏向皮肤目录要 `topBar` 表面的背景图。

皮肤目录里预留了这些表面，现在都还没有素材，也不会改这些控件：

| 表面 | 代码名 | 现在 | 以后 |
| --- | --- | --- | --- |
| 顶栏 | `topBar` | 已接背景图 | 可继续加各节气图 |
| 记录卡片 | `recordCard` | 未接，目录返回空 | 可换卡片底 |
| 底栏 | `tabBar` | 未接，目录返回空 | 可换底栏样式或底图 |
| 侧栏导航 | `sideNavigation` | 未接，目录返回空 | 可换左侧工具和侧栏样式 |

## 4. 以后怎么扩

### 加一张节气图

1. 把确认后的图放进 `Assets.xcassets`。
2. 在 `SkySkinCatalog` 里给对应节气填 imageset 名。
3. 没有图的节气继续走实心底。当前 24 个节气都有图。

当前 imageset：

| 节气 | imageset |
| --- | --- |
| 立春 | `StartOfSpringBanner` |
| 雨水 | `RainWaterBanner` |
| 惊蛰 | `AwakeningOfInsectsBanner` |
| 春分 | `SpringEquinoxBanner` |
| 清明 | `PureBrightnessBanner` |
| 谷雨 | `GrainRainBanner` |
| 立夏 | `StartOfSummerBanner` |
| 小满 | `GrainBudsBanner` |
| 芒种 | `GrainInEarBanner` |
| 夏至 | `SummerSolsticeBanner` |
| 小暑 | `LesserHeatBanner` |
| 大暑 | `GreaterHeatBanner` |
| 立秋 | `StartOfAutumnBanner` |
| 处暑 | `EndOfHeatBanner` |
| 白露 | `WhiteDewBanner` |
| 秋分 | `AutumnEquinoxBanner` |
| 寒露 | `ColdDewBanner` |
| 霜降 | `FrostDescentBanner` |
| 立冬 | `StartOfWinterBanner` |
| 小雪 | `LesserSnowBanner` |
| 大雪 | `GreaterSnowBanner` |
| 冬至 | `WinterSolsticeBanner` |
| 小寒 | `LesserColdBanner` |
| 大寒 | `GreaterColdBanner` |

### 加另一类皮肤

1. 在 `SkySkinFamily` 增加类型，例如节日、活动。
2. 在 `SkySkinCatalog.appearance(at:)` 里按该类型解析。
3. 同时存在多类皮肤时，先定优先级。现在只有节气一类，目录固定走节气。用户自选或活动档期以后再加，不在这一版做设置页。

### 扩大覆盖面

新表面先在 `SkySkinSurface` 留名，再让对应控件来问目录。没有素材时必须回到现在的样式，不能因为皮肤系统改掉记录卡片、底栏或侧栏的现有样子。

## 5. 这一版不做

- 不做皮肤设置页，也不让用户手动切换。
- 不给记录卡片、底栏、侧栏接皮肤。
- 不改数据库，不加依赖。

## 6. 代码位置

- 皮肤目录：`codes/ios/Shared/SkySkin.swift`
- 节气判定：`codes/ios/Shared/SolarTermCalendar.swift`
- 顶栏取图：`codes/ios/sky-wanderer/SkyTopBar.swift`
- 检查：`codes/ios/solar-term-check/main.swift`
