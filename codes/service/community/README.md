# community

好友、团队、训练摘要榜单与赛事的服务端域。实现都放在本目录；HTTP 由 `codes/service/core` 网关挂载。

产品规划：[docs/planning/2026-11-29-community-module.md](../../../docs/planning/2026-11-29-community-module.md)  
服务端规划：[docs/planning/2026-12-10-community-server.md](../../../docs/planning/2026-12-10-community-server.md)

## 边界

- 账号与会话：`codes/service/user`（Bearer → userID）。
- 完整运动轨迹：以后的 `codes/service/core/sport`；本包只存脱敏 `activity_summaries`。
- 不单独监听端口，不另起登录。

## 状态

本目录目前是规划占位。P1 起在此增加 `domain` / `service` / `migrations` / `Routes()`。
