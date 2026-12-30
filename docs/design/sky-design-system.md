# Sky 设计系统

版本 1.0.0。这一版只定义浅色界面（light-first）。

本文给人读。同目录的 [`tokens.json`](tokens.json) 给以后的 Android 和其他客户端读。两处的色值和数字保持一致。

这一份只写规范和 token。不新增 `SkyTheme.swift`，也不改现有 SwiftUI 页面。

## 1. 品牌

Sky 是户外运动数据应用。信息结构参考 Strava：运动动态、活动卡片、一眼能读的指标、地图和轨迹。品牌主色取自 Sky 机器人图标上的亮蓝 `#1E88FE`。

一句话：**Sky = 户外运动数据应用；Strava 的结构 + Sky 蓝。**

## 2. 颜色

新界面只用下表。主色是品牌蓝，不是多套页面点缀色。

| Token | Hex | 用途 |
| --- | --- | --- |
| `primary` | `#1E88FE` | 主按钮、链接、进度环、轨迹描边。首页标签栏选中态改用白底圆 + `ink`，不再铺 `primary` |
| `primaryPressed` | `#1C7DEA` | 按下态。`primary` 的 R/G/B 各乘 0.92，约暗 8% |
| `background` | `#FFFFFF` | 页面底 |
| `grouped` | `#F5F5F7` | 分组列表、统计区底 |
| `card` | `#FFFFFF` | 卡片底 |
| `cardBorder` | `#E4F1FF` | 卡片描边。白底叠约 12% 的 `primary`。也可以改用下面的单层阴影 |
| `recordCard` | `#E6F1FE` | 记录列表卡片底。淡蓝，不另起一套页面色板 |
| `recordCardToday` | `#88ACD8` | 记录列表里，开始时间落在设备当地当天的卡片底。比 `recordCard` 更深，用来区分当天 |
| `ink` | `#1C1C1E` | 主文字、标签。记录列表训练时长也用它 |
| `recordListLabel` | `#1C1C1E` | 等于 `ink`。记录列表时长专用名 |
| `recordListChip` | `#3A3A3C` | 旧版记录列表类型标题底，已停用。与 `starryChip` 同色，保留 token |
| `secondary` | `#8E8E93` | 次要文字、浅色底上的未选中标签 |
| `nickname` | `#636366` | 记录详情里，头像正下方的用户名 |
| `tertiary` | `#C6C6C8` | 更弱的说明。分隔线与此同色，token 名 `separator` |
| `starryGray` | `#2C2C2E` | 星空灰。首页浮动标签胶囊、头像底盘，以及训练地图左侧圆形工具按钮 |
| `starryChip` | `#3A3A3C` | 铺在 `starryGray` 上的未选中胶囊（记录页类型筛选） |
| `onStarryGray` | `#C6C6C8` | 铺在 `starryGray` 上的未选中图标和文字。选中项改用白底圆 + `ink` |
| `success` | `#34C759` | 完成、正向状态 |
| `warning` | `#FF9500` | 需要注意 |
| `danger` | `#FF3B30` | 破坏性操作、错误 |
| `onPrimary` | `#FFFFFF` | 铺在 `primary` 上的文字和图标 |
| `chartTrack` | `#1E88FE` | 轨迹、配速主线，等于 `primary` |
| `chartNeutral` | `#8E8E93` | 图表中性灰 |
| `chartNeutralMuted` | `#C6C6C8` | 图表第二条中性灰 |
| `recordTrack` | `#1E7DD6` | 记录列表缩略图上的轨迹线 |
| `recordDistance` | `#1E7DD6` | 记录列表缩略图轨迹线。列表距离/消耗数字改用 `ink`。详情仍用 `metric.distance` |

图表的中性系列仍只用 `primary` 再加一到两条中性灰。记录列表和记录详情的指标另用下面的指标色，不另起一套页面色板。

### 运动类型色

