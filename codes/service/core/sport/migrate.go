package sport

import (
	"context"
	"embed"
	"sort"
	"strings"

	"github.com/jackc/pgx/v5"
	"github.com/jackc/pgx/v5/pgconn"
)

//go:embed migrations/*.sql
var migrationFiles embed.FS

type sqlRunner interface {
	Exec(ctx context.Context, sql string, arguments ...any) (pgconn.CommandTag, error)
	Query(ctx context.Context, sql string, args ...any) (pgx.Rows, error)
}

func migrateSQL(ctx context.Context, db sqlRunner) error {
	if _, err := db.Exec(ctx, `CREATE TABLE IF NOT EXISTS schema_migrations (
		id text PRIMARY KEY,
		applied_at timestamptz NOT NULL
	)`); err != nil {
		return err
	}
	entries, err := migrationFiles.ReadDir("migrations")
	if err != nil {
		return err
	}
	names := make([]string, 0, len(entries))
	for _, entry := range entries {
		if !entry.IsDir() && strings.HasSuffix(entry.Name(), ".sql") {
			names = append(names, entry.Name())
		}
	}
	sort.Strings(names)
	for _, name := range names {
		rows, err := db.Query(ctx, "SELECT id FROM schema_migrations WHERE id = $1", name)
		if err != nil {
			return err
		}
		applied := rows.Next()
		rows.Close()
		if err := rows.Err(); err != nil {
			return err
		}
		if applied {
			continue
		}
		script, err := migrationFiles.ReadFile("migrations/" + name)
		if err != nil {
			return err
		}
		for _, statement := range splitSQL(string(script)) {
			if _, err := db.Exec(ctx, statement); err != nil {
				return err
			}
		}
		if _, err := db.Exec(ctx, "INSERT INTO schema_migrations (id, applied_at) VALUES ($1, now())", name); err != nil {
			return err
		}
	}
	return nil
}

func splitSQL(script string) []string {
	var statements []string
	var b strings.Builder
	for _, line := range strings.Split(script, "\n") {
		if strings.HasPrefix(strings.TrimSpace(line), "--") {
			continue
		}
		b.WriteString(line)
		b.WriteByte('\n')
	}
	for _, statement := range strings.Split(b.String(), ";") {
		if text := strings.TrimSpace(statement); text != "" {
			statements = append(statements, text)
		}
	}
	return statements
}
