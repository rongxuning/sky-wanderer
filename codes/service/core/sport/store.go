package sport

import "context"

// Store keeps friendships and the latest live snapshot for a session.
// InTx runs fn against one transaction. A nested InTx joins the outer one.
type Store interface {
	InTx(ctx context.Context, fn func(Store) error) error
	InsertRequest(ctx context.Context, row Request) error
	UpdateRequest(ctx context.Context, row Request) error
	FindRequest(ctx context.Context, id string) (*Request, error)
	RequestsTouching(ctx context.Context, userID string) ([]Request, error)
	InsertFriendship(ctx context.Context, row Friendship) error
	DeleteFriendship(ctx context.Context, userA, userB string) error
	FriendshipsOf(ctx context.Context, userID string) ([]Friendship, error)
	InsertSession(ctx context.Context, row Session) error
	UpdateSession(ctx context.Context, row Session) error
	FindSession(ctx context.Context, id string) (*Session, error)
	InsertMember(ctx context.Context, row Member) error
	UpdateMember(ctx context.Context, row Member) error
	Members(ctx context.Context, sessionID string) ([]Member, error)
	Memberships(ctx context.Context, userID string) ([]Member, error)
	UpsertPresence(ctx context.Context, row Presence) error
	DeletePresence(ctx context.Context, sessionID, userID string) error
	Presence(ctx context.Context, sessionID string) ([]Presence, error)
}
