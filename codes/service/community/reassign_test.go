package community

import (
	"context"
	"errors"
	"testing"
	"time"

	"skywanderer/codes/service/user"
)

func TestReassignUserDataRebuildsFriendshipsAndDropsConflictingMembers(t *testing.T) {
	ctx := context.Background()
	repo := NewMemory()
	assertReassignUserData(t, ctx, repo, reassignFixture("reassign"))
}

type reassignIDs struct {
	from, to, other, shared string
	teamBoth, teamOnly      string
	teamPromote             string
	reqKeep, reqDrop        string
	reqRewrite, reqSelf     string
	reqMove                 string
	inviteCode              string
}

func reassignFixture(prefix string) reassignIDs {
	return reassignIDs{
		from:        prefix + "-a",
		to:          prefix + "-b",
		other:       prefix + "-c",
		shared:      prefix + "-d",
		teamBoth:    prefix + "-team-both",
		teamOnly:    prefix + "-team-only",
		teamPromote: prefix + "-team-promote",
		reqKeep:     prefix + "-req-keep",
		reqDrop:     prefix + "-req-drop",
		reqRewrite:  prefix + "-req-rewrite",
		reqSelf:     prefix + "-req-self",
		reqMove:     prefix + "-req-move",
		inviteCode:  prefix + "-code",
	}
}

