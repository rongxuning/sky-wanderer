# 社区服务端 P1 Implementation Plan

> **For agentic workers:** REQUIRED SUB-SKILL: Use superpowers:subagent-driven-development (recommended) or superpowers:executing-plans to implement this plan task-by-task. Steps use checkbox (`- [ ]`) syntax for tracking.

**Goal:** 在 `codes/service/community` 落地好友申请与团队邀请码加入的可调用 `/v1/community/*` API，并修复 #266 后损坏的 Go import，使 `go build ./cmd/api` 恢复。

**Architecture:** 先对齐 `skywanderer/codes/service/...` import。`user.Service` 导出 `CurrentUser`。`community` 包自持 domain / Repository（memory+pg）/ Service / `Routes()`；`core/gateway` 挂载路由并注入当前用户。演示无内存仓；有 `DATABASE_URL` 时用 Postgres + `001_community.sql`。

**Tech Stack:** Go 1.22、标准 `net/http`、`pgx/v5`、现有 `skywanderer` module、Vercel 单入口 `cmd/api`。

**Spec:** [docs/superpowers/specs/2026-12-10-community-server-p1-design.md](../specs/2026-12-10-community-server-p1-design.md)  
**Product / server outline:** [docs/planning/2026-11-29-community-module.md](../../planning/2026-11-29-community-module.md)、[docs/planning/2026-12-10-community-server.md](../../planning/2026-12-10-community-server.md)

## Global Constraints

- 全部社区业务代码只放在 `codes/service/community/`；gateway 仅挂载与鉴权注入。
- 错误 JSON 形状与 user 一致：`{"error":{"code","message"}}`。
- 未登录沿用现有码 `not_authenticated`（不要另造 `unauthorized`）。
- P1 不含摘要、榜单、赛事、用户搜索、实时位置。
- 团队 `member_limit` 默认 `50`；邀请仅邀请码。
- 好友行规范化：`user_a < user_b`（字符串比较）。

## File map

| Path | Role |
| --- | --- |
| `cmd/api/main.go` | import → `codes/service/core/gateway` |
| `codes/service/core/**` | import → `codes/service/user`、`codes/service/core/sport`、`codes/service/community` |
| `codes/service/user/session_export.go`（或 `service.go`） | 导出 `CurrentUser` |
| `codes/service/community/domain.go` | 类型与错误 |
| `codes/service/community/repository.go` | Repository 接口 |
| `codes/service/community/memory.go` | 内存实现 |
| `codes/service/community/service.go` | 用例 |
| `codes/service/community/http.go` | `Routes` + handlers |
| `codes/service/community/migrate.go` + `migrations/001_community.sql` | PG 迁移 |
| `codes/service/community/pg.go` | PG 实现 |
| `codes/service/community/*_test.go` | 单测 |
| `codes/service/core/gateway/handler.go` / `server.go` | 挂载 community |
| `docs/architecture-backend.md` | 补 P1 路由表 |

---

### Task 1: Fix Go import paths after `codes/service` move

**Files:**
- Modify: `cmd/api/main.go`
- Modify: `codes/service/core/cmd/api/main.go`
- Modify: `codes/service/core/gateway/handler.go`
- Modify: `codes/service/core/gateway/handler_test.go`
- Modify: `codes/service/core/gateway/server.go`
- Modify: comments in `codes/service/user/doc.go`、`codes/service/core/README.md`、`codes/service/user/README.md`、`codes/service/analytics/README.md`（路径文案）

**Interfaces:**
- Consumes: none
- Produces: packages importable as `skywanderer/codes/service/user` and `skywanderer/codes/service/core/gateway`

- [ ] **Step 1: Rewrite imports**

Replace every `skywanderer/codes/user` → `skywanderer/codes/service/user`  
Replace every `skywanderer/codes/core/...` → `skywanderer/codes/service/core/...`

`cmd/api/main.go`:

```go
import (
	"fmt"
	"os"

	"skywanderer/codes/service/core/gateway"
)
```

- [ ] **Step 2: Verify build and user/core tests**

Run:

```bash
go build -o /tmp/sky-api ./cmd/api
go test ./codes/service/user/ ./codes/service/core/...
```

