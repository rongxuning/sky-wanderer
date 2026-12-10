package community

import (
	"context"
	"sync"
)

type memoryRepo struct {
	mu       sync.Mutex
	friendMu sync.Mutex
	teamMu   sync.Mutex

	friendRequests []FriendRequest
	friendships    []Friendship
	teams          []Team
	members        []TeamMember
	invites        []TeamInvite
}

func NewMemory() Repository {
	return &memoryRepo{}
}

func (r *memoryRepo) InTx(ctx context.Context, fn func(Repository) error) error {
	if err := ctx.Err(); err != nil {
		return err
	}
	return fn(r)
}

func (r *memoryRepo) withLock(fn func()) {
	r.mu.Lock()
	defer r.mu.Unlock()
	fn()
}

func cloneFriendRequest(req FriendRequest) FriendRequest {
	req.ResolvedAt = cloneStringPtr(req.ResolvedAt)
	return req
}

func cloneTeam(team Team) Team {
	team.AvatarURL = cloneStringPtr(team.AvatarURL)
	return team
}

func cloneTeamInvite(inv TeamInvite) TeamInvite {
	inv.InvitedUserID = cloneStringPtr(inv.InvitedUserID)
	inv.ExpiresAt = cloneStringPtr(inv.ExpiresAt)
	return inv
}

func cloneStringPtr(p *string) *string {
	if p == nil {
		return nil
	}
	v := *p
	return &v
}

func friendshipKey(a, b string) (string, string) {
	return Pair(a, b)
}

func (r *memoryRepo) InsertFriendRequest(_ context.Context, req FriendRequest) error {
	r.withLock(func() {
		r.friendRequests = append(r.friendRequests, cloneFriendRequest(req))
	})
	return nil
}

func (r *memoryRepo) FindFriendRequest(_ context.Context, id string) (*FriendRequest, error) {
	var found *FriendRequest
	r.withLock(func() {
		for i := range r.friendRequests {
			if r.friendRequests[i].ID == id {
				copy := cloneFriendRequest(r.friendRequests[i])
				found = &copy
				return
			}
		}
	})
	return found, nil
}

func (r *memoryRepo) FindPendingRequest(_ context.Context, fromID, toID string) (*FriendRequest, error) {
	var found *FriendRequest
	r.withLock(func() {
		for i := range r.friendRequests {
			req := r.friendRequests[i]
			if req.FromUserID == fromID && req.ToUserID == toID && req.Status == FriendRequestStatusPending {
				copy := cloneFriendRequest(req)
				found = &copy
				return
			}
		}
	})
	return found, nil
}

func (r *memoryRepo) ListFriendRequestsTo(_ context.Context, userID string) ([]FriendRequest, error) {
	var out []FriendRequest
	r.withLock(func() {
		for _, req := range r.friendRequests {
			if req.ToUserID == userID {
				out = append(out, cloneFriendRequest(req))
			}
		}
	})
	if out == nil {
		out = []FriendRequest{}
	}
	return out, nil
}

func (r *memoryRepo) ListFriendRequestsFrom(_ context.Context, userID string) ([]FriendRequest, error) {
	var out []FriendRequest
	r.withLock(func() {
		for _, req := range r.friendRequests {
			if req.FromUserID == userID {
				out = append(out, cloneFriendRequest(req))
			}
		}
	})
	if out == nil {
		out = []FriendRequest{}
	}
	return out, nil
}

func (r *memoryRepo) UpdateFriendRequest(_ context.Context, req FriendRequest) error {
	var err error
	r.withLock(func() {
		for i := range r.friendRequests {
			if r.friendRequests[i].ID != req.ID {
				continue
			}
			if (req.Status == FriendRequestStatusAccepted || req.Status == FriendRequestStatusRejected) &&
				r.friendRequests[i].Status != FriendRequestStatusPending {
				err = errf("forbidden", "friend request is not pending")
				return
			}
			r.friendRequests[i] = cloneFriendRequest(req)
			return
		}
	})
	return err
}

func (r *memoryRepo) UpsertFriendship(_ context.Context, row Friendship) error {
	a, b := Pair(row.UserA, row.UserB)
	row.UserA, row.UserB = a, b
	r.withLock(func() {
		for i := range r.friendships {
			ua, ub := friendshipKey(r.friendships[i].UserA, r.friendships[i].UserB)
			if ua == a && ub == b {
				r.friendships[i] = row
				return
			}
		}
		r.friendships = append(r.friendships, row)
	})
	return nil
}

