package sport

import (
	"context"
	"encoding/json"
	"runtime"
	"sync"
	"sync/atomic"
)

type memoryData struct {
	Requests    []Request    `json:"requests"`
	Friendships []Friendship `json:"friendships"`
	Sessions    []Session    `json:"sessions"`
	Members     []Member     `json:"members"`
	Presence    []Presence   `json:"presence"`
}

func emptyMemory() *memoryData {
	return &memoryData{
		Requests:    []Request{},
		Friendships: []Friendship{},
		Sessions:    []Session{},
		Members:     []Member{},
		Presence:    []Presence{},
	}
}

type memoryStore struct {
	mu       sync.Mutex
	data     *memoryData
	owner    atomic.Uint64
	onChange func()
}

func NewMemoryStore() Store {
	return &memoryStore{data: emptyMemory()}
}

func (s *memoryStore) InTx(ctx context.Context, fn func(Store) error) error {
	if err := ctx.Err(); err != nil {
		return err
	}
	gid := currentGID()
	if gid != 0 && s.owner.Load() == gid {
		return fn(s)
	}
	s.mu.Lock()
	s.owner.Store(gid)
	defer func() {
		s.owner.Store(0)
		s.mu.Unlock()
	}()
	snap := cloneMemory(s.data)
	err := fn(s)
	if err != nil {
		*s.data = *snap
		return err
	}
	if s.onChange != nil {
		s.onChange()
	}
	return nil
}

func currentGID() uint64 {
	var buf [64]byte
	n := runtime.Stack(buf[:], false)
	seenSpace := false
	var id uint64
	for i := 0; i < n; i++ {
		c := buf[i]
		if c == ' ' {
			if seenSpace {
				break
			}
			seenSpace = true
			continue
		}
		if !seenSpace {
			continue
		}
		if c < '0' || c > '9' {
			break
		}
		id = id*10 + uint64(c-'0')
	}
	return id
}

func cloneMemory(data *memoryData) *memoryData {
	raw, err := json.Marshal(data)
	if err != nil {
		return emptyMemory()
	}
	next := emptyMemory()
	if err := json.Unmarshal(raw, next); err != nil {
		return emptyMemory()
	}
	return next
}

func (s *memoryStore) locked(fn func() error) error {
	gid := currentGID()
	if gid != 0 && s.owner.Load() == gid {
		return fn()
	}
	s.mu.Lock()
	defer s.mu.Unlock()
	return fn()
}

func (s *memoryStore) InsertRequest(_ context.Context, row Request) error {
	return s.locked(func() error {
		s.data.Requests = append(s.data.Requests, row)
		return nil
	})
}

func (s *memoryStore) UpdateRequest(_ context.Context, row Request) error {
	return s.locked(func() error {
		for i := range s.data.Requests {
			if s.data.Requests[i].ID == row.ID {
				s.data.Requests[i] = row
				return nil
			}
		}
		return errCode("not_found", "friend request was not found")
	})
}

func (s *memoryStore) FindRequest(_ context.Context, id string) (*Request, error) {
	var found *Request
	err := s.locked(func() error {
		for i := range s.data.Requests {
			if s.data.Requests[i].ID == id {
				row := s.data.Requests[i]
				found = &row
				return nil
			}
		}
		return nil
	})
	return found, err
}

func (s *memoryStore) RequestsTouching(_ context.Context, userID string) ([]Request, error) {
	var rows []Request
	err := s.locked(func() error {
		for _, row := range s.data.Requests {
			if row.From == userID || row.To == userID {
				rows = append(rows, row)
			}
		}
		return nil
	})
	if rows == nil {
		rows = []Request{}
	}
	return rows, err
}

func (s *memoryStore) InsertFriendship(_ context.Context, row Friendship) error {
	return s.locked(func() error {
		s.data.Friendships = append(s.data.Friendships, row)
		return nil
	})
}

