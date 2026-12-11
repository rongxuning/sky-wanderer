package sport

import (
	"context"
	"encoding/json"
	"strings"

	"github.com/jackc/pgx/v5"
	"github.com/jackc/pgx/v5/pgconn"
	"github.com/jackc/pgx/v5/pgxpool"
)

func OpenPostgres(ctx context.Context, queryURL, migrateURL string) (Store, func(), error) {
	queryURL = strings.TrimSpace(queryURL)
	migrateURL = strings.TrimSpace(migrateURL)
	if migrateURL == "" {
		migrateURL = queryURL
	}
	pool, err := newPool(ctx, queryURL)
	if err != nil {
		return nil, nil, err
	}
	migrator := sqlRunner(pool)
	var extra *pgxpool.Pool
	if migrateURL != queryURL {
		extra, err = newPool(ctx, migrateURL)
		if err != nil {
			pool.Close()
			return nil, nil, err
		}
		migrator = extra
	}
	if err := migrateSQL(ctx, migrator); err != nil {
		if extra != nil {
			extra.Close()
		}
		pool.Close()
		return nil, nil, err
	}
	if extra != nil {
		extra.Close()
	}
	return &pgStore{pool: pool, q: pool}, pool.Close, nil
}

func newPool(ctx context.Context, rawURL string) (*pgxpool.Pool, error) {
	cfg, err := pgxpool.ParseConfig(rawURL)
	if err != nil {
		return nil, err
	}
	cfg.ConnConfig.DefaultQueryExecMode = pgx.QueryExecModeSimpleProtocol
	if cfg.MaxConns == 0 || cfg.MaxConns > 4 {
		cfg.MaxConns = 4
	}
	return pgxpool.NewWithConfig(ctx, cfg)
}

type pgQuery interface {
	Exec(ctx context.Context, sql string, arguments ...any) (pgconn.CommandTag, error)
	Query(ctx context.Context, sql string, args ...any) (pgx.Rows, error)
	QueryRow(ctx context.Context, sql string, args ...any) pgx.Row
}

type pgStore struct {
	pool *pgxpool.Pool
	q    pgQuery
}

func (s *pgStore) InTx(ctx context.Context, fn func(Store) error) error {
	if s.pool == nil {
		return fn(s)
	}
	tx, err := s.pool.Begin(ctx)
	if err != nil {
		return err
	}
	defer func() { _ = tx.Rollback(ctx) }()
	if err := fn(&pgStore{q: tx}); err != nil {
		return err
	}
	return tx.Commit(ctx)
}

func (s *pgStore) InsertRequest(ctx context.Context, row Request) error {
	_, err := s.q.Exec(ctx, `INSERT INTO friend_requests (id, from_user_id, to_user_id, status, created_at)
		VALUES ($1, $2, $3, $4, $5)`, row.ID, row.From, row.To, row.Status, row.CreatedAt)
	return err
}

func (s *pgStore) UpdateRequest(ctx context.Context, row Request) error {
	tag, err := s.q.Exec(ctx, `UPDATE friend_requests SET status = $2 WHERE id = $1`, row.ID, row.Status)
	if err != nil {
		return err
	}
	if tag.RowsAffected() == 0 {
		return errCode("not_found", "friend request was not found")
	}
	return nil
}

func (s *pgStore) FindRequest(ctx context.Context, id string) (*Request, error) {
	row := s.q.QueryRow(ctx, `SELECT id, from_user_id, to_user_id, status, created_at FROM friend_requests WHERE id = $1`, id)
	var found Request
	err := row.Scan(&found.ID, &found.From, &found.To, &found.Status, &found.CreatedAt)
	if err == pgx.ErrNoRows {
		return nil, nil
	}
	if err != nil {
		return nil, err
	}
	return &found, nil
}

func (s *pgStore) RequestsTouching(ctx context.Context, userID string) ([]Request, error) {
	rows, err := s.q.Query(ctx, `SELECT id, from_user_id, to_user_id, status, created_at
		FROM friend_requests WHERE from_user_id = $1 OR to_user_id = $1`, userID)
	if err != nil {
		return nil, err
	}
	defer rows.Close()
	return collectRequests(rows)
}

