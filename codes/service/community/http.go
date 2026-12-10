package community

import (
	"encoding/json"
	"errors"
	"io"
	"log"
	"net/http"
	"strings"
)

type Route struct {
	Method  string
	Pattern string
	Handler http.Handler
}

type HTTPDeps struct {
	Service *Service
	// UserID extracts the authenticated user id; gateway closes over CurrentUser.
	UserID func(*http.Request) (string, error)
}

func Routes(deps HTTPDeps) []Route {
	return []Route{
		{Method: http.MethodGet, Pattern: "/v1/community/friends", Handler: listFriends(deps)},
		{Method: http.MethodPost, Pattern: "/v1/community/friends/requests", Handler: createFriendRequest(deps)},
		{Method: http.MethodGet, Pattern: "/v1/community/friends/requests", Handler: listFriendRequests(deps)},
		{Method: http.MethodPost, Pattern: "/v1/community/friends/requests/{id}/accept", Handler: acceptFriendRequest(deps)},
		{Method: http.MethodPost, Pattern: "/v1/community/friends/requests/{id}/reject", Handler: rejectFriendRequest(deps)},
		{Method: http.MethodDelete, Pattern: "/v1/community/friends/{userId}", Handler: removeFriend(deps)},
		{Method: http.MethodGet, Pattern: "/v1/community/teams", Handler: listTeams(deps)},
		{Method: http.MethodPost, Pattern: "/v1/community/teams", Handler: createTeam(deps)},
		{Method: http.MethodGet, Pattern: "/v1/community/teams/{id}", Handler: getTeam(deps)},
		{Method: http.MethodPost, Pattern: "/v1/community/teams/join", Handler: joinTeam(deps)},
		{Method: http.MethodPost, Pattern: "/v1/community/teams/{id}/leave", Handler: leaveTeam(deps)},
		{Method: http.MethodPost, Pattern: "/v1/community/teams/{id}/dissolve", Handler: dissolveTeam(deps)},
	}
}

func listFriends(deps HTTPDeps) http.Handler {
	return http.HandlerFunc(func(w http.ResponseWriter, r *http.Request) {
		userID, err := requireUser(deps, r)
		if err != nil {
			writeMapped(w, err)
			return
		}
		if r.URL.Path != "/v1/community/friends" {
			writeError(w, http.StatusNotFound, "not_found", "not found")
			return
		}
		ids, err := deps.Service.ListFriends(r.Context(), userID)
		if err != nil {
			writeMapped(w, err)
			return
		}
		if ids == nil {
			ids = []string{}
		}
		writeJSON(w, http.StatusOK, map[string]any{"friends": ids})
	})
}

func createFriendRequest(deps HTTPDeps) http.Handler {
	return http.HandlerFunc(func(w http.ResponseWriter, r *http.Request) {
		userID, err := requireUser(deps, r)
		if err != nil {
			writeMapped(w, err)
			return
		}
		var body struct {
			ToUserID string `json:"toUserId"`
		}
		if err := readObject(r, &body); err != nil {
			writeMapped(w, err)
			return
		}
		created, err := deps.Service.RequestFriend(r.Context(), userID, body.ToUserID)
		if err != nil {
			writeMapped(w, err)
			return
		}
		writeJSON(w, http.StatusOK, friendRequestJSON(created))
	})
}

func listFriendRequests(deps HTTPDeps) http.Handler {
	return http.HandlerFunc(func(w http.ResponseWriter, r *http.Request) {
		userID, err := requireUser(deps, r)
		if err != nil {
			writeMapped(w, err)
			return
		}
		if r.URL.Path != "/v1/community/friends/requests" {
			writeError(w, http.StatusNotFound, "not_found", "not found")
			return
		}
		items, err := deps.Service.ListRequests(r.Context(), userID, r.URL.Query().Get("box"))
		if err != nil {
			writeMapped(w, err)
			return
		}
		out := make([]friendRequestBody, 0, len(items))
		for _, item := range items {
			out = append(out, friendRequestJSON(item))
		}
		writeJSON(w, http.StatusOK, map[string]any{"requests": out})
	})
}

