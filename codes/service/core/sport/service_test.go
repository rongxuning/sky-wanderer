package sport

import (
	"bytes"
	"context"
	"encoding/json"
	"errors"
	"io"
	"net/http"
	"net/http/httptest"
	"path/filepath"
	"strings"
	"testing"
	"time"

	"skywanderer/codes/service/user"
)

func TestFriendsAndLiveSession(t *testing.T) {
	auth, api, now := testAPI(t)
	host := login(t, auth, "13800138000", "小林")
	guest := login(t, auth, "13900139000", "阿宁")
	other := login(t, auth, "13700137000", "周舟")

	missing := postSport(t, api, "/v1/friends/requests", map[string]any{"phone": "13600136000"}, host.token)
	if missing.Code != 404 || codeOf(missing) != "user_not_found" {
		t.Fatalf("missing phone %d %s", missing.Code, missing.Body)
	}

	asked := postSport(t, api, "/v1/friends/requests", map[string]any{"phone": "13900139000"}, host.token)
	if asked.Code != 200 || asked.JSON["phoneMask"] != "139****9000" {
		t.Fatalf("request %d %#v", asked.Code, asked.JSON)
	}
	requestID := asked.JSON["requestId"].(string)

	blocked := postSport(t, api, "/v1/live-sessions", map[string]any{
		"sport": "running", "friendIds": []string{guest.id},
	}, host.token)
	if blocked.Code != 400 || codeOf(blocked) != "not_friend" {
		t.Fatalf("not friend %d %s", blocked.Code, blocked.Body)
	}

	accept := postSport(t, api, "/v1/friends/requests/"+requestID+"/accept", nil, guest.token)
	if accept.Code != 204 {
		t.Fatalf("accept %d %s", accept.Code, accept.Body)
	}
	listed := getSport(t, api, "/v1/friends", host.token)
	friends := listed.JSON["friends"].([]any)
	if listed.Code != 200 || len(friends) != 1 || friends[0].(map[string]any)["phoneMask"] != "139****9000" {
		t.Fatalf("friends %#v", listed.JSON)
	}
	if len(listed.JSON["incoming"].([]any)) != 0 || len(listed.JSON["outgoing"].([]any)) != 0 {
		t.Fatalf("pending %#v", listed.JSON)
	}

	route := []map[string]any{{"latitude": 31.24, "longitude": 121.49}, {"latitude": 31.25, "longitude": 121.50}}
	created := postSport(t, api, "/v1/live-sessions", map[string]any{
		"sport": "running", "routeName": "外滩", "route": route, "friendIds": []string{guest.id},
	}, host.token)
	if created.Code != 200 {
		t.Fatalf("create %d %s", created.Code, created.Body)
	}
	session := created.JSON["session"].(map[string]any)
	sessionID := session["id"].(string)
	if len(session["route"].([]any)) != 2 {
		t.Fatalf("host route %#v", session["route"])
	}

	inbox := getSport(t, api, "/v1/live-sessions/inbox", guest.token)
	invites := inbox.JSON["invites"].([]any)
	if inbox.Code != 200 || len(invites) != 1 || invites[0].(map[string]any)["hostName"] != "小林" {
		t.Fatalf("inbox %#v", inbox.JSON)
	}
	if inbox.JSON["current"] != nil {
		t.Fatalf("guest current %#v", inbox.JSON["current"])
	}

	outsider := postSport(t, api, "/v1/live-sessions/"+sessionID+"/presence", map[string]any{
		"state": "running", "latitude": 31.2, "longitude": 121.4, "heartRate": 140,
	}, other.token)
	if outsider.Code != 403 || codeOf(outsider) != "forbidden" {
		t.Fatalf("outsider %d %s", outsider.Code, outsider.Body)
	}

	joined := postSport(t, api, "/v1/live-sessions/"+sessionID+"/join", map[string]any{"acceptRoute": false}, guest.token)
	if joined.Code != 200 {
		t.Fatalf("join %d %s", joined.Code, joined.Body)
	}
	joinedSession := joined.JSON["session"].(map[string]any)
	if len(joinedSession["route"].([]any)) != 0 {
		t.Fatalf("declined route %#v", joinedSession["route"])
	}

	again := postSport(t, api, "/v1/live-sessions", map[string]any{
		"sport": "hiking", "routeName": "另一条", "route": route, "friendIds": []string{guest.id},
	}, host.token)
	// Host is still in the open session, so a second room is refused.
	if again.Code != 409 || codeOf(again) != "session_busy" {
		t.Fatalf("second %d %s", again.Code, again.Body)
	}

	hostBeat := postSport(t, api, "/v1/live-sessions/"+sessionID+"/presence", map[string]any{
		"state": "running", "latitude": 31.24, "longitude": 121.49,
		"paceSecPerKm": 340, "heartRate": 150, "cadence": 176,
	}, host.token)
	if hostBeat.Code != 200 || len(hostBeat.JSON["peers"].([]any)) != 0 {
		t.Fatalf("host beat %#v", hostBeat.JSON)
	}
	guestBeat := postSport(t, api, "/v1/live-sessions/"+sessionID+"/presence", map[string]any{
		"state": "paused", "latitude": 31.241, "longitude": 121.491, "paceSecPerKm": 360,
	}, guest.token)
	peers := guestBeat.JSON["peers"].([]any)
	if guestBeat.Code != 200 || len(peers) != 1 {
		t.Fatalf("guest beat %d %#v", guestBeat.Code, guestBeat.JSON)
	}
	peer := peers[0].(map[string]any)
	if peer["displayName"] != "小林" || peer["stale"] != false || peer["heartRate"] != 150.0 || peer["cadence"] != 176.0 {
		t.Fatalf("peer %#v", peer)
	}

	*now = now.Add(41 * time.Second)
	later := postSport(t, api, "/v1/live-sessions/"+sessionID+"/presence", map[string]any{
		"state": "running", "latitude": 31.242, "longitude": 121.492, "cadence": 170,
	}, guest.token)
	laterPeers := later.JSON["peers"].([]any)
	if later.Code != 200 || len(laterPeers) != 1 || laterPeers[0].(map[string]any)["stale"] != true {
		t.Fatalf("stale %#v", later.JSON)
	}

	finished := postSport(t, api, "/v1/live-sessions/"+sessionID+"/finish", nil, guest.token)
	if finished.Code != 204 {
		t.Fatalf("finish guest %d %s", finished.Code, finished.Body)
	}
	still := postSport(t, api, "/v1/live-sessions/"+sessionID+"/presence", map[string]any{
		"state": "running", "latitude": 31.25, "longitude": 121.50,
	}, host.token)
	if still.Code != 200 || len(still.JSON["peers"].([]any)) != 0 {
		t.Fatalf("host continues %#v", still.JSON)
	}
	hostDone := postSport(t, api, "/v1/live-sessions/"+sessionID+"/finish", nil, host.token)
	if hostDone.Code != 204 {
		t.Fatalf("finish host %d %s", hostDone.Code, hostDone.Body)
	}
	closed := postSport(t, api, "/v1/live-sessions/"+sessionID+"/presence", map[string]any{
		"state": "running", "latitude": 31.25, "longitude": 121.50,
	}, host.token)
	if closed.Code != 410 || codeOf(closed) != "session_closed" {
		t.Fatalf("closed %d %s", closed.Code, closed.Body)
	}

	withRoute := postSport(t, api, "/v1/live-sessions", map[string]any{
		"sport": "hiking", "routeName": "山路", "route": route, "friendIds": []string{guest.id},
	}, host.token)
	if withRoute.Code != 200 {
		t.Fatalf("second room %d %s", withRoute.Code, withRoute.Body)
	}
	secondID := withRoute.JSON["session"].(map[string]any)["id"].(string)
	took := postSport(t, api, "/v1/live-sessions/"+secondID+"/join", map[string]any{"acceptRoute": true}, guest.token)
	if took.Code != 200 || len(took.JSON["session"].(map[string]any)["route"].([]any)) != 2 {
		t.Fatalf("accepted route %#v", took.JSON)
	}
}

