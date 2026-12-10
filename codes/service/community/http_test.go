package community

import (
	"context"
	"encoding/json"
	"errors"
	"net/http"
	"net/http/httptest"
	"strings"
	"testing"
)

func TestFriendsRouteUnauthorized(t *testing.T) {
	svc := NewService(NewMemory())
	routes := Routes(HTTPDeps{Service: svc, UserID: func(*http.Request) (string, error) {
		return "", &Error{Code: "not_authenticated", Message: "session is missing or expired"}
	}})
	var friends http.Handler
	for _, rt := range routes {
		if rt.Pattern == "/v1/community/friends" && rt.Method == http.MethodGet {
			friends = rt.Handler
		}
	}
	if friends == nil {
		t.Fatal("missing route")
	}
	rec := httptest.NewRecorder()
	friends.ServeHTTP(rec, httptest.NewRequest(http.MethodGet, "/v1/community/friends", nil))
	if rec.Code != http.StatusUnauthorized {
		t.Fatalf("status %d body %s", rec.Code, rec.Body.String())
	}
	if rec.Body.String() != `{"error":{"code":"not_authenticated","message":"session is missing or expired"}}` {
		t.Fatalf("body %s", rec.Body.String())
	}
	if rec.Header().Get("content-type") != "application/json; charset=utf-8" {
		t.Fatalf("content-type %q", rec.Header().Get("content-type"))
	}
	if rec.Header().Get("cache-control") != "no-store" {
		t.Fatalf("cache-control %q", rec.Header().Get("cache-control"))
	}
}

func TestErrorStatusMap(t *testing.T) {
	cases := []struct {
		name   string
		err    error
		status int
		code   string
		msg    string
	}{
		{"forbidden", &Error{Code: "forbidden", Message: "no"}, http.StatusForbidden, "forbidden", "no"},
		{"not_found", &Error{Code: "not_found", Message: "missing"}, http.StatusNotFound, "not_found", "missing"},
		{"team_not_found", &Error{Code: "team_not_found", Message: "team not found"}, http.StatusNotFound, "team_not_found", "team not found"},
		{"invalid_user", &Error{Code: "invalid_user", Message: "user id is required"}, http.StatusBadRequest, "invalid_user", "user id is required"},
		{"unknown", errors.New("db exploded"), http.StatusInternalServerError, "internal", "internal error"},
	}
	for _, tc := range cases {
		t.Run(tc.name, func(t *testing.T) {
			routes := Routes(HTTPDeps{Service: NewService(NewMemory()), UserID: func(*http.Request) (string, error) {
				return "", tc.err
			}})
			rec := httptest.NewRecorder()
			mustHandler(t, routes, http.MethodGet, "/v1/community/friends").ServeHTTP(rec, httptest.NewRequest(http.MethodGet, "/v1/community/friends", nil))
			assertError(t, rec, tc.status, tc.code, tc.msg)
			if tc.name == "unknown" && strings.Contains(rec.Body.String(), "db exploded") {
				t.Fatalf("leaked internal error: %s", rec.Body.String())
			}
		})
	}
}

func TestP1RouteTable(t *testing.T) {
	routes := Routes(HTTPDeps{Service: NewService(NewMemory()), UserID: func(*http.Request) (string, error) {
		return "alice", nil
	}})
	want := []struct{ method, pattern string }{
		{http.MethodGet, "/v1/community/friends"},
		{http.MethodPost, "/v1/community/friends/requests"},
		{http.MethodGet, "/v1/community/friends/requests"},
		{http.MethodPost, "/v1/community/friends/requests/{id}/accept"},
		{http.MethodPost, "/v1/community/friends/requests/{id}/reject"},
		{http.MethodDelete, "/v1/community/friends/{userId}"},
		{http.MethodGet, "/v1/community/teams"},
		{http.MethodPost, "/v1/community/teams"},
		{http.MethodGet, "/v1/community/teams/{id}"},
		{http.MethodPost, "/v1/community/teams/join"},
		{http.MethodPost, "/v1/community/teams/{id}/leave"},
		{http.MethodPost, "/v1/community/teams/{id}/dissolve"},
	}
	if len(routes) != len(want) {
		t.Fatalf("route count %d", len(routes))
	}
	for _, item := range want {
		mustHandler(t, routes, item.method, item.pattern)
	}
}

