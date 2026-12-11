// Package sport is the core-business extension point for workouts, tracks,
// and routes. Account login stays in the user package.
// Friends and live sessions are served by API under /v1/friends and /v1/live-sessions.
package sport

import "net/http"

type Route struct {
	Method  string
	Pattern string
	Handler http.Handler
}

// Routes remains for exact-match endpoints mounted beside account routes.
// Friend and live-session paths are prefix-matched by API.Serve.
func Routes() []Route { return nil }