Expected: build succeeds; tests PASS（或与迁移前相同的绿）。

- [ ] **Step 3: Commit**

```bash
git add cmd/api/main.go codes/service/core codes/service/user/doc.go codes/service/user/README.md codes/service/core/README.md codes/service/analytics/README.md
git commit -m "fix(service): align Go imports with codes/service layout"
```

---

### Task 2: Export `user.Service.CurrentUser`

**Files:**
- Modify: `codes/service/user/service.go`（或新建 `session_public.go`）
- Test: `codes/service/user/service_test.go`（或小单测文件）

**Interfaces:**
- Consumes: existing unexported `sessionUser`
- Produces:

```go
func (s *Service) CurrentUser(ctx context.Context, sessionToken string) (User, error)
```

- [ ] **Step 1: Write failing test**

```go
func TestCurrentUserRequiresSession(t *testing.T) {
	svc := newTestService(t) // 复用现有测试 helper；若无则用 memory repo + NewService
	_, err := svc.CurrentUser(context.Background(), "")
	if err == nil {
		t.Fatal("expected error")
	}
	ae, ok := err.(*AuthError)
	if !ok || ae.Code != "not_authenticated" {
		t.Fatalf("got %#v", err)
	}
}
```

若仓库尚无 `newTestService`，在同文件用 `NewService` + `memory`/`file` 演示仓按现有 `service_test.go` 模式起一个最小服务。

- [ ] **Step 2: Run test — expect fail**

```bash
go test ./codes/service/user/ -run TestCurrentUserRequiresSession -v
```

Expected: FAIL `CurrentUser` undefined.

- [ ] **Step 3: Implement**

```go
func (s *Service) CurrentUser(ctx context.Context, sessionToken string) (User, error) {
	var out User
	err := s.repo.InTx(ctx, func(tx Repository) error {
		user, err := s.sessionUser(ctx, tx, sessionToken)
		if err != nil {
			return err
		}
		out = user
		return nil
	})
	return out, err
}
```

- [ ] **Step 4: Run test — expect pass**

```bash
go test ./codes/service/user/ -run TestCurrentUser -v
```

Expected: PASS.

- [ ] **Step 5: Commit**

```bash
git add codes/service/user/
git commit -m "feat(user): export CurrentUser for community gateway"
```

---

### Task 3: Community domain + friendship pair helper

**Files:**
- Create: `codes/service/community/domain.go`
- Create: `codes/service/community/domain_test.go`
- Keep: `codes/service/community/doc.go`、`README.md`

**Interfaces:**
- Produces:

```go
type Error struct{ Code, Message string }
func (e *Error) Error() string

func Pair(userID, otherID string) (a, b string) // a < b

type FriendRequest struct {
	ID, FromUserID, ToUserID, Status, CreatedAt string
	ResolvedAt *string
}
type Friendship struct{ UserA, UserB, CreatedAt string }
type Team struct {
	ID, Name, CreatedBy, CreatedAt, JoinMode string
	MemberLimit int
	AvatarURL   *string
}
type TeamMember struct{ TeamID, UserID, Role, JoinedAt string }
type TeamInvite struct {
	ID, TeamID, CreatedBy, CreatedAt string
	Code          string
	InvitedUserID *string
	ExpiresAt     *string
}
```

Status constants: `pending` / `accepted` / `rejected` / `cancelled`。  
Roles: `owner` / `admin` / `member`。

- [ ] **Step 1: Failing test for Pair**

```go
func TestPairOrdersIDs(t *testing.T) {
	a, b := Pair("m", "a")
	if a != "a" || b != "m" {
		t.Fatalf("%s %s", a, b)
	}
}
```

- [ ] **Step 2: Run — expect fail**

```bash
go test ./codes/service/community/ -run TestPairOrdersIDs -v
```

- [ ] **Step 3: Implement `domain.go`（含 `Pair`、错误类型与实体）**

```go
func Pair(left, right string) (string, string) {
	if left < right {
		return left, right
	}
	return right, left
}
```

错误构造：

```go
func errf(code, message string) error { return &Error{Code: code, Message: message} }
```