func (s *pgStore) InsertFriendship(ctx context.Context, row Friendship) error {
	_, err := s.q.Exec(ctx, `INSERT INTO friendships (user_a, user_b, created_at) VALUES ($1, $2, $3)`,
		row.UserA, row.UserB, row.CreatedAt)
	return err
}

func (s *pgStore) DeleteFriendship(ctx context.Context, userA, userB string) error {
	_, err := s.q.Exec(ctx, `DELETE FROM friendships WHERE user_a = $1 AND user_b = $2`, userA, userB)
	return err
}

func (s *pgStore) FriendshipsOf(ctx context.Context, userID string) ([]Friendship, error) {
	rows, err := s.q.Query(ctx, `SELECT user_a, user_b, created_at FROM friendships WHERE user_a = $1 OR user_b = $1`, userID)
	if err != nil {
		return nil, err
	}
	defer rows.Close()
	var found []Friendship
	for rows.Next() {
		var row Friendship
		if err := rows.Scan(&row.UserA, &row.UserB, &row.CreatedAt); err != nil {
			return nil, err
		}
		found = append(found, row)
	}
	if found == nil {
		found = []Friendship{}
	}
	return found, rows.Err()
}

func (s *pgStore) InsertSession(ctx context.Context, row Session) error {
	raw, err := routeJSON(row.Route)
	if err != nil {
		return err
	}
	_, err = s.q.Exec(ctx, `INSERT INTO live_sessions
		(id, host_user_id, sport, route_name, route, status, created_at, expires_at)
		VALUES ($1, $2, $3, $4, $5::jsonb, $6, $7, $8)`,
		row.ID, row.HostUserID, row.Sport, row.RouteName, raw, row.Status, row.CreatedAt, row.ExpiresAt)
	return err
}

func (s *pgStore) UpdateSession(ctx context.Context, row Session) error {
	raw, err := routeJSON(row.Route)
	if err != nil {
		return err
	}
	tag, err := s.q.Exec(ctx, `UPDATE live_sessions
		SET sport = $2, route_name = $3, route = $4::jsonb, status = $5, expires_at = $6
		WHERE id = $1`, row.ID, row.Sport, row.RouteName, raw, row.Status, row.ExpiresAt)
	if err != nil {
		return err
	}
	if tag.RowsAffected() == 0 {
		return errCode("not_found", "live session was not found")
	}
	return nil
}

func (s *pgStore) FindSession(ctx context.Context, id string) (*Session, error) {
	row := s.q.QueryRow(ctx, `SELECT id, host_user_id, sport, route_name, route, status, created_at, expires_at
		FROM live_sessions WHERE id = $1`, id)
	return scanSession(row)
}

func (s *pgStore) InsertMember(ctx context.Context, row Member) error {
	_, err := s.q.Exec(ctx, `INSERT INTO live_members
		(session_id, user_id, role, invite_status, use_host_route, workout_state)
		VALUES ($1, $2, $3, $4, $5, $6)`,
		row.SessionID, row.UserID, row.Role, row.InviteStatus, row.UseHostRoute, row.WorkoutState)
	return err
}

func (s *pgStore) UpdateMember(ctx context.Context, row Member) error {
	tag, err := s.q.Exec(ctx, `UPDATE live_members
		SET role = $3, invite_status = $4, use_host_route = $5, workout_state = $6
		WHERE session_id = $1 AND user_id = $2`,
		row.SessionID, row.UserID, row.Role, row.InviteStatus, row.UseHostRoute, row.WorkoutState)
	if err != nil {
		return err
	}
	if tag.RowsAffected() == 0 {
		return errCode("not_found", "session member was not found")
	}
	return nil
}

func (s *pgStore) Members(ctx context.Context, sessionID string) ([]Member, error) {
	rows, err := s.q.Query(ctx, `SELECT session_id, user_id, role, invite_status, use_host_route, workout_state
		FROM live_members WHERE session_id = $1`, sessionID)
	if err != nil {
		return nil, err
	}
	defer rows.Close()
	return collectMembers(rows)
}

