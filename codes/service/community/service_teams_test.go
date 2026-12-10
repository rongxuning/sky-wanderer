package community

import (
	"context"
	"strings"
	"testing"
	"time"
	"unicode"
)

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

func TestCreateTeamTrimsNameSetsOwnerAndInvite(t *testing.T) {
	svc := NewService(NewMemory())
	fixed := time.Date(2026, 12, 10, 8, 0, 0, 123456789, time.FixedZone("CST", 8*3600))
	svc.now = func() time.Time { return fixed }
	ctx := context.Background()

	if _, _, err := svc.CreateTeam(ctx, "owner", "   "); codeOf(err) != "invalid_name" {
		t.Fatalf("blank name code=%s err=%v", codeOf(err), err)
	}
	if _, _, err := svc.CreateTeam(ctx, "  ", "湖滨跑团"); codeOf(err) != "invalid_user" {
		t.Fatalf("blank owner code=%s err=%v", codeOf(err), err)
	}

	team, inv, err := svc.CreateTeam(ctx, "  owner  ", "  湖滨跑团  ")
	if err != nil {
		t.Fatal(err)
	}
	if team.ID == "" || team.Name != "湖滨跑团" || team.CreatedBy != "owner" || team.MemberLimit != 50 || team.JoinMode != "invite" {
		t.Fatalf("%+v", team)
	}
	wantAt := fixed.UTC().Format(time.RFC3339Nano)
	if team.CreatedAt != wantAt {
		t.Fatalf("createdAt=%s want=%s", team.CreatedAt, wantAt)
	}
	if inv.TeamID != team.ID || inv.CreatedBy != "owner" || inv.CreatedAt != wantAt || inv.ID == "" || inv.ID == team.ID {
		t.Fatalf("%+v", inv)
	}
	if len(inv.Code) < 8 || strings.Trim(inv.Code, "ABCDEFGHIJKLMNOPQRSTUVWXYZabcdefghijklmnopqrstuvwxyz0123456789-_") != "" {
		t.Fatalf("code=%q", inv.Code)
	}
	for _, r := range inv.Code {
		if unicode.IsSpace(r) {
			t.Fatalf("code has space %q", inv.Code)
		}
	}

	members, err := svc.ListTeamMembers(ctx, "owner", team.ID)
	if err != nil || len(members) != 1 || members[0].UserID != "owner" || members[0].Role != TeamRoleOwner || members[0].JoinedAt != wantAt {
		t.Fatalf("%v %v", members, err)
	}
	mine, err := svc.ListMyTeams(ctx, "owner")
	if err != nil || len(mine) != 1 || mine[0].ID != team.ID || mine[0].Name != "湖滨跑团" {
		t.Fatalf("%v %v", mine, err)
	}
}

func TestJoinTeamByCodeRules(t *testing.T) {
	repo := NewMemory()
	svc := NewService(repo)
	ctx := context.Background()
	team, inv, err := svc.CreateTeam(ctx, "owner", "湖滨跑团")
	if err != nil {
		t.Fatal(err)
	}

	if _, err := svc.JoinTeamByCode(ctx, "runner", "no-such-code"); codeOf(err) != "invalid_invite" {
		t.Fatalf("bad code=%s err=%v", codeOf(err), err)
	}
	if _, err := svc.JoinTeamByCode(ctx, "runner", "   "); codeOf(err) != "invalid_invite" {
		t.Fatalf("blank code=%s err=%v", codeOf(err), err)
	}
	if _, err := svc.JoinTeamByCode(ctx, "  ", inv.Code); codeOf(err) != "invalid_user" {
		t.Fatalf("blank user code=%s err=%v", codeOf(err), err)
	}

	limited := Team{
		ID:          "small",
		Name:        "小团",
		CreatedBy:   "owner",
		CreatedAt:   "2026-12-10T00:00:00Z",
		JoinMode:    "invite",
		MemberLimit: 1,
	}
	if err := repo.InsertTeam(ctx, limited); err != nil {
		t.Fatal(err)
	}
	if err := repo.InsertMember(ctx, TeamMember{TeamID: "small", UserID: "owner", Role: TeamRoleOwner, JoinedAt: limited.CreatedAt}); err != nil {
		t.Fatal(err)
	}
	if err := repo.InsertInvite(ctx, TeamInvite{ID: "inv-small", TeamID: "small", CreatedBy: "owner", CreatedAt: limited.CreatedAt, Code: "SMALLCODE"}); err != nil {
		t.Fatal(err)
	}
	if _, err := svc.JoinTeamByCode(ctx, "runner", "SMALLCODE"); codeOf(err) != "team_full" {
		t.Fatalf("full code=%s err=%v", codeOf(err), err)
	}
	if _, err := svc.JoinTeamByCode(ctx, "owner", "SMALLCODE"); err != nil {
		t.Fatalf("owner rejoin full team: %v", err)
	}
	smallMembers, err := svc.ListTeamMembers(ctx, "owner", "small")
	if err != nil || len(smallMembers) != 1 {
		t.Fatalf("%v %v", smallMembers, err)
	}

	joined, err := svc.JoinTeamByCode(ctx, "  runner  ", inv.Code)
	if err != nil || joined.ID != team.ID || joined.MemberLimit != 50 {
		t.Fatalf("%+v %v", joined, err)
	}
	again, err := svc.JoinTeamByCode(ctx, "runner", inv.Code)
	if err != nil || again.ID != team.ID {
		t.Fatalf("idempotent %+v %v", again, err)
	}
	members, err := svc.ListTeamMembers(ctx, "runner", team.ID)
	if err != nil || len(members) != 2 {
		t.Fatalf("%v %v", members, err)
	}
	if members[1].UserID != "runner" || members[1].Role != TeamRoleMember {
		t.Fatalf("%+v", members[1])
	}
	if _, err := svc.ListTeamMembers(ctx, "stranger", team.ID); codeOf(err) != "not_member" {
		t.Fatalf("stranger code=%s err=%v", codeOf(err), err)
	}
	if _, err := svc.ListMyTeams(ctx, "  "); codeOf(err) != "invalid_user" {
		t.Fatalf("blank list code=%s err=%v", codeOf(err), err)
	}
	runnerTeams, err := svc.ListMyTeams(ctx, "runner")
	if err != nil || len(runnerTeams) != 1 || runnerTeams[0].ID != team.ID {
		t.Fatalf("%v %v", runnerTeams, err)
	}
}

