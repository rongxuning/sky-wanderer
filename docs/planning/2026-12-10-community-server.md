# 社区服务端规划

> 状态：规划稿。配合 [2026-11-29-community-module.md](2026-11-29-community-module.md)。  
> 日期：2026-12-10（Asia/Shanghai）

## 1. 目标

为社区模块（好友、团队、摘要统计、榜单、赛事）提供 Go 服务端能力：持久化关系数据、鉴权后的 CRUD、脱敏汇总查询。

**实现目录（约定）：** 全部社区服务端代码放在 `codes/service/community/`，不在该目录外散落业务逻辑。网关只负责挂载路由与会话校验入口。

## 2. 目录与职责

后端已收进 `codes/service/`（见 #266）。社区与现有包并列：

```
codes/service/
├── analytics/     # AI / 分析占位
├── community/     # 本模块：好友、团队、摘要、赛事
├── core/          # HTTP 网关；挂载 user + community（+ 以后 sport）
├── user/          # 账号、会话、资料
└── env.sample
```

| 包 | 职责 |
| --- | --- |
| `codes/service/community` | 领域模型、仓库、服务、SQL 迁移、HTTP handler（或 `Routes()` 供网关挂载） |
| `codes/service/core/gateway` | 把 `community.Routes()`（或等价注册）挂到同一 `http.Handler`；解析 `Authorization: Bearer` 后把 `userID` 交给 community |
| `codes/service/user` | 会话校验、用户资料（昵称/头像）；community **不复制**登录逻辑 |
| `codes/service/core/sport` | 未来训练云同步；P2 榜单优先读脱敏汇总表，不直接依赖完整轨迹 API |

Go import 路径与目录一致，例如：`skywanderer/codes/service/community`（需与同次目录整理后的 `user` / `core` import 对齐）。

建议包内文件（实现时再拆，本规划不强制一次建齐）：

```
codes/service/community/
├── README.md
├── doc.go
├── domain.go          # Friendship, Team, Member, Event, Summary…
├── service.go         # 用例
├── repository.go      # 接口
├── pg.go / memory.go  # Postgres + 演示内存/文件
├── http.go            # Routes() + handlers
├── migrate.go
└── migrations/
    └── 001_community.sql
```

## 3. 与产品分期的对应

| 产品阶段 | 服务端交付 |
| --- | --- |
| **P0** | 仅目录与文档；可不挂路由 |
| **P1** | 好友申请/列表、团队 CRUD、成员邀请与角色；需登录 |
| **P2** | 好友训练摘要、团队跑量榜 / 训练时间榜（脱敏汇总） |
| **P3** | 赛事日程 CRUD 与可见性 |
| **P4** | 真组队实时通道（可另包或本包 `live` 子域；本规划只留接口边界） |

## 4. 鉴权与错误

- 写操作与读他人摘要：**必须**有效会话。网关用现有 user 会话（Bearer token → `userID`）。
- 未登录：`401`，`{"error":{"code":"unauthorized","message":"..."}}`。
- 业务错误与 user 一致：`{"error":{"code","message"}}`。
- 建议错误码：`not_friend`、`already_friends`、`request_pending`、`team_not_found`、`not_member`、`forbidden`、`invalid_invite`、`team_full`、`privacy_blocked`。

## 5. 数据模型（Postgres）

用户主键沿用 `users.id`（text）。community 表用外键引用，**不**在 community 存密码或身份。

### 5.1 好友

```sql
-- friendships：已建立的双向好友（存一对一行，user_a < user_b 规范化）
CREATE TABLE friendships (
  user_a text NOT NULL REFERENCES users (id),
  user_b text NOT NULL REFERENCES users (id),
  created_at timestamptz NOT NULL,
  PRIMARY KEY (user_a, user_b),
  CHECK (user_a < user_b)
);

-- friend_requests：单向申请（可有多条历史；同一对用户最多一条 pending）
CREATE TABLE friend_requests (
  id text PRIMARY KEY,
  from_user_id text NOT NULL REFERENCES users (id),
  to_user_id text NOT NULL REFERENCES users (id),
  status text NOT NULL CHECK (status IN ('pending', 'accepted', 'rejected', 'cancelled')),
  created_at timestamptz NOT NULL,
  resolved_at timestamptz
);

-- 仅约束「进行中」的申请，拒绝/取消/接受后可以再次发起
CREATE UNIQUE INDEX friend_requests_pending_pair_idx
  ON friend_requests (from_user_id, to_user_id)
  WHERE status = 'pending';
```

申请规则：

- 已是好友 → `already_friends`。
- 任一方已有对该方向或反向的 `pending` → `request_pending`（不插第二行）。
- 解除好友后、或对方曾拒绝/取消：允许新插一条 `pending`（旧行保留作历史）。
- 实现可用「复用最近一条非 pending 行并改回 pending」或「始终新插一行」；推荐**始终新插**，靠部分唯一索引防双 pending。