func (s *pgStore) Memberships(ctx context.Context, userID string) ([]Member, error) {
	rows, err := s.q.Query(ctx, `SELECT session_id, user_id, role, invite_status, use_host_route, workout_state
		FROM live_members WHERE user_id = $1`, userID)
	if err != nil {
		return nil, err
	}
	defer rows.Close()
	return collectMembers(rows)
}

func (s *pgStore) UpsertPresence(ctx context.Context, row Presence) error {
	_, err := s.q.Exec(ctx, `INSERT INTO live_presence
		(session_id, user_id, state, latitude, longitude, pace_sec_per_km, heart_rate, cadence, updated_at)
		VALUES ($1, $2, $3, $4, $5, $6, $7, $8, $9)
		ON CONFLICT (session_id, user_id) DO UPDATE SET
			state = EXCLUDED.state,
			latitude = EXCLUDED.latitude,
			longitude = EXCLUDED.longitude,
			pace_sec_per_km = EXCLUDED.pace_sec_per_km,
			heart_rate = EXCLUDED.heart_rate,
			cadence = EXCLUDED.cadence,
			updated_at = EXCLUDED.updated_at`,
		row.SessionID, row.UserID, row.State, row.Latitude, row.Longitude,
		row.PaceSecPerKm, row.HeartRate, row.Cadence, row.UpdatedAt)
	return err
}

func (s *pgStore) DeletePresence(ctx context.Context, sessionID, userID string) error {
	_, err := s.q.Exec(ctx, `DELETE FROM live_presence WHERE session_id = $1 AND user_id = $2`, sessionID, userID)
	return err
}

func (s *pgStore) Presence(ctx context.Context, sessionID string) ([]Presence, error) {
	rows, err := s.q.Query(ctx, `SELECT session_id, user_id, state, latitude, longitude,
		pace_sec_per_km, heart_rate, cadence, updated_at
		FROM live_presence WHERE session_id = $1`, sessionID)
	if err != nil {
		return nil, err
	}
	defer rows.Close()
	var found []Presence
	for rows.Next() {
		var row Presence
		if err := rows.Scan(&row.SessionID, &row.UserID, &row.State, &row.Latitude, &row.Longitude,
			&row.PaceSecPerKm, &row.HeartRate, &row.Cadence, &row.UpdatedAt); err != nil {
			return nil, err
		}
		found = append(found, row)
	}
	if found == nil {
		found = []Presence{}
	}
	return found, rows.Err()
}

func collectRequests(rows pgx.Rows) ([]Request, error) {
	var found []Request
	for rows.Next() {
		var row Request
		if err := rows.Scan(&row.ID, &row.From, &row.To, &row.Status, &row.CreatedAt); err != nil {
			return nil, err
		}
		found = append(found, row)
	}
	if found == nil {
		found = []Request{}
	}
	return found, rows.Err()
}

func collectMembers(rows pgx.Rows) ([]Member, error) {
	var found []Member
	for rows.Next() {
		var row Member
		if err := rows.Scan(&row.SessionID, &row.UserID, &row.Role, &row.InviteStatus, &row.UseHostRoute, &row.WorkoutState); err != nil {
			return nil, err
		}
		found = append(found, row)
	}
	if found == nil {
		found = []Member{}
	}
	return found, rows.Err()
}

type rowScanner interface {
	Scan(dest ...any) error
}

func scanSession(row rowScanner) (*Session, error) {
	var found Session
	var raw []byte
	err := row.Scan(&found.ID, &found.HostUserID, &found.Sport, &found.RouteName, &raw, &found.Status, &found.CreatedAt, &found.ExpiresAt)
	if err == pgx.ErrNoRows {
		return nil, nil
	}
	if err != nil {
		return nil, err
	}
	if len(raw) > 0 && string(raw) != "null" {
		if err := json.Unmarshal(raw, &found.Route); err != nil {
			return nil, err
		}
	}
	return &found, nil
}

func routeJSON(points []Point) (any, error) {
	if points == nil {
		return nil, nil
	}
	raw, err := json.Marshal(points)
	if err != nil {
		return nil, err
	}
	return string(raw), nil
}
