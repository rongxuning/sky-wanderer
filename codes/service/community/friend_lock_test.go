package community

import (
	"context"
	"errors"
	"strings"
	"testing"

	"github.com/jackc/pgx/v5"
	"github.com/jackc/pgx/v5/pgconn"
)

func TestFriendPairLockKeyIsSymmetric(t *testing.T) {
	key := friendPairLockKey("alice", "bob")
	if key != friendPairLockKey("bob", "alice") || key != friendPairLockKey("alice", "bob") {
		t.Fatalf("unstable key %d", key)
	}
	if key == friendPairLockKey("alice", "carol") {
		t.Fatal("unrelated pair collided")
	}
}

func TestTeamLockKeyStable(t *testing.T) {
	if teamLockKey("t1") != teamLockKey("t1") || teamLockKey("t1") == teamLockKey("t2") {
		t.Fatal("team lock key unstable")
	}
}

func TestRequestFriendLocksPairBeforeInsert(t *testing.T) {
	q := &scriptQuery{
		scans: []func(dest ...any) error{
			func(dest ...any) error {
				*(dest[0].(*bool)) = false
				return nil
			},
			func(dest ...any) error { return pgx.ErrNoRows },
			func(dest ...any) error { return pgx.ErrNoRows },
		},
	}
	svc := NewService(&pgRepo{q: q})
	if _, err := svc.RequestFriend(context.Background(), "bob", "alice"); err != nil {
		t.Fatal(err)
	}
	if len(q.execSQL) != 2 {
		t.Fatalf("execs %#v", q.execSQL)
	}
	if !strings.Contains(q.execSQL[0], "pg_advisory_xact_lock") {
		t.Fatalf("first statement %s", q.execSQL[0])
	}
	if got, ok := q.execArg[0][0].(int64); !ok || got != friendPairLockKey("alice", "bob") {
		t.Fatalf("lock key %#v", q.execArg[0])
	}
	if !strings.Contains(q.execSQL[1], "INSERT INTO friend_requests") {
		t.Fatalf("insert %s", q.execSQL[1])
	}
}

func TestInsertFriendRequestMapsUniqueViolation(t *testing.T) {
	repo := &pgRepo{q: execErrQuery{err: &pgconn.PgError{Code: "23505", ConstraintName: "friend_requests_pending_pair_idx"}}}
	err := repo.InsertFriendRequest(context.Background(), FriendRequest{
		ID: "req", FromUserID: "alice", ToUserID: "bob", Status: FriendRequestStatusPending, CreatedAt: "2026-01-01T00:00:00Z",
	})
	if codeOf(err) != "request_pending" {
		t.Fatalf("%v", err)
	}
	sentinel := errors.New("db down")
	repo.q = execErrQuery{err: sentinel}
	err = repo.InsertFriendRequest(context.Background(), FriendRequest{
		ID: "req", FromUserID: "alice", ToUserID: "bob", Status: FriendRequestStatusPending, CreatedAt: "2026-01-01T00:00:00Z",
	})
	if !errors.Is(err, sentinel) {
		t.Fatalf("%v", err)
	}
}

type scriptQuery struct {
	execSQL []string
	execArg [][]any
	scans   []func(dest ...any) error
}

func (q *scriptQuery) Exec(_ context.Context, sql string, args ...any) (pgconn.CommandTag, error) {
	q.execSQL = append(q.execSQL, sql)
	q.execArg = append(q.execArg, append([]any(nil), args...))
	return pgconn.CommandTag{}, nil
}

func (q *scriptQuery) Query(context.Context, string, ...any) (pgx.Rows, error) {
	return nil, errors.New("unused")
}

func (q *scriptQuery) QueryRow(context.Context, string, ...any) pgx.Row {
	return scriptRow{q}
}

type scriptRow struct{ q *scriptQuery }

func (row scriptRow) Scan(dest ...any) error {
	if len(row.q.scans) == 0 {
		return errors.New("unexpected scan")
	}
	fn := row.q.scans[0]
	row.q.scans = row.q.scans[1:]
	return fn(dest...)
}

type execErrQuery struct{ err error }

func (q execErrQuery) Exec(context.Context, string, ...any) (pgconn.CommandTag, error) {
	return pgconn.CommandTag{}, q.err
}

func (q execErrQuery) Query(context.Context, string, ...any) (pgx.Rows, error) {
	return nil, errors.New("unused")
}

func (q execErrQuery) QueryRow(context.Context, string, ...any) pgx.Row {
	return execErrRow{}
}

type execErrRow struct{}

func (execErrRow) Scan(...any) error { return errors.New("unused") }
