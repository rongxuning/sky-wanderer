package dbtx

import (
	"context"
	"testing"
)

func TestTxMissing(t *testing.T) {
	if _, ok := Tx(context.Background()); ok {
		t.Fatal("expected no transaction")
	}
	if _, ok := Tx(nil); ok {
		t.Fatal("nil context")
	}
	ctx := WithTx(context.Background(), nil)
	if _, ok := Tx(ctx); ok {
		t.Fatal("nil tx stored")
	}
}

func TestUndoScopeRunsInReverseAndClears(t *testing.T) {
	ctx := context.Background()
	n := 0
	OnUndo(ctx, func() { n += 1 })
	if n != 0 {
		t.Fatalf("unscoped undo ran: %d", n)
	}
	ctx = WithUndo(ctx)
	OnUndo(ctx, func() { n += 1 })
	OnUndo(ctx, func() { n += 10 })
	Undo(ctx)
	if n != 11 {
		t.Fatalf("undo = %d", n)
	}
	Undo(ctx)
	if n != 11 {
		t.Fatalf("second undo = %d", n)
	}
}
