# community

好友、团队、训练摘要榜单与赛事的服务端域。实现都放在本目录；HTTP 由 `codes/service/core` 网关挂载。

产品规划：[docs/planning/2026-11-29-community-module.md](../../../docs/planning/2026-11-29-community-module.md)  
服务端规划：[docs/planning/2026-12-10-community-server.md](../../../docs/planning/2026-12-10-community-server.md)

## 边界

- 账号与会话：`codes/service/user`（Bearer → userID）。
- 完整运动轨迹：以后的 `codes/service/core/sport`；本包只存脱敏 `activity_summaries`。
- 不单独监听端口，不另起登录。

## 状态

P1 包含好友、团队的内存仓库和 Postgres 仓库，以及 `migrations/001_community.sql`。这版不建 `activity_summaries`、`events`。

网关在 `DATABASE_URL` 有值时调用 `OpenPostgres`（迁移文件名记在和 user 共用的 `schema_migrations` 里；有 `DATABASE_URL_UNPOOLED` 时迁移走 direct URL）。用户表要先迁好，社区表用外键指向 `users(id)`。没有数据库时用 `NewMemory()`。

## 账号合并

`user.mergeUsers` 先搬走 user 自己的行，再调用 `ServiceOptions.OnUserDataReassigned`。网关把这个回调接到 `ReassignUserData`：好友申请、团队成员、团队邀请里的用户引用改写到保留账号，冲突行删被合并的一侧；好友边删掉后按 `Pair` 重建，合并成自己和自己的边丢掉。

自己组装 `user.Service` 时如果没挂这个回调，不要同时打开可合并身份和社区写库。社区行会留在已经停用的用户 id 上。这两边的写入不在同一个 Postgres 事务里。
