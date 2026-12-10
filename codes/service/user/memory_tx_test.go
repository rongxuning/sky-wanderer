package user

import (
	"context"
	"errors"
	"testing"
	"time"

	"skywanderer/codes/service/core/dbtx"
)

func TestMemoryInTxUndoesRegisteredWork(t *testing.T) {
	repo := NewMemoryRepository(nil)
	ctx := context.Background()
	undone := false
	err := repo.InTx(ctx, func(ctx context.Context, tx Repository) error {
		if err := tx.InsertUser(ctx, User{
			ID:                "u-undo",
			CreatedAt:         FormatTime(time.Unix(0, 0).UTC()),
			DisplayName:       "undo",
			MergedFromUserIDs: []string{},
		}); err != nil {
			return err
		}
		dbtx.OnUndo(ctx, func() { undone = true })
		return errors.New("later")
	})
	if err == nil || err.Error() != "later" {
		t.Fatal(err)
	}
	if !undone {
		t.Fatal("undo did not run")
	}
	got, err := repo.FindUser(ctx, "u-undo")
	if err != nil || got != nil {
		t.Fatalf("user survived %#v %v", got, err)
	}

	undone = false
	err = repo.InTx(ctx, func(ctx context.Context, _ Repository) error {
		dbtx.OnUndo(ctx, func() { undone = true })
		return nil
	})
	if err != nil {
		t.Fatal(err)
	}
	if undone {
		t.Fatal("undo ran on commit")
	}
}