func assertReassignUserData(t *testing.T, ctx context.Context, repo Repository, ids reassignIDs) {
	t.Helper()
	const (
		createdAC = "2026-01-01T00:00:00.000Z"
		createdAB = "2026-01-02T00:00:00.000Z"
		createdAD = "2026-01-03T00:00:00.000Z"
		createdBD = "2026-01-04T00:00:00.000Z"
	)

	for _, row := range []Friendship{
		{UserA: ids.from, UserB: ids.other, CreatedAt: createdAC},
		{UserA: ids.from, UserB: ids.to, CreatedAt: createdAB},
		{UserA: ids.from, UserB: ids.shared, CreatedAt: createdAD},
		{UserA: ids.to, UserB: ids.shared, CreatedAt: createdBD},
	} {
		a, b := Pair(row.UserA, row.UserB)
		row.UserA, row.UserB = a, b
		if err := repo.UpsertFriendship(ctx, row); err != nil {
			t.Fatal(err)
		}
	}

	both := Team{ID: ids.teamBoth, Name: "both", CreatedBy: ids.to, CreatedAt: createdAC, JoinMode: "invite", MemberLimit: 50}
	only := Team{ID: ids.teamOnly, Name: "only", CreatedBy: ids.from, CreatedAt: createdAC, JoinMode: "invite", MemberLimit: 50}
	if err := repo.InsertTeam(ctx, both); err != nil {
		t.Fatal(err)
	}
	if err := repo.InsertTeam(ctx, only); err != nil {
		t.Fatal(err)
	}
	if err := repo.InsertMember(ctx, TeamMember{TeamID: both.ID, UserID: ids.to, Role: TeamRoleOwner, JoinedAt: createdBD}); err != nil {
		t.Fatal(err)
	}
	if err := repo.InsertMember(ctx, TeamMember{TeamID: both.ID, UserID: ids.from, Role: TeamRoleMember, JoinedAt: createdAD}); err != nil {
		t.Fatal(err)
	}
	if err := repo.InsertMember(ctx, TeamMember{TeamID: only.ID, UserID: ids.from, Role: TeamRoleAdmin, JoinedAt: createdAC}); err != nil {
		t.Fatal(err)
	}
	promote := Team{ID: ids.teamPromote, Name: "promote", CreatedBy: ids.from, CreatedAt: createdAC, JoinMode: "invite", MemberLimit: 50}
	if err := repo.InsertTeam(ctx, promote); err != nil {
		t.Fatal(err)
	}
	if err := repo.InsertMember(ctx, TeamMember{TeamID: promote.ID, UserID: ids.to, Role: TeamRoleMember, JoinedAt: createdBD}); err != nil {
		t.Fatal(err)
	}
	if err := repo.InsertMember(ctx, TeamMember{TeamID: promote.ID, UserID: ids.from, Role: TeamRoleOwner, JoinedAt: createdAD}); err != nil {
		t.Fatal(err)
	}

	// Loser row is inserted first so a "keep the first pending row" bug fails.
	dropPending := FriendRequest{ID: ids.reqDrop, FromUserID: ids.from, ToUserID: ids.other, Status: FriendRequestStatusPending, CreatedAt: createdAD}
	keepPending := FriendRequest{ID: ids.reqKeep, FromUserID: ids.to, ToUserID: ids.other, Status: FriendRequestStatusPending, CreatedAt: createdBD}
	rewritePending := FriendRequest{ID: ids.reqRewrite, FromUserID: ids.other, ToUserID: ids.from, Status: FriendRequestStatusPending, CreatedAt: createdAC}
	dropSelf := FriendRequest{ID: ids.reqSelf, FromUserID: ids.from, ToUserID: ids.to, Status: FriendRequestStatusPending, CreatedAt: createdAB}
	movePending := FriendRequest{ID: ids.reqMove, FromUserID: ids.from, ToUserID: ids.shared, Status: FriendRequestStatusPending, CreatedAt: createdAC}
	for _, req := range []FriendRequest{dropPending, keepPending, rewritePending, dropSelf, movePending} {
		if err := repo.InsertFriendRequest(ctx, req); err != nil {
			t.Fatal(err)
		}
	}
	invited := ids.from
	if err := repo.InsertInvite(ctx, TeamInvite{
		ID:            ids.inviteCode + "-id",
		TeamID:        only.ID,
		Code:          ids.inviteCode,
		InvitedUserID: &invited,
		CreatedBy:     ids.from,
		CreatedAt:     createdAC,
	}); err != nil {
		t.Fatal(err)
	}

	if err := ReassignUserData(ctx, repo, ids.from, ids.to); err != nil {
		t.Fatal(err)
	}

	friends, err := repo.ListFriendIDs(ctx, ids.to)
	if err != nil {
		t.Fatal(err)
	}
	if !sameIDs(friends, []string{ids.other, ids.shared}) {
		t.Fatalf("friends of %s = %#v", ids.to, friends)
	}
	for _, id := range []string{ids.from, ids.to, ids.other, ids.shared} {
		ok, err := repo.AreFriends(ctx, ids.from, id)
		if err != nil {
			t.Fatal(err)
		}
		if ok {
			t.Fatalf("loser still friends with %s", id)
		}
	}
	ok, err := repo.AreFriends(ctx, ids.to, ids.to)
	if err != nil {
		t.Fatal(err)
	}
	if ok {
		t.Fatal("self friendship")
	}

	bothMembers, err := repo.ListMembers(ctx, both.ID)
	if err != nil {
		t.Fatal(err)
	}
	if len(bothMembers) != 1 || bothMembers[0].UserID != ids.to || bothMembers[0].Role != TeamRoleOwner || !sameInstant(bothMembers[0].JoinedAt, createdBD) {
		t.Fatalf("conflicting members %#v", bothMembers)
	}
	onlyMembers, err := repo.ListMembers(ctx, only.ID)
	if err != nil {
		t.Fatal(err)
	}
	if len(onlyMembers) != 1 || onlyMembers[0].UserID != ids.to || onlyMembers[0].Role != TeamRoleAdmin || !sameInstant(onlyMembers[0].JoinedAt, createdAC) {
		t.Fatalf("rewritten member %#v", onlyMembers)
	}
	if gone, err := repo.FindMember(ctx, only.ID, ids.from); err != nil || gone != nil {
		t.Fatalf("loser member %#v %v", gone, err)
	}
	promoteMembers, err := repo.ListMembers(ctx, ids.teamPromote)
	if err != nil {
		t.Fatal(err)
	}
	if len(promoteMembers) != 1 || promoteMembers[0].UserID != ids.to || promoteMembers[0].Role != TeamRoleOwner || !sameInstant(promoteMembers[0].JoinedAt, createdBD) {
		t.Fatalf("loser owner should promote survivor %#v", promoteMembers)
	}
	if gone, err := repo.FindMember(ctx, ids.teamPromote, ids.from); err != nil || gone != nil {
		t.Fatalf("loser owner row %#v %v", gone, err)
	}
	for _, id := range []string{only.ID, ids.teamPromote} {
		team, err := repo.FindTeam(ctx, id)
		if err != nil || team == nil || team.CreatedBy != ids.to {
			t.Fatalf("team %s created_by %#v %v", id, team, err)
		}
	}
	keptTeam, err := repo.FindTeam(ctx, both.ID)
	if err != nil || keptTeam == nil || keptTeam.CreatedBy != ids.to {
		t.Fatalf("survivor team created_by %#v %v", keptTeam, err)
	}

	kept, err := repo.FindFriendRequest(ctx, ids.reqKeep)
	if err != nil || kept == nil || kept.FromUserID != ids.to || kept.ToUserID != ids.other || kept.Status != FriendRequestStatusPending {
		t.Fatalf("kept request %#v %v", kept, err)
	}
	if dropped, err := repo.FindFriendRequest(ctx, ids.reqDrop); err != nil || dropped != nil {
		t.Fatalf("conflicting request %#v %v", dropped, err)
	}
	// other→from rewrites to other→to, opposite of survivor to→other; drop it.
	if rewritten, err := repo.FindFriendRequest(ctx, ids.reqRewrite); err != nil || rewritten != nil {
		t.Fatalf("opposite pending after merge %#v %v", rewritten, err)
	}
	if self, err := repo.FindFriendRequest(ctx, ids.reqSelf); err != nil || self != nil {
		t.Fatalf("self request %#v %v", self, err)
	}
	moved, err := repo.FindFriendRequest(ctx, ids.reqMove)
	if err != nil || moved == nil || moved.FromUserID != ids.to || moved.ToUserID != ids.shared || moved.Status != FriendRequestStatusPending {
		t.Fatalf("moved request %#v %v", moved, err)
	}

	inv, err := repo.FindInviteByCode(ctx, ids.inviteCode)
	if err != nil || inv == nil || inv.CreatedBy != ids.to || inv.InvitedUserID == nil || *inv.InvitedUserID != ids.to {
		t.Fatalf("invite %#v %v", inv, err)
	}
}