func acceptFriendRequest(deps HTTPDeps) http.Handler {
	return friendRequestAction(deps, "accept", func(r *http.Request, userID, requestID string) error {
		return deps.Service.AcceptFriend(r.Context(), userID, requestID)
	})
}

func rejectFriendRequest(deps HTTPDeps) http.Handler {
	return friendRequestAction(deps, "reject", func(r *http.Request, userID, requestID string) error {
		return deps.Service.RejectFriend(r.Context(), userID, requestID)
	})
}

func friendRequestAction(deps HTTPDeps, action string, fn func(*http.Request, string, string) error) http.Handler {
	return http.HandlerFunc(func(w http.ResponseWriter, r *http.Request) {
		userID, err := requireUser(deps, r)
		if err != nil {
			writeMapped(w, err)
			return
		}
		requestID, ok := pathParam(r.URL.Path, "/v1/community/friends/requests/", action)
		if !ok {
			writeError(w, http.StatusNotFound, "not_found", "not found")
			return
		}
		if err := fn(r, userID, requestID); err != nil {
			writeMapped(w, err)
			return
		}
		writeNoContent(w)
	})
}

func removeFriend(deps HTTPDeps) http.Handler {
	return http.HandlerFunc(func(w http.ResponseWriter, r *http.Request) {
		userID, err := requireUser(deps, r)
		if err != nil {
			writeMapped(w, err)
			return
		}
		otherID, ok := pathParam(r.URL.Path, "/v1/community/friends/", "")
		if !ok {
			writeError(w, http.StatusNotFound, "not_found", "not found")
			return
		}
		if err := deps.Service.RemoveFriend(r.Context(), userID, otherID); err != nil {
			writeMapped(w, err)
			return
		}
		writeNoContent(w)
	})
}

func listTeams(deps HTTPDeps) http.Handler {
	return http.HandlerFunc(func(w http.ResponseWriter, r *http.Request) {
		userID, err := requireUser(deps, r)
		if err != nil {
			writeMapped(w, err)
			return
		}
		if r.URL.Path != "/v1/community/teams" {
			writeError(w, http.StatusNotFound, "not_found", "not found")
			return
		}
		teams, err := deps.Service.ListMyTeams(r.Context(), userID)
		if err != nil {
			writeMapped(w, err)
			return
		}
		out := make([]teamBody, 0, len(teams))
		for _, team := range teams {
			out = append(out, teamJSON(team))
		}
		writeJSON(w, http.StatusOK, map[string]any{"teams": out})
	})
}

func createTeam(deps HTTPDeps) http.Handler {
	return http.HandlerFunc(func(w http.ResponseWriter, r *http.Request) {
		userID, err := requireUser(deps, r)
		if err != nil {
			writeMapped(w, err)
			return
		}
		var body struct {
			Name string `json:"name"`
		}
		if err := readObject(r, &body); err != nil {
			writeMapped(w, err)
			return
		}
		team, invite, err := deps.Service.CreateTeam(r.Context(), userID, body.Name)
		if err != nil {
			writeMapped(w, err)
			return
		}
		writeJSON(w, http.StatusOK, struct {
			Team   teamBody   `json:"team"`
			Invite inviteBody `json:"invite"`
		}{Team: teamJSON(team), Invite: inviteJSON(invite)})
	})
}