func (s *memoryStore) DeleteFriendship(_ context.Context, userA, userB string) error {
	return s.locked(func() error {
		kept := s.data.Friendships[:0]
		for _, row := range s.data.Friendships {
			if row.UserA == userA && row.UserB == userB {
				continue
			}
			kept = append(kept, row)
		}
		s.data.Friendships = kept
		return nil
	})
}

func (s *memoryStore) FriendshipsOf(_ context.Context, userID string) ([]Friendship, error) {
	var rows []Friendship
	err := s.locked(func() error {
		for _, row := range s.data.Friendships {
			if row.UserA == userID || row.UserB == userID {
				rows = append(rows, row)
			}
		}
		return nil
	})
	if rows == nil {
		rows = []Friendship{}
	}
	return rows, err
}

func (s *memoryStore) InsertSession(_ context.Context, row Session) error {
	return s.locked(func() error {
		s.data.Sessions = append(s.data.Sessions, row)
		return nil
	})
}

func (s *memoryStore) UpdateSession(_ context.Context, row Session) error {
	return s.locked(func() error {
		for i := range s.data.Sessions {
			if s.data.Sessions[i].ID == row.ID {
				s.data.Sessions[i] = row
				return nil
			}
		}
		return errCode("not_found", "live session was not found")
	})
}

func (s *memoryStore) FindSession(_ context.Context, id string) (*Session, error) {
	var found *Session
	err := s.locked(func() error {
		for i := range s.data.Sessions {
			if s.data.Sessions[i].ID == id {
				row := s.data.Sessions[i]
				found = &row
				return nil
			}
		}
		return nil
	})
	return found, err
}

func (s *memoryStore) InsertMember(_ context.Context, row Member) error {
	return s.locked(func() error {
		s.data.Members = append(s.data.Members, row)
		return nil
	})
}

func (s *memoryStore) UpdateMember(_ context.Context, row Member) error {
	return s.locked(func() error {
		for i := range s.data.Members {
			if s.data.Members[i].SessionID == row.SessionID && s.data.Members[i].UserID == row.UserID {
				s.data.Members[i] = row
				return nil
			}
		}
		return errCode("not_found", "session member was not found")
	})
}

func (s *memoryStore) Members(_ context.Context, sessionID string) ([]Member, error) {
	var rows []Member
	err := s.locked(func() error {
		for _, row := range s.data.Members {
			if row.SessionID == sessionID {
				rows = append(rows, row)
			}
		}
		return nil
	})
	if rows == nil {
		rows = []Member{}
	}
	return rows, err
}

func (s *memoryStore) Memberships(_ context.Context, userID string) ([]Member, error) {
	var rows []Member
	err := s.locked(func() error {
		for _, row := range s.data.Members {
			if row.UserID == userID {
				rows = append(rows, row)
			}
		}
		return nil
	})
	if rows == nil {
		rows = []Member{}
	}
	return rows, err
}

func (s *memoryStore) UpsertPresence(_ context.Context, row Presence) error {
	return s.locked(func() error {
		for i := range s.data.Presence {
			if s.data.Presence[i].SessionID == row.SessionID && s.data.Presence[i].UserID == row.UserID {
				s.data.Presence[i] = row
				return nil
			}
		}
		s.data.Presence = append(s.data.Presence, row)
		return nil
	})
}

func (s *memoryStore) DeletePresence(_ context.Context, sessionID, userID string) error {
	return s.locked(func() error {
		kept := s.data.Presence[:0]
		for _, row := range s.data.Presence {
			if row.SessionID == sessionID && row.UserID == userID {
				continue
			}
			kept = append(kept, row)
		}
		s.data.Presence = kept
		return nil
	})
}

func (s *memoryStore) Presence(_ context.Context, sessionID string) ([]Presence, error) {
	var rows []Presence
	err := s.locked(func() error {
		for _, row := range s.data.Presence {
			if row.SessionID == sessionID {
				rows = append(rows, row)
			}
		}
		return nil
	})
	if rows == nil {
		rows = []Presence{}
	}
	return rows, err
}
