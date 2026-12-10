// Package dbtx carries an open database transaction on a context.
// It has no schema and no business rules.
package dbtx

import (
	"context"

	"github.com/jackc/pgx/v5"
)

type txKey struct{}

// WithTx returns a child context that carries tx.
// A nil tx leaves ctx unchanged.
func WithTx(ctx context.Context, tx pgx.Tx) context.Context {
	if tx == nil {
		return ctx
	}
	return context.WithValue(ctx, txKey{}, tx)
}

// Tx returns the pgx.Tx stored by WithTx.
func Tx(ctx context.Context) (pgx.Tx, bool) {
	if ctx == nil {
		return nil, false
	}
	tx, ok := ctx.Value(txKey{}).(pgx.Tx)
	if !ok || tx == nil {
		return nil, false
	}
	return tx, true
}

type undoKey struct{}

type undoList struct {
	fns []func()
}

// WithUndo returns a child context that collects undo functions.
// Memory stores use this to join a caller's transaction. Postgres stores
// share the pgx.Tx from WithTx instead.
func WithUndo(ctx context.Context) context.Context {
	return context.WithValue(ctx, undoKey{}, &undoList{})
}

// OnUndo registers fn on the nearest undo scope.
// Without a scope, fn is dropped and the write stays.
func OnUndo(ctx context.Context, fn func()) {
	if ctx == nil || fn == nil {
		return
	}
	list, _ := ctx.Value(undoKey{}).(*undoList)
	if list == nil {
		return
	}
	list.fns = append(list.fns, fn)
}

// Undo runs registered functions in reverse order, then clears them.
func Undo(ctx context.Context) {
	if ctx == nil {
		return
	}
	list, _ := ctx.Value(undoKey{}).(*undoList)
	if list == nil {
		return
	}
	for i := len(list.fns) - 1; i >= 0; i-- {
		list.fns[i]()
	}
	list.fns = nil
}