func getTeam(deps HTTPDeps) http.Handler {
	return http.HandlerFunc(func(w http.ResponseWriter, r *http.Request) {
		userID, err := requireUser(deps, r)
		if err != nil {
			writeMapped(w, err)
			return
		}
		teamID, ok := pathParam(r.URL.Path, "/v1/community/teams/", "")
		if !ok {
			writeError(w, http.StatusNotFound, "not_found", "not found")
			return
		}
		members, err := deps.Service.ListTeamMembers(r.Context(), userID, teamID)
		if err != nil {
			writeMapped(w, err)
			return
		}
		teams, err := deps.Service.ListMyTeams(r.Context(), userID)
		if err != nil {
			writeMapped(w, err)
			return
		}
		var found *Team
		for i := range teams {
			if teams[i].ID == teamID {
				found = &teams[i]
				break
			}
		}
		if found == nil {
			writeError(w, http.StatusNotFound, "not_found", "team not found")
			return
		}
		out := make([]memberBody, 0, len(members))
		for _, member := range members {
			out = append(out, memberJSON(member))
		}
		writeJSON(w, http.StatusOK, struct {
			Team    teamBody     `json:"team"`
			Members []memberBody `json:"members"`
		}{Team: teamJSON(*found), Members: out})
	})
}

func joinTeam(deps HTTPDeps) http.Handler {
	return http.HandlerFunc(func(w http.ResponseWriter, r *http.Request) {
		userID, err := requireUser(deps, r)
		if err != nil {
			writeMapped(w, err)
			return
		}
		var body struct {
			Code string `json:"code"`
		}
		if err := readObject(r, &body); err != nil {
			writeMapped(w, err)
			return
		}
		team, err := deps.Service.JoinTeamByCode(r.Context(), userID, body.Code)
		if err != nil {
			writeMapped(w, err)
			return
		}
		writeJSON(w, http.StatusOK, map[string]any{"team": teamJSON(team)})
	})
}

func leaveTeam(deps HTTPDeps) http.Handler {
	return teamAction(deps, "leave", func(r *http.Request, userID, teamID string) error {
		return deps.Service.LeaveTeam(r.Context(), userID, teamID)
	})
}

func dissolveTeam(deps HTTPDeps) http.Handler {
	return teamAction(deps, "dissolve", func(r *http.Request, userID, teamID string) error {
		return deps.Service.DissolveTeam(r.Context(), userID, teamID)
	})
}

func teamAction(deps HTTPDeps, action string, fn func(*http.Request, string, string) error) http.Handler {
	return http.HandlerFunc(func(w http.ResponseWriter, r *http.Request) {
		userID, err := requireUser(deps, r)
		if err != nil {
			writeMapped(w, err)
			return
		}
		teamID, ok := pathParam(r.URL.Path, "/v1/community/teams/", action)
		if !ok {
			writeError(w, http.StatusNotFound, "not_found", "not found")
			return
		}
		if err := fn(r, userID, teamID); err != nil {
			writeMapped(w, err)
			return
		}
		writeNoContent(w)
	})
}

func requireUser(deps HTTPDeps, r *http.Request) (string, error) {
	if deps.UserID == nil {
		return "", errors.New("user id extractor is missing")
	}
	return deps.UserID(r)
}

// pathParam takes the single segment between prefix and an optional suffix.
// suffix "" means the remainder must be one segment. Otherwise the path must
// be prefix + id + "/" + suffix.
func pathParam(path, prefix, suffix string) (string, bool) {
	rest, ok := strings.CutPrefix(path, prefix)
	if !ok || rest == "" {
		return "", false
	}
	if suffix == "" {
		if strings.Contains(rest, "/") {
			return "", false
		}
		return rest, true
	}
	id, tail, found := strings.Cut(rest, "/")
	if !found || id == "" || tail != suffix {
		return "", false
	}
	return id, true
}

type friendRequestBody struct {
	ID         string  `json:"id"`
	FromUserID string  `json:"fromUserId"`
	ToUserID   string  `json:"toUserId"`
	Status     string  `json:"status"`
	CreatedAt  string  `json:"createdAt"`
	ResolvedAt *string `json:"resolvedAt,omitempty"`
}

func friendRequestJSON(req FriendRequest) friendRequestBody {
	return friendRequestBody{
		ID:         req.ID,
		FromUserID: req.FromUserID,
		ToUserID:   req.ToUserID,
		Status:     req.Status,
		CreatedAt:  req.CreatedAt,
		ResolvedAt: req.ResolvedAt,
	}
}

