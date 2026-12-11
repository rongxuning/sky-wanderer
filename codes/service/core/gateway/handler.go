package gateway

import (
	"context"
	"encoding/json"
	"errors"
	"io"
	"log"
	"net/http"
	"net/url"
	"strings"

	"skywanderer/codes/service/community"
	"skywanderer/codes/service/core/sport"
	"skywanderer/codes/service/user"
)

type Ready func(context.Context) error

func NewHandler(auth *user.Service, ready Ready, communitySvc *community.Service, social *sport.API) http.Handler {
	var communityRoutes []community.Route
	if communitySvc != nil {
		communityRoutes = community.Routes(community.HTTPDeps{
			Service: communitySvc,
			UserID:  communityUserID(auth),
		})
	}
	return http.HandlerFunc(func(w http.ResponseWriter, r *http.Request) {
		path := r.URL.Path
		if len(path) > 1 && strings.HasSuffix(path, "/") {
			path = path[:len(path)-1]
		}
		defer func() {
			if recovered := recover(); recovered != nil {
				log.Printf("panic: %v", recovered)
				writeError(w, 500, "internal", "internal error")
			}
		}()
		if err := dispatch(auth, ready, communityRoutes, social, path, w, r); err != nil {
			var authErr *user.AuthError
			if errors.As(err, &authErr) {
				writeError(w, statusFor(authErr.Code), authErr.Code, authErr.Message)
				return
			}
			var sportErr *sport.Error
			if errors.As(err, &sportErr) {
				writeError(w, sport.Status(sportErr.Code), sportErr.Code, sportErr.Message)
				return
			}
			var communityErr *community.Error
			if errors.As(err, &communityErr) {
				writeError(w, statusForCommunity(communityErr.Code), communityErr.Code, communityErr.Message)
				return
			}
			log.Printf("request error: %v", err)
			writeError(w, 500, "internal", "internal error")
		}
	})
}

func communityUserID(auth *user.Service) func(*http.Request) (string, error) {
	return func(req *http.Request) (string, error) {
		token := bearer(req)
		if token == "" || auth == nil {
			return "", &community.Error{Code: "not_authenticated", Message: "session is missing or expired"}
		}
		current, err := auth.CurrentUser(req.Context(), token)
		if err != nil {
			var authErr *user.AuthError
			if errors.As(err, &authErr) && authErr.Code == "not_authenticated" {
				return "", &community.Error{Code: "not_authenticated", Message: "session is missing or expired"}
			}
			return "", err
		}
		return current.ID, nil
	}
}