func TestFriendsHTTPFlow(t *testing.T) {
	svc := NewService(NewMemory())
	alice := Routes(authed(svc, "alice"))
	bob := Routes(authed(svc, "bob"))

	rec := call(t, alice, http.MethodGet, "/v1/community/friends", "/v1/community/friends", "")
	if rec.Code != http.StatusOK || rec.Body.String() != `{"friends":[]}` {
		t.Fatalf("empty friends %d %s", rec.Code, rec.Body.String())
	}

	rec = call(t, alice, http.MethodPost, "/v1/community/friends/requests", "/v1/community/friends/requests", `{"toUserId":"bob"}`)
	if rec.Code != http.StatusOK {
		t.Fatalf("request %d %s", rec.Code, rec.Body.String())
	}
	var created struct {
		ID, FromUserID, ToUserID, Status string
	}
	if err := json.Unmarshal(rec.Body.Bytes(), &created); err != nil {
		t.Fatal(err)
	}
	if created.FromUserID != "alice" || created.ToUserID != "bob" || created.Status != FriendRequestStatusPending || created.ID == "" {
		t.Fatalf("%+v", created)
	}

	rec = call(t, bob, http.MethodGet, "/v1/community/friends/requests", "/v1/community/friends/requests?box=inbox", "")
	var inbox struct {
		Requests []struct{ ID string }
	}
	if rec.Code != http.StatusOK || json.Unmarshal(rec.Body.Bytes(), &inbox) != nil || len(inbox.Requests) != 1 || inbox.Requests[0].ID != created.ID {
		t.Fatalf("inbox %d %s", rec.Code, rec.Body.String())
	}
	rec = call(t, alice, http.MethodGet, "/v1/community/friends/requests", "/v1/community/friends/requests?box=outbox", "")
	var outbox struct {
		Requests []struct{ ID string }
	}
	if rec.Code != http.StatusOK || json.Unmarshal(rec.Body.Bytes(), &outbox) != nil || len(outbox.Requests) != 1 {
		t.Fatalf("outbox %d %s", rec.Code, rec.Body.String())
	}
	rec = call(t, alice, http.MethodGet, "/v1/community/friends/requests", "/v1/community/friends/requests?box=archive", "")
	assertError(t, rec, http.StatusBadRequest, "invalid_box", "box must be inbox or outbox")

	rec = call(t, alice, http.MethodPost, "/v1/community/friends/requests/{id}/accept", "/v1/community/friends/requests/"+created.ID+"/accept", "")
	assertError(t, rec, http.StatusForbidden, "forbidden", "only the recipient can accept a friend request")

	rec = call(t, bob, http.MethodPost, "/v1/community/friends/requests/{id}/accept", "/v1/community/friends/requests/missing/accept", "")
	assertError(t, rec, http.StatusNotFound, "not_found", "friend request not found")

	rec = call(t, bob, http.MethodPost, "/v1/community/friends/requests/{id}/accept", "/v1/community/friends/requests/"+created.ID+"/accept", "")
	if rec.Code != http.StatusNoContent || rec.Body.Len() != 0 {
		t.Fatalf("accept %d %s", rec.Code, rec.Body.String())
	}
	rec = call(t, alice, http.MethodGet, "/v1/community/friends", "/v1/community/friends", "")
	if rec.Body.String() != `{"friends":["bob"]}` {
		t.Fatalf("friends %s", rec.Body.String())
	}

	rec = call(t, alice, http.MethodDelete, "/v1/community/friends/{userId}", "/v1/community/friends/bob", "")
	if rec.Code != http.StatusNoContent {
		t.Fatalf("delete %d %s", rec.Code, rec.Body.String())
	}
	rec = call(t, alice, http.MethodGet, "/v1/community/friends", "/v1/community/friends", "")
	if rec.Body.String() != `{"friends":[]}` {
		t.Fatalf("after delete %s", rec.Body.String())
	}
}

