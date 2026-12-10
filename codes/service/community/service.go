package community

import (
	"context"
	"crypto/rand"
	"fmt"
	"strings"
	"time"
)

type Service struct {
	repo  Repository
	now   func() time.Time
	newID func() string
}

func NewService(repo Repository) *Service {
	return &Service{
		repo:  repo,
		now:   time.Now,
		newID: newID,
	}
}

func (s *Service) RequestFriend(ctx context.Context, fromID, toID string) (FriendRequest, error) {
	fromID = strings.TrimSpace(fromID)
	toID = strings.TrimSpace(toID)
	if fromID == "" || toID == "" {
		return FriendRequest{}, errf("invalid_user", "user id is required")
	}
	if fromID == toID {
		return FriendRequest{}, errf("invalid_user", "cannot friend yourself")
	}

	var created FriendRequest
	err := s.repo.InTx(ctx, func(repo Repository) error {
		friends, err := repo.AreFriends(ctx, fromID, toID)
		if err != nil {
			return err
		}
		if friends {
			return errf("already_friends", "already friends")
		}
		pending, err := repo.FindPendingRequest(ctx, fromID, toID)
		if err != nil {
			return err
		}
		if pending != nil {
			return errf("request_pending", "a friend request is already pending")
		}
		reverse, err := repo.FindPendingRequest(ctx, toID, fromID)
		if err != nil {
			return err
		}
		if reverse != nil {
			return errf("request_pending", "a friend request is already pending")
		}
		created = FriendRequest{
			ID:         s.newID(),
			FromUserID: fromID,
			ToUserID:   toID,
			Status:     FriendRequestStatusPending,
			CreatedAt:  formatTime(s.now()),
		}
		return repo.InsertFriendRequest(ctx, created)
	})
	if err != nil {
		return FriendRequest{}, err
	}
	return created, nil
}

func (s *Service) AcceptFriend(ctx context.Context, actorID, requestID string) error {
	actorID = strings.TrimSpace(actorID)
	requestID = strings.TrimSpace(requestID)
	if actorID == "" {
		return errf("invalid_user", "user id is required")
	}
	if requestID == "" {
		return errf("not_found", "friend request not found")
	}
	return s.repo.InTx(ctx, func(repo Repository) error {
		req, err := repo.FindFriendRequest(ctx, requestID)
		if err != nil {
			return err
		}
		if req == nil {
			return errf("not_found", "friend request not found")
		}
		if req.ToUserID != actorID {
			return errf("forbidden", "only the recipient can accept a friend request")
		}
		if req.Status != FriendRequestStatusPending {
			return errf("forbidden", "friend request is not pending")
		}
		resolved := formatTime(s.now())
		userA, userB := Pair(req.FromUserID, req.ToUserID)
		if err := repo.UpsertFriendship(ctx, Friendship{UserA: userA, UserB: userB, CreatedAt: resolved}); err != nil {
			return err
		}
		req.Status = FriendRequestStatusAccepted
		req.ResolvedAt = &resolved
		return repo.UpdateFriendRequest(ctx, *req)
	})
}

func (s *Service) RejectFriend(ctx context.Context, actorID, requestID string) error {
	actorID = strings.TrimSpace(actorID)
	requestID = strings.TrimSpace(requestID)
	if actorID == "" {
		return errf("invalid_user", "user id is required")
	}
	if requestID == "" {
		return errf("not_found", "friend request not found")
	}
	return s.repo.InTx(ctx, func(repo Repository) error {
		req, err := repo.FindFriendRequest(ctx, requestID)
		if err != nil {
			return err
		}
		if req == nil {
			return errf("not_found", "friend request not found")
		}
		if req.ToUserID != actorID {
			return errf("forbidden", "only the recipient can reject a friend request")
		}
		if req.Status != FriendRequestStatusPending {
			return errf("forbidden", "friend request is not pending")
		}
		resolved := formatTime(s.now())
		req.Status = FriendRequestStatusRejected
		req.ResolvedAt = &resolved
		return repo.UpdateFriendRequest(ctx, *req)
	})
}

func (s *Service) ListFriends(ctx context.Context, userID string) ([]string, error) {
	userID = strings.TrimSpace(userID)
	if userID == "" {
		return nil, errf("invalid_user", "user id is required")
	}
	return s.repo.ListFriendIDs(ctx, userID)
}

func (s *Service) ListRequests(ctx context.Context, userID, box string) ([]FriendRequest, error) {
	userID = strings.TrimSpace(userID)
	if userID == "" {
		return nil, errf("invalid_user", "user id is required")
	}
	switch box {
	case "inbox":
		return s.repo.ListFriendRequestsTo(ctx, userID)
	case "outbox":
		return s.repo.ListFriendRequestsFrom(ctx, userID)
	default:
		return nil, errf("invalid_box", "box must be inbox or outbox")
	}
}

func (s *Service) RemoveFriend(ctx context.Context, userID, otherID string) error {
	userID = strings.TrimSpace(userID)
	otherID = strings.TrimSpace(otherID)
	if userID == "" || otherID == "" {
		return errf("invalid_user", "user id is required")
	}
	if userID == otherID {
		return errf("invalid_user", "cannot friend yourself")
	}
	return s.repo.InTx(ctx, func(repo Repository) error {
		ok, err := repo.AreFriends(ctx, userID, otherID)
		if err != nil {
			return err
		}
		if !ok {
			return errf("not_friend", "users are not friends")
		}
		return repo.DeleteFriendship(ctx, userID, otherID)
	})
}

func formatTime(t time.Time) string {
	return t.UTC().Format(time.RFC3339Nano)
}

func newID() string {
	var raw [16]byte
	if _, err := rand.Read(raw[:]); err != nil {
		return fmt.Sprintf("id-%d", time.Now().UnixNano())
	}
	raw[6] = (raw[6] & 0x0f) | 0x40
	raw[8] = (raw[8] & 0x3f) | 0x80
	return fmt.Sprintf("%x-%x-%x-%x-%x", raw[0:4], raw[4:6], raw[6:8], raw[8:10], raw[10:])
}