func dispatch(auth *user.Service, ready Ready, communityRoutes []community.Route, social *sport.API, path string, w http.ResponseWriter, r *http.Request) error {
	if social != nil && (strings.HasPrefix(path, "/v1/friends") || strings.HasPrefix(path, "/v1/live-sessions")) {
		return social.Serve(w, r, path)
	}
	for _, route := range sport.Routes() {
		if r.Method == route.Method && path == route.Pattern && route.Handler != nil {
			route.Handler.ServeHTTP(w, r)
			return nil
		}
	}
	if route, ok := matchCommunity(r.Method, path, communityRoutes); ok {
		// Handlers read r.URL.Path; keep it aligned with the stripped match path.
		req := r
		if r.URL.Path != path {
			cloned := *r
			urlCopy := *r.URL
			urlCopy.Path = path
			cloned.URL = &urlCopy
			req = &cloned
		}
		route.Handler.ServeHTTP(w, req)
		return nil
	}
	if r.Method == http.MethodGet && path == "/health" {
		if ready != nil {
			if err := ready(r.Context()); err != nil {
				var authErr *user.AuthError
				if errors.As(err, &authErr) {
					return authErr
				}
				return &user.AuthError{Code: "db_unavailable", Message: "database is unavailable"}
			}
		}
		writeJSON(w, http.StatusOK, map[string]bool{"ok": true})
		return nil
	}
	if r.Method == http.MethodGet && path == "/v1/auth/wechat/callback" {
		redirectToApp(w, "wechat", callbackQuery(r.URL.Query()))
		return nil
	}
	if r.Method == http.MethodGet && path == "/v1/auth/google/callback" {
		redirectToApp(w, "google", callbackQuery(r.URL.Query()))
		return nil
	}
	if r.Method == http.MethodPost && path == "/v1/auth/phone/send-code" {
		body, err := readBody(r)
		if err != nil {
			return err
		}
		phone, ok := body.Phone.(string)
		if !ok {
			return &user.AuthError{Code: "invalid_phone", Message: "phone must be an E.164 number"}
		}
		result, err := auth.SendPhoneCode(r.Context(), phone)
		if err != nil {
			return err
		}
		writeJSON(w, http.StatusOK, result)
		return nil
	}
	if r.Method == http.MethodPost && path == "/v1/auth/register" {
		body, err := readBody(r)
		if err != nil {
			return err
		}
		input, err := readEmailRegister(body)
		if err != nil {
			return err
		}
		result, err := auth.RegisterEmail(r.Context(), input)
		if err != nil {
			return err
		}
		identities, err := auth.ListIdentities(r.Context(), result.Session.Token)
		if err != nil {
			return err
		}
		writeJSON(w, http.StatusOK, authPayload{
			User:       result.User,
			Session:    result.Session,
			Created:    result.Created,
			Merged:     false,
			Identities: identities,
		})
		return nil
	}
	if r.Method == http.MethodPost && path == "/v1/auth/login" {
		body, err := readBody(r)
		if err != nil {
			return err
		}
		input, err := readLogin(body)
		if err != nil {
			return err
		}
		result, err := auth.LoginOrRegister(r.Context(), input)
		if err != nil {
			return err
		}
		identities, err := auth.ListIdentities(r.Context(), result.Session.Token)
		if err != nil {
			return err
		}
		writeJSON(w, http.StatusOK, authPayload{
			User:       result.User,
			Session:    result.Session,
			Created:    result.Created,
			Merged:     false,
			Identities: identities,
		})
		return nil
	}
	token := bearer(r)
	if token == "" {
		return &user.AuthError{Code: "not_authenticated", Message: "session is missing or expired"}
	}
	if r.Method == http.MethodPost && path == "/v1/auth/bind" {
		body, err := readBody(r)
		if err != nil {
			return err
		}
		input, err := readLogin(body)
		if err != nil {
			return err
		}
		result, err := auth.BindIdentity(r.Context(), user.BindInput{LoginInput: input, SessionToken: token})
		if err != nil {
			return err
		}
		identities, err := auth.ListIdentities(r.Context(), result.Session.Token)
		if err != nil {
			return err
		}
		writeJSON(w, http.StatusOK, authPayload{
			User:       result.User,
			Session:    result.Session,
			Created:    false,
			Merged:     result.Merged,
			Identities: identities,
		})
		return nil
	}
	if r.Method == http.MethodGet && path == "/v1/auth/identities" {
		identities, err := auth.ListIdentities(r.Context(), token)
		if err != nil {
			return err
		}
		writeJSON(w, http.StatusOK, map[string]any{"identities": identities})
		return nil
	}
	if r.Method == http.MethodDelete && path == "/v1/auth/identities" {
		body, err := readBody(r)
		if err != nil {
			return err
		}
		input, err := readLogin(body)
		if err != nil {
			return err
		}
		if input.ProviderSubject == "" {
			return &user.AuthError{Code: "invalid_subject", Message: "providerSubject is required"}
		}
		if err := auth.UnbindIdentity(r.Context(), user.UnbindInput{
			SessionToken:    token,
			Type:            input.Type,
			ProviderSubject: input.ProviderSubject,
		}); err != nil {
			return err
		}
		identities, err := auth.ListIdentities(r.Context(), token)
		if err != nil {
			return err
		}
		writeJSON(w, http.StatusOK, map[string]any{"identities": identities})
		return nil
	}
	if r.Method == http.MethodPost && path == "/v1/auth/logout" {
		if err := auth.Logout(r.Context(), token); err != nil {
			return err
		}
		w.Header().Set("cache-control", "no-store")
		w.WriteHeader(http.StatusNoContent)
		return nil
	}
	if r.Method == http.MethodPatch && path == "/v1/auth/profile" {
		body, err := readBody(r)
		if err != nil {
			return err
		}
		name := stringOrEmpty(body.DisplayName)
		updated, err := auth.UpdateProfile(r.Context(), token, name)
		if err != nil {
			return err
		}
		writeJSON(w, http.StatusOK, map[string]any{"user": updated})
		return nil
	}
	if r.Method == http.MethodPost && path == "/v1/auth/password" {
		body, err := readMapBody(r, 4_096)
		if err != nil {
			return err
		}
		current, _ := body["currentPassword"].(string)
		next, _ := body["newPassword"].(string)
		if err := auth.ChangePassword(r.Context(), user.ChangePasswordInput{
			SessionToken:    token,
			CurrentPassword: current,
			NewPassword:     next,
		}); err != nil {
			return err
		}
		w.Header().Set("cache-control", "no-store")
		w.WriteHeader(http.StatusNoContent)
		return nil
	}
	if r.Method == http.MethodGet && path == "/v1/auth/avatar" {
		avatar, err := auth.GetAvatar(r.Context(), token)
		if err != nil {
			return err
		}
		if avatar == nil {
			writeJSON(w, http.StatusOK, map[string]any{"avatar": nil})
			return nil
		}
		writeJSON(w, http.StatusOK, map[string]any{"avatar": avatar})
		return nil
	}
	if r.Method == http.MethodPut && path == "/v1/auth/avatar" {
		body, err := readMapBody(r, 400_000)
		if err != nil {
			return err
		}
		image, _ := body["imageBase64"].(string)
		ctype, _ := body["contentType"].(string)
		if err := auth.SetAvatar(r.Context(), token, image, ctype); err != nil {
			return err
		}
		w.Header().Set("cache-control", "no-store")
		w.WriteHeader(http.StatusNoContent)
		return nil
	}
	if r.Method == http.MethodDelete && path == "/v1/auth/avatar" {
		if err := auth.ClearAvatar(r.Context(), token); err != nil {
			return err
		}
		w.Header().Set("cache-control", "no-store")
		w.WriteHeader(http.StatusNoContent)
		return nil
	}
	if strings.HasPrefix(path, "/v1/auth/config/") {
		kind := strings.TrimPrefix(path, "/v1/auth/config/")
		if kind == "" || strings.Contains(kind, "/") {
			writeError(w, http.StatusNotFound, "not_found", "not found")
			return nil
		}
		if r.Method == http.MethodGet {
			payload, err := auth.GetConfig(r.Context(), token, kind)
			if err != nil {
				return err
			}
			writeJSON(w, http.StatusOK, map[string]any{"kind": kind, "payload": payload})
			return nil
		}
		if r.Method == http.MethodPut {
			body, err := readMapBody(r, 16_384)
			if err != nil {
				return err
			}
			payload, _ := body["payload"].(map[string]any)
			if payload == nil {
				if raw, ok := body["payload"]; ok && raw != nil {
					return &user.AuthError{Code: "invalid_config", Message: "payload must be a JSON object"}
				}
				payload = map[string]any{}
			}
			if err := auth.PutConfig(r.Context(), token, kind, payload); err != nil {
				return err
			}
			writeJSON(w, http.StatusOK, map[string]any{"kind": kind, "payload": payload})
			return nil
		}
	}
	writeError(w, http.StatusNotFound, "not_found", "not found")
	return nil
}

