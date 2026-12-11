package community

import (
	"context"
	"fmt"
	"os"
	"testing"
	"time"

	"skywanderer/codes/service/core/dbtx"
	"skywanderer/codes/service/user"
)

func TestPostgresReassignUserData(t *testing.T) {
	rawURL := os.Getenv("DATABASE_URL")
	if rawURL == "" {
		t.Skip("DATABASE_URL not set")
	}
	ctx := context.Background()
	migrateURL := os.Getenv("DATABASE_URL_UNPOOLED")
	userRepo, userClose, err := user.OpenPostgres(ctx, rawURL, migrateURL)
	if err != nil {
		t.Fatal(err)
	}
	t.Cleanup(userClose)

	repo, closeRepo, err := OpenPostgres(ctx, rawURL, migrateURL)
	if err != nil {
		t.Fatal(err)
	}
	t.Cleanup(closeRepo)

	ids := reassignFixture(fmt.Sprintf("reassign-%d", time.Now().UnixNano()))
	t.Cleanup(func() {
		if err := deleteReassignFixture(ctx, rawURL, ids); err != nil {
			t.Errorf("cleanup: %v", err)
		}
	})
	if err := deleteReassignFixture(ctx, rawURL, ids); err != nil {
		t.Fatal(err)
	}
	created := "2026-01-01T00:00:00.000Z"
	uidBase := time.Now().UnixNano() % 100_000_000
	for i, id := range []string{ids.from, ids.to, ids.other, ids.shared} {
		if err := userRepo.InsertUser(ctx, user.User{
			ID:                id,
			UID:               fmt.Sprintf("%010d", uidBase+int64(i)+1),
			CreatedAt:         created,
			DisplayName:       id,
			MergedFromUserIDs: []string{},
		}); err != nil {
			t.Fatal(err)
		}
	}
	assertReassignUserData(t, ctx, repo, ids)
}

func TestPostgresReassignRollsBackWithCallerTx(t *testing.T) {
	rawURL := os.Getenv("DATABASE_URL")
	if rawURL == "" {
		t.Skip("DATABASE_URL not set")
	}
	ctx := context.Background()
	migrateURL := os.Getenv("DATABASE_URL_UNPOOLED")
	_, userClose, err := user.OpenPostgres(ctx, rawURL, migrateURL)
	if err != nil {
		t.Fatal(err)
	}
	t.Cleanup(userClose)
	repo, closeRepo, err := OpenPostgres(ctx, rawURL, migrateURL)
	if err != nil {
		t.Fatal(err)
	}
	t.Cleanup(closeRepo)

	pool, err := newPool(ctx, rawURL)
	if err != nil {
		t.Fatal(err)
	}
	t.Cleanup(pool.Close)

	suffix := fmt.Sprintf("%d", time.Now().UnixNano())
	from := "tx-from-" + suffix
	to := "tx-to-" + suffix
	other := "tx-other-" + suffix
	tx, err := pool.Begin(ctx)
	if err != nil {
		t.Fatal(err)
	}
	defer func() { _ = tx.Rollback(ctx) }()

	// Users and the original edge stay uncommitted on this transaction.
	// A second connection cannot see them, so a nested commit fails the
	// friendship foreign key instead of surviving this rollback.
	created := time.Date(2026, 1, 1, 0, 0, 0, 0, time.UTC)
	for _, id := range []string{from, to, other} {
		if _, err := tx.Exec(ctx, `INSERT INTO users (id, created_at, display_name) VALUES ($1, $2, $1)`, id, created); err != nil {
			t.Fatal(err)
		}
	}
	left, right := Pair(from, other)
	if _, err := tx.Exec(ctx, `INSERT INTO friendships (user_a, user_b, created_at) VALUES ($1, $2, $3)`, left, right, created); err != nil {
		t.Fatal(err)
	}

	if err := ReassignUserData(dbtx.WithTx(ctx, tx), repo, from, to); err != nil {
		t.Fatal(err)
	}
	movedA, movedB := Pair(to, other)
	var moved int
	if err := tx.QueryRow(ctx, `SELECT count(*) FROM friendships WHERE user_a = $1 AND user_b = $2`, movedA, movedB).Scan(&moved); err != nil {
		t.Fatal(err)
	}
	if moved != 1 {
		t.Fatalf("rewritten friendship on caller tx = %d", moved)
	}
	var stillFrom int
	if err := tx.QueryRow(ctx, `SELECT count(*) FROM friendships WHERE user_a = $1 OR user_b = $1`, from).Scan(&stillFrom); err != nil {
		t.Fatal(err)
	}
	if stillFrom != 0 {
		t.Fatalf("loser edges still on caller tx = %d", stillFrom)
	}

	if err := tx.Rollback(ctx); err != nil {
		t.Fatal(err)
	}
	var leftRows int
	if err := pool.QueryRow(ctx, `SELECT count(*) FROM friendships WHERE user_a IN ($1, $2, $3) OR user_b IN ($1, $2, $3)`, from, to, other).Scan(&leftRows); err != nil {
		t.Fatal(err)
	}
	if leftRows != 0 {
		t.Fatalf("friendships survived caller rollback: %d", leftRows)
	}
	var leftUsers int
	if err := pool.QueryRow(ctx, `SELECT count(*) FROM users WHERE id IN ($1, $2, $3)`, from, to, other).Scan(&leftUsers); err != nil {
		t.Fatal(err)
	}
	if leftUsers != 0 {
		t.Fatalf("users survived caller rollback: %d", leftUsers)
	}
}