func TestFriendRequestRejectAndInvalidBody(t *testing.T) {
	svc := NewService(NewMemory())
	alice := Routes(authed(svc, "alice"))
	bob := Routes(authed(svc, "bob"))

	rec := call(t, alice, http.MethodPost, "/v1/community/friends/requests", "/v1/community/friends/requests", `not-json`)
	assertError(t, rec, http.StatusBadRequest, "invalid_body", "body must be JSON")

	rec = call(t, alice, http.MethodPost, "/v1/community/friends/requests", "/v1/community/friends/requests", `{"toUserId":"alice"}`)
	assertError(t, rec, http.StatusBadRequest, "invalid_user", "cannot friend yourself")

	rec = call(t, alice, http.MethodPost, "/v1/community/friends/requests", "/v1/community/friends/requests", `{"toUserId":"bob"}`)
	var created struct{ ID string }
	if rec.Code != http.StatusOK || json.Unmarshal(rec.Body.Bytes(), &created) != nil || created.ID == "" {
		t.Fatalf("create %d %s", rec.Code, rec.Body.String())
	}
	rec = call(t, bob, http.MethodPost, "/v1/community/friends/requests/{id}/reject", "/v1/community/friends/requests/"+created.ID+"/reject", "")
	if rec.Code != http.StatusNoContent {
		t.Fatalf("reject %d %s", rec.Code, rec.Body.String())
	}
	rec = call(t, bob, http.MethodGet, "/v1/community/friends/requests", "/v1/community/friends/requests?box=inbox", "")
	var inbox struct {
		Requests []struct {
			ID     string
			Status string
		}
	}
	if json.Unmarshal(rec.Body.Bytes(), &inbox) != nil || len(inbox.Requests) != 1 || inbox.Requests[0].Status != FriendRequestStatusRejected {
		t.Fatalf("inbox %s", rec.Body.String())
	}
}

func TestTeamsHTTPFlow(t *testing.T) {
	svc := NewService(NewMemory())
	ownerRoutes := Routes(authed(svc, "owner"))
	runnerRoutes := Routes(authed(svc, "runner"))

	rec := call(t, ownerRoutes, http.MethodGet, "/v1/community/teams", "/v1/community/teams", "")
	if rec.Code != http.StatusOK || rec.Body.String() != `{"teams":[]}` {
		t.Fatalf("empty teams %d %s", rec.Code, rec.Body.String())
	}

	rec = call(t, ownerRoutes, http.MethodPost, "/v1/community/teams", "/v1/community/teams", `{"name":"湖滨跑团 A<B"}`)
	if rec.Code != http.StatusOK {
		t.Fatalf("create %d %s", rec.Code, rec.Body.String())
	}
	if !strings.Contains(rec.Body.String(), "湖滨跑团 A<B") {
		t.Fatalf("name escaped or missing: %s", rec.Body.String())
	}
	var created struct {
		Team struct {
			ID, Name, CreatedBy, JoinMode string
			MemberLimit                   int
		}
		Invite struct{ Code, TeamID string }
	}
	if err := json.Unmarshal(rec.Body.Bytes(), &created); err != nil {
		t.Fatal(err)
	}
	if created.Team.Name != "湖滨跑团 A<B" || created.Team.CreatedBy != "owner" || created.Team.JoinMode != "invite" || created.Team.MemberLimit != 50 || created.Invite.Code == "" || created.Invite.TeamID != created.Team.ID {
		t.Fatalf("%+v", created)
	}

	rec = call(t, ownerRoutes, http.MethodGet, "/v1/community/teams", "/v1/community/teams", "")
	var listed struct {
		Teams []struct{ ID string }
	}
	if rec.Code != http.StatusOK || json.Unmarshal(rec.Body.Bytes(), &listed) != nil || len(listed.Teams) != 1 || listed.Teams[0].ID != created.Team.ID {
		t.Fatalf("list %d %s", rec.Code, rec.Body.String())
	}

	rec = call(t, runnerRoutes, http.MethodPost, "/v1/community/teams/join", "/v1/community/teams/join", `{"code":"nope"}`)
	assertError(t, rec, http.StatusBadRequest, "invalid_invite", "invite code is invalid")

	rec = call(t, runnerRoutes, http.MethodPost, "/v1/community/teams/join", "/v1/community/teams/join", `{"code":"`+created.Invite.Code+`"}`)
	if rec.Code != http.StatusOK || !strings.Contains(rec.Body.String(), created.Team.ID) {
		t.Fatalf("join %d %s", rec.Code, rec.Body.String())
	}

	rec = call(t, runnerRoutes, http.MethodGet, "/v1/community/teams/{id}", "/v1/community/teams/"+created.Team.ID, "")
	var detail struct {
		Team    struct{ ID string }
		Members []struct {
			UserID string
			Role   string
		}
	}
	if rec.Code != http.StatusOK || json.Unmarshal(rec.Body.Bytes(), &detail) != nil || detail.Team.ID != created.Team.ID || len(detail.Members) != 2 {
		t.Fatalf("detail %d %s", rec.Code, rec.Body.String())
	}
	roles := map[string]string{}
	for _, m := range detail.Members {
		roles[m.UserID] = m.Role
	}
	if roles["owner"] != TeamRoleOwner || roles["runner"] != TeamRoleMember {
		t.Fatalf("roles %v", roles)
	}

	stranger := Routes(authed(svc, "stranger"))
	rec = call(t, stranger, http.MethodGet, "/v1/community/teams/{id}", "/v1/community/teams/"+created.Team.ID, "")
	assertError(t, rec, http.StatusBadRequest, "not_member", "not a team member")

	rec = call(t, ownerRoutes, http.MethodPost, "/v1/community/teams/{id}/leave", "/v1/community/teams/"+created.Team.ID+"/leave", "")
	assertError(t, rec, http.StatusForbidden, "forbidden", "owner cannot leave; dissolve the team instead")

	rec = call(t, runnerRoutes, http.MethodPost, "/v1/community/teams/{id}/dissolve", "/v1/community/teams/"+created.Team.ID+"/dissolve", "")
	assertError(t, rec, http.StatusForbidden, "forbidden", "only the owner can dissolve a team")

	rec = call(t, runnerRoutes, http.MethodPost, "/v1/community/teams/{id}/leave", "/v1/community/teams/"+created.Team.ID+"/leave", "")
	if rec.Code != http.StatusNoContent {
		t.Fatalf("leave %d %s", rec.Code, rec.Body.String())
	}
	rec = call(t, ownerRoutes, http.MethodPost, "/v1/community/teams/{id}/dissolve", "/v1/community/teams/"+created.Team.ID+"/dissolve", "")
	if rec.Code != http.StatusNoContent {
		t.Fatalf("dissolve %d %s", rec.Code, rec.Body.String())
	}
	rec = call(t, ownerRoutes, http.MethodGet, "/v1/community/teams", "/v1/community/teams", "")
	if rec.Body.String() != `{"teams":[]}` {
		t.Fatalf("after dissolve %s", rec.Body.String())
	}
}