func TestFriendFileRoundTrip(t *testing.T) {
	ctx := context.Background()
	dir := t.TempDir()
	path := filepath.Join(dir, "sport-store.json")
	auth := user.NewService(user.ServiceOptions{Repo: user.NewMemoryRepository(nil), Demo: true})
	host := login(t, auth, "13800138000", "小林")
	guest := login(t, auth, "13900139000", "阿宁")
	store, err := OpenFile(path)
	if err != nil {
		t.Fatal(err)
	}
	api := NewAPI(auth, store)
	asked, err := api.RequestFriend(ctx, host.token, "13900139000")
	if err != nil {
		t.Fatal(err)
	}
	reopened, err := OpenFile(path)
	if err != nil {
		t.Fatal(err)
	}
	api = NewAPI(auth, reopened)
	if err := api.AcceptFriend(ctx, guest.token, asked.RequestID); err != nil {
		t.Fatal(err)
	}
	list, err := api.ListFriends(ctx, host.token)
	if err != nil || len(list.Friends) != 1 || list.Friends[0].DisplayName != "阿宁" {
		t.Fatalf("%#v %v", list, err)
	}
}

func TestFriendListRequiresAuth(t *testing.T) {
	_, api, _ := testAPI(t)
	response := getSport(t, api, "/v1/friends", "")
	if response.Code != 401 || codeOf(response) != "not_authenticated" {
		t.Fatalf("%d %s", response.Code, response.Body)
	}
}

