# community

好友、团队、训练摘要榜单与赛事的服务端域。实现都放在本目录；HTTP 由 `codes/service/core` 网关挂载。

产品规划：[docs/planning/2026-11-29-community-module.md](../../../docs/planning/2026-11-29-community-module.md)  
服务端规划：[docs/planning/2026-12-10-community-server.md](../../../docs/planning/2026-12-10-community-server.md)

## 边界

- 账号与会话：`codes/service/user`（Bearer → userID）。
- 完整运动轨迹：以后的 `codes/service/core/sport`。脱敏 `activity_summaries` 放到 P2，这一版不存。
- 不单独监听端口，不另起登录。

## 状态（P1 已交付）

- **已实现：** 好友申请/列表/解除、团队创建/列表/详情、创建时生成邀请码、`POST …/teams/join` 凭码加入、退出与 owner 解散；`Routes()` 由 `codes/service/core/gateway` 挂载到同一 `PORT`。
- **仓库：** `NewMemory()` 或 `OpenPostgres`（`migrations/001_community.sql`）。不建 `activity_summaries`、`events`、`community_privacy`。
- **鉴权：** 网关 `Bearer` → `user.CurrentUser`。空 token 或 `not_authenticated` 为 401；其它 CurrentUser 错误记日志并返回 500。
- **未做（留在规划 P2+）：** `GET …/users/search`、单独 `POST …/teams/{id}/invites`、`DELETE …/members/{userId}`、摘要/榜单/赛事 HTTP。

### P1 HTTP（`/v1/community`）

| 方法 | 路径 |
| --- | --- |
| GET | `/friends` |
| POST | `/friends/requests` |
| GET | `/friends/requests?box=inbox\|outbox` |
| POST | `/friends/requests/{id}/accept` |
| POST | `/friends/requests/{id}/reject` |
| DELETE | `/friends/{userId}` |
| GET | `/teams` |
| POST | `/teams` |
| GET | `/teams/{id}` |
| POST | `/teams/join` |
| POST | `/teams/{id}/leave` |
| POST | `/teams/{id}/dissolve` |

存储：`DATABASE_URL` 有值 → `OpenPostgres`（迁移记在共用 `schema_migrations`；`DATABASE_URL_UNPOOLED` 用于迁移 direct 连接）。否则 `NewMemory()`。须先迁 user 表（外键 `users(id)`）。

## 账号合并

`user.mergeUsers` 先搬走 user 自己的行，再调用 `ServiceOptions.OnUserDataReassigned`。网关把这个回调接到 `ReassignUserData`：好友申请、团队成员、团队邀请和 `teams.created_by` 改写到保留账号。同一团队两边都在时，保留账号留下更强角色（owner、admin、member）并删掉被合并的成员行。好友边删掉后按 `Pair` 重建，合并成自己和自己的边丢掉。

自己组装 `user.Service` 时如果没挂这个回调，不要同时打开可合并身份和社区写库。社区行会留在已经停用的用户 id 上。

Postgres 上，user 的 `InTx` 把已经开始的事务放进 context。`ReassignUserData` 读到它就在这条事务里改社区表，自己不再 Begin 或 Commit。后面的用户更新失败时，两边一起回滚。context 里没有事务时（单独调用、测试）仍由社区自己开一个事务并提交。

内存仓库包在 user 内存 `InTx` 里时，失败会撤回这次社区改写。没有包在那个事务里的内存调用仍然立刻生效。网关两边用同一种存储。不要一边内存、一边 Postgres。