func TestMemoryReassignJoinsUserTx(t *testing.T) {
	ctx := context.Background()
	created := "2026-01-01T00:00:00.000Z"

	t.Run("rollback", func(t *testing.T) {
		repo := NewMemory()
		accounts := user.NewMemoryRepository(nil)
		if err := repo.UpsertFriendship(ctx, Friendship{UserA: "a", UserB: "b", CreatedAt: created}); err != nil {
			t.Fatal(err)
		}
		if err := repo.InsertTeam(ctx, Team{ID: "team", Name: "t", CreatedBy: "a", CreatedAt: created, JoinMode: "invite", MemberLimit: 50}); err != nil {
			t.Fatal(err)
		}
		invited := "a"
		if err := repo.InsertInvite(ctx, TeamInvite{
			ID: "inv", TeamID: "team", Code: "code", InvitedUserID: &invited, CreatedBy: "a", CreatedAt: created,
		}); err != nil {
			t.Fatal(err)
		}
		err := accounts.InTx(ctx, func(ctx context.Context, _ user.Repository) error {
			if err := ReassignUserData(ctx, repo, "a", "c"); err != nil {
				return err
			}
			ok, err := repo.AreFriends(ctx, "c", "b")
			if err != nil || !ok {
				t.Fatalf("inside tx friends=%v err=%v", ok, err)
			}
			return errors.New("update failed")
		})
		if err == nil || err.Error() != "update failed" {
			t.Fatal(err)
		}
		ok, err := repo.AreFriends(ctx, "a", "b")
		if err != nil || !ok {
			t.Fatalf("original friendship = %v %v", ok, err)
		}
		ok, err = repo.AreFriends(ctx, "c", "b")
		if err != nil || ok {
			t.Fatalf("rewritten friendship survived: %v %v", ok, err)
		}
		inv, err := repo.FindInviteByCode(ctx, "code")
		if err != nil || inv == nil || inv.CreatedBy != "a" || inv.InvitedUserID == nil || *inv.InvitedUserID != "a" {
			t.Fatalf("invite %#v %v", inv, err)
		}
		team, err := repo.FindTeam(ctx, "team")
		if err != nil || team == nil || team.CreatedBy != "a" {
			t.Fatalf("team created_by %#v %v", team, err)
		}
	})

	t.Run("commit", func(t *testing.T) {
		repo := NewMemory()
		accounts := user.NewMemoryRepository(nil)
		if err := repo.UpsertFriendship(ctx, Friendship{UserA: "a", UserB: "b", CreatedAt: created}); err != nil {
			t.Fatal(err)
		}
		if err := repo.InsertTeam(ctx, Team{ID: "team", Name: "t", CreatedBy: "a", CreatedAt: created, JoinMode: "invite", MemberLimit: 50}); err != nil {
			t.Fatal(err)
		}
		err := accounts.InTx(ctx, func(ctx context.Context, _ user.Repository) error {
			return ReassignUserData(ctx, repo, "a", "c")
		})
		if err != nil {
			t.Fatal(err)
		}
		ok, err := repo.AreFriends(ctx, "c", "b")
		if err != nil || !ok {
			t.Fatalf("committed friendship = %v %v", ok, err)
		}
		ok, err = repo.AreFriends(ctx, "a", "b")
		if err != nil || ok {
			t.Fatalf("old friendship remained: %v %v", ok, err)
		}
		team, err := repo.FindTeam(ctx, "team")
		if err != nil || team == nil || team.CreatedBy != "c" {
			t.Fatalf("team created_by %#v %v", team, err)
		}
	})
}