记录列表的训练时长用 `secondary`（`#8E8E93`）浅灰；开始时间、运动类型标题、距离与消耗主数字一律用 `ink`。类型标题无底色；卡片左侧不再画红蓝竖线。缩略图轨迹线仍用 `recordDistance`（`#1E7DD6`）。列表内年月分段条用与顶栏相同的 `starryGray`（`#2C2C2E`），文字 `onPrimary`，左缘与卡片地图左缘对齐（10pt）。下表只用于仍需类型色的场景。力量训练、综合训练有起点坐标时画该点的邻域地图和圆点（不画轨迹）；无坐标时与其余类型相同，用 `RecordEmptyMark`（高山山羊插画）。室内定位接受最高约 3000 m 水平精度（模糊定位 / 室内 Wi‑Fi 常见），录制中持续重试，结束时回退上次可用定位。从 Apple Health 导入时，除轨迹系列外还会读取训练 metadata（含归档的 `CLLocation`）与短时间窗内的短路线样本，并在缺坐标时优先回填。其余类型有起点坐标时多点画轨迹，单点画圆点标记。与 Apple Health 的映射不变；展示名：力量训练、综合训练。

| 类型 | Hex |
| --- | --- |
| 户外跑步 | `#22C55E` |
| 室内跑步 | `#0EA5E9` |
| 越野跑 | `#D97706` |
| 户外步行 | `#38BDF8` |
| 徒步 | `#15803D` |
| 力量训练 | `#7C3AED` |
| 综合训练 | `#EF4444` |
| 其他 | `#8E8E93` |

### 运动指标色

记录列表和详情图表共用。数字和单位同一字重（Bold）、同一颜色。标签用 Caption，颜色 `secondary`。记录列表没有数值的次级指标直接不画，不画「—」。详情摘要卡十项主指标改用 `starryGray`，标签在数值下方；单位写在标签后的中文括号里（如「距离（公里）」），不再跟在数字旁。

| Token | Hex | 用途 |
| --- | --- | --- |
| `metric.duration` | `#A16207` | 训练时间、经过时间。列表时长用 `secondary` 浅灰 |
| `metric.distance` | `#0277BD` | 详情距离。列表距离用 `recordDistance` |
| `metric.pace` | `#0B7F7A` | 配速、步频、步幅 |
| `metric.heartRate` | `#D13924` | 心率。分段里变快的箭头也用它 |
| `metric.elevation` | `#15803D` | 爬升、海拔。分段里变慢的箭头也用它 |
| `metric.energy` | `#C2183B` | 详情能量。列表消耗数字用 `ink` |
| `metric.load` | `#6D28D9` | 训练负荷 |
| `metric.score` | `#1E88FE` | 训练评分，等于 `primary` |

### 区间色

从易到难。曲线和占比条用**色标**；白底上的区间名用**标签色**：金黄和橘橙太浅，不能当说明文字。

**分界**：心率区间边界来自用户在「心率区间」里保存的 profile（储备 / Friel 七区、锚点与 manual 值），不在设计稿里写死 bpm。配速区间边界由同一 profile 的 **FTPa**（阈配速）经 `PaceZoneMath` 按所选 `HeartRateZoneMethod` 生成（%FTPa → 秒/公里）；无 FTPa 时回退与旧版相同的固定五区草稿并标示待阈配速，不在设计稿里写死 7'/6'/5'30。配速卡片与轨迹染色始终**五色**（七区方式下 Z5a/b/c 合并为第五区色），调用 `orderedFive` 或等价的五枚 token，不用七区 sprint 细分色。

**Friel 七区（心率）**：Z1–Z4 与五区同名同色；Z5 拆成三档红色明度。

| Token | 色标 | 标签 | 名称 |
| --- | --- | --- | --- |
| `zone.base` | `#1E88FE` | `#1E88FE` | 有氧基础 |
| `zone.endurance` | `#1B9E4B` | `#15803D` | 有氧耐力 |
| `zone.threshold` | `#FFCC00` | `#8A6A00` | 乳酸阈值 |
| `zone.speed` | `#FF8C00` | `#B35A00` | 速度耐力 |
| `zone.sprintA` | `#E53935` | `#C62828` | 超阈 (Z5a) |
| `zone.sprintB` | `#C62828` | `#B71C1C` | 最大摄氧 (Z5b) |
| `zone.sprintC` | `#8E0000` | `#6A0000` | 无氧 (Z5c) |