type authPayload struct {
	User       user.User       `json:"user"`
	Session    user.Session    `json:"session"`
	Created    bool            `json:"created"`
	Merged     bool            `json:"merged"`
	Identities []user.Identity `json:"identities"`
}

type authBody struct {
	Type              any `json:"type"`
	ProviderSubject   any `json:"providerSubject"`
	DemoCode          any `json:"demoCode"`
	SmsCode           any `json:"smsCode"`
	AuthorizationCode any `json:"authorizationCode"`
	IDToken           any `json:"idToken"`
	CodeVerifier      any `json:"codeVerifier"`
	RedirectURI       any `json:"redirectUri"`
	ClientID          any `json:"clientId"`
	Nonce             any `json:"nonce"`
	DisplayName       any `json:"displayName"`
	Email             any `json:"email"`
	Phone             any `json:"phone"`
	Password          any `json:"password"`
}

func readLogin(body authBody) (user.LoginInput, error) {
	kind, ok := body.Type.(string)
	if !ok || !user.IsIdentityType(kind) {
		return user.LoginInput{}, &user.AuthError{Code: "invalid_subject", Message: "type must be phone, wechat, google, or email"}
	}
	return user.LoginInput{
		Type:              kind,
		ProviderSubject:   stringOrEmpty(body.ProviderSubject),
		DemoCode:          stringPtrIfString(body.DemoCode),
		SmsCode:           stringPtrIfString(body.SmsCode),
		AuthorizationCode: stringPtrIfString(body.AuthorizationCode),
		IDToken:           stringPtrIfString(body.IDToken),
		CodeVerifier:      stringPtrIfString(body.CodeVerifier),
		RedirectURI:       stringPtrIfString(body.RedirectURI),
		ClientID:          stringPtrIfString(body.ClientID),
		Nonce:             stringPtrIfString(body.Nonce),
		DisplayName:       stringPtrIfString(body.DisplayName),
		Email:             stringPtrIfString(body.Email),
		Phone:             stringPtrIfString(body.Phone),
		Password:          stringPtrIfString(body.Password),
	}, nil
}

