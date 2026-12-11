package sport

import "time"

const (
	staleAfter     = 40 * time.Second
	sessionLife    = 12 * time.Hour
	maxMembers     = 8
	maxRoutePoints = 8000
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

func errCode(code, message string) *Error {
	return &Error{Code: code, Message: message}
}

type Point struct {
	Latitude  float64 `json:"latitude"`
	Longitude float64 `json:"longitude"`
}

type Request struct {
	ID        string
	From      string
	To        string
	Status    string
	CreatedAt time.Time
}

type Friendship struct {
	UserA     string
	UserB     string
	CreatedAt time.Time
}

type Session struct {
	ID         string
	HostUserID string
	Sport      string
	RouteName  string
	Route      []Point
	Status     string
	CreatedAt  time.Time
	ExpiresAt  time.Time
}

type Member struct {
	SessionID    string
	UserID       string
	Role         string
	InviteStatus string
	UseHostRoute bool
	WorkoutState string
}

type Presence struct {
	SessionID    string
	UserID       string
	State        string
	Latitude     float64
	Longitude    float64
	PaceSecPerKm *float64
	HeartRate    *float64
	Cadence      *float64
	UpdatedAt    time.Time
}

func orderedPair(left, right string) (string, string) {
	if left < right {
		return left, right
	}
	return right, left
}
