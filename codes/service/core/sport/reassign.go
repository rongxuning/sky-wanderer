package sport

import (
	"context"
	"fmt"
	"strings"

	"skywanderer/codes/service/core/dbtx"
)

// ReassignUserData moves friend and live-session rows from a retired account
// onto the account that remains after an identity merge.
// When ctx carries the user store's pgx.Tx, the rewrite uses that transaction.
// A memory store registers an undo with the caller's transaction.
func ReassignUserData(ctx context.Context, store Store, fromUserID, toUserID string) error {
	fromUserID = strings.TrimSpace(fromUserID)
	toUserID = strings.TrimSpace(toUserID)
	if fromUserID == "" || toUserID == "" || fromUserID == toUserID || store == nil {
		return nil
	}
	if tx, ok := dbtx.Tx(ctx); ok {
		return rewriteSQL(ctx, tx, fromUserID, toUserID)
	}
	switch current := store.(type) {
	case *memoryStore:
		return current.reassign(ctx, fromUserID, toUserID)
	case *pgStore:
		return current.InTx(ctx, func(tx Store) error {
			inner, ok := tx.(*pgStore)
			if !ok {
				return fmt.Errorf("sport: reassign is not supported for %T", tx)
			}
			return rewriteSQL(ctx, inner.q, fromUserID, toUserID)
		})
	default:
		return fmt.Errorf("sport: reassign is not supported for %T", store)
	}
}

func (s *memoryStore) reassign(ctx context.Context, from, to string) error {
	gid := currentGID()
	s.mu.Lock()
	s.owner.Store(gid)
	defer func() {
		s.owner.Store(0)
		s.mu.Unlock()
	}()
	snap := cloneMemory(s.data)
	rewriteMemory(s.data, from, to)
	dbtx.OnUndo(ctx, func() {
		s.mu.Lock()
		*s.data = *snap
		if s.onChange != nil {
			s.onChange()
		}
		s.mu.Unlock()
	})
	if s.onChange != nil {
		s.onChange()
	}
	return nil
}

func rewriteMemory(data *memoryData, from, to string) {
	requests := data.Requests[:0]
	for _, row := range data.Requests {
		if row.From == from {
			row.From = to
		}
		if row.To == from {
			row.To = to
		}
		if row.From == row.To {
			continue
		}
		requests = append(requests, row)
	}
	data.Requests = dedupePending(requests)

	type pair struct{ a, b string }
	seen := map[pair]struct{}{}
	friendships := make([]Friendship, 0, len(data.Friendships))
	for _, row := range data.Friendships {
		left, right := row.UserA, row.UserB
		if left == from {
			left = to
		}
		if right == from {
			right = to
		}
		if left == right {
			continue
		}
		left, right = orderedPair(left, right)
		key := pair{left, right}
		if _, ok := seen[key]; ok {
			continue
		}
		seen[key] = struct{}{}
		row.UserA, row.UserB = left, right
		friendships = append(friendships, row)
	}
	data.Friendships = friendships

	for i := range data.Sessions {
		if data.Sessions[i].HostUserID == from {
			data.Sessions[i].HostUserID = to
		}
	}

	survivor := map[string]int{}
	for i, member := range data.Members {
		if member.UserID == to {
			survivor[member.SessionID] = i
		}
	}
	drop := map[int]struct{}{}
	for i, member := range data.Members {
		if member.UserID != from {
			continue
		}
		if j, ok := survivor[member.SessionID]; ok {
			data.Members[j] = mergeMember(data.Members[j], member)
			drop[i] = struct{}{}
			continue
		}
		data.Members[i].UserID = to
	}
	members := make([]Member, 0, len(data.Members))
	for i, member := range data.Members {
		if _, ok := drop[i]; ok {
			continue
		}
		members = append(members, member)
	}
	data.Members = members

	survivorPresence := map[string]int{}
	for i, row := range data.Presence {
		if row.UserID == to {
			survivorPresence[row.SessionID] = i
		}
	}
	dropPresence := map[int]struct{}{}
	for i, row := range data.Presence {
		if row.UserID != from {
			continue
		}
		if j, ok := survivorPresence[row.SessionID]; ok {
			if row.UpdatedAt.After(data.Presence[j].UpdatedAt) {
				dropPresence[j] = struct{}{}
				data.Presence[i].UserID = to
			} else {
				dropPresence[i] = struct{}{}
			}
			continue
		}
		data.Presence[i].UserID = to
	}
	presence := make([]Presence, 0, len(data.Presence))
	for i, row := range data.Presence {
		if _, ok := dropPresence[i]; ok {
			continue
		}
		presence = append(presence, row)
	}
	data.Presence = presence
}