- [ ] **Step 4: Tests pass + commit**

```bash
go test ./codes/service/community/ -v
git add codes/service/community/
git commit -m "feat(community): domain types and friendship pair helper"
```

---

### Task 4: Repository interface + memory store (friends + teams)

**Files:**
- Create: `codes/service/community/repository.go`
- Create: `codes/service/community/memory.go`
- Create: `codes/service/community/memory_test.go`

**Interfaces:**
- Produces `Repository` with at least:

```go
type Repository interface {
	InTx(ctx context.Context, fn func(Repository) error) error

	InsertFriendRequest(ctx context.Context, req FriendRequest) error
	FindFriendRequest(ctx context.Context, id string) (*FriendRequest, error)
	FindPendingRequest(ctx context.Context, fromID, toID string) (*FriendRequest, error)
	ListFriendRequestsTo(ctx context.Context, userID string) ([]FriendRequest, error)
	ListFriendRequestsFrom(ctx context.Context, userID string) ([]FriendRequest, error)
	UpdateFriendRequest(ctx context.Context, req FriendRequest) error

	UpsertFriendship(ctx context.Context, row Friendship) error
	DeleteFriendship(ctx context.Context, userA, userB string) error
	ListFriendIDs(ctx context.Context, userID string) ([]string, error)
	AreFriends(ctx context.Context, userID, otherID string) (bool, error)

	InsertTeam(ctx context.Context, team Team) error
	FindTeam(ctx context.Context, id string) (*Team, error)
	InsertMember(ctx context.Context, m TeamMember) error
	DeleteMember(ctx context.Context, teamID, userID string) error
	ListMembers(ctx context.Context, teamID string) ([]TeamMember, error)
	ListTeamsForUser(ctx context.Context, userID string) ([]Team, error)
	FindMember(ctx context.Context, teamID, userID string) (*TeamMember, error)

	InsertInvite(ctx context.Context, inv TeamInvite) error
	FindInviteByCode(ctx context.Context, code string) (*TeamInvite, error)
}
```

- [ ] **Step 1: Test memory round-trip friendship**

```go
func TestMemoryFriendship(t *testing.T) {
	r := NewMemory()
	ctx := context.Background()
	a, b := Pair("u2", "u1")
	if err := r.UpsertFriendship(ctx, Friendship{UserA: a, UserB: b, CreatedAt: "t"}); err != nil {
		t.Fatal(err)
	}
	ok, err := r.AreFriends(ctx, "u1", "u2")
	if err != nil || !ok {
		t.Fatalf("ok=%v err=%v", ok, err)
	}
}
```

- [ ] **Step 2: Run — fail on missing types/funcs**

- [ ] **Step 3: Implement interface + `NewMemory()`**

用 mutex + slices/maps；`InTx` 可直接调 `fn(r)`（与 user memory 一样接受演示级隔离）。

- [ ] **Step 4: Pass + commit**

```bash
go test ./codes/service/community/ -v
git add codes/service/community/
git commit -m "feat(community): memory repository for friends and teams"
```

---

### Task 5: Service — friend request accept flow (TDD)

**Files:**
- Create: `codes/service/community/service.go`
- Create: `codes/service/community/service_friends_test.go`

**Interfaces:**
- Consumes: `Repository`, `Pair`, domain errors
- Produces:

```go
type Service struct{ repo Repository; now func() time.Time; newID func() string }

func NewService(repo Repository) *Service

func (s *Service) RequestFriend(ctx context.Context, fromID, toID string) (FriendRequest, error)
func (s *Service) AcceptFriend(ctx context.Context, actorID, requestID string) error
func (s *Service) RejectFriend(ctx context.Context, actorID, requestID string) error
func (s *Service) ListFriends(ctx context.Context, userID string) ([]string, error)
func (s *Service) ListRequests(ctx context.Context, userID, box string) ([]FriendRequest, error) // inbox|outbox
func (s *Service) RemoveFriend(ctx context.Context, userID, otherID string) error
```