func readEmailRegister(body authBody) (user.LoginInput, error) {
	kind := stringOrEmpty(body.Type)
	if kind == "" {
		kind = "email"
	}
	if kind != "email" {
		return user.LoginInput{}, &user.AuthError{Code: "invalid_subject", Message: "register accepts email only"}
	}
	return user.LoginInput{
		Type:            "email",
		ProviderSubject: stringOrEmpty(body.ProviderSubject),
		DisplayName:     stringPtrIfString(body.DisplayName),
		Email:           stringPtrIfString(body.Email),
		Password:        stringPtrIfString(body.Password),
	}, nil
}

func stringOrEmpty(value any) string {
	text, _ := value.(string)
	return text
}

func stringPtrIfString(value any) *string {
	text, ok := value.(string)
	if !ok {
		return nil
	}
	return &text
}

func readBody(r *http.Request) (authBody, error) {
	raw, err := readRawBody(r, 32_768)
	if err != nil {
		return authBody{}, err
	}
	if len(raw) == 0 {
		return authBody{}, nil
	}
	var probe any
	if err := json.Unmarshal(raw, &probe); err != nil {
		return authBody{}, &user.AuthError{Code: "invalid_subject", Message: "body must be JSON"}
	}
	if _, ok := probe.(map[string]any); !ok {
		return authBody{}, &user.AuthError{Code: "invalid_subject", Message: "body must be a JSON object"}
	}
	var body authBody
	if err := json.Unmarshal(raw, &body); err != nil {
		return authBody{}, &user.AuthError{Code: "invalid_subject", Message: "body must be JSON"}
	}
	return body, nil
}

func readMapBody(r *http.Request, maxBytes int) (map[string]any, error) {
	raw, err := readRawBody(r, maxBytes)
	if err != nil {
		return nil, err
	}
	if len(raw) == 0 {
		return map[string]any{}, nil
	}
	var body map[string]any
	if err := json.Unmarshal(raw, &body); err != nil || body == nil {
		return nil, &user.AuthError{Code: "invalid_subject", Message: "body must be a JSON object"}
	}
	return body, nil
}

func readRawBody(r *http.Request, maxBytes int) ([]byte, error) {
	if r.Body == nil {
		return nil, nil
	}
	defer r.Body.Close()
	raw, err := io.ReadAll(io.LimitReader(r.Body, int64(maxBytes)+1))
	if err != nil {
		return nil, err
	}
	if len(raw) > maxBytes {
		return nil, &user.AuthError{Code: "invalid_subject", Message: "body is too large"}
	}
	if len(raw) == 0 {
		return nil, nil
	}
	if !json.Valid(raw) {
		return nil, &user.AuthError{Code: "invalid_subject", Message: "body must be JSON"}
	}
	return raw, nil
}

