package gateway

import (
	"bytes"
	"context"
	"encoding/json"
	"io"
	"net/http"
	"net/http/httptest"
	"strings"
	"testing"
	"time"

	"skywanderer/codes/service/community"
	"skywanderer/codes/service/user"
)

func TestAuthHTTP(t *testing.T) {
	repo := user.NewMemoryRepository(nil)
	now := time.Date(2026, 1, 1, 0, 0, 0, 0, time.UTC)
	auth := user.NewService(user.ServiceOptions{
		Repo: repo,
		Demo: true,
		Now:  func() time.Time { return now },
	})
	handler := NewHandler(auth, func(context.Context) error { return repo.Ping(context.Background()) }, community.NewService(community.NewMemory()), nil)

	t.Run("health", func(t *testing.T) {
		rec := httptest.NewRecorder()
		handler.ServeHTTP(rec, httptest.NewRequest(http.MethodGet, "/health", nil))
		if rec.Code != 200 || strings.TrimSpace(rec.Body.String()) != `{"ok":true}` {
			t.Fatalf("%d %s", rec.Code, rec.Body.String())
		}
	})

	t.Run("demo code merge logout", func(t *testing.T) {
		sent := postJSON(t, handler, "/v1/auth/phone/send-code", map[string]any{"phone": "13800138000"}, "")
		if sent.Code != 200 || sent.JSON["phone"] != "+8613800138000" || sent.JSON["demoCode"] != user.DemoCode {
			t.Fatalf("%d %#v", sent.Code, sent.JSON)
		}
		earlier := postJSON(t, handler, "/v1/auth/login", map[string]any{
			"type": "wechat", "providerSubject": "openid-http-early", "displayName": "HTTP 早",
		}, "")
		if earlier.Code != 200 {
			t.Fatal(earlier.Body)
		}
		if !strings.Contains(earlier.Body, `"retiredAt":null`) || !strings.Contains(earlier.Body, `"mergedFromUserIds":[]`) {
			t.Fatalf("user json %s", earlier.Body)
		}
		earlierUser := earlier.JSON["user"].(map[string]any)
		now = now.Add(time.Second)
		later := postJSON(t, handler, "/v1/auth/login", map[string]any{
			"type": "phone", "providerSubject": "13800138000", "demoCode": user.DemoCode, "displayName": "HTTP 晚",
		}, "")
		laterSession := later.JSON["session"].(map[string]any)
		token := laterSession["token"].(string)
		merged := postJSON(t, handler, "/v1/auth/bind", map[string]any{
			"type": "wechat", "providerSubject": "openid-http-early",
		}, token)
		if merged.Code != 200 || merged.JSON["merged"] != true {
			t.Fatalf("%d %#v", merged.Code, merged.JSON)
		}
		if merged.JSON["user"].(map[string]any)["id"] != earlierUser["id"] {
			t.Fatalf("user %#v", merged.JSON["user"])
		}
		if len(merged.JSON["identities"].([]any)) != 2 {
			t.Fatalf("identities %#v", merged.JSON["identities"])
		}
		removed := doJSON(t, handler, http.MethodDelete, "/v1/auth/identities", map[string]any{
			"type": "phone", "providerSubject": "+8613800138000",
		}, token)
		if removed.Code != 200 {
			t.Fatalf("%d %s", removed.Code, removed.Body)
		}
		blocked := doJSON(t, handler, http.MethodDelete, "/v1/auth/identities", map[string]any{
			"type": "wechat", "providerSubject": "openid-http-early",
		}, token)
		if blocked.Code != 409 || blocked.JSON["error"].(map[string]any)["code"] != "last_identity" {
			t.Fatalf("%d %#v", blocked.Code, blocked.JSON)
		}
		loggedOut := doJSON(t, handler, http.MethodPost, "/v1/auth/logout", nil, token)
		if loggedOut.Code != 204 || loggedOut.Body != "" {
			t.Fatalf("%d %q", loggedOut.Code, loggedOut.Body)
		}
		after := httptest.NewRecorder()
		req := httptest.NewRequest(http.MethodGet, "/v1/auth/identities", nil)
		req.Header.Set("authorization", "Bearer "+token)
		handler.ServeHTTP(after, req)
		if after.Code != 401 {
			t.Fatalf("%d %s", after.Code, after.Body.String())
		}
	})

	t.Run("bad demo code", func(t *testing.T) {
		response := postJSON(t, handler, "/v1/auth/login", map[string]any{
			"type": "phone", "providerSubject": "+8613900139000", "demoCode": "nope",
		}, "")
		if response.Code != 400 || response.JSON["error"].(map[string]any)["code"] != "invalid_demo_code" {
			t.Fatalf("%d %#v", response.Code, response.JSON)
		}
	})

	t.Run("callbacks", func(t *testing.T) {
		wechat := httptest.NewRecorder()
		handler.ServeHTTP(wechat, httptest.NewRequest(http.MethodGet, "/v1/auth/wechat/callback?code=abc&state=s1", nil))
		if wechat.Code != 302 || wechat.Header().Get("location") != "skywanderer://auth/wechat?code=abc&state=s1" {
			t.Fatalf("%d %s", wechat.Code, wechat.Header().Get("location"))
		}
		google := httptest.NewRecorder()
		handler.ServeHTTP(google, httptest.NewRequest(http.MethodGet, "/v1/auth/google/callback?error=access_denied&state=s2", nil))
		location := google.Header().Get("location")
		if google.Code != 302 || !strings.HasPrefix(location, "skywanderer://auth/google?") || !strings.Contains(location, "error=access_denied") || !strings.Contains(location, "state=s2") {
			t.Fatalf("%d %s", google.Code, location)
		}
	})

	t.Run("production rejects client openid", func(t *testing.T) {
		before, err := repo.ListUsers(context.Background())
		if err != nil {
			t.Fatal(err)
		}
		strict := NewHandler(user.NewService(user.ServiceOptions{Repo: repo, Demo: false}), nil, community.NewService(community.NewMemory()), nil)
		response := postJSON(t, strict, "/v1/auth/login", map[string]any{"type": "wechat", "providerSubject": "client-openid"}, "")
		if response.Code != 400 || response.JSON["error"].(map[string]any)["code"] != "invalid_subject" {
			t.Fatalf("%d %#v", response.Code, response.JSON)
		}
		after, err := repo.ListUsers(context.Background())
		if err != nil {
			t.Fatal(err)
		}
		if len(after) != len(before) {
			t.Fatalf("users %d -> %d", len(before), len(after))
		}
	})
}