func TestLeaveTeamAndDissolve(t *testing.T) {
	repo := NewMemory()
	svc := NewService(repo)
	ctx := context.Background()
	team, inv, err := svc.CreateTeam(ctx, "owner", "湖滨跑团")
	if err != nil {
		t.Fatal(err)
	}
	if _, err := svc.JoinTeamByCode(ctx, "runner", inv.Code); err != nil {
		t.Fatal(err)
	}

	if err := svc.LeaveTeam(ctx, "owner", team.ID); codeOf(err) != "forbidden" {
		t.Fatalf("owner leave code=%s err=%v", codeOf(err), err)
	}
	if err := svc.LeaveTeam(ctx, "stranger", team.ID); codeOf(err) != "not_member" {
		t.Fatalf("stranger leave code=%s err=%v", codeOf(err), err)
	}
	if err := svc.LeaveTeam(ctx, "  ", team.ID); codeOf(err) != "invalid_user" {
		t.Fatalf("blank leave code=%s err=%v", codeOf(err), err)
	}
	members, err := svc.ListTeamMembers(ctx, "owner", team.ID)
	if err != nil || len(members) != 2 {
		t.Fatalf("owner still in team %v %v", members, err)
	}

	if err := svc.DissolveTeam(ctx, "runner", team.ID); codeOf(err) != "forbidden" {
		t.Fatalf("member dissolve code=%s err=%v", codeOf(err), err)
	}
	if err := svc.DissolveTeam(ctx, "stranger", team.ID); codeOf(err) != "forbidden" {
		t.Fatalf("stranger dissolve code=%s err=%v", codeOf(err), err)
	}
	if found, err := repo.FindTeam(ctx, team.ID); err != nil || found == nil {
		t.Fatalf("team removed early %+v %v", found, err)
	}

	if err := svc.LeaveTeam(ctx, "runner", team.ID); err != nil {
		t.Fatal(err)
	}
	members, err = svc.ListTeamMembers(ctx, "owner", team.ID)
	if err != nil || len(members) != 1 || members[0].UserID != "owner" {
		t.Fatalf("%v %v", members, err)
	}
	runnerTeams, err := svc.ListMyTeams(ctx, "runner")
	if err != nil || len(runnerTeams) != 0 {
		t.Fatalf("%v %v", runnerTeams, err)
	}
	if _, err := svc.JoinTeamByCode(ctx, "runner", inv.Code); err != nil {
		t.Fatal(err)
	}
	other, otherInv, err := svc.CreateTeam(ctx, "owner", "另一团")
	if err != nil {
		t.Fatal(err)
	}

	if err := svc.DissolveTeam(ctx, "  owner  ", "  "+team.ID+"  "); err != nil {
		t.Fatal(err)
	}
	if found, err := repo.FindTeam(ctx, team.ID); err != nil || found != nil {
		t.Fatalf("team still present %+v %v", found, err)
	}
	if invFound, err := repo.FindInviteByCode(ctx, inv.Code); err != nil || invFound != nil {
		t.Fatalf("invite still present %+v %v", invFound, err)
	}
	if listed, err := repo.ListMembers(ctx, team.ID); err != nil || len(listed) != 0 {
		t.Fatalf("members still present %v %v", listed, err)
	}
	if _, err := svc.JoinTeamByCode(ctx, "runner", inv.Code); codeOf(err) != "invalid_invite" {
		t.Fatalf("join after dissolve code=%s err=%v", codeOf(err), err)
	}
	if mine, err := svc.ListMyTeams(ctx, "owner"); err != nil || len(mine) != 1 || mine[0].ID != other.ID {
		t.Fatalf("%v %v", mine, err)
	}
	if still, err := repo.FindInviteByCode(ctx, otherInv.Code); err != nil || still == nil || still.TeamID != other.ID {
		t.Fatalf("other invite %+v %v", still, err)
	}
	if others, err := repo.ListMembers(ctx, other.ID); err != nil || len(others) != 1 {
		t.Fatalf("other members %v %v", others, err)
	}
	if err := svc.DissolveTeam(ctx, "owner", team.ID); codeOf(err) != "not_found" {
		t.Fatalf("second dissolve code=%s err=%v", codeOf(err), err)
	}
}
