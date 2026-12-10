package community

import (
	"context"
	"errors"
	"fmt"
	"hash/fnv"
	"strings"
	"time"

	"github.com/jackc/pgx/v5"
	"github.com/jackc/pgx/v5/pgconn"
	"github.com/jackc/pgx/v5/pgxpool"
)

func OpenPostgres(ctx context.Context, queryURL, migrateURL string) (Repository, func(), error) {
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
	return &pgRepo{pool: pool, q: pool}, pool.Close, nil
}

func newPool(ctx context.Context, rawURL string) (*pgxpool.Pool, error) {
	cfg, err := pgxpool.ParseConfig(rawURL)
	if err != nil {
		return nil, err
	}
	// Neon’s pooled endpoint is PgBouncer in transaction mode. Prepared
	// statements do not survive that, so use the simple protocol.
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

type pgRepo struct {
	pool *pgxpool.Pool
	q    pgQuery
}

func (r *pgRepo) InTx(ctx context.Context, fn func(Repository) error) error {
	if r.pool == nil {
		return fn(r)
	}
	tx, err := r.pool.Begin(ctx)
	if err != nil {
		return err
	}
	defer func() { _ = tx.Rollback(ctx) }()
	if err := fn(&pgRepo{q: tx}); err != nil {
		return err
	}
	return tx.Commit(ctx)
}

func (r *pgRepo) InsertFriendRequest(ctx context.Context, req FriendRequest) error {
	created, err := parseTime(req.CreatedAt)
	if err != nil {
		return err
	}
	resolved, err := nullableTime(req.ResolvedAt)
	if err != nil {
		return err
	}
	_, err = r.q.Exec(ctx, `INSERT INTO friend_requests (
		id, from_user_id, to_user_id, status, created_at, resolved_at
	) VALUES ($1, $2, $3, $4, $5, $6)`,
		req.ID, req.FromUserID, req.ToUserID, req.Status, created, resolved)
	return mapFriendRequestInsertErr(err)
}

func mapFriendRequestInsertErr(err error) error {
	var pgErr *pgconn.PgError
	if errors.As(err, &pgErr) && pgErr.Code == "23505" {
		return errf("request_pending", "a friend request is already pending")
	}
	return err
}

func (r *pgRepo) lockFriendPair(ctx context.Context, a, b string) error {
	_, err := r.q.Exec(ctx, `SELECT pg_advisory_xact_lock($1)`, friendPairLockKey(a, b))
	return err
}

func (r *pgRepo) lockTeam(ctx context.Context, teamID string) error {
	_, err := r.q.Exec(ctx, `SELECT pg_advisory_xact_lock($1)`, teamLockKey(teamID))
	return err
}

func friendPairLockKey(a, b string) int64 {
	left, right := Pair(a, b)
	h := fnv.New64a()
	_, _ = h.Write([]byte(left))
	_, _ = h.Write([]byte{0})
	_, _ = h.Write([]byte(right))
	return int64(h.Sum64())
}

func teamLockKey(teamID string) int64 {
	h := fnv.New64a()
	_, _ = h.Write([]byte("team:"))
	_, _ = h.Write([]byte(teamID))
	return int64(h.Sum64())
}

func (r *pgRepo) FindFriendRequest(ctx context.Context, id string) (*FriendRequest, error) {
	row := r.q.QueryRow(ctx, `SELECT `+friendRequestColumns+` FROM friend_requests WHERE id = $1`, id)
	req, err := scanFriendRequest(row)
	if errors.Is(err, pgx.ErrNoRows) {
		return nil, nil
	}
	if err != nil {
		return nil, err
	}
	return &req, nil
}

func (r *pgRepo) FindPendingRequest(ctx context.Context, fromID, toID string) (*FriendRequest, error) {
	row := r.q.QueryRow(ctx, `SELECT `+friendRequestColumns+`
		FROM friend_requests
		WHERE from_user_id = $1 AND to_user_id = $2 AND status = $3
		LIMIT 1`, fromID, toID, FriendRequestStatusPending)
	req, err := scanFriendRequest(row)
	if errors.Is(err, pgx.ErrNoRows) {
		return nil, nil
	}
	if err != nil {
		return nil, err
	}
	return &req, nil
}

func (r *pgRepo) ListFriendRequestsTo(ctx context.Context, userID string) ([]FriendRequest, error) {
	return r.listFriendRequests(ctx, `SELECT `+friendRequestColumns+`
		FROM friend_requests WHERE to_user_id = $1 ORDER BY created_at, id`, userID)
}

func (r *pgRepo) ListFriendRequestsFrom(ctx context.Context, userID string) ([]FriendRequest, error) {
	return r.listFriendRequests(ctx, `SELECT `+friendRequestColumns+`
		FROM friend_requests WHERE from_user_id = $1 ORDER BY created_at, id`, userID)
}

func (r *pgRepo) listFriendRequests(ctx context.Context, sql string, userID string) ([]FriendRequest, error) {
	rows, err := r.q.Query(ctx, sql, userID)
	if err != nil {
		return nil, err
	}
	defer rows.Close()
	out := []FriendRequest{}
	for rows.Next() {
		req, err := scanFriendRequest(rows)
		if err != nil {
			return nil, err
		}
		out = append(out, req)
	}
	return out, rows.Err()
}

func (r *pgRepo) UpdateFriendRequest(ctx context.Context, req FriendRequest) error {
	created, err := parseTime(req.CreatedAt)
	if err != nil {
		return err
	}
	resolved, err := nullableTime(req.ResolvedAt)
	if err != nil {
		return err
	}
	if req.Status == FriendRequestStatusAccepted || req.Status == FriendRequestStatusRejected {
		tag, err := r.q.Exec(ctx, `UPDATE friend_requests SET
			from_user_id = $2,
			to_user_id = $3,
			status = $4,
			created_at = $5,
			resolved_at = $6
			WHERE id = $1 AND status = 'pending'`,
			req.ID, req.FromUserID, req.ToUserID, req.Status, created, resolved)
		if err != nil {
			return err
		}
		if tag.RowsAffected() == 0 {
			return errf("forbidden", "friend request is not pending")
		}
		return nil
	}
	_, err = r.q.Exec(ctx, `UPDATE friend_requests SET
		from_user_id = $2,
		to_user_id = $3,
		status = $4,
		created_at = $5,
		resolved_at = $6
		WHERE id = $1`,
		req.ID, req.FromUserID, req.ToUserID, req.Status, created, resolved)
	return err
}

func (r *pgRepo) UpsertFriendship(ctx context.Context, row Friendship) error {
	a, b := Pair(row.UserA, row.UserB)
	if a == b {
		return fmt.Errorf("community: friendship requires two users")
	}
	created, err := parseTime(row.CreatedAt)
	if err != nil {
		return err
	}
	_, err = r.q.Exec(ctx, `INSERT INTO friendships (user_a, user_b, created_at)
		VALUES ($1, $2, $3)
		ON CONFLICT (user_a, user_b) DO UPDATE SET created_at = EXCLUDED.created_at`,
		a, b, created)
	return err
}

func (r *pgRepo) DeleteFriendship(ctx context.Context, userA, userB string) error {
	a, b := Pair(userA, userB)
	_, err := r.q.Exec(ctx, `DELETE FROM friendships WHERE user_a = $1 AND user_b = $2`, a, b)
	return err
}

func (r *pgRepo) ListFriendIDs(ctx context.Context, userID string) ([]string, error) {
	rows, err := r.q.Query(ctx, `SELECT CASE WHEN user_a = $1 THEN user_b ELSE user_a END AS friend_id
		FROM friendships
		WHERE user_a = $1 OR user_b = $1
		ORDER BY friend_id`, userID)
	if err != nil {
		return nil, err
	}
	defer rows.Close()
	ids := []string{}
	for rows.Next() {
		var id string
		if err := rows.Scan(&id); err != nil {
			return nil, err
		}
		ids = append(ids, id)
	}
	return ids, rows.Err()
}

func (r *pgRepo) AreFriends(ctx context.Context, userID, otherID string) (bool, error) {
	a, b := Pair(userID, otherID)
	if a == b {
		return false, nil
	}
	var ok bool
	err := r.q.QueryRow(ctx, `SELECT EXISTS (
		SELECT 1 FROM friendships WHERE user_a = $1 AND user_b = $2
	)`, a, b).Scan(&ok)
	return ok, err
}

func (r *pgRepo) InsertTeam(ctx context.Context, team Team) error {
	created, err := parseTime(team.CreatedAt)
	if err != nil {
		return err
	}
	_, err = r.q.Exec(ctx, `INSERT INTO teams (
		id, name, avatar_url, created_by, created_at, member_limit, join_mode
	) VALUES ($1, $2, $3, $4, $5, $6, $7)`,
		team.ID, team.Name, nullableString(team.AvatarURL), team.CreatedBy, created, team.MemberLimit, team.JoinMode)
	return err
}

func (r *pgRepo) FindTeam(ctx context.Context, id string) (*Team, error) {
	row := r.q.QueryRow(ctx, `SELECT `+teamColumns+` FROM teams WHERE id = $1`, id)
	team, err := scanTeam(row)
	if errors.Is(err, pgx.ErrNoRows) {
		return nil, nil
	}
	if err != nil {
		return nil, err
	}
	return &team, nil
}

func (r *pgRepo) DeleteTeam(ctx context.Context, teamID string) error {
	_, err := r.q.Exec(ctx, `DELETE FROM teams WHERE id = $1`, teamID)
	return err
}

func (r *pgRepo) InsertMember(ctx context.Context, m TeamMember) error {
	joined, err := parseTime(m.JoinedAt)
	if err != nil {
		return err
	}
	_, err = r.q.Exec(ctx, `INSERT INTO team_members (team_id, user_id, role, joined_at)
		VALUES ($1, $2, $3, $4)`, m.TeamID, m.UserID, m.Role, joined)
	return err
}

func (r *pgRepo) DeleteMember(ctx context.Context, teamID, userID string) error {
	_, err := r.q.Exec(ctx, `DELETE FROM team_members WHERE team_id = $1 AND user_id = $2`, teamID, userID)
	return err
}

func (r *pgRepo) ListMembers(ctx context.Context, teamID string) ([]TeamMember, error) {
	rows, err := r.q.Query(ctx, `SELECT team_id, user_id, role, joined_at
		FROM team_members WHERE team_id = $1 ORDER BY joined_at, user_id`, teamID)
	if err != nil {
		return nil, err
	}
	defer rows.Close()
	out := []TeamMember{}
	for rows.Next() {
		member, err := scanMember(rows)
		if err != nil {
			return nil, err
		}
		out = append(out, member)
	}
	return out, rows.Err()
}

func (r *pgRepo) ListTeamsForUser(ctx context.Context, userID string) ([]Team, error) {
	rows, err := r.q.Query(ctx, `SELECT t.id, t.name, t.avatar_url, t.created_by, t.created_at, t.member_limit, t.join_mode
		FROM teams t
		JOIN team_members m ON m.team_id = t.id
		WHERE m.user_id = $1
		ORDER BY t.created_at, t.id`, userID)
	if err != nil {
		return nil, err
	}
	defer rows.Close()
	out := []Team{}
	for rows.Next() {
		team, err := scanTeam(rows)
		if err != nil {
			return nil, err
		}
		out = append(out, team)
	}
	return out, rows.Err()
}

func (r *pgRepo) FindMember(ctx context.Context, teamID, userID string) (*TeamMember, error) {
	row := r.q.QueryRow(ctx, `SELECT team_id, user_id, role, joined_at
		FROM team_members WHERE team_id = $1 AND user_id = $2`, teamID, userID)
	member, err := scanMember(row)
	if errors.Is(err, pgx.ErrNoRows) {
		return nil, nil
	}
	if err != nil {
		return nil, err
	}
	return &member, nil
}

func (r *pgRepo) InsertInvite(ctx context.Context, inv TeamInvite) error {
	created, err := parseTime(inv.CreatedAt)
	if err != nil {
		return err
	}
	expires, err := nullableTime(inv.ExpiresAt)
	if err != nil {
		return err
	}
	_, err = r.q.Exec(ctx, `INSERT INTO team_invites (
		id, team_id, code, invited_user_id, created_by, expires_at, created_at
	) VALUES ($1, $2, $3, $4, $5, $6, $7)`,
		inv.ID, inv.TeamID, nullableText(inv.Code), nullableString(inv.InvitedUserID), inv.CreatedBy, expires, created)
	return err
}

func (r *pgRepo) FindInviteByCode(ctx context.Context, code string) (*TeamInvite, error) {
	if strings.TrimSpace(code) == "" {
		return nil, nil
	}
	row := r.q.QueryRow(ctx, `SELECT `+inviteColumns+` FROM team_invites WHERE code = $1`, code)
	inv, err := scanInvite(row)
	if errors.Is(err, pgx.ErrNoRows) {
		return nil, nil
	}
	if err != nil {
		return nil, err
	}
	return &inv, nil
}

func (r *pgRepo) DeleteInvitesByTeam(ctx context.Context, teamID string) error {
	_, err := r.q.Exec(ctx, `DELETE FROM team_invites WHERE team_id = $1`, teamID)
	return err
}

func (r *pgRepo) reassignUserData(ctx context.Context, from, to string) error {
	if _, err := r.q.Exec(ctx, `DELETE FROM friend_requests AS loser
		WHERE loser.status = 'pending'
		  AND (loser.from_user_id = $1 OR loser.to_user_id = $1)
		  AND EXISTS (
		    SELECT 1 FROM friend_requests AS keeper
		    WHERE keeper.id <> loser.id
		      AND keeper.status = 'pending'
		      AND NOT (keeper.from_user_id = $1 OR keeper.to_user_id = $1)
		      AND (
		        (
		          keeper.from_user_id = (CASE WHEN loser.from_user_id = $1 THEN $2 ELSE loser.from_user_id END)
		          AND keeper.to_user_id = (CASE WHEN loser.to_user_id = $1 THEN $2 ELSE loser.to_user_id END)
		        )
		        OR (
		          keeper.from_user_id = (CASE WHEN loser.to_user_id = $1 THEN $2 ELSE loser.to_user_id END)
		          AND keeper.to_user_id = (CASE WHEN loser.from_user_id = $1 THEN $2 ELSE loser.from_user_id END)
		        )
		      )
		  )`, from, to); err != nil {
		return err
	}
	if _, err := r.q.Exec(ctx, `DELETE FROM friend_requests
		WHERE (from_user_id = $1 AND to_user_id = $2)
		   OR (from_user_id = $2 AND to_user_id = $1)
		   OR (from_user_id = $1 AND to_user_id = $1)`, from, to); err != nil {
		return err
	}
	if _, err := r.q.Exec(ctx, `UPDATE friend_requests SET from_user_id = $2 WHERE from_user_id = $1`, from, to); err != nil {
		return err
	}
	if _, err := r.q.Exec(ctx, `UPDATE friend_requests SET to_user_id = $2 WHERE to_user_id = $1`, from, to); err != nil {
		return err
	}
	// Collapse opposite pending pairs that involve the survivor only.
	if _, err := r.q.Exec(ctx, `DELETE FROM friend_requests AS a
		WHERE a.status = 'pending'
		  AND (a.from_user_id = $1 OR a.to_user_id = $1)
		  AND EXISTS (
		    SELECT 1 FROM friend_requests AS b
		    WHERE b.status = 'pending'
		      AND b.from_user_id = a.to_user_id
		      AND b.to_user_id = a.from_user_id
		      AND b.id < a.id
		  )`, to); err != nil {
		return err
	}
	if _, err := r.q.Exec(ctx, `WITH moved AS (
		DELETE FROM friendships
		WHERE user_a = $1 OR user_b = $1
		RETURNING CASE WHEN user_a = $1 THEN user_b ELSE user_a END AS other, created_at
	)
	INSERT INTO friendships (user_a, user_b, created_at)
	SELECT CASE WHEN other < $2 THEN other ELSE $2 END,
	       CASE WHEN other < $2 THEN $2 ELSE other END,
	       created_at
	FROM moved
	WHERE other <> $2
	ON CONFLICT (user_a, user_b) DO NOTHING`, from, to); err != nil {
		return err
	}
	if _, err := r.q.Exec(ctx, `UPDATE team_members AS survivor
		SET role = loser.role
		FROM team_members AS loser
		WHERE loser.user_id = $1
		  AND survivor.user_id = $2
		  AND loser.team_id = survivor.team_id
		  AND (CASE loser.role WHEN 'owner' THEN 3 WHEN 'admin' THEN 2 WHEN 'member' THEN 1 ELSE 0 END)
		    > (CASE survivor.role WHEN 'owner' THEN 3 WHEN 'admin' THEN 2 WHEN 'member' THEN 1 ELSE 0 END)`, from, to); err != nil {
		return err
	}
	if _, err := r.q.Exec(ctx, `DELETE FROM team_members AS loser
		USING team_members AS master
		WHERE loser.user_id = $1 AND master.user_id = $2 AND loser.team_id = master.team_id`, from, to); err != nil {
		return err
	}
	if _, err := r.q.Exec(ctx, `UPDATE team_members SET user_id = $2 WHERE user_id = $1`, from, to); err != nil {
		return err
	}
	if _, err := r.q.Exec(ctx, `UPDATE team_invites SET invited_user_id = $2 WHERE invited_user_id = $1`, from, to); err != nil {
		return err
	}
	if _, err := r.q.Exec(ctx, `UPDATE team_invites SET created_by = $2 WHERE created_by = $1`, from, to); err != nil {
		return err
	}
	_, err := r.q.Exec(ctx, `UPDATE teams SET created_by = $2 WHERE created_by = $1`, from, to)
	return err
}

const friendRequestColumns = "id, from_user_id, to_user_id, status, created_at, resolved_at"
const teamColumns = "id, name, avatar_url, created_by, created_at, member_limit, join_mode"
const inviteColumns = "id, team_id, code, invited_user_id, created_by, expires_at, created_at"

type rowScanner interface {
	Scan(dest ...any) error
}

func scanFriendRequest(row rowScanner) (FriendRequest, error) {
	var req FriendRequest
	var created time.Time
	var resolved *time.Time
	if err := row.Scan(&req.ID, &req.FromUserID, &req.ToUserID, &req.Status, &created, &resolved); err != nil {
		return FriendRequest{}, err
	}
	req.CreatedAt = formatTime(created)
	if resolved != nil {
		value := formatTime(*resolved)
		req.ResolvedAt = &value
	}
	return req, nil
}

func scanTeam(row rowScanner) (Team, error) {
	var team Team
	var created time.Time
	if err := row.Scan(&team.ID, &team.Name, &team.AvatarURL, &team.CreatedBy, &created, &team.MemberLimit, &team.JoinMode); err != nil {
		return Team{}, err
	}
	team.CreatedAt = formatTime(created)
	return team, nil
}

func scanMember(row rowScanner) (TeamMember, error) {
	var member TeamMember
	var joined time.Time
	if err := row.Scan(&member.TeamID, &member.UserID, &member.Role, &joined); err != nil {
		return TeamMember{}, err
	}
	member.JoinedAt = formatTime(joined)
	return member, nil
}

func scanInvite(row rowScanner) (TeamInvite, error) {
	var inv TeamInvite
	var code *string
	var expires *time.Time
	var created time.Time
	if err := row.Scan(&inv.ID, &inv.TeamID, &code, &inv.InvitedUserID, &inv.CreatedBy, &expires, &created); err != nil {
		return TeamInvite{}, err
	}
	if code != nil {
		inv.Code = *code
	}
	if expires != nil {
		value := formatTime(*expires)
		inv.ExpiresAt = &value
	}
	inv.CreatedAt = formatTime(created)
	return inv, nil
}

func parseTime(value string) (time.Time, error) {
	if strings.TrimSpace(value) == "" {
		return time.Time{}, fmt.Errorf("community: time is required")
	}
	for _, layout := range []string{
		time.RFC3339Nano,
		time.RFC3339,
		"2006-01-02T15:04:05.000Z07:00",
		"2006-01-02T15:04:05.000Z",
	} {
		if parsed, err := time.Parse(layout, value); err == nil {
			return parsed, nil
		}
	}
	return time.Time{}, fmt.Errorf("community: bad time %q", value)
}

func nullableTime(value *string) (any, error) {
	if value == nil || strings.TrimSpace(*value) == "" {
		return nil, nil
	}
	parsed, err := parseTime(*value)
	if err != nil {
		return nil, err
	}
	return parsed, nil
}

func nullableString(value *string) any {
	if value == nil || strings.TrimSpace(*value) == "" {
		return nil
	}
	return *value
}

func nullableText(value string) any {
	if strings.TrimSpace(value) == "" {
		return nil
	}
	return value
}
