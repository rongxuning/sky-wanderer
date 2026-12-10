package community

import "context"

type Repository interface {
	InTx(ctx context.Context, fn func(Repository) error) error

	InsertFriendRequest(ctx context.Context, req FriendRequest) error
	FindFriendRequest(ctx context.Context, id string) (*FriendRequest, error)
	FindPendingRequest(ctx context.Context, fromID, toID string) (*FriendRequest, error)
	ListFriendRequestsTo(ctx context.Context, userID string) ([]FriendRequest, error)
	ListFriendRequestsFrom(ctx context.Context, userID string) ([]FriendRequest, error)
	UpdateFriendRequest(ctx context.Context, req FriendRequest) error

	UpsertFriendship(ctx context.Context, row Friendship) error
	DeleteFriendship(ctx context.Context, userA, userB string) error
	ListFriendIDs(ctx context.Context, userID string) ([]string, error)
	AreFriends(ctx context.Context, userID, otherID string) (bool, error)

	InsertTeam(ctx context.Context, team Team) error
	FindTeam(ctx context.Context, id string) (*Team, error)
	DeleteTeam(ctx context.Context, teamID string) error
	InsertMember(ctx context.Context, m TeamMember) error
	DeleteMember(ctx context.Context, teamID, userID string) error
	ListMembers(ctx context.Context, teamID string) ([]TeamMember, error)
	ListTeamsForUser(ctx context.Context, userID string) ([]Team, error)
	FindMember(ctx context.Context, teamID, userID string) (*TeamMember, error)

	InsertInvite(ctx context.Context, inv TeamInvite) error
	FindInviteByCode(ctx context.Context, code string) (*TeamInvite, error)
	DeleteInvitesByTeam(ctx context.Context, teamID string) error
}