func TestEmailPasswordHTTP(t *testing.T) {
	repo := user.NewMemoryRepository(nil)
	now := time.Date(2026, 1, 1, 0, 0, 0, 0, time.UTC)
	auth := user.NewService(user.ServiceOptions{
		Repo: repo,
		Demo: true,
		Now:  func() time.Time { return now },
	})
	handler := NewHandler(auth, nil, community.NewService(community.NewMemory()), nil)

	registered := postJSON(t, handler, "/v1/auth/register", map[string]any{
		"type": "email", "email": "Walker@Example.com", "password": "correct-horse", "displayName": "Walker",
	}, "")
	if registered.Code != 200 || registered.JSON["created"] != true {
		t.Fatalf("%d %s", registered.Code, registered.Body)
	}
	if strings.Contains(registered.Body, "correct-horse") || strings.Contains(registered.Body, "passwordHash") || strings.Contains(registered.Body, "$2") {
		t.Fatalf("secret leaked %s", registered.Body)
	}
	userBody := registered.JSON["user"].(map[string]any)
	if userBody["email"] != "walker@example.com" || userBody["displayName"] != "Walker" || userBody["retiredAt"] != nil {
		t.Fatalf("user %#v", userBody)
	}
	identities := registered.JSON["identities"].([]any)
	if len(identities) != 1 {
		t.Fatalf("identities %#v", identities)
	}
	identity := identities[0].(map[string]any)
	if identity["type"] != "email" || identity["providerSubject"] != "walker@example.com" {
		t.Fatalf("identity %#v", identity)
	}

	duplicate := postJSON(t, handler, "/v1/auth/register", map[string]any{
		"type": "email", "email": "walker@example.com", "password": "another-password", "displayName": "Other",
	}, "")
	if duplicate.Code != 409 || duplicate.JSON["error"].(map[string]any)["code"] != "email_taken" {
		t.Fatalf("%d %#v", duplicate.Code, duplicate.JSON)
	}

	wrong := postJSON(t, handler, "/v1/auth/login", map[string]any{
		"type": "email", "email": "walker@example.com", "password": "wrong-password",
	}, "")
	if wrong.Code != 401 || wrong.JSON["error"].(map[string]any)["code"] != "invalid_password" {
		t.Fatalf("%d %#v", wrong.Code, wrong.JSON)
	}

	missing := postJSON(t, handler, "/v1/auth/login", map[string]any{
		"type": "email", "email": "missing@example.com", "password": "correct-horse",
	}, "")
	if missing.Code != 404 || missing.JSON["error"].(map[string]any)["code"] != "email_not_found" {
		t.Fatalf("%d %#v", missing.Code, missing.JSON)
	}

	logged := postJSON(t, handler, "/v1/auth/login", map[string]any{
		"type": "email", "email": "walker@example.com", "password": "correct-horse",
	}, "")
	if logged.Code != 200 || logged.JSON["created"] != false {
		t.Fatalf("%d %s", logged.Code, logged.Body)
	}
	if logged.JSON["user"].(map[string]any)["id"] != userBody["id"] {
		t.Fatalf("user %#v", logged.JSON["user"])
	}
	if strings.Contains(logged.Body, "passwordHash") || strings.Contains(logged.Body, "correct-horse") {
		t.Fatalf("secret leaked %s", logged.Body)
	}
	token := logged.JSON["session"].(map[string]any)["token"].(string)
	req := httptest.NewRequest(http.MethodGet, "/v1/auth/identities", nil)
	req.Header.Set("authorization", "Bearer "+token)
	rec := httptest.NewRecorder()
	handler.ServeHTTP(rec, req)
	if rec.Code != 200 || strings.Contains(rec.Body.String(), "passwordHash") {
		t.Fatalf("%d %s", rec.Code, rec.Body.String())
	}

	profile := doJSON(t, handler, http.MethodPatch, "/v1/auth/profile", map[string]any{
		"displayName": "阿宁",
	}, token)
	if profile.Code != 200 || profile.JSON["user"].(map[string]any)["displayName"] != "阿宁" {
		t.Fatalf("%d %#v", profile.Code, profile.JSON)
	}

	badPassword := postJSON(t, handler, "/v1/auth/password", map[string]any{
		"currentPassword": "wrong-password", "newPassword": "fresh-password",
	}, token)
	if badPassword.Code != 401 || badPassword.JSON["error"].(map[string]any)["code"] != "invalid_password" {
		t.Fatalf("%d %#v", badPassword.Code, badPassword.JSON)
	}
	changed := postJSON(t, handler, "/v1/auth/password", map[string]any{
		"currentPassword": "correct-horse", "newPassword": "fresh-password",
	}, token)
	if changed.Code != 204 {
		t.Fatalf("%d %s", changed.Code, changed.Body)
	}
	withNew := postJSON(t, handler, "/v1/auth/login", map[string]any{
		"type": "email", "email": "walker@example.com", "password": "fresh-password",
	}, "")
	if withNew.Code != 200 {
		t.Fatalf("%d %s", withNew.Code, withNew.Body)
	}
	token = withNew.JSON["session"].(map[string]any)["token"].(string)

	emptyAvatar := doJSON(t, handler, http.MethodGet, "/v1/auth/avatar", nil, token)
	if emptyAvatar.Code != 200 || emptyAvatar.JSON["avatar"] != nil {
		t.Fatalf("%d %#v", emptyAvatar.Code, emptyAvatar.JSON)
	}
	putAvatar := doJSON(t, handler, http.MethodPut, "/v1/auth/avatar", map[string]any{
		"imageBase64": "iVBORw0KGgo=", "contentType": "image/png",
	}, token)
	if putAvatar.Code != 204 {
		t.Fatalf("%d %s", putAvatar.Code, putAvatar.Body)
	}
	gotAvatar := doJSON(t, handler, http.MethodGet, "/v1/auth/avatar", nil, token)
	avatar := gotAvatar.JSON["avatar"].(map[string]any)
	if gotAvatar.Code != 200 || avatar["imageBase64"] != "iVBORw0KGgo=" {
		t.Fatalf("%d %#v", gotAvatar.Code, gotAvatar.JSON)
	}

	putConfig := doJSON(t, handler, http.MethodPut, "/v1/auth/config/notifications", map[string]any{
		"payload": map[string]any{"workout": true, "health": false},
	}, token)
	if putConfig.Code != 200 || putConfig.JSON["payload"].(map[string]any)["workout"] != true {
		t.Fatalf("%d %#v", putConfig.Code, putConfig.JSON)
	}
	gotConfig := doJSON(t, handler, http.MethodGet, "/v1/auth/config/notifications", nil, token)
	if gotConfig.Code != 200 || gotConfig.JSON["kind"] != "notifications" {
		t.Fatalf("%d %#v", gotConfig.Code, gotConfig.JSON)
	}
}

