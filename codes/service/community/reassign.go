package community

import (
	"context"
	"fmt"
	"strings"

	"skywanderer/codes/service/core/dbtx"
)

// ReassignUserData rewrites community rows from one user id to another.
// Pending friend requests are collapsed to one per unordered pair after rewrite.
// Friend requests, team members, and team invites move with conflict deletes.
// When both users are already on a team, the survivor keeps the stronger role
// (owner, then admin, then member) and the loser row is removed.
// teams.created_by is rewritten to the survivor.
// Friendships are deleted and rebuilt with Pair so a merge cannot leave a self-loop.
// Call this from user.ServiceOptions.OnUserDataReassigned. The gateway does that.
// A process that can merge accounts and also write community rows must set the hook.
//
// When ctx carries the caller's pgx.Tx, the rewrite runs on that transaction and
// this function does not begin or commit. The user merge commits both stores
// together. Without that transaction, the repository opens its own.
func ReassignUserData(ctx context.Context, repo Repository, fromUserID, toUserID string) error {
	fromUserID = strings.TrimSpace(fromUserID)
	toUserID = strings.TrimSpace(toUserID)
	if fromUserID == "" || toUserID == "" || fromUserID == toUserID {
		return nil
	}
	if tx, ok := dbtx.Tx(ctx); ok {
		return (&pgRepo{q: tx}).reassignUserData(ctx, fromUserID, toUserID)
	}
	return repo.InTx(ctx, func(tx Repository) error {
		switch store := tx.(type) {
		case *memoryRepo:
			store.reassignUserData(ctx, fromUserID, toUserID)
			return nil
		case *pgRepo:
			return store.reassignUserData(ctx, fromUserID, toUserID)
		default:
			return fmt.Errorf("community: reassign is not supported for %T", tx)
		}
	})
}

func (r *memoryRepo) reassignUserData(ctx context.Context, from, to string) {
	r.mu.Lock()
	defer r.mu.Unlock()
	prevRequests := cloneFriendRequests(r.friendRequests)
	prevFriends := append([]Friendship(nil), r.friendships...)
	prevMembers := append([]TeamMember(nil), r.members...)
	prevInvites := cloneInvites(r.invites)
	prevTeams := cloneTeams(r.teams)
	r.friendRequests = rewriteFriendRequests(r.friendRequests, from, to)
	r.friendships = rewriteFriendships(r.friendships, from, to)
	r.members = rewriteMembers(r.members, from, to)
	rewriteInvites(r.invites, from, to)
	rewriteTeams(r.teams, from, to)
	dbtx.OnUndo(ctx, func() {
		r.mu.Lock()
		defer r.mu.Unlock()
		r.friendRequests = prevRequests
		r.friendships = prevFriends
		r.members = prevMembers
		r.invites = prevInvites
		r.teams = prevTeams
	})
}

func cloneFriendRequests(reqs []FriendRequest) []FriendRequest {
	out := make([]FriendRequest, len(reqs))
	for i := range reqs {
		out[i] = cloneFriendRequest(reqs[i])
	}
	return out
}

func cloneInvites(invites []TeamInvite) []TeamInvite {
	out := make([]TeamInvite, len(invites))
	for i := range invites {
		out[i] = cloneTeamInvite(invites[i])
	}
	return out
}

func cloneTeams(teams []Team) []Team {
	out := make([]Team, len(teams))
	for i := range teams {
		out[i] = cloneTeam(teams[i])
	}
	return out
}

func rewriteFriendRequests(reqs []FriendRequest, from, to string) []FriendRequest {
	type item struct {
		req   FriendRequest
		loser bool
	}
	items := make([]item, 0, len(reqs))
	for _, req := range reqs {
		loser := req.FromUserID == from || req.ToUserID == from
		nextFrom, nextTo := req.FromUserID, req.ToUserID
		if nextFrom == from {
			nextFrom = to
		}
		if nextTo == from {
			nextTo = to
		}
		if nextFrom == nextTo {
			continue
		}
		req.FromUserID = nextFrom
		req.ToUserID = nextTo
		items = append(items, item{req: cloneFriendRequest(req), loser: loser})
	}
	// One pending per unordered pair (either direction), matching RequestFriend.
	pendingAt := map[string]int{}
	loserAt := map[int]bool{}
	out := make([]FriendRequest, 0, len(items))
	for _, item := range items {
		if item.req.Status != FriendRequestStatusPending {
			out = append(out, item.req)
			continue
		}
		a, b := Pair(item.req.FromUserID, item.req.ToUserID)
		key := a + "\x00" + b
		if idx, ok := pendingAt[key]; ok {
			if item.loser || !loserAt[idx] {
				continue
			}
			out[idx] = item.req
			loserAt[idx] = false
			continue
		}
		pendingAt[key] = len(out)
		loserAt[len(out)] = item.loser
		out = append(out, item.req)
	}
	return out
}

func rewriteFriendships(rows []Friendship, from, to string) []Friendship {
	kept := make([]Friendship, 0, len(rows))
	index := map[string]int{}
	var moved []Friendship
	for _, row := range rows {
		a, b := Pair(row.UserA, row.UserB)
		row.UserA, row.UserB = a, b
		if a != from && b != from {
			key := a + "\x00" + b
			if _, ok := index[key]; ok {
				continue
			}
			index[key] = len(kept)
			kept = append(kept, row)
			continue
		}
		other := b
		if b == from {
			other = a
		}
		if other == to || other == from {
			continue
		}
		na, nb := Pair(to, other)
		moved = append(moved, Friendship{UserA: na, UserB: nb, CreatedAt: row.CreatedAt})
	}
	for _, row := range moved {
		key := row.UserA + "\x00" + row.UserB
		if _, ok := index[key]; ok {
			continue
		}
		index[key] = len(kept)
		kept = append(kept, row)
	}
	return kept
}

func roleRank(role string) int {
	switch role {
	case TeamRoleOwner:
		return 3
	case TeamRoleAdmin:
		return 2
	case TeamRoleMember:
		return 1
	default:
		return 0
	}
}

func rewriteMembers(members []TeamMember, from, to string) []TeamMember {
	survivorAt := map[string]int{}
	out := make([]TeamMember, 0, len(members))
	losers := make([]TeamMember, 0)
	for _, member := range members {
		if member.UserID == from {
			losers = append(losers, member)
			continue
		}
		if member.UserID == to {
			survivorAt[member.TeamID] = len(out)
		}
		out = append(out, member)
	}
	for _, loser := range losers {
		if idx, ok := survivorAt[loser.TeamID]; ok {
			if roleRank(loser.Role) > roleRank(out[idx].Role) {
				out[idx].Role = loser.Role
			}
			continue
		}
		loser.UserID = to
		survivorAt[loser.TeamID] = len(out)
		out = append(out, loser)
	}
	return out
}

func rewriteInvites(invites []TeamInvite, from, to string) {
	for i := range invites {
		if invites[i].InvitedUserID != nil && *invites[i].InvitedUserID == from {
			next := to
			invites[i].InvitedUserID = &next
		}
		if invites[i].CreatedBy == from {
			invites[i].CreatedBy = to
		}
	}
}

func rewriteTeams(teams []Team, from, to string) {
	for i := range teams {
		if teams[i].CreatedBy == from {
			teams[i].CreatedBy = to
		}
	}
}
