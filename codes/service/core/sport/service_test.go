package sport

import (
	"bytes"
	"context"
	"encoding/json"
	"errors"
	"fmt"
	"io"
	"net/http"
	"net/http/httptest"
	"path/filepath"
	"strings"
	"sync"
	"testing"
	"time"

	"skywanderer/codes/service/core/dbtx"
	"skywanderer/codes/service/user"
)

func TestFriendsAndLiveSession(t *testing.T) {
	auth, api, now := testAPI(t)
	host := login(t, auth, "13800138000", "小林")
	guest := login(t, auth, "13900139000", "阿宁")
	other := login(t, auth, "13700137000", "周舟")

	missing := postSport(t, api, "/v1/friends/requests", map[string]any{"uid": "0000000099"}, host.token)
	if missing.Code != 404 || codeOf(missing) != "user_not_found" {
		t.Fatalf("missing user %d %s", missing.Code, missing.Body)
	}

	asked := postSport(t, api, "/v1/friends/requests", map[string]any{"uid": guest.uid}, host.token)
	if asked.Code != 200 || asked.JSON["userId"] != guest.id || asked.JSON["uid"] != guest.uid || asked.JSON["phoneMask"] != "139****9000" {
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
	if listed.Code != 200 || listed.JSON["uid"] != host.uid || len(friends) != 1 || friends[0].(map[string]any)["phoneMask"] != "139****9000" || friends[0].(map[string]any)["uid"] != guest.uid {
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
	asked, err := api.RequestFriend(ctx, host.token, guest.uid)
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

func TestReviseSessionUntilSomeoneJoins(t *testing.T) {
	auth, api, _ := testAPI(t)
	host := login(t, auth, "13800138000", "小林")
	guest := login(t, auth, "13900139000", "阿宁")
	other := login(t, auth, "13700137000", "周舟")
	befriend(t, api, host, guest)
	befriend(t, api, host, other)

	created := postSport(t, api, "/v1/live-sessions", map[string]any{
		"sport": "running", "routeName": "外滩",
		"route":     []map[string]any{{"latitude": 31.24, "longitude": 121.49}, {"latitude": 31.25, "longitude": 121.50}},
		"friendIds": []string{guest.id},
	}, host.token)
	if created.Code != 200 {
		t.Fatalf("create %d %s", created.Code, created.Body)
	}
	sessionID := created.JSON["session"].(map[string]any)["id"].(string)

	revised := postSport(t, api, "/v1/live-sessions/"+sessionID+"/revise", map[string]any{
		"friendIds": []string{other.id},
	}, host.token)
	if revised.Code != 200 {
		t.Fatalf("revise %d %s", revised.Code, revised.Body)
	}
	room := revised.JSON["session"].(map[string]any)
	if len(room["route"].([]any)) != 2 || room["routeName"] != "外滩" {
		t.Fatalf("route changed %#v", room)
	}
	if !memberInvited(room, other.id) || memberInvited(room, guest.id) {
		t.Fatalf("members %#v", room["members"])
	}

	guestInbox := getSport(t, api, "/v1/live-sessions/inbox", guest.token)
	if len(guestInbox.JSON["invites"].([]any)) != 0 {
		t.Fatalf("removed guest still invited %#v", guestInbox.JSON)
	}
	otherInbox := getSport(t, api, "/v1/live-sessions/inbox", other.token)
	if len(otherInbox.JSON["invites"].([]any)) != 1 {
		t.Fatalf("new invite %#v", otherInbox.JSON)
	}

	joined := postSport(t, api, "/v1/live-sessions/"+sessionID+"/join", map[string]any{"acceptRoute": false}, other.token)
	if joined.Code != 200 {
		t.Fatalf("join %d %s", joined.Code, joined.Body)
	}
	locked := postSport(t, api, "/v1/live-sessions/"+sessionID+"/revise", map[string]any{
		"sport": "cycling", "routeName": "改线", "friendIds": []string{guest.id}, "replaceRoute": true,
	}, host.token)
	if locked.Code != 409 || codeOf(locked) != "invite_locked" {
		t.Fatalf("locked %d %s", locked.Code, locked.Body)
	}
}

func TestReassignMovesFriendship(t *testing.T) {
	auth, api, _ := testAPI(t)
	host := login(t, auth, "13800138000", "小林")
	guest := login(t, auth, "13900139000", "阿宁")
	alice := login(t, auth, "13700137000", "周舟")
	befriend(t, api, host, guest)
	befriend(t, api, guest, alice)

	ctx := dbtx.WithUndo(context.Background())
	if err := ReassignUserData(ctx, api.store, guest.id, host.id); err != nil {
		t.Fatal(err)
	}
	moved := getSport(t, api, "/v1/friends", host.token)
	if !friendListIs(moved, alice.id) {
		t.Fatalf("after merge %#v", moved.JSON)
	}
	dbtx.Undo(ctx)
	restored := getSport(t, api, "/v1/friends", host.token)
	if !friendListIs(restored, guest.id) {
		t.Fatalf("after undo %#v", restored.JSON)
	}
}

func TestReassignKeepsActiveMembership(t *testing.T) {
	auth, api, _ := testAPI(t)
	host := login(t, auth, "13800138000", "小林")
	retired := login(t, auth, "13900139000", "阿宁")
	survivor := login(t, auth, "13700137000", "周舟")
	befriend(t, api, host, retired)
	befriend(t, api, host, survivor)

	created := postSport(t, api, "/v1/live-sessions", map[string]any{
		"sport": "running", "routeName": "外滩",
		"route":     []map[string]any{{"latitude": 31.24, "longitude": 121.49}, {"latitude": 31.25, "longitude": 121.50}},
		"friendIds": []string{retired.id, survivor.id},
	}, host.token)
	if created.Code != 200 {
		t.Fatalf("create %d %s", created.Code, created.Body)
	}
	sessionID := created.JSON["session"].(map[string]any)["id"].(string)
	joined := postSport(t, api, "/v1/live-sessions/"+sessionID+"/join", map[string]any{"acceptRoute": true}, retired.token)
	if joined.Code != 200 {
		t.Fatalf("join %d %s", joined.Code, joined.Body)
	}
	running := postSport(t, api, "/v1/live-sessions/"+sessionID+"/presence", map[string]any{
		"state": "running", "latitude": 31.24, "longitude": 121.49, "heartRate": 140,
	}, retired.token)
	if running.Code != 200 {
		t.Fatalf("presence %d %s", running.Code, running.Body)
	}

	if err := ReassignUserData(context.Background(), api.store, retired.id, survivor.id); err != nil {
		t.Fatal(err)
	}
	inbox := getSport(t, api, "/v1/live-sessions/inbox", survivor.token)
	current, _ := inbox.JSON["current"].(map[string]any)
	if inbox.Code != 200 || current == nil {
		t.Fatalf("survivor inbox %#v", inbox.JSON)
	}
	if len(current["route"].([]any)) != 2 {
		t.Fatalf("route %#v", current["route"])
	}
	member := memberByID(current, survivor.id)
	if member["inviteStatus"] != "joined" || member["workoutState"] != "running" {
		t.Fatalf("member %#v", member)
	}
	if len(inbox.JSON["invites"].([]any)) != 0 {
		t.Fatalf("still invited %#v", inbox.JSON["invites"])
	}
}

func TestReassignHostCanFinish(t *testing.T) {
	auth, api, _ := testAPI(t)
	host := login(t, auth, "13800138000", "小林")
	guest := login(t, auth, "13900139000", "阿宁")
	befriend(t, api, host, guest)

	created := postSport(t, api, "/v1/live-sessions", map[string]any{
		"sport": "running", "friendIds": []string{guest.id},
	}, host.token)
	if created.Code != 200 {
		t.Fatalf("create %d %s", created.Code, created.Body)
	}
	sessionID := created.JSON["session"].(map[string]any)["id"].(string)
	finished := postSport(t, api, "/v1/live-sessions/"+sessionID+"/finish", nil, host.token)
	if finished.Code != 204 {
		t.Fatalf("host finish %d %s", finished.Code, finished.Body)
	}
	if err := ReassignUserData(context.Background(), api.store, host.id, guest.id); err != nil {
		t.Fatal(err)
	}
	inbox := getSport(t, api, "/v1/live-sessions/inbox", guest.token)
	current, _ := inbox.JSON["current"].(map[string]any)
	if inbox.Code != 200 || current == nil {
		t.Fatalf("inbox %#v", inbox.JSON)
	}
	member := memberByID(current, guest.id)
	if member["role"] != "host" || member["inviteStatus"] != "joined" {
		t.Fatalf("member %#v", member)
	}
	again := postSport(t, api, "/v1/live-sessions/"+sessionID+"/finish", nil, guest.token)
	if again.Code != 204 {
		t.Fatalf("merged host finish %d %s", again.Code, again.Body)
	}
}

func memberByID(room map[string]any, userID string) map[string]any {
	members, _ := room["members"].([]any)
	for _, item := range members {
		member, _ := item.(map[string]any)
		if member["userId"] == userID {
			return member
		}
	}
	return nil
}

func TestMemoryStoreConcurrentInserts(t *testing.T) {
	store := NewMemoryStore()
	const n = 32
	var wg sync.WaitGroup
	wg.Add(n)
	errCh := make(chan error, n)
	for i := 0; i < n; i++ {
		go func(i int) {
			defer wg.Done()
			errCh <- store.InTx(context.Background(), func(tx Store) error {
				return tx.InsertRequest(context.Background(), Request{
					ID:        fmt.Sprintf("r%d", i),
					From:      "a",
					To:        fmt.Sprintf("b%d", i),
					Status:    "pending",
					CreatedAt: time.Date(2026, 12, 11, 0, 0, 0, 0, time.UTC),
				})
			})
		}(i)
	}
	wg.Wait()
	close(errCh)
	for err := range errCh {
		if err != nil {
			t.Fatal(err)
		}
	}
	var count int
	err := store.InTx(context.Background(), func(tx Store) error {
		rows, err := tx.RequestsTouching(context.Background(), "a")
		count = len(rows)
		return err
	})
	if err != nil {
		t.Fatal(err)
	}
	if count != n {
		t.Fatalf("stored %d requests", count)
	}
}

func befriend(t *testing.T, api *API, from, to account) {
	t.Helper()
	asked := postSport(t, api, "/v1/friends/requests", map[string]any{"uid": to.uid}, from.token)
	if asked.Code != 200 {
		t.Fatalf("request %d %s", asked.Code, asked.Body)
	}
	requestID := asked.JSON["requestId"].(string)
	accept := postSport(t, api, "/v1/friends/requests/"+requestID+"/accept", nil, to.token)
	if accept.Code != 204 {
		t.Fatalf("accept %d %s", accept.Code, accept.Body)
	}
}

func TestRequestFriendByUserIDIncludesEmail(t *testing.T) {
	auth, api, _ := testAPI(t)
	host := login(t, auth, "13800138000", "小林")
	guest, err := auth.RegisterEmail(context.Background(), user.LoginInput{
		Email:       strPtr("ning@example.com"),
		Password:    strPtr("correct-horse"),
		DisplayName: strPtr("阿宁"),
	})
	if err != nil {
		t.Fatal(err)
	}
	if !isAccountID(guest.User.ID) {
		t.Fatalf("user id %q is not a lowercase hex uuid", guest.User.ID)
	}
	if !tenDigitUID(guest.User.UID) {
		t.Fatalf("uid %q is not 10 digits", guest.User.UID)
	}

	padded := "  " + guest.User.UID + " "
	asked := postSport(t, api, "/v1/friends/requests", map[string]any{"uid": padded}, host.token)
	if asked.Code != 200 || asked.JSON["userId"] != guest.User.ID || asked.JSON["uid"] != guest.User.UID || asked.JSON["email"] != "ning@example.com" || asked.JSON["displayName"] != "阿宁" {
		t.Fatalf("request %d %#v", asked.Code, asked.JSON)
	}
	requestID, _ := asked.JSON["requestId"].(string)
	accept := postSport(t, api, "/v1/friends/requests/"+requestID+"/accept", nil, guest.Session.Token)
	if accept.Code != 204 {
		t.Fatalf("accept %d %s", accept.Code, accept.Body)
	}
	listed := getSport(t, api, "/v1/friends", host.token)
	friends, _ := listed.JSON["friends"].([]any)
	if listed.Code != 200 || len(friends) != 1 || friends[0].(map[string]any)["email"] != "ning@example.com" || friends[0].(map[string]any)["uid"] != guest.User.UID {
		t.Fatalf("friends %#v", listed.JSON)
	}

	self := postSport(t, api, "/v1/friends/requests", map[string]any{"uid": host.uid}, host.token)
	if self.Code != 400 || codeOf(self) != "self_request" {
		t.Fatalf("self %d %s", self.Code, self.Body)
	}

	blank := postSport(t, api, "/v1/friends/requests", map[string]any{"uid": "  "}, host.token)
	if blank.Code != 404 || codeOf(blank) != "user_not_found" {
		t.Fatalf("blank %d %s", blank.Code, blank.Body)
	}

	letters := postSport(t, api, "/v1/friends/requests", map[string]any{"uid": guest.User.ID}, host.token)
	if letters.Code != 404 || codeOf(letters) != "user_not_found" {
		t.Fatalf("uuid %d %s", letters.Code, letters.Body)
	}
}

func tenDigitUID(value string) bool {
	if len(value) != 10 {
		return false
	}
	for _, r := range value {
		if r < '0' || r > '9' {
			return false
		}
	}
	return true
}

// Account ids are UUID text from user.newID: 8-4-4-4-12 lowercase hex, not a decimal integer.
func isAccountID(id string) bool {
	parts := strings.Split(id, "-")
	widths := []int{8, 4, 4, 4, 12}
	if len(parts) != len(widths) {
		return false
	}
	for i, part := range parts {
		if len(part) != widths[i] {
			return false
		}
		for _, r := range part {
			if (r < '0' || r > '9') && (r < 'a' || r > 'f') {
				return false
			}
		}
	}
	return true
}

func memberInvited(room map[string]any, userID string) bool {
	members, _ := room["members"].([]any)
	for _, item := range members {
		member, _ := item.(map[string]any)
		if member["userId"] == userID && member["inviteStatus"] == "invited" {
			return true
		}
	}
	return false
}

func friendListIs(response sportResponse, userID string) bool {
	if response.Code != 200 {
		return false
	}
	friends, _ := response.JSON["friends"].([]any)
	if len(friends) != 1 {
		return false
	}
	card, _ := friends[0].(map[string]any)
	return card["userId"] == userID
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
	uid   string
	phone string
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
	if !tenDigitUID(result.User.UID) {
		t.Fatalf("uid %q is not 10 digits", result.User.UID)
	}
	return account{token: result.Session.Token, id: result.User.ID, uid: result.User.UID, phone: phone}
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
