package community

import (
	"context"
	"crypto/rand"
	"encoding/base64"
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
		unlock, err := lockFriendPair(ctx, repo, fromID, toID)
		if err != nil {
			return err
		}
		defer unlock()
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
		unlock, err := lockFriendPair(ctx, repo, req.FromUserID, req.ToUserID)
		if err != nil {
			return err
		}
		defer unlock()
		req, err = repo.FindFriendRequest(ctx, requestID)
		if err != nil {
			return err
		}
		if req == nil {
			return errf("not_found", "friend request not found")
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
		unlock, err := lockFriendPair(ctx, repo, req.FromUserID, req.ToUserID)
		if err != nil {
			return err
		}
		defer unlock()
		req, err = repo.FindFriendRequest(ctx, requestID)
		if err != nil {
			return err
		}
		if req == nil {
			return errf("not_found", "friend request not found")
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
		return errf("invalid_user", "cannot remove yourself")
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

func (s *Service) CreateTeam(ctx context.Context, ownerID, name string) (Team, TeamInvite, error) {
	ownerID = strings.TrimSpace(ownerID)
	name = strings.TrimSpace(name)
	if ownerID == "" {
		return Team{}, TeamInvite{}, errf("invalid_user", "user id is required")
	}
	if name == "" {
		return Team{}, TeamInvite{}, errf("invalid_name", "team name is required")
	}
	createdAt := formatTime(s.now())
	team := Team{
		ID:          s.newID(),
		Name:        name,
		CreatedBy:   ownerID,
		CreatedAt:   createdAt,
		JoinMode:    "invite",
		MemberLimit: 50,
	}
	invite := TeamInvite{
		ID:        s.newID(),
		TeamID:    team.ID,
		CreatedBy: ownerID,
		CreatedAt: createdAt,
		Code:      newInviteCode(),
	}
	member := TeamMember{
		TeamID:   team.ID,
		UserID:   ownerID,
		Role:     TeamRoleOwner,
		JoinedAt: createdAt,
	}
	err := s.repo.InTx(ctx, func(repo Repository) error {
		if err := repo.InsertTeam(ctx, team); err != nil {
			return err
		}
		if err := repo.InsertMember(ctx, member); err != nil {
			return err
		}
		return repo.InsertInvite(ctx, invite)
	})
	if err != nil {
		return Team{}, TeamInvite{}, err
	}
	return team, invite, nil
}

func (s *Service) JoinTeamByCode(ctx context.Context, userID, code string) (Team, error) {
	userID = strings.TrimSpace(userID)
	code = strings.TrimSpace(code)
	if userID == "" {
		return Team{}, errf("invalid_user", "user id is required")
	}
	if code == "" {
		return Team{}, errf("invalid_invite", "invite code is invalid")
	}
	var team Team
	err := s.repo.InTx(ctx, func(repo Repository) error {
		inv, err := repo.FindInviteByCode(ctx, code)
		if err != nil {
			return err
		}
		if inv == nil {
			return errf("invalid_invite", "invite code is invalid")
		}
		unlock, err := lockTeam(ctx, repo, inv.TeamID)
		if err != nil {
			return err
		}
		defer unlock()
		found, err := repo.FindTeam(ctx, inv.TeamID)
		if err != nil {
			return err
		}
		if found == nil {
			return errf("invalid_invite", "invite code is invalid")
		}
		existing, err := repo.FindMember(ctx, found.ID, userID)
		if err != nil {
			return err
		}
		if existing != nil {
			team = *found
			return nil
		}
		members, err := repo.ListMembers(ctx, found.ID)
		if err != nil {
			return err
		}
		if found.MemberLimit <= len(members) {
			return errf("team_full", "team is full")
		}
		if err := repo.InsertMember(ctx, TeamMember{
			TeamID:   found.ID,
			UserID:   userID,
			Role:     TeamRoleMember,
			JoinedAt: formatTime(s.now()),
		}); err != nil {
			if again, findErr := repo.FindMember(ctx, found.ID, userID); findErr == nil && again != nil {
				team = *found
				return nil
			}
			return err
		}
		team = *found
		return nil
	})
	if err != nil {
		return Team{}, err
	}
	return team, nil
}

func (s *Service) ListMyTeams(ctx context.Context, userID string) ([]Team, error) {
	userID = strings.TrimSpace(userID)
	if userID == "" {
		return nil, errf("invalid_user", "user id is required")
	}
	return s.repo.ListTeamsForUser(ctx, userID)
}

func (s *Service) ListTeamMembers(ctx context.Context, actorID, teamID string) ([]TeamMember, error) {
	actorID = strings.TrimSpace(actorID)
	teamID = strings.TrimSpace(teamID)
	if actorID == "" {
		return nil, errf("invalid_user", "user id is required")
	}
	if teamID == "" {
		return nil, errf("not_member", "not a team member")
	}
	member, err := s.repo.FindMember(ctx, teamID, actorID)
	if err != nil {
		return nil, err
	}
	if member == nil {
		return nil, errf("not_member", "not a team member")
	}
	return s.repo.ListMembers(ctx, teamID)
}

func (s *Service) LeaveTeam(ctx context.Context, userID, teamID string) error {
	userID = strings.TrimSpace(userID)
	teamID = strings.TrimSpace(teamID)
	if userID == "" {
		return errf("invalid_user", "user id is required")
	}
	if teamID == "" {
		return errf("not_found", "team not found")
	}
	return s.repo.InTx(ctx, func(repo Repository) error {
		member, err := repo.FindMember(ctx, teamID, userID)
		if err != nil {
			return err
		}
		if member == nil {
			return errf("not_member", "not a team member")
		}
		if member.Role == TeamRoleOwner {
			return errf("forbidden", "owner cannot leave; dissolve the team instead")
		}
		return repo.DeleteMember(ctx, teamID, userID)
	})
}

func (s *Service) DissolveTeam(ctx context.Context, actorID, teamID string) error {
	actorID = strings.TrimSpace(actorID)
	teamID = strings.TrimSpace(teamID)
	if actorID == "" {
		return errf("invalid_user", "user id is required")
	}
	if teamID == "" {
		return errf("not_found", "team not found")
	}
	return s.repo.InTx(ctx, func(repo Repository) error {
		team, err := repo.FindTeam(ctx, teamID)
		if err != nil {
			return err
		}
		if team == nil {
			return errf("not_found", "team not found")
		}
		member, err := repo.FindMember(ctx, teamID, actorID)
		if err != nil {
			return err
		}
		if member == nil || member.Role != TeamRoleOwner {
			return errf("forbidden", "only the owner can dissolve a team")
		}
		members, err := repo.ListMembers(ctx, teamID)
		if err != nil {
			return err
		}
		for _, m := range members {
			if err := repo.DeleteMember(ctx, teamID, m.UserID); err != nil {
				return err
			}
		}
		if err := repo.DeleteInvitesByTeam(ctx, teamID); err != nil {
			return err
		}
		return repo.DeleteTeam(ctx, teamID)
	})
}

// lockFriendPair serializes the pending check and insert for one unordered pair.
// Postgres takes pg_advisory_xact_lock on the open transaction. Memory holds a
// mutex across the rest of this callback. Other repositories are unchanged.
func lockFriendPair(ctx context.Context, repo Repository, a, b string) (func(), error) {
	switch store := repo.(type) {
	case *pgRepo:
		if err := store.lockFriendPair(ctx, a, b); err != nil {
			return nil, err
		}
		return func() {}, nil
	case *memoryRepo:
		store.friendMu.Lock()
		return store.friendMu.Unlock, nil
	default:
		return func() {}, nil
	}
}

func lockTeam(ctx context.Context, repo Repository, teamID string) (func(), error) {
	switch store := repo.(type) {
	case *pgRepo:
		if err := store.lockTeam(ctx, teamID); err != nil {
			return nil, err
		}
		return func() {}, nil
	case *memoryRepo:
		store.teamMu.Lock()
		return store.teamMu.Unlock, nil
	default:
		return func() {}, nil
	}
}

func formatTime(t time.Time) string {
	return t.UTC().Format(time.RFC3339Nano)
}

func newInviteCode() string {
	var raw [9]byte
	if _, err := rand.Read(raw[:]); err != nil {
		return fmt.Sprintf("inv-%d", time.Now().UnixNano())
	}
	return base64.RawURLEncoding.EncodeToString(raw[:])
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