五区心率或配速的第五档用 `zone.sprint`（等于 `zone.sprintB` 色标）。`SkyTheme.Color.Zone.ordered` 为七色；`orderedFive` 为前五区。标签 token 为 `zone.label.base` … `zone.label.sprintC`（五区标签仍可用 `zone.label.sprint`）。

卡片二选一：`cardBorder` 的极浅蓝边，或第 5 节的单层柔和阴影。不要又描边又叠多层阴影。

### 新界面停用的旧色

下面这些颜色留在现有代码里，等对应页面迁走后再删。新界面不要引用：

- `SkyHomeColor` 的多色点缀：`train`、`record`、`route`、`social`、`me`。首页和页轮目前给每一页一种颜色。
- `Color` 上的 `omni*`：`omniCanvas`、`omniIce`、`omniCobalt`、`omniDeep`、`omniInk`、`omniCoral`、`omniMuted`、`omniIdle`。其中包括珊瑚 `omniCoral` 和冰蓝 `omniIce`。
- 登录页的天空铺底：`LoginColor`、`LoginWash`、`LoginSkyBackground` 的全屏蓝色呼吸渐变，以及 `CanvasBackground` 在白底上呼吸的冰色晕染。它们只属于现有登录页，不能当作普通页面的背景。

## 3. 字体

字体是 SF Pro，并跟随系统 Dynamic Type。下表是默认字号（pt）。

| 样式 | 字号 | 字重 | 用途 |
| --- | --- | --- | --- |
| Large Title | 34 | Bold | 大指标、个人页名字 |
| Title | 28 | Bold | 少用的屏幕标题 |
| Title2 | 22 | Bold | 卡片标题 |
| Title3 | 20 | Semibold | 分区标题 |
| Headline | 17 | Semibold | 列表主行 |
| Body | 17 | Regular | 正文 |
| Callout | 16 | Regular | 稍强调的说明 |
| Subheadline | 15 | Regular | 辅助说明 |
| Footnote | 13 | Regular | 时间、单位 |
| Caption | 12 | Regular | 徽章、图例 |

未上色的指标：数字与所在层级同字号，字重用 Semibold 或 Bold；单位用 Footnote，颜色用 `secondary`。

记录列表和记录详情里用了指标色的数字：数字和单位同一字号、同一字重（Bold），颜色用上一节的指标色。标签仍是 Caption、`secondary`。

## 4. 间距

8pt 网格。刻度只有：4、8、12、16、24、32。

| 用途 | 值 |
| --- | --- |
| 屏幕左右边距 | 16 |
| 卡片内边距 | 16 |
| 列表行高度 | 约 52–64 |
| 相关元素间距 | 8 |
| 分区间距 | 24 |
| 最小可点区域 | 44×44 |
| 控件间距 | 至少 8 |

## 5. 圆角与阴影

| 对象 | 值 |
| --- | --- |
| 按钮、芯片 | Capsule，或圆角 12 |
| 卡片 | 16，continuous |
| 面板、sheet | 20–24。token 取 24 |
| 阴影 | 只一层。黑色透明度 8%–12%，y 偏移 4–8，模糊半径 12–16 |

`tokens.json` 里的卡片阴影取这个区间的中值：黑色、透明度 0.1、y 为 6、半径 14。不要做多层 elevation。

## 6. 组件

### 主按钮

填充 `primary`，文字 `onPrimary`。高度至少 44，形状 Capsule。一个屏幕只有一个主操作。

### 次按钮

`primary` 描边，或安静的灰色填充。文字按钮的文字色用 `primary`。

### 标签栏

首页用浮动胶囊，底色 `starryGray`（星空灰）。选中项为白色圆形底 + `ink` 图标与文字；未选中为 `onStarryGray`。最多 5 项。五项时胶囊宽度取「头像与边距之外剩余宽度」相对五倍触控下限多出的松弛量的 80%，使图标间距约为满宽时的 80%，胶囊随之变窄。四项时胶囊宽度取「头像与边距之外剩余宽度 × 70% × 4/3」相对四倍触控下限多出的松弛量的一半，使项间距约为原先的 50%，胶囊随之变窄。