type account struct {
	token string
	id    string
}

func testAPI(t *testing.T) (*user.Service, *API, *time.Time) {
	t.Helper()
	now := time.Date(2026, 12, 11, 0, 0, 0, 0, time.UTC)
	auth := user.NewService(user.ServiceOptions{
		Repo: user.NewMemoryRepository(nil),
		Demo: true,
		Now:  func() time.Time { return now },
	})
	api := NewAPI(auth, NewMemoryStore())
	api.now = func() time.Time { return now }
	return auth, api, &now
}

func login(t *testing.T, auth *user.Service, phone, name string) account {
	t.Helper()
	result, err := auth.LoginOrRegister(context.Background(), user.LoginInput{
		Type:            "phone",
		ProviderSubject: phone,
		DemoCode:        strPtr(user.DemoCode),
		DisplayName:     strPtr(name),
	})
	if err != nil {
		t.Fatal(err)
	}
	return account{token: result.Session.Token, id: result.User.ID}
}

func strPtr(value string) *string { return &value }

type sportResponse struct {
	Code int
	Body string
	JSON map[string]any
}

func postSport(t *testing.T, api *API, path string, body map[string]any, token string) sportResponse {
	t.Helper()
	return doSport(t, api, http.MethodPost, path, body, token)
}

func getSport(t *testing.T, api *API, path, token string) sportResponse {
	t.Helper()
	return doSport(t, api, http.MethodGet, path, nil, token)
}

func doSport(t *testing.T, api *API, method, path string, body map[string]any, token string) sportResponse {
	t.Helper()
	var payload []byte
	if body != nil {
		var err error
		payload, err = json.Marshal(body)
		if err != nil {
			t.Fatal(err)
		}
	}
	req := httptest.NewRequest(method, path, bytes.NewReader(payload))
	if token != "" {
		req.Header.Set("authorization", "Bearer "+token)
	}
	rec := httptest.NewRecorder()
	handler := http.HandlerFunc(func(w http.ResponseWriter, r *http.Request) {
		if err := api.Serve(w, r, r.URL.Path); err != nil {
			writeSportError(w, err)
		}
	})
	handler.ServeHTTP(rec, req)
	response := sportResponse{Code: rec.Code, Body: rec.Body.String()}
	if rec.Body.Len() > 0 {
		_ = json.Unmarshal(rec.Body.Bytes(), &response.JSON)
	}
	return response
}

func writeSportError(w http.ResponseWriter, err error) {
	var authErr *user.AuthError
	if errors.As(err, &authErr) {
		writeSportCode(w, Status(authErr.Code), authErr.Code, authErr.Message)
		return
	}
	var sportErr *Error
	if errors.As(err, &sportErr) {
		writeSportCode(w, Status(sportErr.Code), sportErr.Code, sportErr.Message)
		return
	}
	writeSportCode(w, http.StatusInternalServerError, "internal", "internal error")
}

func writeSportCode(w http.ResponseWriter, status int, code, message string) {
	var buf strings.Builder
	_ = json.NewEncoder(&buf).Encode(map[string]any{
		"error": map[string]string{"code": code, "message": message},
	})
	w.Header().Set("content-type", "application/json")
	w.WriteHeader(status)
	_, _ = io.WriteString(w, strings.TrimRight(buf.String(), "\n"))
}

func codeOf(response sportResponse) string {
	errBody, _ := response.JSON["error"].(map[string]any)
	code, _ := errBody["code"].(string)
	return code
}
