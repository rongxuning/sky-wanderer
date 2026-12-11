package user

import (
	"context"
	"encoding/base64"
	"regexp"
	"strings"
	"unicode/utf8"
)

// settingKindPrefix namespaces singleton per-user records (avatar, config).
// Only these kinds have a unique (user_id, kind) index, so ordinary records
// keep their existing behavior and merges can drop the loser's duplicate.
const (
	settingKindPrefix       = "setting:"
	avatarSettingKind       = settingKindPrefix + "avatar"
	maxDisplayNameLength    = 24
	maxAvatarBytes          = 200_000
	maxConfigPayloadEntries = 64
)

var configKindPattern = regexp.MustCompile(`^[a-z][a-z0-9_]{0,63}$`)

func isSettingKind(kind string) bool {
	return strings.HasPrefix(kind, settingKindPrefix)
}

type ChangePasswordInput struct {
	SessionToken    string
	CurrentPassword string
	NewPassword     string
}

type AvatarPayload struct {
	ImageBase64 string `json:"imageBase64,omitempty"`
	ContentType string `json:"contentType,omitempty"`
}

func (s *Service) UpdateProfile(ctx context.Context, sessionToken, displayName string) (User, error) {
	name, err := normalizeDisplayName(displayName)
	if err != nil {
		return User{}, err
	}
	var updated User
	err = s.repo.InTx(ctx, func(ctx context.Context, tx Repository) error {
		session, err := s.requireSession(ctx, tx, sessionToken)
		if err != nil {
			return err
		}
		user, err := s.activeUser(ctx, tx, session.UserID)
		if err != nil {
			return err
		}
		user.DisplayName = name
		if err := tx.UpdateUser(ctx, user); err != nil {
			return err
		}
		updated = user
		return nil
	})
	return updated, err
}

func (s *Service) ChangePassword(ctx context.Context, input ChangePasswordInput) error {
	if err := validatePassword(input.NewPassword); err != nil {
		return err
	}
	return s.repo.InTx(ctx, func(ctx context.Context, tx Repository) error {
		session, err := s.requireSession(ctx, tx, input.SessionToken)
		if err != nil {
			return err
		}
		user, err := s.activeUser(ctx, tx, session.UserID)
		if err != nil {
			return err
		}
		identities, err := tx.ListIdentitiesByUser(ctx, user.ID)
		if err != nil {
			return err
		}
		var email *Identity
		for i := range identities {
			if identities[i].Type == "email" {
				email = &identities[i]
				break
			}
		}
		if email == nil {
			return &AuthError{Code: "password_unavailable", Message: "this account has no email password"}
		}
		hasPassword := email.PasswordHash != ""
		if hasPassword {
			if strings.TrimSpace(input.CurrentPassword) == "" {
				return &AuthError{Code: "current_password_required", Message: "current password is required"}
			}
			if !checkPassword(email.PasswordHash, input.CurrentPassword) {
				return &AuthError{Code: "invalid_password", Message: "password is incorrect"}
			}
		}
		hashed, err := hashPassword(input.NewPassword)
		if err != nil {
			return err
		}
		return tx.UpdateIdentityPassword(ctx, email.ID, hashed)
	})
}

func (s *Service) GetAvatar(ctx context.Context, sessionToken string) (*AvatarPayload, error) {
	var avatar *AvatarPayload
	err := s.repo.InTx(ctx, func(ctx context.Context, tx Repository) error {
		user, err := s.sessionUser(ctx, tx, sessionToken)
		if err != nil {
			return err
		}
		record, err := tx.FindRecordByUserKind(ctx, user.ID, avatarSettingKind)
		if err != nil {
			return err
		}
		if record == nil {
			return nil
		}
		payload, err := decodeAvatarPayload(record.Payload)
		if err != nil {
			return err
		}
		avatar = &payload
		return nil
	})
	return avatar, err
}

func (s *Service) SetAvatar(ctx context.Context, sessionToken, imageBase64, contentType string) error {
	trimmed := strings.TrimSpace(imageBase64)
	if trimmed == "" {
		return &AuthError{Code: "invalid_avatar", Message: "avatar image is required"}
	}
	raw, err := base64.StdEncoding.DecodeString(trimmed)
	if err != nil {
		raw, err = base64.RawStdEncoding.DecodeString(trimmed)
		if err != nil {
			return &AuthError{Code: "invalid_avatar", Message: "avatar must be base64"}
		}
	}
	if len(raw) == 0 || len(raw) > maxAvatarBytes {
		return &AuthError{Code: "invalid_avatar", Message: "avatar is too large"}
	}
	ctype := strings.TrimSpace(contentType)
	if ctype == "" {
		ctype = "image/jpeg"
	}
	if ctype != "image/jpeg" && ctype != "image/png" && ctype != "image/webp" {
		return &AuthError{Code: "invalid_avatar", Message: "avatar content type is not supported"}
	}
	encoded := base64.StdEncoding.EncodeToString(raw)
	return s.repo.InTx(ctx, func(ctx context.Context, tx Repository) error {
		user, err := s.sessionUser(ctx, tx, sessionToken)
		if err != nil {
			return err
		}
		return tx.UpsertRecordByUserKind(ctx, OwnedRecord{
			ID:     s.newID(),
			UserID: user.ID,
			Kind:   avatarSettingKind,
			Payload: map[string]any{
				"imageBase64": encoded,
				"contentType": ctype,
			},
		})
	})
}

