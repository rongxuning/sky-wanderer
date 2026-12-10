package community

import (
	"context"
	"testing"
)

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