func TestPostgresServiceRoundTrip(t *testing.T) {
	rawURL := os.Getenv("DATABASE_URL")
	if rawURL == "" {
		t.Skip("DATABASE_URL not set")
	}
	ctx := context.Background()
	migrateURL := os.Getenv("DATABASE_URL_UNPOOLED")
	userRepo, userClose, err := user.OpenPostgres(ctx, rawURL, migrateURL)
	if err != nil {
		t.Fatal(err)
	}
	t.Cleanup(userClose)
	repo, closeRepo, err := OpenPostgres(ctx, rawURL, migrateURL)
	if err != nil {
		t.Fatal(err)
	}
	t.Cleanup(closeRepo)

	suffix := fmt.Sprintf("%d", time.Now().UnixNano())
	alice := "round-alice-" + suffix
	bob := "round-bob-" + suffix
	created := "2026-01-01T00:00:00.000Z"
	uidBase := time.Now().UnixNano() % 100_000_000
	for i, id := range []string{alice, bob} {
		if err := userRepo.InsertUser(ctx, user.User{
			ID:                id,
			UID:               fmt.Sprintf("%010d", uidBase+int64(i)+11),
			CreatedAt:         created,
			DisplayName:       id,
			MergedFromUserIDs: []string{},
		}); err != nil {
			t.Fatal(err)
		}
	}
	t.Cleanup(func() {
		pool, err := newPool(ctx, rawURL)
		if err != nil {
			t.Errorf("cleanup pool: %v", err)
			return
		}
		defer pool.Close()
		for _, stmt := range []string{
			`DELETE FROM friendships WHERE user_a IN ($1,$2) OR user_b IN ($1,$2)`,
			`DELETE FROM friend_requests WHERE from_user_id IN ($1,$2) OR to_user_id IN ($1,$2)`,
			`DELETE FROM team_invites WHERE created_by IN ($1,$2) OR invited_user_id IN ($1,$2)`,
			`DELETE FROM team_members WHERE user_id IN ($1,$2)`,
			`DELETE FROM teams WHERE created_by IN ($1,$2)`,
			`DELETE FROM users WHERE id IN ($1,$2)`,
		} {
			if _, err := pool.Exec(ctx, stmt, alice, bob); err != nil {
				t.Errorf("cleanup %s: %v", stmt, err)
			}
		}
	})

	if err := repo.InsertFriendRequest(ctx, FriendRequest{
		ID: "pend-" + suffix + "-a", FromUserID: alice, ToUserID: bob, Status: FriendRequestStatusPending, CreatedAt: created,
	}); err != nil {
		t.Fatal(err)
	}
	if err := repo.InsertFriendRequest(ctx, FriendRequest{
		ID: "pend-" + suffix + "-b", FromUserID: alice, ToUserID: bob, Status: FriendRequestStatusPending, CreatedAt: created,
	}); codeOf(err) != "request_pending" {
		t.Fatalf("second pending request: %v", err)
	}
	if err := repo.InsertFriendRequest(ctx, FriendRequest{
		ID: "old-" + suffix, FromUserID: alice, ToUserID: bob, Status: FriendRequestStatusRejected, CreatedAt: created,
	}); err != nil {
		t.Fatal(err)
	}

	svc := NewService(repo)
	if _, err := svc.RequestFriend(ctx, alice, bob); codeOf(err) != "request_pending" {
		t.Fatalf("expected request_pending, got %v", err)
	}
	pending, err := repo.FindPendingRequest(ctx, alice, bob)
	if err != nil || pending == nil {
		t.Fatal(pending, err)
	}
	if err := svc.RejectFriend(ctx, bob, pending.ID); err != nil {
		t.Fatal(err)
	}
	req, err := svc.RequestFriend(ctx, alice, bob)
	if err != nil {
		t.Fatal(err)
	}
	inbox, err := svc.ListRequests(ctx, bob, "inbox")
	if err != nil || len(inbox) == 0 {
		t.Fatalf("inbox %#v %v", inbox, err)
	}
	outbox, err := svc.ListRequests(ctx, alice, "outbox")
	if err != nil || len(outbox) == 0 {
		t.Fatalf("outbox %#v %v", outbox, err)
	}
	if err := svc.AcceptFriend(ctx, bob, req.ID); err != nil {
		t.Fatal(err)
	}
	friends, err := svc.ListFriends(ctx, alice)
	if err != nil || !sameIDs(friends, []string{bob}) {
		t.Fatalf("friends %#v %v", friends, err)
	}
	if err := svc.RemoveFriend(ctx, alice, bob); err != nil {
		t.Fatal(err)
	}

	team, invite, err := svc.CreateTeam(ctx, alice, "ridge")
	if err != nil {
		t.Fatal(err)
	}
	if found, err := repo.FindTeam(ctx, team.ID); err != nil || found == nil || found.Name != "ridge" || found.JoinMode != "invite" {
		t.Fatalf("team %#v %v", found, err)
	}
	if _, err := svc.JoinTeamByCode(ctx, bob, invite.Code); err != nil {
		t.Fatal(err)
	}
	members, err := svc.ListTeamMembers(ctx, alice, team.ID)
	if err != nil || len(members) != 2 {
		t.Fatalf("members %#v %v", members, err)
	}
	mine, err := svc.ListMyTeams(ctx, bob)
	if err != nil || len(mine) != 1 || mine[0].ID != team.ID {
		t.Fatalf("teams %#v %v", mine, err)
	}
	if err := svc.LeaveTeam(ctx, bob, team.ID); err != nil {
		t.Fatal(err)
	}
	if err := svc.DissolveTeam(ctx, alice, team.ID); err != nil {
		t.Fatal(err)
	}
	if found, err := repo.FindTeam(ctx, team.ID); err != nil || found != nil {
		t.Fatalf("dissolved %#v %v", found, err)
	}
	if found, err := repo.FindInviteByCode(ctx, invite.Code); err != nil || found != nil {
		t.Fatalf("invite %#v %v", found, err)
	}
}