Rules:
- `fromID == toID` → `invalid_user`（cannot friend yourself）
- 已是好友 → `already_friends`
- 已有 **pending**（同向或反向）→ `request_pending`；**不要**用全表 UNIQUE 挡住历史行
- 拒绝/取消/解除好友后再次申请：插入**新的** pending 行（部分唯一索引 `WHERE status = 'pending'`）
- Accept：仅 `to_user_id == actorID` 且 status pending；写 friendship；该行 status `accepted`
- Reject：仅收件人；status `rejected`

- [ ] **Step 1: Failing test**

```go
func TestAcceptFriendCreatesFriendship(t *testing.T) {
	svc := NewService(NewMemory())
	ctx := context.Background()
	req, err := svc.RequestFriend(ctx, "alice", "bob")
	if err != nil {
		t.Fatal(err)
	}
	if err := svc.AcceptFriend(ctx, "bob", req.ID); err != nil {
		t.Fatal(err)
	}
	ids, err := svc.ListFriends(ctx, "alice")
	if err != nil || len(ids) != 1 || ids[0] != "bob" {
		t.Fatalf("%v %v", ids, err)
	}
}
```

- [ ] **Step 2: Run — fail**

- [ ] **Step 3: Implement service methods**

`now` 默认 `time.Now`；时间格式与 user 一致时可用 `user.FormatTime` **仅当**不造成 community→循环依赖。优先在 community 内用 `time.RFC3339` Nano 或复制一小段 format，**不要** community import user。

- [ ] **Step 4: Pass + commit**

```bash
go test ./codes/service/community/ -v
git add codes/service/community/
git commit -m "feat(community): friend request and accept service"
```

---

### Task 6: Service — create team + join by invite code (TDD)

**Files:**
- Modify: `codes/service/community/service.go`
- Create: `codes/service/community/service_teams_test.go`

**Interfaces:**
- Produces:

```go
func (s *Service) CreateTeam(ctx context.Context, ownerID, name string) (Team, TeamInvite, error)
func (s *Service) JoinTeamByCode(ctx context.Context, userID, code string) (Team, error)
func (s *Service) ListMyTeams(ctx context.Context, userID string) ([]Team, error)
func (s *Service) ListTeamMembers(ctx context.Context, actorID, teamID string) ([]TeamMember, error)
func (s *Service) LeaveTeam(ctx context.Context, userID, teamID string) error
```

Rules:
- Create：trim name；空 → `invalid_name`；插入 team（owner）、member role `owner`、invite 随机 code（8+ URL-safe）
- Join：code 无效 → `invalid_invite`；已满 → `team_full`；已是成员 → 幂等返回 team
- ListMembers：非成员 → `not_member`
- Leave：owner 不可直接 leave（→ `forbidden`，P1 不做转让/解散也可在 Create 后另加 `DissolveTeam` owner-only；**本 Task 实现 `DissolveTeam`** 以免死锁）

```go
func (s *Service) DissolveTeam(ctx context.Context, actorID, teamID string) error
```

Dissolve：仅 owner；删 members/invites/team（memory 级联手动删）。

- [ ] **Step 1: Failing test join**

```go
func TestJoinTeamByCode(t *testing.T) {
	svc := NewService(NewMemory())
	ctx := context.Background()
	team, inv, err := svc.CreateTeam(ctx, "owner", "湖滨跑团")
	if err != nil {
		t.Fatal(err)
	}
	joined, err := svc.JoinTeamByCode(ctx, "runner", inv.Code)
	if err != nil || joined.ID != team.ID {
		t.Fatalf("%v %v", joined, err)
	}
	members, err := svc.ListTeamMembers(ctx, "runner", team.ID)
	if err != nil || len(members) != 2 {
		t.Fatalf("%v %v", members, err)
	}
}
```

- [ ] **Step 2–4: Implement, pass, commit**

```bash
go test ./codes/service/community/ -v
git add codes/service/community/
git commit -m "feat(community): team create and invite-code join"
```

---

### Task 7: HTTP `Routes` + handlers

**Files:**
- Create: `codes/service/community/http.go`
- Create: `codes/service/community/http_test.go`

**Interfaces:**
- Consumes: `*Service`
- Produces:

