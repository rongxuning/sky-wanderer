package sport

import (
	"encoding/json"
	"io"
	"net/http"
	"strings"
)

func (a *API) Serve(w http.ResponseWriter, r *http.Request, path string) error {
	token := bearer(r)
	switch {
	case r.Method == http.MethodPost && path == "/v1/friends/requests":
		body, err := readJSON(r, 16_384)
		if err != nil {
			return err
		}
		userID, _ := body["userId"].(string)
		card, err := a.RequestFriend(r.Context(), token, userID)
		if err != nil {
			return err
		}
		writeJSON(w, http.StatusOK, card)
		return nil
	case r.Method == http.MethodGet && path == "/v1/friends":
		list, err := a.ListFriends(r.Context(), token)
		if err != nil {
			return err
		}
		writeJSON(w, http.StatusOK, list)
		return nil
	case r.Method == http.MethodPost && strings.HasPrefix(path, "/v1/friends/requests/") && strings.HasSuffix(path, "/accept"):
		id := strings.TrimSuffix(strings.TrimPrefix(path, "/v1/friends/requests/"), "/accept")
		if id == "" || strings.Contains(id, "/") {
			return errCode("not_found", "friend request was not found")
		}
		if err := a.AcceptFriend(r.Context(), token, id); err != nil {
			return err
		}
		w.WriteHeader(http.StatusNoContent)
		return nil
	case r.Method == http.MethodPost && strings.HasPrefix(path, "/v1/friends/requests/") && strings.HasSuffix(path, "/decline"):
		id := strings.TrimSuffix(strings.TrimPrefix(path, "/v1/friends/requests/"), "/decline")
		if id == "" || strings.Contains(id, "/") {
			return errCode("not_found", "friend request was not found")
		}
		if err := a.DeclineFriend(r.Context(), token, id); err != nil {
			return err
		}
		w.WriteHeader(http.StatusNoContent)
		return nil
	case r.Method == http.MethodDelete && strings.HasPrefix(path, "/v1/friends/"):
		id := strings.TrimPrefix(path, "/v1/friends/")
		if id == "" || strings.Contains(id, "/") {
			return errCode("not_found", "friend was not found")
		}
		if err := a.DeleteFriend(r.Context(), token, id); err != nil {
			return err
		}
		w.WriteHeader(http.StatusNoContent)
		return nil
	case r.Method == http.MethodPost && path == "/v1/live-sessions":
		body, err := readJSON(r, 2_000_000)
		if err != nil {
			return err
		}
		input, err := createInput(body)
		if err != nil {
			return err
		}
		room, err := a.CreateSession(r.Context(), token, input)
		if err != nil {
			return err
		}
		writeJSON(w, http.StatusOK, map[string]any{"session": room})
		return nil
	case r.Method == http.MethodGet && path == "/v1/live-sessions/inbox":
		box, err := a.Inbox(r.Context(), token)
		if err != nil {
			return err
		}
		writeJSON(w, http.StatusOK, box)
		return nil
	case r.Method == http.MethodPost && strings.HasPrefix(path, "/v1/live-sessions/") && strings.HasSuffix(path, "/revise"):
		body, err := readJSON(r, 2_000_000)
		if err != nil {
			return err
		}
		input, err := createInput(body)
		if err != nil {
			return err
		}
		replace, _ := body["replaceRoute"].(bool)
		room, err := a.ReviseSession(r.Context(), token, sessionID(path, "/revise"), input, replace)
		if err != nil {
			return err
		}
		writeJSON(w, http.StatusOK, map[string]any{"session": room})
		return nil
	case r.Method == http.MethodPost && strings.HasPrefix(path, "/v1/live-sessions/") && strings.HasSuffix(path, "/join"):
		id := sessionID(path, "/join")
		body, err := readJSON(r, 16_384)
		if err != nil {
			return err
		}
		accept, _ := body["acceptRoute"].(bool)
		room, err := a.Join(r.Context(), token, id, accept)
		if err != nil {
			return err
		}
		writeJSON(w, http.StatusOK, map[string]any{"session": room})
		return nil
	case r.Method == http.MethodPost && strings.HasPrefix(path, "/v1/live-sessions/") && strings.HasSuffix(path, "/decline"):
		if err := a.DeclineSession(r.Context(), token, sessionID(path, "/decline")); err != nil {
			return err
		}
		w.WriteHeader(http.StatusNoContent)
		return nil
	case r.Method == http.MethodPost && strings.HasPrefix(path, "/v1/live-sessions/") && strings.HasSuffix(path, "/presence"):
		body, err := readJSON(r, 16_384)
		if err != nil {
			return err
		}
		result, err := a.Publish(r.Context(), token, sessionID(path, "/presence"), presenceInput(body))
		if err != nil {
			return err
		}
		writeJSON(w, http.StatusOK, result)
		return nil
	case r.Method == http.MethodPost && strings.HasPrefix(path, "/v1/live-sessions/") && strings.HasSuffix(path, "/finish"):
		if err := a.Finish(r.Context(), token, sessionID(path, "/finish")); err != nil {
			return err
		}
		w.WriteHeader(http.StatusNoContent)
		return nil
	default:
		return errCode("not_found", "not found")
	}
}

