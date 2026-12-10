package user

import (
	"context"
	"fmt"
	"strings"
	"testing"
	"time"
)

func TestOnUserDataReassignedRunsAfterStoreReassign(t *testing.T) {
	b := newMemoryBackend()
	ctx := context.Background()
	var calls [][2]string
	b.auth = NewService(ServiceOptions{
		Repo:  b.repo,
		Demo:  true,
		Now:   b.time.now,
		NewID: b.nextID,
		OnUserDataReassigned: func(ctx context.Context, fromID, toID string) error {
			identities, err := b.repo.ListIdentities(ctx)
			if err != nil {
				return err
			}
			for _, item := range identities {
				if item.UserID == fromID {
					return fmt.Errorf("identity %s still on loser", item.ID)
				}
			}
			calls = append(calls, [2]string{fromID, toID})
			return nil
		},
	})

	earlier, err := b.auth.LoginOrRegister(ctx, LoginInput{Type: "wechat", ProviderSubject: "openid-hook-early", DisplayName: str("早")})
	if err != nil {
		t.Fatal(err)
	}
	b.time.advance(time.Minute)
	later, err := b.auth.LoginOrRegister(ctx, LoginInput{Type: "google", ProviderSubject: "google-hook-late", Email: str("hook@example.com")})
	if err != nil {
		t.Fatal(err)
	}
	merged, err := b.auth.BindIdentity(ctx, BindInput{
		SessionToken: later.Session.Token,
		LoginInput:   LoginInput{Type: "wechat", ProviderSubject: "openid-hook-early"},
	})
	if err != nil {
		t.Fatal(err)
	}
	if !merged.Merged || merged.User.ID != earlier.User.ID {
		t.Fatalf("merged %#v", merged.User)
	}
	if len(calls) != 1 || calls[0][0] != later.User.ID || calls[0][1] != earlier.User.ID {
		t.Fatalf("calls %#v later %s earlier %s", calls, later.User.ID, earlier.User.ID)
	}
}

func TestOnUserDataReassignedErrorStopsMerge(t *testing.T) {
	b := newMemoryBackend()
	ctx := context.Background()
	b.auth = NewService(ServiceOptions{
		Repo:  b.repo,
		Demo:  true,
		Now:   b.time.now,
		NewID: b.nextID,
		OnUserDataReassigned: func(context.Context, string, string) error {
			return fmt.Errorf("community down")
		},
	})
	if _, err := b.auth.LoginOrRegister(ctx, LoginInput{Type: "wechat", ProviderSubject: "openid-hook-stop"}); err != nil {
		t.Fatal(err)
	}
	b.time.advance(time.Second)
	later, err := b.auth.LoginOrRegister(ctx, LoginInput{Type: "google", ProviderSubject: "google-hook-stop"})
	if err != nil {
		t.Fatal(err)
	}
	_, err = b.auth.BindIdentity(ctx, BindInput{
		SessionToken: later.Session.Token,
		LoginInput:   LoginInput{Type: "wechat", ProviderSubject: "openid-hook-stop"},
	})
	if err == nil || !strings.Contains(err.Error(), "community down") {
		t.Fatal(err)
	}
	loser, err := b.repo.FindUser(ctx, later.User.ID)
	if err != nil {
		t.Fatal(err)
	}
	if loser == nil || loser.RetiredAt != nil {
		t.Fatalf("loser %#v", loser)
	}
}