func TestDissolveMapsTeamNotFound(t *testing.T) {
	svc := NewService(findTeamErrorRepo{})
	routes := Routes(authed(svc, "owner"))
	rec := call(t, routes, http.MethodPost, "/v1/community/teams/{id}/dissolve", "/v1/community/teams/missing/dissolve", "")
	assertError(t, rec, http.StatusNotFound, "team_not_found", "team not found")
}

func TestFriendPathRejectsExtraSegments(t *testing.T) {
	svc := NewService(NewMemory())
	routes := Routes(authed(svc, "alice"))
	rec := call(t, routes, http.MethodDelete, "/v1/community/friends/{userId}", "/v1/community/friends/bob/extra", "")
	assertError(t, rec, http.StatusNotFound, "not_found", "not found")
	rec = call(t, routes, http.MethodPost, "/v1/community/friends/requests/{id}/accept", "/v1/community/friends/requests/abc/reject", "")
	assertError(t, rec, http.StatusNotFound, "not_found", "not found")
}

type findTeamErrorRepo struct{ Repository }

func (r findTeamErrorRepo) InTx(_ context.Context, fn func(Repository) error) error {
	return fn(r)
}

func (r findTeamErrorRepo) FindTeam(context.Context, string) (*Team, error) {
	return nil, &Error{Code: "team_not_found", Message: "team not found"}
}

func authed(svc *Service, userID string) HTTPDeps {
	return HTTPDeps{Service: svc, UserID: func(*http.Request) (string, error) {
		return userID, nil
	}}
}

func mustHandler(t *testing.T, routes []Route, method, pattern string) http.Handler {
	t.Helper()
	for _, rt := range routes {
		if rt.Method == method && rt.Pattern == pattern {
			if rt.Handler == nil {
				t.Fatalf("nil handler %s %s", method, pattern)
			}
			return rt.Handler
		}
	}
	t.Fatalf("missing route %s %s", method, pattern)
	return nil
}

func call(t *testing.T, routes []Route, method, pattern, target, body string) *httptest.ResponseRecorder {
	t.Helper()
	req := httptest.NewRequest(method, target, strings.NewReader(body))
	rec := httptest.NewRecorder()
	mustHandler(t, routes, method, pattern).ServeHTTP(rec, req)
	return rec
}

func assertError(t *testing.T, rec *httptest.ResponseRecorder, status int, code, message string) {
	t.Helper()
	if rec.Code != status {
		t.Fatalf("status %d body %s", rec.Code, rec.Body.String())
	}
	var payload struct {
		Error struct {
			Code    string
			Message string
		}
	}
	if err := json.Unmarshal(rec.Body.Bytes(), &payload); err != nil {
		t.Fatalf("body %s", rec.Body.String())
	}
	if payload.Error.Code != code || payload.Error.Message != message {
		t.Fatalf("error %+v", payload.Error)
	}
}