func (r *memoryRepo) DeleteFriendship(_ context.Context, userA, userB string) error {
	a, b := friendshipKey(userA, userB)
	r.withLock(func() {
		kept := r.friendships[:0]
		for _, row := range r.friendships {
			ua, ub := friendshipKey(row.UserA, row.UserB)
			if ua == a && ub == b {
				continue
			}
			kept = append(kept, row)
		}
		r.friendships = kept
	})
	return nil
}

func (r *memoryRepo) ListFriendIDs(_ context.Context, userID string) ([]string, error) {
	var ids []string
	r.withLock(func() {
		for _, row := range r.friendships {
			switch userID {
			case row.UserA:
				ids = append(ids, row.UserB)
			case row.UserB:
				ids = append(ids, row.UserA)
			}
		}
	})
	if ids == nil {
		ids = []string{}
	}
	return ids, nil
}

func (r *memoryRepo) AreFriends(_ context.Context, userID, otherID string) (bool, error) {
	a, b := friendshipKey(userID, otherID)
	found := false
	r.withLock(func() {
		for _, row := range r.friendships {
			ua, ub := friendshipKey(row.UserA, row.UserB)
			if ua == a && ub == b {
				found = true
				return
			}
		}
	})
	return found, nil
}

func (r *memoryRepo) InsertTeam(_ context.Context, team Team) error {
	r.withLock(func() {
		r.teams = append(r.teams, cloneTeam(team))
	})
	return nil
}

func (r *memoryRepo) FindTeam(_ context.Context, id string) (*Team, error) {
	var found *Team
	r.withLock(func() {
		for i := range r.teams {
			if r.teams[i].ID == id {
				copy := cloneTeam(r.teams[i])
				found = &copy
				return
			}
		}
	})
	return found, nil
}

func (r *memoryRepo) DeleteTeam(_ context.Context, teamID string) error {
	r.withLock(func() {
		kept := r.teams[:0]
		for _, team := range r.teams {
			if team.ID == teamID {
				continue
			}
			kept = append(kept, team)
		}
		r.teams = kept
	})
	return nil
}

func (r *memoryRepo) InsertMember(_ context.Context, m TeamMember) error {
	r.withLock(func() {
		r.members = append(r.members, m)
	})
	return nil
}

func (r *memoryRepo) DeleteMember(_ context.Context, teamID, userID string) error {
	r.withLock(func() {
		kept := r.members[:0]
		for _, m := range r.members {
			if m.TeamID == teamID && m.UserID == userID {
				continue
			}
			kept = append(kept, m)
		}
		r.members = kept
	})
	return nil
}

func (r *memoryRepo) ListMembers(_ context.Context, teamID string) ([]TeamMember, error) {
	var out []TeamMember
	r.withLock(func() {
		for _, m := range r.members {
			if m.TeamID == teamID {
				out = append(out, m)
			}
		}
	})
	if out == nil {
		out = []TeamMember{}
	}
	return out, nil
}

func (r *memoryRepo) ListTeamsForUser(_ context.Context, userID string) ([]Team, error) {
	teamIDs := map[string]struct{}{}
	var out []Team
	r.withLock(func() {
		for _, m := range r.members {
			if m.UserID == userID {
				teamIDs[m.TeamID] = struct{}{}
			}
		}
		for _, team := range r.teams {
			if _, ok := teamIDs[team.ID]; ok {
				out = append(out, cloneTeam(team))
			}
		}
	})
	if out == nil {
		out = []Team{}
	}
	return out, nil
}

func (r *memoryRepo) FindMember(_ context.Context, teamID, userID string) (*TeamMember, error) {
	var found *TeamMember
	r.withLock(func() {
		for i := range r.members {
			m := r.members[i]
			if m.TeamID == teamID && m.UserID == userID {
				copy := m
				found = &copy
				return
			}
		}
	})
	return found, nil
}

func (r *memoryRepo) InsertInvite(_ context.Context, inv TeamInvite) error {
	r.withLock(func() {
		r.invites = append(r.invites, cloneTeamInvite(inv))
	})
	return nil
}

func (r *memoryRepo) FindInviteByCode(_ context.Context, code string) (*TeamInvite, error) {
	var found *TeamInvite
	r.withLock(func() {
		for i := range r.invites {
			if r.invites[i].Code == code {
				copy := cloneTeamInvite(r.invites[i])
				found = &copy
				return
			}
		}
	})
	return found, nil
}

func (r *memoryRepo) DeleteInvitesByTeam(_ context.Context, teamID string) error {
	r.withLock(func() {
		kept := r.invites[:0]
		for _, inv := range r.invites {
			if inv.TeamID == teamID {
				continue
			}
			kept = append(kept, inv)
		}
		r.invites = kept
	})
	return nil
}