func TestCommunityTeamsHTTP(t *testing.T) {
	repo := user.NewMemoryRepository(nil)
	auth := user.NewService(user.ServiceOptions{Repo: repo, Demo: true})
	handler := NewHandler(auth, nil, community.NewService(community.NewMemory()), nil)

	registered := postJSON(t, handler, "/v1/auth/register", map[string]any{
		"type": "email", "email": "teams@example.com", "password": "correct-horse", "displayName": "Teams",
	}, "")
	if registered.Code != 200 {
		t.Fatalf("register %d %s", registered.Code, registered.Body)
	}
	logged := postJSON(t, handler, "/v1/auth/login", map[string]any{
		"type": "email", "email": "teams@example.com", "password": "correct-horse",
	}, "")
	if logged.Code != 200 {
		t.Fatalf("login %d %s", logged.Code, logged.Body)
	}
	token := logged.JSON["session"].(map[string]any)["token"].(string)

	missing := doJSON(t, handler, http.MethodGet, "/v1/community/teams/not-a-team", nil, "")
	if missing.Code != http.StatusUnauthorized || missing.JSON["error"].(map[string]any)["code"] != "not_authenticated" {
		t.Fatalf("unauth %d %#v", missing.Code, missing.JSON)
	}
	bad := doJSON(t, handler, http.MethodGet, "/v1/community/teams", nil, "not-a-session")
	if bad.Code != http.StatusUnauthorized || bad.JSON["error"].(map[string]any)["code"] != "not_authenticated" {
		t.Fatalf("bad token %d %#v", bad.Code, bad.JSON)
	}

	created := postJSON(t, handler, "/v1/community/teams", map[string]any{"name": "t"}, token)
	if created.Code != http.StatusOK {
		t.Fatalf("create %d %s", created.Code, created.Body)
	}
	team := created.JSON["team"].(map[string]any)
	teamID, _ := team["id"].(string)
	if teamID == "" || team["name"] != "t" {
		t.Fatalf("team %#v", created.JSON)
	}

	listed := doJSON(t, handler, http.MethodGet, "/v1/community/teams", nil, token)
	teams, _ := listed.JSON["teams"].([]any)
	if listed.Code != http.StatusOK || len(teams) == 0 {
		t.Fatalf("list %d %#v", listed.Code, listed.JSON)
	}

	listedSlash := doJSON(t, handler, http.MethodGet, "/v1/community/teams/", nil, token)
	if listedSlash.Code != http.StatusOK {
		t.Fatalf("list trailing slash %d %#v", listedSlash.Code, listedSlash.JSON)
	}

	detail := doJSON(t, handler, http.MethodGet, "/v1/community/teams/"+teamID, nil, token)
	if detail.Code != http.StatusOK || detail.JSON["team"].(map[string]any)["id"] != teamID {
		t.Fatalf("detail %d %#v", detail.Code, detail.JSON)
	}
	detailSlash := doJSON(t, handler, http.MethodGet, "/v1/community/teams/"+teamID+"/", nil, token)
	if detailSlash.Code != http.StatusOK || detailSlash.JSON["team"].(map[string]any)["id"] != teamID {
		t.Fatalf("detail trailing slash %d %#v", detailSlash.Code, detailSlash.JSON)
	}

	join := postJSON(t, handler, "/v1/community/teams/join", map[string]any{"code": "nope"}, token)
	if join.Code != http.StatusBadRequest || join.JSON["error"].(map[string]any)["code"] != "invalid_invite" {
		t.Fatalf("join %d %#v", join.Code, join.JSON)
	}
}