```go
type Route struct {
	Method  string
	Pattern string
	Handler http.Handler
}

type HTTPDeps struct {
	Service *Service
	// UserID extracts the authenticated user id; gateway closes over CurrentUser.
	UserID func(*http.Request) (string, error)
}

func Routes(deps HTTPDeps) []Route
```

P1 paths（与规划一致，可先实现这一组）：

| Method | Pattern |
| --- | --- |
| GET | `/v1/community/friends` |
| POST | `/v1/community/friends/requests` body `{"toUserId"}` |
| GET | `/v1/community/friends/requests?box=inbox\|outbox` |
| POST | `/v1/community/friends/requests/{id}/accept` |
| POST | `/v1/community/friends/requests/{id}/reject` |
| DELETE | `/v1/community/friends/{userId}` |
| GET | `/v1/community/teams` |
| POST | `/v1/community/teams` body `{"name"}` |
| GET | `/v1/community/teams/{id}` |
| POST | `/v1/community/teams/join` body `{"code"}` |
| POST | `/v1/community/teams/{id}/leave` |
| POST | `/v1/community/teams/{id}/dissolve` |

Handler 模式：先 `userID, err := deps.UserID(r)`；再调 Service；错误若 `*community.Error` 或可映射，写 JSON。路径参数用 `strings.Cut` / 前缀匹配（与 gateway 现有 style 一致，不必引入第三方 router）。

- [ ] **Step 1: Failing HTTP test**

```go
func TestFriendsRouteUnauthorized(t *testing.T) {
	svc := NewService(NewMemory())
	routes := Routes(HTTPDeps{Service: svc, UserID: func(*http.Request) (string, error) {
		return "", &Error{Code: "not_authenticated", Message: "session is missing or expired"}
	}})
	var friends http.Handler
	for _, rt := range routes {
		if rt.Pattern == "/v1/community/friends" && rt.Method == http.MethodGet {
			friends = rt.Handler
		}
	}
	if friends == nil {
		t.Fatal("missing route")
	}
	rec := httptest.NewRecorder()
	friends.ServeHTTP(rec, httptest.NewRequest(http.MethodGet, "/v1/community/friends", nil))
	if rec.Code != http.StatusUnauthorized {
		t.Fatalf("status %d body %s", rec.Code, rec.Body.String())
	}
}
```

实现时统一：`writeError` 对 `not_authenticated` → 401，其它业务 400，`team_not_found` → 404，`forbidden` → 403。

- [ ] **Step 2–4: Implement handlers, pass, commit**

```bash
go test ./codes/service/community/ -v
git add codes/service/community/
git commit -m "feat(community): HTTP routes for friends and teams"
```

---

### Task 8: Mount in gateway + wire server

**Files:**
- Modify: `codes/service/core/gateway/handler.go`
- Modify: `codes/service/core/gateway/server.go`
- Modify: `codes/service/core/gateway/handler_test.go`

**Interfaces:**
- Consumes: `community.Routes`, `user.Service.CurrentUser`
- Produces: live `/v1/community/*` on same server

- [ ] **Step 1: Extend `NewHandler` / `ListenAndServe`**

在 `ListenAndServe` 构造 `community.NewService(community.NewMemory())`（无 DB 时）；有 DB 时后续 Task 9 换 pg。

`dispatch` 开头（sport 循环旁）增加 community 路由匹配。对 community 路由：

```go
token := bearer(r)
user, err := auth.CurrentUser(r.Context(), token)
// pass user.ID into handler via context OR wrap UserID closure when building Routes once per request
```

推荐：匹配到 community 路由时，用闭包：

```go
deps := community.HTTPDeps{
	Service: communitySvc,
	UserID: func(req *http.Request) (string, error) {
		token := bearer(req)
		if token == "" {
			return "", &user.AuthError{Code: "not_authenticated", Message: "session is missing or expired"}
		}
		u, err := auth.CurrentUser(req.Context(), token)
		if err != nil {
			return "", err
		}
		return u.ID, nil
	},
}
```

把 `communitySvc` 存进 `Handler` 结构体（今日 `NewHandler` 若是函数式，改为小型 struct，或给 `dispatch` 增加参数）。**最小改动：** `NewHandler(auth, ready, communitySvc)`。