func deleteReassignFixture(ctx context.Context, rawURL string, ids reassignIDs) error {
	pool, err := newPool(ctx, rawURL)
	if err != nil {
		return err
	}
	defer pool.Close()
	users := []any{ids.from, ids.to, ids.other, ids.shared}
	teams := []any{ids.teamBoth, ids.teamOnly, ids.teamPromote}
	requests := []any{ids.reqKeep, ids.reqDrop, ids.reqRewrite, ids.reqSelf, ids.reqMove}
	if _, err := pool.Exec(ctx, `DELETE FROM friendships WHERE user_a IN ($1,$2,$3,$4) OR user_b IN ($1,$2,$3,$4)`, users...); err != nil {
		return err
	}
	if _, err := pool.Exec(ctx, `DELETE FROM friend_requests
		WHERE from_user_id IN ($1,$2,$3,$4) OR to_user_id IN ($1,$2,$3,$4) OR id IN ($5,$6,$7,$8,$9)`,
		append(users, requests...)...); err != nil {
		return err
	}
	if _, err := pool.Exec(ctx, `DELETE FROM team_invites
		WHERE team_id IN ($1,$2,$3) OR created_by IN ($4,$5,$6,$7) OR invited_user_id IN ($4,$5,$6,$7) OR code = $8`,
		ids.teamBoth, ids.teamOnly, ids.teamPromote, ids.from, ids.to, ids.other, ids.shared, ids.inviteCode); err != nil {
		return err
	}
	if _, err := pool.Exec(ctx, `DELETE FROM team_members WHERE team_id IN ($1,$2,$3) OR user_id IN ($4,$5,$6,$7)`,
		append(teams, users...)...); err != nil {
		return err
	}
	if _, err := pool.Exec(ctx, `DELETE FROM teams WHERE id IN ($1,$2,$3) OR created_by IN ($4,$5,$6,$7)`,
		append(teams, users...)...); err != nil {
		return err
	}
	_, err = pool.Exec(ctx, `DELETE FROM users WHERE id IN ($1,$2,$3,$4)`, users...)
	return err
}