func (s *Service) ClearAvatar(ctx context.Context, sessionToken string) error {
	return s.repo.InTx(ctx, func(ctx context.Context, tx Repository) error {
		user, err := s.sessionUser(ctx, tx, sessionToken)
		if err != nil {
			return err
		}
		return tx.DeleteRecordByUserKind(ctx, user.ID, avatarSettingKind)
	})
}

func (s *Service) GetConfig(ctx context.Context, sessionToken, kind string) (map[string]any, error) {
	kind, err := normalizeConfigKind(kind)
	if err != nil {
		return nil, err
	}
	var payload map[string]any
	err = s.repo.InTx(ctx, func(ctx context.Context, tx Repository) error {
		user, err := s.sessionUser(ctx, tx, sessionToken)
		if err != nil {
			return err
		}
		record, err := tx.FindRecordByUserKind(ctx, user.ID, settingKindPrefix+kind)
		if err != nil {
			return err
		}
		if record == nil {
			payload = map[string]any{}
			return nil
		}
		payload = clonePayload(record.Payload)
		if payload == nil {
			payload = map[string]any{}
		}
		return nil
	})
	return payload, err
}

func (s *Service) PutConfig(ctx context.Context, sessionToken, kind string, payload map[string]any) error {
	kind, err := normalizeConfigKind(kind)
	if err != nil {
		return err
	}
	if payload == nil {
		payload = map[string]any{}
	}
	if len(payload) > maxConfigPayloadEntries {
		return &AuthError{Code: "invalid_config", Message: "config payload is too large"}
	}
	if kind == "avatar" {
		return &AuthError{Code: "invalid_config", Message: "avatar uses the avatar routes"}
	}
	return s.repo.InTx(ctx, func(ctx context.Context, tx Repository) error {
		user, err := s.sessionUser(ctx, tx, sessionToken)
		if err != nil {
			return err
		}
		return tx.UpsertRecordByUserKind(ctx, OwnedRecord{
			ID:      s.newID(),
			UserID:  user.ID,
			Kind:    settingKindPrefix + kind,
			Payload: clonePayload(payload),
		})
	})
}

func (s *Service) sessionUser(ctx context.Context, store Repository, sessionToken string) (User, error) {
	session, err := s.requireSession(ctx, store, sessionToken)
	if err != nil {
		return User{}, err
	}
	return s.activeUser(ctx, store, session.UserID)
}

// AccountCard is the public face of an account: name, email, phone identity, and avatar.
// Phone is the canonical E.164 value. Callers that show it mask the digits.
// ID is the account UUID from newID. UID is the 10-digit number shown on pages.
type AccountCard struct {
	ID          string         `json:"id"`
	UID         string         `json:"uid"`
	DisplayName string         `json:"displayName"`
	Email       string         `json:"email,omitempty"`
	Phone       string         `json:"phone,omitempty"`
	Avatar      *AvatarPayload `json:"avatar,omitempty"`
}

// AccountByPhone finds the active account that owns this phone number.
func (s *Service) AccountByPhone(ctx context.Context, rawPhone string) (AccountCard, error) {
	phone, err := CanonicalSubject("phone", rawPhone)
	if err != nil {
		return AccountCard{}, err
	}
	var card AccountCard
	err = s.repo.InTx(ctx, func(ctx context.Context, tx Repository) error {
		identity, err := tx.FindIdentity(ctx, "phone", phone)
		if err != nil {
			return err
		}
		if identity == nil {
			return &AuthError{Code: "user_not_found", Message: "this phone is not registered"}
		}
		user, err := s.activeUser(ctx, tx, identity.UserID)
		if err != nil {
			return err
		}
		card, err = s.accountCard(ctx, tx, user, phone)
		return err
	})
	return card, err
}

// AccountByID loads the active account for this id.
// Matching ignores case and surrounding space so a pasted UUID still resolves.
// A missing or retired id with nowhere to follow returns user_not_found.
func (s *Service) AccountByID(ctx context.Context, rawID string) (AccountCard, error) {
	id := strings.ToLower(strings.TrimSpace(rawID))
	if id == "" {
		return AccountCard{}, &AuthError{Code: "user_not_found", Message: "user id is required"}
	}
	var card AccountCard
	err := s.repo.InTx(ctx, func(ctx context.Context, tx Repository) error {
		user, err := s.activeUser(ctx, tx, id)
		if err != nil {
			if auth, ok := err.(*AuthError); ok && auth.Code == "user_missing" {
				return &AuthError{Code: "user_not_found", Message: "this user id is not registered"}
			}
			return err
		}
		phone := ""
		identities, err := tx.ListIdentitiesByUser(ctx, user.ID)
		if err != nil {
			return err
		}
		for _, item := range identities {
			if item.Type == "phone" && item.Phone != nil && *item.Phone != "" {
				phone = *item.Phone
				break
			}
		}
		var cardErr error
		card, cardErr = s.accountCard(ctx, tx, user, phone)
		return cardErr
	})
	return card, err
}

