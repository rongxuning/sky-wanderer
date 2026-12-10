// Package community holds friends and teams. Activity summaries and events come later.
//
// HTTP routes are mounted by codes/service/core. Account sessions stay in
// codes/service/user. Full workout tracks belong in sport, not here.
//
// Postgres is used when the gateway has DATABASE_URL. Account merge must call
// ReassignUserData through user.ServiceOptions.OnUserDataReassigned; the gateway
// sets that hook. The user transaction is on ctx, and ReassignUserData joins it
// instead of committing its own. Without the hook, do not enable merge and
// community writes together.
//
// See docs/planning/2026-12-10-community-server.md.
package community
