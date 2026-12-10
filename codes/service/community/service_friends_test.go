package community

import (
	"context"
	"sync"
	"testing"
)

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

func TestRequestFriendRejectsSelf(t *testing.T) {
	svc := NewService(NewMemory())
	_, err := svc.RequestFriend(context.Background(), "alice", "alice")
	if codeOf(err) != "invalid_user" {
		t.Fatalf("code=%s err=%v", codeOf(err), err)
	}
}

func TestRequestFriendRejectsWhenAlreadyFriends(t *testing.T) {
	svc := NewService(NewMemory())
	ctx := context.Background()
	req, err := svc.RequestFriend(ctx, "alice", "bob")
	if err != nil {
		t.Fatal(err)
	}
	if err := svc.AcceptFriend(ctx, "bob", req.ID); err != nil {
		t.Fatal(err)
	}
	if _, err := svc.RequestFriend(ctx, "alice", "bob"); codeOf(err) != "already_friends" {
		t.Fatalf("same direction code=%s err=%v", codeOf(err), err)
	}
	if _, err := svc.RequestFriend(ctx, "bob", "alice"); codeOf(err) != "already_friends" {
		t.Fatalf("reverse code=%s err=%v", codeOf(err), err)
	}
}

func TestRequestFriendRejectsPendingEitherDirection(t *testing.T) {
	svc := NewService(NewMemory())
	ctx := context.Background()
	if _, err := svc.RequestFriend(ctx, "alice", "bob"); err != nil {
		t.Fatal(err)
	}
	if _, err := svc.RequestFriend(ctx, "alice", "bob"); codeOf(err) != "request_pending" {
		t.Fatalf("same direction code=%s err=%v", codeOf(err), err)
	}
	if _, err := svc.RequestFriend(ctx, "bob", "alice"); codeOf(err) != "request_pending" {
		t.Fatalf("reverse code=%s err=%v", codeOf(err), err)
	}
}

func TestHistoricalNonPendingDoesNotBlockRequest(t *testing.T) {
	repo := NewMemory()
	ctx := context.Background()
	resolved := "2020-01-01T00:00:00Z"
	for _, row := range []FriendRequest{
		{ID: "rejected", FromUserID: "alice", ToUserID: "bob", Status: FriendRequestStatusRejected, CreatedAt: resolved, ResolvedAt: &resolved},
		{ID: "cancelled", FromUserID: "bob", ToUserID: "alice", Status: FriendRequestStatusCancelled, CreatedAt: resolved, ResolvedAt: &resolved},
		{ID: "accepted", FromUserID: "alice", ToUserID: "bob", Status: FriendRequestStatusAccepted, CreatedAt: resolved, ResolvedAt: &resolved},
	} {
		if err := repo.InsertFriendRequest(ctx, row); err != nil {
			t.Fatal(err)
		}
	}
	svc := NewService(repo)
	req, err := svc.RequestFriend(ctx, "alice", "bob")
	if err != nil {
		t.Fatal(err)
	}
	if req.ID == "" || req.ID == "rejected" || req.ID == "accepted" || req.Status != FriendRequestStatusPending {
		t.Fatalf("%+v", req)
	}
}

func TestRejectThenRequestInsertsNewPending(t *testing.T) {
	svc := NewService(NewMemory())
	ctx := context.Background()
	first, err := svc.RequestFriend(ctx, "alice", "bob")
	if err != nil {
		t.Fatal(err)
	}
	if err := svc.RejectFriend(ctx, "alice", first.ID); codeOf(err) != "forbidden" {
		t.Fatalf("sender reject code=%s err=%v", codeOf(err), err)
	}
	if err := svc.RejectFriend(ctx, "bob", first.ID); err != nil {
		t.Fatal(err)
	}
	second, err := svc.RequestFriend(ctx, "alice", "bob")
	if err != nil {
		t.Fatal(err)
	}
	if second.ID == first.ID || second.Status != FriendRequestStatusPending {
		t.Fatalf("second=%+v first=%s", second, first.ID)
	}
	inbox, err := svc.ListRequests(ctx, "bob", "inbox")
	if err != nil || len(inbox) != 2 {
		t.Fatalf("%v %v", inbox, err)
	}
	if inbox[0].Status != FriendRequestStatusRejected || inbox[0].ResolvedAt == nil {
		t.Fatalf("rejected row %+v", inbox[0])
	}
	if inbox[1].ID != second.ID || inbox[1].Status != FriendRequestStatusPending {
		t.Fatalf("new row %+v", inbox[1])
	}
}

