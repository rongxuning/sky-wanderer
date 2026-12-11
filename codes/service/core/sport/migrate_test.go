package sport

import (
	"strings"
	"testing"
)

func TestLiveMigrationKeepsExistingFriendTables(t *testing.T) {
	script, err := migrationFiles.ReadFile("migrations/sport_001_friends.sql")
	if err != nil {
		t.Fatal(err)
	}
	parts := splitSQL(string(script))
	if len(parts) == 0 {
		t.Fatal("migration produced no statements")
	}
	for _, part := range parts {
		lower := strings.ToLower(strings.TrimSpace(part))
		if strings.HasPrefix(lower, "create table ") && !strings.HasPrefix(lower, "create table if not exists ") {
			t.Fatalf("create table must be idempotent, community already owns friend tables:\n%s", part)
		}
		if strings.HasPrefix(lower, "create index ") && !strings.HasPrefix(lower, "create index if not exists ") && !strings.HasPrefix(lower, "create unique index if not exists ") {
			t.Fatalf("create index must be idempotent:\n%s", part)
		}
	}
	joined := strings.ToLower(strings.Join(parts, "\n"))
	for _, table := range []string{"friend_requests", "friendships", "live_sessions", "live_members", "live_presence"} {
		if !strings.Contains(joined, "create table if not exists "+table) {
			t.Fatalf("missing idempotent create for %s", table)
		}
	}
	if !strings.Contains(joined, "drop constraint if exists friend_requests_status_check") {
		t.Fatal("must replace the community status check before adding declined")
	}
	for _, status := range []string{"'pending'", "'accepted'", "'rejected'", "'cancelled'", "'declined'"} {
		if !strings.Contains(joined, status) {
			t.Fatalf("status check missing %s", status)
		}
	}
}