func sessionID(path, suffix string) string {
	id := strings.TrimSuffix(strings.TrimPrefix(path, "/v1/live-sessions/"), suffix)
	if id == "" || strings.Contains(id, "/") {
		return ""
	}
	return id
}

func createInput(body map[string]any) (CreateInput, error) {
	sportName, _ := body["sport"].(string)
	routeName, _ := body["routeName"].(string)
	var friendIDs []string
	switch raw := body["friendIds"].(type) {
	case []any:
		for _, item := range raw {
			id, _ := item.(string)
			friendIDs = append(friendIDs, id)
		}
	case nil:
	default:
		return CreateInput{}, errCode("invalid_member", "friendIds must be a list of ids")
	}
	points, err := pointsFrom(body["route"])
	if err != nil {
		return CreateInput{}, err
	}
	return CreateInput{Sport: sportName, RouteName: routeName, Route: points, FriendIDs: friendIDs}, nil
}

func pointsFrom(raw any) ([]Point, error) {
	if raw == nil {
		return nil, nil
	}
	items, ok := raw.([]any)
	if !ok {
		return nil, errCode("invalid_coordinate", "route must be a list of coordinates")
	}
	points := make([]Point, 0, len(items))
	for _, item := range items {
		obj, ok := item.(map[string]any)
		if !ok {
			return nil, errCode("invalid_coordinate", "route coordinate is invalid")
		}
		lat, latOK := number(obj["latitude"])
		lng, lngOK := number(obj["longitude"])
		if !latOK || !lngOK {
			return nil, errCode("invalid_coordinate", "route coordinate is invalid")
		}
		points = append(points, Point{Latitude: lat, Longitude: lng})
	}
	return points, nil
}

func presenceInput(body map[string]any) PresenceInput {
	lat, _ := number(body["latitude"])
	lng, _ := number(body["longitude"])
	state, _ := body["state"].(string)
	return PresenceInput{
		State:        state,
		Latitude:     lat,
		Longitude:    lng,
		PaceSecPerKm: optionalNumber(body["paceSecPerKm"]),
		HeartRate:    optionalNumber(body["heartRate"]),
		Cadence:      optionalNumber(body["cadence"]),
	}
}

func number(raw any) (float64, bool) {
	switch value := raw.(type) {
	case float64:
		return value, true
	case json.Number:
		parsed, err := value.Float64()
		return parsed, err == nil
	default:
		return 0, false
	}
}

func optionalNumber(raw any) *float64 {
	if raw == nil {
		return nil
	}
	value, ok := number(raw)
	if !ok {
		return nil
	}
	return &value
}

func readJSON(r *http.Request, limit int64) (map[string]any, error) {
	defer r.Body.Close()
	raw, err := io.ReadAll(io.LimitReader(r.Body, limit+1))
	if err != nil {
		return nil, errCode("invalid_body", "body must be JSON")
	}
	if int64(len(raw)) > limit {
		return nil, errCode("invalid_body", "body is too large")
	}
	if len(raw) == 0 {
		return map[string]any{}, nil
	}
	if !json.Valid(raw) {
		return nil, errCode("invalid_body", "body must be JSON")
	}
	decoder := json.NewDecoder(strings.NewReader(string(raw)))
	decoder.UseNumber()
	var body map[string]any
	if err := decoder.Decode(&body); err != nil {
		return nil, errCode("invalid_body", "body must be JSON")
	}
	if body == nil {
		body = map[string]any{}
	}
	return body, nil
}

func bearer(r *http.Request) string {
	header := r.Header.Get("Authorization")
	parts := strings.Split(header, " ")
	if len(parts) < 2 || !strings.EqualFold(parts[0], "bearer") || parts[1] == "" {
		return ""
	}
	return parts[1]
}

func writeJSON(w http.ResponseWriter, status int, body any) {
	var buf strings.Builder
	enc := json.NewEncoder(&buf)
	enc.SetEscapeHTML(false)
	if err := enc.Encode(body); err != nil {
		http.Error(w, `{"error":{"code":"internal","message":"internal error"}}`, http.StatusInternalServerError)
		return
	}
	payload := strings.TrimRight(buf.String(), "\n")
	w.Header().Set("content-type", "application/json; charset=utf-8")
	w.Header().Set("cache-control", "no-store")
	w.WriteHeader(status)
	_, _ = io.WriteString(w, payload)
}

func Status(code string) int {
	switch code {
	case "not_authenticated":
		return http.StatusUnauthorized
	case "forbidden":
		return http.StatusForbidden
	case "user_not_found", "not_found":
		return http.StatusNotFound
	case "already_friends", "incoming_pending", "session_busy", "member_busy", "already_finished", "already_started", "invite_locked":
		return http.StatusConflict
	case "session_closed":
		return http.StatusGone
	default:
		return http.StatusBadRequest
	}
}