### 导航栏

白底或系统材质。适合大标题的页面用 Large Title。保留边缘滑动返回。

### 活动 / 动态卡片

白底，圆角 16。上方是头像、名字、时间。中间是轨迹缩略图或地图。下方是指标行：距离、配速、时长。数字 Bold，单位 Caption。

### 列表行

左侧图标或缩略图，主行 Headline，副行 Footnote，右侧 chevron。分隔线用 `tertiary`。

### 统计块

大数字加小单位。两列或三列，放在 `grouped` 背景上。

### 地图

通栏。浮动控件是白色圆形按钮。轨迹描边用 `primary`。

### 空状态

一句话，加一个主按钮。

### 异常提示

应用内的异常提示统一用页面正中间的小提示窗口。网络或账号服务连不上、同步失败、导入导出失败、保存失败、操作没有完成，以及训练中的数据源中断，都走这一种。

- 位置：屏幕正中间，浮在所有内容之上。sheet、全屏页和系统弹窗打开时也看得见。
- 样式：白底（`card`）、黑字（`ink`）、Subheadline 居中，圆角 12，内边距左右 16、上下 12，最宽 280，单层阴影。不加图标和按钮。
- 文案：一句话，最多两行。把结论写在前面，系统原始错误放在后面。
- 行为：2.5–4 秒后自动消失，不拦截触摸。同一句正在显示时只延长时间；不同的句子依次显示，最多排两句。App 在后台时产生的提示，回到前台再显示。
- 频率：用户主动操作失败，每次都提示。后台自动刷新失败，只在依赖这份数据的页面提示，同一次访问或同一轮故障只提示一次。好友和同训数据的后台刷新失败，只在社区页、组队页这类依赖它的页面提示；训练页只在用户主动使用好友或同训功能时提示。
- 实现：iPhone 调用 `SkyTip.show(_:)`（`codes/ios/sky-wanderer/SkyTip.swift`），时长和去重规则在 `codes/ios/Shared/SkyTipPolicy.swift`。

原先和异常提示共用同一处的简短结果反馈（如「已保存到相册」）也用这个窗口。

下面这些保留原来的形式：

- 需要用户确认或操作的弹窗和卡片，例如删除确认、权限引导、同训邀请。
- 整页或整块的空状态、未登录状态和内容不存在的页面。
- 表单输入校验，例如没填、格式不对、两次密码不一致、密码或验证码不正确。表单提交时的网络、服务和保存失败仍用提示窗口。
- 解释当前数据来源或计算方式的说明，例如示例数据、默认区间、合并预览里的限制。

### 不要这样做

- 在页面顶部或内容里放常驻的异常条，或用只有「好」的弹窗报告失败。
- 为单个页面另写一套色板。
- 给页轮的每一页指定不同强调色。
- 使用 `omniCoral`、`omniIce` 以及其余 `omni*`。
- 把全屏呼吸渐变当作普通页面的背景。

## 7. 代码约定

这些约定从下一份实现开始生效。本文件不附带 Swift 代码。

- 新界面只使用 `SkyTheme.*`。`SkyTheme` 将在后续改动里新增，这一份不创建 `SkyTheme.swift`。
- 旧色板（`SkyHomeColor`、`omni*`、`LoginColor` 及登录天空渐变）保留到对应页面迁完，再删除。
- Android 以后直接消费 `docs/design/tokens.json`，不要在客户端里另抄一份色值。

## 8. 这一份不做

- 不新增 SwiftUI 主题文件。
- 不改现有页面的样式、导航或配色。
- 不删除现有颜色枚举。

## 9. 视觉稿

已确认的视觉稿放在 [`visuals/`](visuals/)。未确认的探索稿不放进来。Figma 源文件留在 Figma；确认后把导出放进这个目录，文件名用页面或流程名。
