# 社区服务端 P1 设计（可落地范围）

> 日期：2026-12-10（Asia/Shanghai）  
> 依据：[社区服务端规划](../../planning/2026-12-10-community-server.md)、[产品规划](../../planning/2026-11-29-community-module.md)

## 范围

**本设计只覆盖 P1：** 好友申请/列表、团队创建/邀请码加入/成员与角色、网关挂载、演示内存仓 + Postgres 迁移。

**不做：** 摘要/榜单（P2）、赛事（P3）、实时组队（P4）、用户搜索策略定稿、iOS 社区 Tab。

## 前置：import 路径

#266 把后端收到 `codes/service/`，但 Go import 仍指向 `skywanderer/codes/user` / `codes/core`，`go build ./cmd/api` 已失败。P1 开工前必须改为：

- `skywanderer/codes/service/user`
- `skywanderer/codes/service/core/...`
- 新建包 `skywanderer/codes/service/community`

## 方案选择

| 方案 | 做法 | 取舍 |
| --- | --- | --- |
| **A（采用）** | `community` 自包含 Service + Repository；导出 `Routes(deps)`；gateway 在鉴权后把 `userID` 交给 handler；演示用 memory，生产用 PG | 与 `user` / `sport.Routes()` 一致，可单测 |
| B | 业务写在 gateway/handler.go | 网关膨胀，难测 |
| C | community 独立 HTTP 进程 | 违背单 PORT / 单 Vercel 入口 |

**鉴权：** 在 `user.Service` 增加导出方法 `CurrentUser(ctx, sessionToken) (User, error)`（包装现有 `sessionUser`）。gateway 解析 Bearer → `CurrentUser` → 调 community。community **不**直接读 sessions 表。

**存储：** Repository 接口 + `memory`（单测与 `AUTH_DEMO` 无库）+ `pg`（有 `DATABASE_URL`）。迁移文件在 `codes/service/community/migrations/`，由 community 在 OpenPostgres 时执行（或 gateway 启动时依次跑 user 与 community 迁移；实现时跟 user 的 `migrateSQL` 同模式）。

**邀请：** P1 仅 `join_mode=invite` + 团队级邀请码（`team_invites.code`）；不做公开搜索团队。

**好友键：** `friendships` 存规范化对 `(user_a < user_b)`。  
**好友申请：** 仅对 `status = 'pending'` 做 `(from, to)` 部分唯一索引；拒绝/取消/删好友后可再申请。  
**账号合并：** P1 必须提供 `community.ReassignUserData` 并挂到 `user.mergeUsers`（friendships 需按 Pair 重建，禁止直接改一边 id）。  
**解散团队：** P3 `events.team_id` 用 `ON DELETE CASCADE`（P1 无 events 表亦可先在规划钉死）。

## 成功标准

1. `go test ./codes/service/...` 与 `go build ./cmd/api` 通过。  
2. 演示模式下可：A 申请→B 同意→双方出现在好友列表；创建团队→邀请码加入→成员列表可见角色。  
3. 无 Bearer 返回与现网一致的 `not_authenticated`（或规划中的 unauthorized，**实现时与 gateway 现有码对齐：沿用 `not_authenticated`**）。  
4. 业务代码仅出现在 `codes/service/community/`（gateway 只挂载与注入）。

## 非目标再确认

动态流、GPS、赛事、推送、Watch、Android 均不在本设计。