func TestRewriteMembersKeepsStrongerRole(t *testing.T) {
	cases := []struct {
		loser, survivor, want string
	}{
		{TeamRoleOwner, TeamRoleMember, TeamRoleOwner},
		{TeamRoleOwner, TeamRoleAdmin, TeamRoleOwner},
		{TeamRoleAdmin, TeamRoleMember, TeamRoleAdmin},
		{TeamRoleMember, TeamRoleAdmin, TeamRoleAdmin},
		{TeamRoleAdmin, TeamRoleOwner, TeamRoleOwner},
		{TeamRoleMember, TeamRoleOwner, TeamRoleOwner},
	}
	for _, tc := range cases {
		got := rewriteMembers([]TeamMember{
			{TeamID: "t", UserID: "to", Role: tc.survivor, JoinedAt: "survivor"},
			{TeamID: "t", UserID: "from", Role: tc.loser, JoinedAt: "loser"},
		}, "from", "to")
		if len(got) != 1 || got[0].UserID != "to" || got[0].Role != tc.want || got[0].JoinedAt != "survivor" {
			t.Fatalf("%s vs %s -> %#v", tc.loser, tc.survivor, got)
		}
	}
}

func sameIDs(got, want []string) bool {
	if len(got) != len(want) {
		return false
	}
	seen := map[string]int{}
	for _, id := range got {
		seen[id]++
	}
	for _, id := range want {
		seen[id]--
		if seen[id] < 0 {
			return false
		}
	}
	for _, n := range seen {
		if n != 0 {
			return false
		}
	}
	return true
}

func sameInstant(got, want string) bool {
	if got == want {
		return true
	}
	parsedGot, errGot := time.Parse(time.RFC3339Nano, got)
	parsedWant, errWant := time.Parse(time.RFC3339Nano, want)
	if errGot != nil || errWant != nil {
		return false
	}
	return parsedGot.Equal(parsedWant)
}