type teamBody struct {
	ID          string  `json:"id"`
	Name        string  `json:"name"`
	CreatedBy   string  `json:"createdBy"`
	CreatedAt   string  `json:"createdAt"`
	JoinMode    string  `json:"joinMode"`
	MemberLimit int     `json:"memberLimit"`
	AvatarURL   *string `json:"avatarUrl,omitempty"`
}

func teamJSON(team Team) teamBody {
	return teamBody{
		ID:          team.ID,
		Name:        team.Name,
		CreatedBy:   team.CreatedBy,
		CreatedAt:   team.CreatedAt,
		JoinMode:    team.JoinMode,
		MemberLimit: team.MemberLimit,
		AvatarURL:   team.AvatarURL,
	}
}

type inviteBody struct {
	ID            string  `json:"id"`
	TeamID        string  `json:"teamId"`
	CreatedBy     string  `json:"createdBy"`
	CreatedAt     string  `json:"createdAt"`
	Code          string  `json:"code"`
	InvitedUserID *string `json:"invitedUserId,omitempty"`
	ExpiresAt     *string `json:"expiresAt,omitempty"`
}

func inviteJSON(invite TeamInvite) inviteBody {
	return inviteBody{
		ID:            invite.ID,
		TeamID:        invite.TeamID,
		CreatedBy:     invite.CreatedBy,
		CreatedAt:     invite.CreatedAt,
		Code:          invite.Code,
		InvitedUserID: invite.InvitedUserID,
		ExpiresAt:     invite.ExpiresAt,
	}
}

type memberBody struct {
	TeamID   string `json:"teamId"`
	UserID   string `json:"userId"`
	Role     string `json:"role"`
	JoinedAt string `json:"joinedAt"`
}

func memberJSON(member TeamMember) memberBody {
	return memberBody{
		TeamID:   member.TeamID,
		UserID:   member.UserID,
		Role:     member.Role,
		JoinedAt: member.JoinedAt,
	}
}

func readObject(r *http.Request, dest any) error {
	if r.Body == nil {
		return errf("invalid_body", "body must be a JSON object")
	}
	defer r.Body.Close()
	raw, err := io.ReadAll(io.LimitReader(r.Body, 32_769))
	if err != nil {
		return err
	}
	if len(raw) > 32_768 {
		return errf("invalid_body", "body is too large")
	}
	if len(strings.TrimSpace(string(raw))) == 0 {
		return errf("invalid_body", "body must be a JSON object")
	}
	if !json.Valid(raw) {
		return errf("invalid_body", "body must be JSON")
	}
	var probe any
	if err := json.Unmarshal(raw, &probe); err != nil {
		return errf("invalid_body", "body must be JSON")
	}
	if _, ok := probe.(map[string]any); !ok {
		return errf("invalid_body", "body must be a JSON object")
	}
	if err := json.Unmarshal(raw, dest); err != nil {
		return errf("invalid_body", "body must be JSON")
	}
	return nil
}

func writeMapped(w http.ResponseWriter, err error) {
	var communityErr *Error
	if errors.As(err, &communityErr) && communityErr != nil {
		writeError(w, statusFor(communityErr.Code), communityErr.Code, communityErr.Message)
		return
	}
	log.Printf("community request error: %v", err)
	writeError(w, http.StatusInternalServerError, "internal", "internal error")
}

func statusFor(code string) int {
	switch code {
	case "not_authenticated":
		return http.StatusUnauthorized
	case "forbidden":
		return http.StatusForbidden
	case "not_found", "team_not_found":
		return http.StatusNotFound
	default:
		return http.StatusBadRequest
	}
}

func writeError(w http.ResponseWriter, status int, code, message string) {
	writeJSON(w, status, map[string]any{
		"error": map[string]string{"code": code, "message": message},
	})
}

func writeNoContent(w http.ResponseWriter) {
	w.Header().Set("cache-control", "no-store")
	w.WriteHeader(http.StatusNoContent)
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