func dedupePending(rows []Request) []Request {
	type key struct{ from, to string }
	best := map[key]int{}
	drop := map[int]struct{}{}
	for i, row := range rows {
		if row.Status != "pending" {
			continue
		}
		k := key{row.From, row.To}
		if prev, ok := best[k]; ok {
			if row.CreatedAt.Before(rows[prev].CreatedAt) {
				drop[prev] = struct{}{}
				best[k] = i
			} else {
				drop[i] = struct{}{}
			}
			continue
		}
		best[k] = i
	}
	kept := make([]Request, 0, len(rows))
	for i, row := range rows {
		if _, ok := drop[i]; ok {
			continue
		}
		kept = append(kept, row)
	}
	return kept
}

func rewriteSQL(ctx context.Context, q pgQuery, from, to string) error {
	if _, err := q.Exec(ctx, `UPDATE friend_requests SET from_user_id = $2 WHERE from_user_id = $1`, from, to); err != nil {
		return err
	}
	if _, err := q.Exec(ctx, `UPDATE friend_requests SET to_user_id = $2 WHERE to_user_id = $1`, from, to); err != nil {
		return err
	}
	if _, err := q.Exec(ctx, `DELETE FROM friend_requests WHERE from_user_id = to_user_id`); err != nil {
		return err
	}
	if _, err := q.Exec(ctx, `
		DELETE FROM friend_requests AS extra
		USING friend_requests AS keep
		WHERE extra.status = 'pending' AND keep.status = 'pending'
		  AND extra.from_user_id = keep.from_user_id
		  AND extra.to_user_id = keep.to_user_id
		  AND extra.created_at > keep.created_at`); err != nil {
		return err
	}
	rows, err := q.Query(ctx, `SELECT user_a, user_b, created_at FROM friendships
		WHERE user_a = $1 OR user_b = $1 OR user_a = $2 OR user_b = $2`, from, to)
	if err != nil {
		return err
	}
	var friendships []Friendship
	for rows.Next() {
		var row Friendship
		if err := rows.Scan(&row.UserA, &row.UserB, &row.CreatedAt); err != nil {
			rows.Close()
			return err
		}
		friendships = append(friendships, row)
	}
	err = rows.Err()
	rows.Close()
	if err != nil {
		return err
	}
	if _, err := q.Exec(ctx, `DELETE FROM friendships WHERE user_a = $1 OR user_b = $1 OR user_a = $2 OR user_b = $2`, from, to); err != nil {
		return err
	}
	type pair struct{ a, b string }
	seen := map[pair]Friendship{}
	for _, row := range friendships {
		left, right := row.UserA, row.UserB
		if left == from {
			left = to
		}
		if right == from {
			right = to
		}
		if left == right {
			continue
		}
		left, right = orderedPair(left, right)
		key := pair{left, right}
		if prev, ok := seen[key]; ok && !row.CreatedAt.Before(prev.CreatedAt) {
			continue
		}
		row.UserA, row.UserB = left, right
		seen[key] = row
	}
	for _, row := range seen {
		if _, err := q.Exec(ctx, `INSERT INTO friendships (user_a, user_b, created_at) VALUES ($1, $2, $3)`,
			row.UserA, row.UserB, row.CreatedAt); err != nil {
			return err
		}
	}
	if _, err := q.Exec(ctx, `UPDATE live_sessions SET host_user_id = $2 WHERE host_user_id = $1`, from, to); err != nil {
		return err
	}
	if _, err := q.Exec(ctx, `
		UPDATE live_members AS survivor
		SET role = CASE WHEN loser.role = 'host' THEN 'host' ELSE survivor.role END,
		    invite_status = CASE
		      WHEN loser.role = 'host' OR survivor.role = 'host' THEN 'joined'
		      WHEN `+memberScoreSQL("loser")+` > `+memberScoreSQL("survivor")+`
		      THEN loser.invite_status ELSE survivor.invite_status END,
		    workout_state = CASE
		      WHEN `+memberScoreSQL("loser")+` > `+memberScoreSQL("survivor")+`
		      THEN loser.workout_state ELSE survivor.workout_state END,
		    use_host_route = CASE
		      WHEN `+memberScoreSQL("loser")+` > `+memberScoreSQL("survivor")+`
		      THEN loser.use_host_route ELSE survivor.use_host_route END
		FROM live_members AS loser
		WHERE survivor.session_id = loser.session_id
		  AND survivor.user_id = $2
		  AND loser.user_id = $1`, from, to); err != nil {
		return err
	}
	if _, err := q.Exec(ctx, `
		DELETE FROM live_members AS loser
		USING live_members AS survivor
		WHERE loser.session_id = survivor.session_id
		  AND loser.user_id = $1
		  AND survivor.user_id = $2`, from, to); err != nil {
		return err
	}
	if _, err := q.Exec(ctx, `UPDATE live_members SET user_id = $2 WHERE user_id = $1`, from, to); err != nil {
		return err
	}
	if _, err := q.Exec(ctx, `
		DELETE FROM live_presence AS older
		USING live_presence AS newer
		WHERE older.session_id = newer.session_id
		  AND older.user_id = $1
		  AND newer.user_id = $2
		  AND older.updated_at <= newer.updated_at`, from, to); err != nil {
		return err
	}
	if _, err := q.Exec(ctx, `
		DELETE FROM live_presence AS older
		USING live_presence AS newer
		WHERE older.session_id = newer.session_id
		  AND older.user_id = $2
		  AND newer.user_id = $1
		  AND newer.updated_at > older.updated_at`, from, to); err != nil {
		return err
	}
	_, err = q.Exec(ctx, `UPDATE live_presence SET user_id = $2 WHERE user_id = $1`, from, to)
	return err
}

