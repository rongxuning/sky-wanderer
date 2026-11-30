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
		if err := auth.PutConfig(ctx, token, "avatar", map[string]any{"x": 1}); !codeIs(err, "invalid_config") {
			t.Fatalf("%v", err)
		}
	})
}

func TestMergeKeepsEarlierSettings(t *testing.T) {
	repo := NewMemoryRepository(nil)
	now := time.Date(2026, 3, 1, 0, 0, 0, 0, time.UTC)
	auth := NewService(ServiceOptions{
		Repo: repo,
		Demo: true,
		Now:  func() time.Time { return now },
	})
	ctx := context.Background()

	early, err := auth.LoginOrRegister(ctx, LoginInput{
		Type: "wechat", ProviderSubject: "openid-merge-early", DisplayName: str("早"),
	})
	if err != nil {
		t.Fatal(err)
	}
	earlyAvatar := base64.StdEncoding.EncodeToString([]byte{0xff, 0xd8, 0xff, 0xd9})
	if err := auth.SetAvatar(ctx, early.Session.Token, earlyAvatar, "image/jpeg"); err != nil {
		t.Fatal(err)
	}
	if err := auth.PutConfig(ctx, early.Session.Token, "notifications", map[string]any{"workout": true}); err != nil {
		t.Fatal(err)
	}

	now = now.Add(time.Second)
	later, err := auth.LoginOrRegister(ctx, LoginInput{
		Type: "phone", ProviderSubject: "13900139111", DemoCode: str(DemoCode), DisplayName: str("晚"),
	})
	if err != nil {
		t.Fatal(err)
	}
	if err := auth.SetAvatar(ctx, later.Session.Token, base64.StdEncoding.EncodeToString([]byte{1, 2, 3}), "image/png"); err != nil {
		t.Fatal(err)
	}
	if err := auth.PutConfig(ctx, later.Session.Token, "notifications", map[string]any{"workout": false, "team": true}); err != nil {
		t.Fatal(err)
	}

	bound, err := auth.BindIdentity(ctx, BindInput{
		LoginInput:   LoginInput{Type: "wechat", ProviderSubject: "openid-merge-early"},
		SessionToken: later.Session.Token,
	})
	if err != nil {
		t.Fatalf("merge failed: %v", err)
	}
	if !bound.Merged || bound.User.ID != early.User.ID {
		t.Fatalf("merged %v user %s want %s", bound.Merged, bound.User.ID, early.User.ID)
	}

	avatar, err := auth.GetAvatar(ctx, bound.Session.Token)
	if err != nil || avatar == nil || avatar.ImageBase64 != earlyAvatar {
		t.Fatalf("avatar %v %#v", err, avatar)
	}
	settings, err := auth.GetConfig(ctx, bound.Session.Token, "notifications")
	if err != nil || settings["workout"] != true || settings["team"] != nil {
		t.Fatalf("config %v %#v", err, settings)
	}
}
