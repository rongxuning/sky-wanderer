package community

import (
	"strings"
	"testing"
)

func TestCommunityMigrationIsP1Only(t *testing.T) {
	script, err := migrationFiles.ReadFile("migrations/001_community.sql")
	if err != nil {
		t.Fatal(err)
	}
	body := strings.ToLower(string(script))
	for _, table := range []string{"friendships", "friend_requests", "teams", "team_members", "team_invites"} {
		if !strings.Contains(body, "create table if not exists "+table) {
			t.Fatalf("missing idempotent %s", table)
		}
	}
	if strings.Contains(body, "activity_summaries") || strings.Contains(body, "create table events") || strings.Contains(body, "create table community_privacy") {
		t.Fatalf("P2/P3 table in P1 migration:\n%s", script)
	}
	if !strings.Contains(body, "where status = 'pending'") {
		t.Fatal("pending pair index missing")
	}
	parts := splitSQL(string(script))
	if len(parts) < 5 {
		t.Fatalf("statements %d", len(parts))
	}
	joined := strings.ToLower(strings.Join(parts, "\n"))
	if !strings.Contains(joined, "friend_requests_pending_pair_idx") {
		t.Fatal("pending index was split apart")
	}
}