// mergeMember keeps one row when both accounts are already in the same session.
// The row that still occupies the session wins. A host role is kept either way,
// and a host is always joined so they can finish the room.
func mergeMember(keep, drop Member) Member {
	if drop.Role == "host" {
		keep.Role = "host"
	}
	if memberScore(drop) > memberScore(keep) {
		keep.InviteStatus = drop.InviteStatus
		keep.WorkoutState = drop.WorkoutState
		keep.UseHostRoute = drop.UseHostRoute
	}
	if keep.Role == "host" {
		keep.InviteStatus = "joined"
	}
	return keep
}

func memberScore(member Member) int {
	score := 0
	if memberOccupies(member) {
		score += 100
	}
	switch member.InviteStatus {
	case "joined":
		score += 30
	case "invited":
		score += 20
	}
	switch member.WorkoutState {
	case "running":
		score += 4
	case "paused":
		score += 3
	case "not_started":
		score += 2
	case "finished":
		score += 1
	}
	return score
}

func memberScoreSQL(alias string) string {
	return `(CASE WHEN (` + alias + `.invite_status = 'invited' OR (` + alias + `.invite_status = 'joined' AND ` + alias + `.workout_state <> 'finished')) THEN 100 ELSE 0 END` +
		` + CASE ` + alias + `.invite_status WHEN 'joined' THEN 30 WHEN 'invited' THEN 20 ELSE 0 END` +
		` + CASE ` + alias + `.workout_state WHEN 'running' THEN 4 WHEN 'paused' THEN 3 WHEN 'not_started' THEN 2 WHEN 'finished' THEN 1 ELSE 0 END)`
}