可选：`friend_notes (owner_user_id, friend_user_id, note)` 仅本端备注。

### 5.2 团队

```sql
CREATE TABLE teams (
  id text PRIMARY KEY,
  name text NOT NULL,
  avatar_url text,
  created_by text NOT NULL REFERENCES users (id),
  created_at timestamptz NOT NULL,
  member_limit integer NOT NULL DEFAULT 50,
  join_mode text NOT NULL DEFAULT 'invite' CHECK (join_mode IN ('invite', 'code'))
);

CREATE TABLE team_members (
  team_id text NOT NULL REFERENCES teams (id) ON DELETE CASCADE,
  user_id text NOT NULL REFERENCES users (id),
  role text NOT NULL CHECK (role IN ('owner', 'admin', 'member')),
  joined_at timestamptz NOT NULL,
  PRIMARY KEY (team_id, user_id)
);

CREATE TABLE team_invites (
  id text PRIMARY KEY,
  team_id text NOT NULL REFERENCES teams (id) ON DELETE CASCADE,
  code text UNIQUE,                 -- 邀请码；可空若仅定向邀请
  invited_user_id text REFERENCES users (id),
  created_by text NOT NULL REFERENCES users (id),
  expires_at timestamptz,
  created_at timestamptz NOT NULL
);
```

### 5.3 训练摘要（P2）

不存完整 GPS。由客户端上报或未来 sport 同步写入：

```sql
CREATE TABLE activity_summaries (
  id text PRIMARY KEY,
  user_id text NOT NULL REFERENCES users (id),
  sport_family text NOT NULL,       -- e.g. run / hike / other
  started_at timestamptz NOT NULL,
  training_duration_seconds integer NOT NULL,
  distance_meters double precision NOT NULL DEFAULT 0,
  score integer,                    -- 可选；与客户端口径一致时可服务端重算
  source text NOT NULL DEFAULT 'client', -- client | sport
  created_at timestamptz NOT NULL
);

CREATE INDEX activity_summaries_user_started_idx
  ON activity_summaries (user_id, started_at DESC);
```

榜单与好友主页对窗口内行聚合；**禁止**为社区 API 下发轨迹点。

### 5.4 赛事（P3）

```sql
CREATE TABLE events (
  id text PRIMARY KEY,
  title text NOT NULL,
  starts_at timestamptz NOT NULL,
  place text,
  created_by text NOT NULL REFERENCES users (id),
  visibility text NOT NULL CHECK (visibility IN ('friends', 'team')),
  team_id text REFERENCES teams (id) ON DELETE CASCADE,
  created_at timestamptz NOT NULL
);
```

解散团队 = `DELETE FROM teams`。`team_members` / `team_invites` / 该团队 `events` 均 `ON DELETE CASCADE`，避免赛事行挡住解散。

### 5.5 账号合并与社区行

`user.ReassignUserData` 今天只搬 identities / sessions / owned_records。社区上线后，账号合并必须在同一事务内调用 **`community.ReassignUserData(fromUserID, toUserID)`**（由 `mergeUsers` 注入或 gateway 组装的 hook），规则：

1. `friend_requests`：把 `from` / `to` 列上的 loser 改写成 survivor。改写后若 `from_user_id = to_user_id`（两人之间原有 pending/历史申请），**删除**该行，勿留下自环申请。同向 pending 冲突时删 loser 侧、保留 survivor 侧。
2. `team_members`：把 loser 改写成 survivor。同一 `team_id` 两边都在时：在 survivor 行上保留**更强角色**（`owner` > `admin` > `member`），再删 loser 行，避免合并后团队无 owner 导致 leave/dissolve 死锁。
3. `team_invites` / `teams.created_by` /（P2+）`activity_summaries` / `events`：把相关 user 列改写成 survivor；冲突行删 loser 侧。
4. `friendships`：不能直接改一边 id。对每条含 `from` 的边：删旧行；若 `to` 与另一端不是同一人，按 `Pair(to, other)` 再 upsert；若合并后自环则丢弃。
5. 合并完成前社区查询只认未 `retired` 的 `users.id`（与 `CurrentUser` / `activeUser` 一致）。

P1 实现计划须包含该 hook；未挂 hook 前不要在生产打开可合并身份 + 社区写库。实现落地见 PR #270。

### 5.6 隐私

可放 `user` 的 `owned_records`，或 community 小表：

```sql
CREATE TABLE community_privacy (
  user_id text PRIMARY KEY REFERENCES users (id),
  share_training_with_friends boolean NOT NULL DEFAULT true,
  contribute_to_team_boards boolean NOT NULL DEFAULT true
);
```