func TestCommunityCurrentUserErrorIsNotLogout(t *testing.T) {
	repo := user.NewMemoryRepository(nil)
	auth := user.NewService(user.ServiceOptions{Repo: repo, Demo: true})
	handler := NewHandler(auth, nil, community.NewService(community.NewMemory()), nil)
	now := time.Now().UTC()
	if err := repo.InsertSession(context.Background(), user.NewSession{
		Token:     "session-missing-user",
		UserID:    "gone",
		CreatedAt: user.FormatTime(now),
		ExpiresAt: user.FormatTime(now.Add(time.Hour)),
	}); err != nil {
		t.Fatal(err)
	}

	missingUser := doJSON(t, handler, http.MethodGet, "/v1/community/teams", nil, "session-missing-user")
	if missingUser.Code != http.StatusInternalServerError || missingUser.JSON["error"].(map[string]any)["code"] != "internal" {
		t.Fatalf("user_missing %d %#v", missingUser.Code, missingUser.JSON)
	}
	if strings.Contains(missingUser.Body, "not_authenticated") {
		t.Fatalf("rewrote logout %s", missingUser.Body)
	}

	ctx, cancel := context.WithCancel(context.Background())
	cancel()
	req := httptest.NewRequest(http.MethodGet, "/v1/community/teams", nil).WithContext(ctx)
	req.Header.Set("authorization", "Bearer session-missing-user")
	rec := httptest.NewRecorder()
	handler.ServeHTTP(rec, req)
	if rec.Code != http.StatusInternalServerError || strings.Contains(rec.Body.String(), "not_authenticated") {
		t.Fatalf("canceled %d %s", rec.Code, rec.Body.String())
	}
}