func bearer(r *http.Request) string {
	header := r.Header.Get("Authorization")
	if header == "" {
		return ""
	}
	parts := strings.Split(header, " ")
	if len(parts) < 2 || !strings.EqualFold(parts[0], "bearer") || parts[1] == "" {
		return ""
	}
	return parts[1]
}

func callbackQuery(query url.Values) string {
	code := query.Get("code")
	state := query.Get("state")
	providerError := query.Get("error")
	var parts []string
	if code != "" {
		parts = append(parts, "code="+url.QueryEscape(code))
	}
	if state != "" {
		parts = append(parts, "state="+url.QueryEscape(state))
	}
	if providerError != "" {
		parts = append(parts, "error="+url.QueryEscape(providerError))
	} else if code == "" {
		parts = append(parts, "error=missing_code")
	}
	return strings.Join(parts, "&")
}

func redirectToApp(w http.ResponseWriter, route, rawQuery string) {
	target := &url.URL{Scheme: "skywanderer", Host: "auth", Path: "/" + route}
	if rawQuery != "" {
		target.RawQuery = rawQuery
	}
	w.Header().Set("location", target.String())
	w.Header().Set("cache-control", "no-store")
	w.WriteHeader(http.StatusFound)
}

// matchCommunity picks a route by method and segment template. {param} matches one
// non-empty segment. A pattern with more static segments wins over a wildcard
// sibling (for example /teams/join over /teams/{id}); equal specificity keeps
// Routes() order, first match wins.
func matchCommunity(method, path string, routes []community.Route) (community.Route, bool) {
	var found community.Route
	foundScore := -1
	ok := false
	for _, route := range routes {
		if route.Handler == nil || route.Method != method {
			continue
		}
		score, matched := communityPatternScore(route.Pattern, path)
		if !matched {
			continue
		}
		if !ok || score > foundScore {
			found = route
			foundScore = score
			ok = true
		}
	}
	return found, ok
}

func communityPatternScore(pattern, path string) (int, bool) {
	patternSegs := splitPath(pattern)
	pathSegs := splitPath(path)
	if len(patternSegs) != len(pathSegs) {
		return 0, false
	}
	score := 0
	for i := range patternSegs {
		seg := patternSegs[i]
		if isCommunityParam(seg) {
			if pathSegs[i] == "" {
				return 0, false
			}
			continue
		}
		if seg != pathSegs[i] {
			return 0, false
		}
		score++
	}
	return score, true
}

func splitPath(path string) []string {
	path = strings.Trim(path, "/")
	if path == "" {
		return []string{}
	}
	return strings.Split(path, "/")
}

func isCommunityParam(seg string) bool {
	if len(seg) < 3 || seg[0] != '{' || seg[len(seg)-1] != '}' {
		return false
	}
	name := seg[1 : len(seg)-1]
	return name != "" && !strings.ContainsAny(name, "{}/")
}

func statusForCommunity(code string) int {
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

func statusFor(code string) int {
	switch code {
	case "not_authenticated":
		return http.StatusUnauthorized
	case "last_identity", "email_taken":
		return http.StatusConflict
	case "invalid_password":
		return http.StatusUnauthorized
	case "identity_not_found", "user_missing", "user_not_found", "email_not_found", "password_unavailable":
		return http.StatusNotFound
	case "sms_rate_limited":
		return http.StatusTooManyRequests
	case "sms_not_configured", "wechat_not_configured", "google_not_configured", "db_unavailable":
		return http.StatusServiceUnavailable
	case "sms_failed":
		return http.StatusBadGateway
	default:
		return http.StatusBadRequest
	}
}

func writeError(w http.ResponseWriter, status int, code, message string) {
	writeJSON(w, status, map[string]any{
		"error": map[string]string{"code": code, "message": message},
	})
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
