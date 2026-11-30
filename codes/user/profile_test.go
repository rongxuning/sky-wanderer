package user

import (
	"context"
	"encoding/base64"
	"testing"
	"time"
)

func TestProfilePasswordAvatarConfig(t *testing.T) {
	repo := NewMemoryRepository(nil)
	now := time.Date(2026, 3, 1, 0, 0, 0, 0, time.UTC)
	auth := NewService(ServiceOptions{
		Repo: repo,
		Demo: true,
		Now:  func() time.Time { return now },
	})
	ctx := context.Background()

	registered, err := auth.RegisterEmail(ctx, LoginInput{
		Email:       str("walker@example.com"),
		Password:    str("correct-horse"),
		DisplayName: str("Walker"),
	})
	if err != nil {
		t.Fatal(err)
	}
	token := registered.Session.Token

	t.Run("update profile", func(t *testing.T) {
		updated, err := auth.UpdateProfile(ctx, token, "  阿宁  ")
		if err != nil {
			t.Fatal(err)
		}
		if updated.DisplayName != "阿宁" {
			t.Fatalf("name %q", updated.DisplayName)
		}
		if _, err := auth.UpdateProfile(ctx, token, ""); !codeIs(err, "invalid_display_name") {
			t.Fatalf("%v", err)
		}
	})

	t.Run("change password", func(t *testing.T) {
		if err := auth.ChangePassword(ctx, ChangePasswordInput{
			SessionToken:    token,
			CurrentPassword: "wrong",
			NewPassword:     "new-password",
		}); !codeIs(err, "invalid_password") {
			t.Fatalf("%v", err)
		}
		if err := auth.ChangePassword(ctx, ChangePasswordInput{
			SessionToken:    token,
			CurrentPassword: "correct-horse",
			NewPassword:     "short",
		}); !codeIs(err, "password_too_short") {
			t.Fatalf("%v", err)
		}
		if err := auth.ChangePassword(ctx, ChangePasswordInput{
			SessionToken:    token,
			CurrentPassword: "correct-horse",
			NewPassword:     "new-password",
		}); err != nil {
			t.Fatal(err)
		}
		if _, err := auth.LoginOrRegister(ctx, LoginInput{
			Type: "email", Email: str("walker@example.com"), Password: str("correct-horse"),
		}); !codeIs(err, "invalid_password") {
			t.Fatalf("old password still works: %v", err)
		}
		logged, err := auth.LoginOrRegister(ctx, LoginInput{
			Type: "email", Email: str("walker@example.com"), Password: str("new-password"),
		})
		if err != nil {
			t.Fatal(err)
		}
		token = logged.Session.Token
	})

	t.Run("password unavailable without email", func(t *testing.T) {
		phone, err := auth.LoginOrRegister(ctx, LoginInput{
			Type: "phone", ProviderSubject: "13900139000", DemoCode: str(DemoCode), DisplayName: str("Phone"),
		})
		if err != nil {
			t.Fatal(err)
		}
		if err := auth.ChangePassword(ctx, ChangePasswordInput{
			SessionToken: phone.Session.Token,
			NewPassword:  "new-password",
		}); !codeIs(err, "password_unavailable") {
			t.Fatalf("%v", err)
		}
	})

	t.Run("avatar", func(t *testing.T) {
		missing, err := auth.GetAvatar(ctx, token)
		if err != nil || missing != nil {
			t.Fatalf("%v %#v", err, missing)
		}
		raw := []byte{0xff, 0xd8, 0xff, 0xd9}
		encoded := base64.StdEncoding.EncodeToString(raw)
		if err := auth.SetAvatar(ctx, token, encoded, "image/jpeg"); err != nil {
			t.Fatal(err)
		}
		got, err := auth.GetAvatar(ctx, token)
		if err != nil || got == nil || got.ImageBase64 != encoded || got.ContentType != "image/jpeg" {
			t.Fatalf("%v %#v", err, got)
		}
		if err := auth.ClearAvatar(ctx, token); err != nil {
			t.Fatal(err)
		}
		cleared, err := auth.GetAvatar(ctx, token)
		if err != nil || cleared != nil {
			t.Fatalf("%v %#v", err, cleared)
		}
	})

	t.Run("config", func(t *testing.T) {
		empty, err := auth.GetConfig(ctx, token, "notifications")
		if err != nil || len(empty) != 0 {
			t.Fatalf("%v %#v", err, empty)
		}
		if err := auth.PutConfig(ctx, token, "notifications", map[string]any{
			"workout": true, "health": false, "team": true,
		}); err != nil {
			t.Fatal(err)
		}
		got, err := auth.GetConfig(ctx, token, "notifications")
		if err != nil || got["workout"] != true || got["health"] != false || got["team"] != true {
			t.Fatalf("%v %#v", err, got)
		}
		if err := auth.PutConfig(ctx, token, "Avatar", map[string]any{"x": 1}); !codeIs(err, "invalid_config") {
			t.Fatalf("%v", err)
		}
		if err := auth.PutConfig(ctx, token, RecordKindAvatar, map[string]any{"x": 1}); !codeIs(err, "invalid_config") {
			t.Fatalf("%v", err)
		}
	})
}
