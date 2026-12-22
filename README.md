# sky-wanderer

iPhone 和 Apple Watch 上的徒步、跑步应用。用 Xcode 16 或更新版本打开 `codes/ios/sky-wanderer.xcodeproj`。部署目标是 iOS 26 和 watchOS 10。

## 目录

- `codes/ios`：iPhone、Apple Watch 和共用代码
- `codes/android`：Android
- `codes/web`：Web 端
- `codes/service/core`：Go HTTP 网关（健康检查、登录路由；运动和轨迹的扩展点）
- `codes/service/user`：登录与账号（手机号、微信、Google、邮箱密码）
- `codes/service/community`：社区（好友、团队、摘要榜单；规划占位）
- `codes/service/analytics`：数据分析与 AI（本阶段只有说明）
- `deploy`：发布流程和脚本
- `docs/planning`、`docs/proposals`、`docs/design`：规划、方案、设计

这台开发环境不能编译 Apple 平台，仓库里的工程没有在这里跑过构建。请在 Mac 上用 Xcode 编译 iPhone 和 Watch 两个 scheme。签名时选自己的开发团队。HealthKit 能力要在开发者账号里打开；仓库里的 entitlements 只是占位，没有密钥。

Bundle ID：`com.rongxuning.sky-wanderer`，手表是 `com.rongxuning.sky-wanderer.watchkitapp`。

推到 `main` 且改动 `codes/ios/**` 时，GitHub Actions 会归档并上传 TestFlight。第一次成功运行前，需要仓库管理员按 [docs/ci-testflight.md](docs/ci-testflight.md) 配好签名和 App Store Connect 的 secrets。工作流不会把构建号提交回仓库。

## 真实和模拟

真实路径：HealthKit 授权后读取心率、睡眠、步数，并记录徒步和跑步；地图用 MapKit 和系统定位。手机号、微信、Google、邮箱密码请求临时地址 `https://sky-wanderer.vercel.app`（`api.sky-wanderer.online` 仍是以后的自定义域名，Nginx 先不动）：短信验证码、微信授权码、Google ID token 和邮箱密码都在服务端核对。密码只存 bcrypt 哈希。同一个身份再次登录回到同一个用户；把已经属于别人的身份绑过来时，合并进更早创建的账号。服务在 `codes/core` 和 `codes/user`，部署说明在 [docs/deploy-sky.md](docs/deploy-sky.md)。临时环境是 Vercel + Neon；同机 `/opt/sky-wanderer` 暂缓。`Config/Sky.xcconfig` 里的 `SKY_API_BASE_URL` 已指向该 Vercel 域名；留空或把 `SKY_AUTH_DEMO` 设为 `1` 时，仍用本机目录。登录页调用 `PhoneAppState` 上的 `signInPhone`、`signInWeChat`、`signInGoogle`，邮箱注册和登录调用 `registerEmail`、`signInEmail`。

iPhone 打开即进入首页，不强制登录。首页底部是 Liquid Glass 胶囊标签，从左到右是记录、分析、训练、路线、社区，默认停在记录。没有会话时这些页仍可使用。社区在未登录时提示先登录。未登录时点左下角浮动头像，会打开全屏登录页；关闭后回到当前页。已登录时点头像进入「我」。头像在玻璃标签左侧，与标签分开。登录成功后会话写在本机 `phone.json`，同时把 session token 和账号标识放进 Keychain。冷启动先读这两处：有效会话则首页已是登录态，没有会话则停在未登录的首页。退出登录回到记录页，不会再被挡回登录页。导入 GPX 后，原始文件按路线 id 留在本机 Application Support，航点和带名字的轨迹点会标在路线地图和海拔图上；这次之前已经导入、没有留下文件的路线没有检查点，需要重新导入。

模拟路径：没有 HealthKit 或锻炼启动失败时，运动数据在本机生成，界面会写「本地模拟」。登录后可以在社区里用手机号加好友，并在开练时邀请他们同训。进行中每 10 秒经账号服务交换位置、心率、配速和步频。没有登录或没有同训房间时，地图上不出现示例队友。账号服务地址为空或打开 `SKY_AUTH_DEMO` 时，手机号不发短信，验证页给出演示验证码 `SKY-LOCAL`；微信和 Google 用本机占位身份；邮箱和密码只写在这台手机上。忘记密码仍提示暂不支持。社交示例帖和示例训练记录是本地种子数据。手表和手机的历史记录各自存在本机。手机开始训练后，会通过 WatchConnectivity 把时间、距离、配速、心率、步频、海拔、轨迹和里程点推到手表；手表上下两页分别看指标和地图。手表主页四页是训练、记录、路线、我的（SF Symbol 与手机一致：`figure.run` / `book` / `map` / `person.crop.circle`），可开始运动、看记录与路线详情，以及健康/训练授权等配置；手表 App Icon 与手机相同。

训练负荷、体能储备、休息建议的公式在 `Shared/TrainingEstimate.swift`。图表 Z1–Z5 的分界在 `Shared/ZoneScale.swift`，只用于着色，不是医疗标准。