func TestAcceptFriendOnlyRecipientMarksAccepted(t *testing.T) {
	svc := NewService(NewMemory())
	ctx := context.Background()
	req, err := svc.RequestFriend(ctx, "alice", "bob")
	if err != nil {
		t.Fatal(err)
	}
	if err := svc.AcceptFriend(ctx, "alice", req.ID); codeOf(err) != "forbidden" {
		t.Fatalf("sender accept code=%s err=%v", codeOf(err), err)
	}
	ids, err := svc.ListFriends(ctx, "alice")
	if err != nil || len(ids) != 0 {
		t.Fatalf("friendship before accept %v %v", ids, err)
	}
	if err := svc.AcceptFriend(ctx, "bob", "missing"); codeOf(err) != "not_found" {
		t.Fatalf("missing code=%s err=%v", codeOf(err), err)
	}
	if err := svc.AcceptFriend(ctx, "bob", req.ID); err != nil {
		t.Fatal(err)
	}
	if err := svc.AcceptFriend(ctx, "bob", req.ID); codeOf(err) != "forbidden" {
		t.Fatalf("second accept code=%s err=%v", codeOf(err), err)
	}
	inbox, err := svc.ListRequests(ctx, "bob", "inbox")
	if err != nil || len(inbox) != 1 || inbox[0].Status != FriendRequestStatusAccepted || inbox[0].ResolvedAt == nil {
		t.Fatalf("%v %v", inbox, err)
	}
	bobFriends, err := svc.ListFriends(ctx, "bob")
	if err != nil || len(bobFriends) != 1 || bobFriends[0] != "alice" {
		t.Fatalf("%v %v", bobFriends, err)
	}
}

func TestRemoveFriendRejectsSelf(t *testing.T) {
	svc := NewService(NewMemory())
	err := svc.RemoveFriend(context.Background(), "alice", "alice")
	if codeOf(err) != "invalid_user" || err.Error() != "cannot remove yourself" {
		t.Fatalf("%v", err)
	}
}

func TestRequestFriendConcurrentPending(t *testing.T) {
	for n := 0; n < 40; n++ {
		repo := NewMemory()
		svc := NewService(repo)
		start := make(chan struct{})
		var wg sync.WaitGroup
		errs := make([]error, 2)
		pairs := [][2]string{{"alice", "bob"}, {"bob", "alice"}}
		for i, pair := range pairs {
			wg.Add(1)
			go func(i int, from, to string) {
				defer wg.Done()
				<-start
				_, errs[i] = svc.RequestFriend(context.Background(), from, to)
			}(i, pair[0], pair[1])
		}
		close(start)
		wg.Wait()
		ok := 0
		for _, err := range errs {
			if err == nil {
				ok++
				continue
			}
			if codeOf(err) != "request_pending" {
				t.Fatalf("iter %d: %v", n, err)
			}
		}
		if ok != 1 {
			t.Fatalf("iter %d successes=%d errs=%v", n, ok, errs)
		}
		pending := 0
		for _, id := range []string{"alice", "bob"} {
			rows, err := repo.ListFriendRequestsFrom(context.Background(), id)
			if err != nil {
				t.Fatal(err)
			}
			for _, row := range rows {
				if row.Status == FriendRequestStatusPending {
					pending++
				}
			}
		}
		if pending != 1 {
			t.Fatalf("iter %d pending=%d", n, pending)
		}
	}
}

func TestRemoveFriendAllowsNewRequest(t *testing.T) {
	svc := NewService(NewMemory())
	ctx := context.Background()
	req, err := svc.RequestFriend(ctx, "alice", "bob")
	if err != nil {
		t.Fatal(err)
	}
	if err := svc.AcceptFriend(ctx, "bob", req.ID); err != nil {
		t.Fatal(err)
	}
	if err := svc.RemoveFriend(ctx, "bob", "alice"); err != nil {
		t.Fatal(err)
	}
	ids, err := svc.ListFriends(ctx, "alice")
	if err != nil || len(ids) != 0 {
		t.Fatalf("%v %v", ids, err)
	}
	if err := svc.RemoveFriend(ctx, "alice", "bob"); codeOf(err) != "not_friend" {
		t.Fatalf("code=%s err=%v", codeOf(err), err)
	}
	again, err := svc.RequestFriend(ctx, "bob", "alice")
	if err != nil {
		t.Fatal(err)
	}
	if again.ID == req.ID || again.Status != FriendRequestStatusPending {
		t.Fatalf("%+v", again)
	}
	outbox, err := svc.ListRequests(ctx, "bob", "outbox")
	if err != nil || len(outbox) != 1 || outbox[0].ID != again.ID {
		t.Fatalf("%v %v", outbox, err)
	}
	if _, err := svc.ListRequests(ctx, "bob", "archive"); codeOf(err) != "invalid_box" {
		t.Fatalf("code=%s err=%v", codeOf(err), err)
	}
}

func codeOf(err error) string {
	communityErr, ok := err.(*Error)
	if !ok || communityErr == nil {
		return ""
	}
	return communityErr.Code
}