func TestMatchCommunityPrefersStaticSegment(t *testing.T) {
	routes := []community.Route{
		{Method: http.MethodPost, Pattern: "/v1/community/teams/{id}", Handler: http.HandlerFunc(func(http.ResponseWriter, *http.Request) {})},
		{Method: http.MethodPost, Pattern: "/v1/community/teams/join", Handler: http.HandlerFunc(func(http.ResponseWriter, *http.Request) {})},
	}
	route, ok := matchCommunity(http.MethodPost, "/v1/community/teams/join", routes)
	if !ok || route.Pattern != "/v1/community/teams/join" {
		t.Fatalf("matched %v %q", ok, route.Pattern)
	}
	first, ok := matchCommunity(http.MethodGet, "/v1/community/teams/abc", []community.Route{
		{Method: http.MethodGet, Pattern: "/v1/community/teams/{id}", Handler: http.HandlerFunc(func(http.ResponseWriter, *http.Request) {})},
		{Method: http.MethodGet, Pattern: "/v1/community/teams/{userId}", Handler: http.HandlerFunc(func(http.ResponseWriter, *http.Request) {})},
	})
	if !ok || first.Pattern != "/v1/community/teams/{id}" {
		t.Fatalf("tie %v %q", ok, first.Pattern)
	}
}

func TestHealthUnavailable(t *testing.T) {
	auth := user.NewService(user.ServiceOptions{Repo: user.NewMemoryRepository(nil), Demo: true})
	handler := NewHandler(auth, func(context.Context) error {
		return &user.AuthError{Code: "db_unavailable", Message: "database is unavailable"}
	}, community.NewService(community.NewMemory()), nil)
	rec := httptest.NewRecorder()
	handler.ServeHTTP(rec, httptest.NewRequest(http.MethodGet, "/health", nil))
	if rec.Code != 503 || !strings.Contains(rec.Body.String(), `"db_unavailable"`) {
		t.Fatalf("%d %s", rec.Code, rec.Body.String())
	}
}

type recorded struct {
	Code int
	Body string
	JSON map[string]any
}

func postJSON(t *testing.T, handler http.Handler, path string, body map[string]any, token string) recorded {
	t.Helper()
	return doJSON(t, handler, http.MethodPost, path, body, token)
}

func doJSON(t *testing.T, handler http.Handler, method, path string, body map[string]any, token string) recorded {
	t.Helper()
	var reader io.Reader
	if body != nil {
		raw, err := json.Marshal(body)
		if err != nil {
			t.Fatal(err)
		}
		reader = bytes.NewReader(raw)
	}
	req := httptest.NewRequest(method, path, reader)
	if body != nil {
		req.Header.Set("content-type", "application/json")
	}
	if token != "" {
		req.Header.Set("authorization", "Bearer "+token)
	}
	rec := httptest.NewRecorder()
	handler.ServeHTTP(rec, req)
	out := recorded{Code: rec.Code, Body: rec.Body.String()}
	if out.Body != "" {
		_ = json.Unmarshal([]byte(out.Body), &out.JSON)
	}
	return out
}