关闭后：好友主页与榜单对该用户返回空摘要 / 不入榜，并带 `privacy_blocked` 或等价空态字段。合并账号时本表同样走 `ReassignUserData`（冲突则保留 master 行）。

## 6. HTTP API（草案）

前缀：`/v1/community`。均需 Bearer，除另行说明。

### 6.1 好友（P1）

| 方法 | 路径 | 说明 |
| --- | --- | --- |
| `GET` | `/v1/community/friends` | 好友列表（含可选近期副文案字段，P2 再填） |
| `POST` | `/v1/community/friends/requests` | 发起申请 `{toUserId}` 或搜索结果 id |
| `GET` | `/v1/community/friends/requests` | 发出 / 收到（query `box=inbox\|outbox`） |
| `POST` | `/v1/community/friends/requests/{id}/accept` | 同意 → 写 `friendships` |
| `POST` | `/v1/community/friends/requests/{id}/reject` | 忽略 |
| `DELETE` | `/v1/community/friends/{userId}` | 解除好友 |
| `GET` | `/v1/community/users/search` | 按昵称/手机号策略搜索（隐私与限流另定） |

### 6.2 团队（P1）

| 方法 | 路径 | 说明 |
| --- | --- | --- |
| `GET` | `/v1/community/teams` | 我加入的团队 |
| `POST` | `/v1/community/teams` | 创建 `{name}`；创建者为 owner |
| `GET` | `/v1/community/teams/{id}` | 团队详情 + 成员摘要 |
| `POST` | `/v1/community/teams/{id}/invites` | 生成邀请码或定向邀请 |
| `POST` | `/v1/community/teams/join` | `{code}` 或 `{inviteId}` |
| `POST` | `/v1/community/teams/{id}/leave` | 退出（owner 需先转让或解散） |
| `DELETE` | `/v1/community/teams/{id}/members/{userId}` | admin/owner 移除 |
| `POST` | `/v1/community/teams/{id}/dissolve` | owner 解散 |

### 6.3 摘要与榜单（P2）

| 方法 | 路径 | 说明 |
| --- | --- | --- |
| `GET` | `/v1/community/friends/{userId}/summary?window=7d\|30d` | 跑量、训练时间、评分、次数 |
| `GET` | `/v1/community/teams/{id}/leaderboard?metric=distance\|duration&window=7d\|30d` | 成员榜 |
| `POST` | `/v1/community/activity-summaries` | 客户端上报脱敏摘要（幂等键另定） |

指标口径与客户端 `RecordStats` / 分析页一致，写进 community README，避免双分。

### 6.4 赛事（P3）

| 方法 | 路径 | 说明 |
| --- | --- | --- |
| `GET` | `/v1/community/friends/{userId}/events` | 可见赛事 |
| `POST` | `/v1/community/events` | 自建备忘 |
| `DELETE` | `/v1/community/events/{id}` | 创建者删除 |

## 7. 网关挂载

仿照 `sport.Routes()`：

1. `community` 导出 `Routes(deps) []Route` 或 `Register(mux, deps)`。
2. `core/gateway` 在构造 handler 时注入：已鉴权的 `userID` 解析函数、community repository、clock。
3. community **不**再开独立进程或端口；仍由根 `cmd/api` / `codes/service/core` 监听 `PORT`。

演示模式：无 `DATABASE_URL` 时 community 可用内存仓库（与 user file store 并列），便于本地联调。

## 8. 非目标（服务端）

- 动态广场、点赞评论。
- 完整轨迹存储与回放（属 sport）。
- 赛事支付与官方运营后台。
- P4 实时位置的具体协议选型（WebSocket / 第三方）——另开设计。

## 9. 实现顺序建议

**P1 可执行计划（逐步 checkbox + 测试命令）：**  
[docs/superpowers/plans/2026-12-10-community-server-p1.md](../superpowers/plans/2026-12-10-community-server-p1.md)  
**P1 设计锁定：** [docs/superpowers/specs/2026-12-10-community-server-p1-design.md](../superpowers/specs/2026-12-10-community-server-p1-design.md)

概要顺序：

1. 修复 `codes/service` import 路径，恢复 `go build ./cmd/api`。  
2. 导出 `user.CurrentUser`；建 community domain / memory / service（好友 + 团队邀请码）。  
3. `Routes()` + gateway 挂载。  
4. `001_community.sql` + pg 仓库。  
5. P2 起另开计划：`activity_summaries`、榜单、赛事。

## 10. 验收（规划层）

- 约定实现只落在 `codes/service/community`。  
- P1 表与 API 清单足够开工；P2 明确「只汇总、不下发 GPS」。  
- 鉴权边界挂在现有 user 会话上，不新建登录体系。
