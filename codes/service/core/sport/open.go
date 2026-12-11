package sport

import (
	"context"
	"strings"
)

// Open uses Postgres when databaseURL is set, and a JSON file otherwise.
// The closer is nil for the file store.
func Open(ctx context.Context, databaseURL, migrateURL, filePath string) (Store, func(), error) {
	if strings.TrimSpace(databaseURL) != "" {
		return OpenPostgres(ctx, databaseURL, migrateURL)
	}
	store, err := OpenFile(filePath)
	if err != nil {
		return nil, nil, err
	}
	return store, func() {}, nil
}
