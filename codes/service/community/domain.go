package community

const (
	FriendRequestStatusPending   = "pending"
	FriendRequestStatusAccepted  = "accepted"
	FriendRequestStatusRejected  = "rejected"
	FriendRequestStatusCancelled = "cancelled"
)

const (
	TeamRoleOwner  = "owner"
	TeamRoleAdmin  = "admin"
	TeamRoleMember = "member"
)

type Error struct {
	Code    string
	Message string
}

func (e *Error) Error() string {
	if e == nil {
		return ""
	}
	return e.Message
}

func errf(code, message string) error {
	return &Error{Code: code, Message: message}
}

func Pair(left, right string) (string, string) {
	if left < right {
		return left, right
	}
	return right, left
}

type FriendRequest struct {
	ID, FromUserID, ToUserID, Status, CreatedAt string
	ResolvedAt *string
}

type Friendship struct {
	UserA, UserB, CreatedAt string
}

type Team struct {
	ID, Name, CreatedBy, CreatedAt, JoinMode string
	MemberLimit int
	AvatarURL   *string
}

type TeamMember struct {
	TeamID, UserID, Role, JoinedAt string
}

type TeamInvite struct {
	ID, TeamID, CreatedBy, CreatedAt string
	Code          string
	InvitedUserID *string
	ExpiresAt     *string
}