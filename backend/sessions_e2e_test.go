//go:build e2e

package main

import (
	"context"
	"testing"
	"time"

	"github.com/coder/websocket"
)

const sessionRevoked websocket.StatusCode = 4001

func login(t *testing.T, email, password string) authRes {
	t.Helper()
	var r authRes
	want(t, "login", call(t, "POST", "/api/auth/login", "", map[string]string{"email": email, "password": password}, &r), 200)
	return r
}

// wantRevoked waits for the server to close ws with the session-revoked status.
func wantRevoked(t *testing.T, ctx context.Context, ws *websocket.Conn) {
	t.Helper()
	for {
		_, _, err := ws.Read(ctx)
		if err == nil {
			continue // events queued before the close
		}
		if got := websocket.CloseStatus(err); got != sessionRevoked {
			t.Fatalf("socket closed with %d (%v), want %d", got, err, sessionRevoked)
		}
		return
	}
}

func TestE2EWSTicket(t *testing.T) {
	ctx, cancel := context.WithTimeout(context.Background(), 20*time.Second)
	defer cancel()
	alice := register(t, "Alice")

	want(t, "ticket without a token", call(t, "POST", "/api/ws/ticket", "", nil, nil), 401)

	_, status, err := dialQuery(ctx, "token="+alice.Token)
	if err == nil || status != 401 {
		t.Fatalf("?token= must no longer open a socket: status %d, err %v", status, err)
	}
	if _, status, _ := dialTicket(ctx, "garbage"); status != 401 {
		t.Fatalf("garbage ticket: status %d, want 401", status)
	}

	ticket := wsTicket(t, alice.Token)
	ws, status, err := dialTicket(ctx, ticket)
	if err != nil {
		t.Fatalf("fresh ticket: status %d, %v", status, err)
	}
	ws.Close(websocket.StatusNormalClosure, "")
	if _, status, _ := dialTicket(ctx, ticket); status != 401 {
		t.Fatalf("reused ticket: status %d, want 401", status)
	}

	for range 5 {
		wsTicket(t, alice.Token)
	}
	want(t, "ticket over the per-user cap", call(t, "POST", "/api/ws/ticket", alice.Token, nil, nil), 429)
}

func TestE2EWSTicketExpires(t *testing.T) {
	if testing.Short() {
		t.Skip("waits out the 30 s ticket TTL")
	}
	alice := register(t, "Alice")
	ticket := wsTicket(t, alice.Token)
	time.Sleep(31 * time.Second) // the TTL is server-side; there is no clock to fake from here

	ctx, cancel := context.WithTimeout(context.Background(), 10*time.Second)
	defer cancel()
	if _, status, _ := dialTicket(ctx, ticket); status != 401 {
		t.Fatalf("expired ticket: status %d, want 401", status)
	}
}

func TestE2ELogoutAll(t *testing.T) {
	ctx, cancel := context.WithTimeout(context.Background(), 20*time.Second)
	defer cancel()
	phone := register(t, "Alice")
	laptop := login(t, phone.User.Email, "secret123")
	ws := dial(t, ctx, laptop.Token)
	defer ws.CloseNow()
	staleTicket := wsTicket(t, laptop.Token)

	want(t, "logout-all", call(t, "POST", "/api/auth/logout-all", phone.Token, nil, nil), 204)

	want(t, "phone token after logout-all", call(t, "GET", "/api/me", phone.Token, nil, nil), 401)
	want(t, "laptop token after logout-all", call(t, "GET", "/api/me", laptop.Token, nil, nil), 401)
	wantRevoked(t, ctx, ws)
	if _, status, _ := dialTicket(ctx, staleTicket); status != 401 {
		t.Fatalf("ticket issued before logout-all: status %d, want 401", status)
	}

	again := login(t, phone.User.Email, "secret123")
	want(t, "fresh login after logout-all", call(t, "GET", "/api/me", again.Token, nil, nil), 200)
}

func TestE2EPasswordChangeRevokesOtherSessions(t *testing.T) {
	ctx, cancel := context.WithTimeout(context.Background(), 20*time.Second)
	defer cancel()
	phone := register(t, "Alice")
	laptop := login(t, phone.User.Email, "secret123")
	ws := dial(t, ctx, laptop.Token)
	defer ws.CloseNow()

	want(t, "wrong current password",
		call(t, "POST", "/api/me/password", phone.Token, map[string]string{"current": "wrong", "next": "newpass1"}, nil), 403)
	want(t, "token survives a failed change", call(t, "GET", "/api/me", laptop.Token, nil, nil), 200)

	var changed authRes
	want(t, "change password",
		call(t, "POST", "/api/me/password", phone.Token, map[string]string{"current": "secret123", "next": "newpass1"}, &changed), 200)
	if changed.Token == "" || changed.User.ID != phone.User.ID {
		t.Fatalf("change password must return a fresh token for this device: %+v", changed)
	}

	want(t, "old token of this device", call(t, "GET", "/api/me", phone.Token, nil, nil), 401)
	want(t, "other device's token", call(t, "GET", "/api/me", laptop.Token, nil, nil), 401)
	want(t, "fresh token", call(t, "GET", "/api/me", changed.Token, nil, nil), 200)
	wantRevoked(t, ctx, ws)
	dial(t, ctx, changed.Token).CloseNow()

	login(t, phone.User.Email, "newpass1")
}