// AccountByUID loads the active account for this public 10-digit id.
// A missing, retired, or non-numeric value returns user_not_found.
func (s *Service) AccountByUID(ctx context.Context, raw string) (AccountCard, error) {
	uid := strings.TrimSpace(raw)
	if !tenDigitUID(uid) {
		return AccountCard{}, &AuthError{Code: "user_not_found", Message: "this user id is not registered"}
	}
	var card AccountCard
	err := s.repo.InTx(ctx, func(ctx context.Context, tx Repository) error {
		found, err := tx.FindUserByUID(ctx, uid)
		if err != nil {
			return err
		}
		if found == nil {
			return &AuthError{Code: "user_not_found", Message: "this user id is not registered"}
		}
		user, err := s.activeUser(ctx, tx, found.ID)
		if err != nil {
			if auth, ok := err.(*AuthError); ok && auth.Code == "user_missing" {
				return &AuthError{Code: "user_not_found", Message: "this user id is not registered"}
			}
			return err
		}
		phone := ""
		identities, err := tx.ListIdentitiesByUser(ctx, user.ID)
		if err != nil {
			return err
		}
		for _, item := range identities {
			if item.Type == "phone" && item.Phone != nil && *item.Phone != "" {
				phone = *item.Phone
				break
			}
		}
		var cardErr error
		card, cardErr = s.accountCard(ctx, tx, user, phone)
		return cardErr
	})
	return card, err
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

// AccountCards loads public profiles for the given ids.
// A missing id is omitted. A merged id resolves to the account that remains.
func (s *Service) AccountCards(ctx context.Context, ids []string) (map[string]AccountCard, error) {
	out := map[string]AccountCard{}
	err := s.repo.InTx(ctx, func(ctx context.Context, tx Repository) error {
		for _, id := range ids {
			if id == "" {
				continue
			}
			if _, ok := out[id]; ok {
				continue
			}
			user, err := s.activeUser(ctx, tx, id)
			if err != nil {
				if auth, ok := err.(*AuthError); ok && auth.Code == "user_missing" {
					continue
				}
				return err
			}
			phone := ""
			identities, err := tx.ListIdentitiesByUser(ctx, user.ID)
			if err != nil {
				return err
			}
			for _, item := range identities {
				if item.Type == "phone" && item.Phone != nil && *item.Phone != "" {
					phone = *item.Phone
					break
				}
			}
			card, err := s.accountCard(ctx, tx, user, phone)
			if err != nil {
				return err
			}
			out[id] = card
			out[user.ID] = card
		}
		return nil
	})
	return out, err
}

func (s *Service) accountCard(ctx context.Context, store Repository, user User, phone string) (AccountCard, error) {
	card := AccountCard{ID: user.ID, UID: user.UID, DisplayName: user.DisplayName, Email: user.Email, Phone: phone}
	record, err := store.FindRecordByUserKind(ctx, user.ID, avatarSettingKind)
	if err != nil {
		return AccountCard{}, err
	}
	if record == nil {
		return card, nil
	}
	avatar, err := decodeAvatarPayload(record.Payload)
	if err != nil {
		return card, nil
	}
	card.Avatar = &avatar
	return card, nil
}

func normalizeDisplayName(raw string) (string, error) {
	name := strings.TrimSpace(raw)
	if name == "" {
		return "", &AuthError{Code: "invalid_display_name", Message: "display name is required"}
	}
	if utf8.RuneCountInString(name) > maxDisplayNameLength {
		return "", &AuthError{Code: "invalid_display_name", Message: "display name is too long"}
	}
	return name, nil
}

func normalizeConfigKind(raw string) (string, error) {
	kind := strings.TrimSpace(raw)
	if !configKindPattern.MatchString(kind) {
		return "", &AuthError{Code: "invalid_config", Message: "config kind is invalid"}
	}
	return kind, nil
}

func decodeAvatarPayload(payload map[string]any) (AvatarPayload, error) {
	image, _ := payload["imageBase64"].(string)
	ctype, _ := payload["contentType"].(string)
	if strings.TrimSpace(image) == "" {
		return AvatarPayload{}, &AuthError{Code: "invalid_avatar", Message: "avatar is missing"}
	}
	if ctype == "" {
		ctype = "image/jpeg"
	}
	return AvatarPayload{ImageBase64: image, ContentType: ctype}, nil
}