community 的 `*Error` 与 `*user.AuthError` 在 gateway 顶层分别映射 status（可抽 `statusForCommunity`）。

- [ ] **Step 2: Integration-style test in `handler_test.go`**

登录拿 token → POST `/v1/community/teams` `{"name":"t"}` → GET `/v1/community/teams` 非空。复用现有测试里注册/登录辅助函数。

- [ ] **Step 3: Run**

```bash
go test ./codes/service/core/gateway/ -v
go test ./codes/service/...
go build -o /tmp/sky-api ./cmd/api
```

Expected: PASS + build OK.

- [ ] **Step 4: Commit**

```bash
git add codes/service/core/gateway/
git commit -m "feat(gateway): mount community friends and teams routes"
```

---

### Task 9: Postgres migration + pg repository

**Files:**
- Create: `codes/service/community/migrations/001_community.sql`
- Create: `codes/service/community/migrate.go`
- Create: `codes/service/community/pg.go`
- Modify: `codes/service/core/gateway/server.go`（有 `DATABASE_URL` 时 `community.OpenPostgres`）

**SQL：** 使用规划文中 P1 表：`friendships`、`friend_requests`（**部分唯一索引** pending）、`teams`、`team_members`、`team_invites`（**不要**建 `activity_summaries` / `events`）。

另实现 `community.ReassignUserData(from, to)`（规则见服务端规划 §5.5），并在 Task 8/9 接线：`user.mergeUsers` 经可注入 hook 调用（P1 至少 memory+pg 单测覆盖 friendships 重算、自环申请删除、team_members 冲突时保留更强角色）。未接线前文档标明生产勿开。

迁移：embed `migrations/*.sql`，**采用共用 `schema_migrations`**，文件名 `001_community.sql` 与 user 的 `001_auth.sql` 不冲突。

- [ ] **Step 1: Add SQL file + migrate helper mirroring `user/migrate.go`**

- [ ] **Step 2: Implement `OpenPostgres` returning `Repository`**

- [ ] **Step 3: Wire server.go**

```go
var communityRepo community.Repository = community.NewMemory()
if cfg.DatabaseURL != "" {
	communityRepo, communityClose, err = community.OpenPostgres(ctx, cfg.DatabaseURL, cfg.DatabaseURLUnpooled)
	// defer close
}
communitySvc := community.NewService(communityRepo)
```

- [ ] **Step 4: `go test ./codes/service/community/` — memory 仍绿；无 Neon 时跳过 PG 集成测**

```bash
go test ./codes/service/...
git add codes/service/community/ codes/service/core/gateway/server.go
git commit -m "feat(community): postgres schema and repository for P1"
```

---

### Task 10: Docs ship checklist

**Files:**
- Modify: `docs/architecture-backend.md`（列出已实现的 `/v1/community/*`）
- Modify: `codes/service/community/README.md`（状态改为 P1 已实现要点）
- Modify: `docs/planning/2026-12-10-community-server.md`（P1 状态勾选说明）

- [ ] **Step 1: Document routes actually shipped**

- [ ] **Step 2: Commit**

```bash
git add docs/ codes/service/community/README.md
git commit -m "docs: record community P1 API surface"
```

---

## Self-review (plan vs spec)

| Spec requirement | Task |
| --- | --- |
| Fix import paths | Task 1 |
| `CurrentUser` export | Task 2 |
| Domain + Pair | Task 3 |
| Memory repo | Task 4 |
| Friend accept flow | Task 5 |
| Team invite code | Task 6 |
| HTTP Routes | Task 7 |
| Gateway mount | Task 8 |
| PG migration | Task 9 |
| Docs | Task 10 |
| No P2 summaries / events | 全局约束 + 无对应 Task |
| Code only under `community/` | File map |

Placeholder scan: none intentional.  
Type names: `FriendRequest`, `Team`, `TeamInvite`, `HTTPDeps`, `Routes` consistent across tasks.

## Out of scope (next plan)

P2 `activity_summaries` + leaderboard + friend summary；P3 events；P4 live sync；iOS 社区 Tab。
