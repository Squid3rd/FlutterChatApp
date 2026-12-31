//go:build e2e

package main

import (
	"compress/gzip"
	"context"
	"encoding/json"
	"errors"
	"io"
	"net/http"
	"strconv"
	"strings"
	"testing"
	"time"

	"github.com/coder/websocket"
)

// Phase-0 hardening (Stream A) checks against a running server. Run it with
// REGISTER_LIMIT_PER_HOUR raised (e.g. 1000), like the other suites.

type convRes struct {
	ID              string     `json:"id"`
	InviteCode      string     `json:"inviteCode"`
	InviteExpiresAt *time.Time `json:"inviteExpiresAt"`
	OwnerID         string     `json:"ownerId"`
	Unread          int        `json:"unread"`
}

func openDM(t *testing.T, a, b authRes) string {
	t.Helper()
	var c convRes
	want(t, "open dm", call(t, "POST", "/api/conversations", a.Token, map[string]string{"userId": b.User.ID}, &c), 200)
	return c.ID
}

// rawGet returns the response with its body untouched (no transparent gunzip).
func rawGet(t *testing.T, path, token string, header map[string]string) *http.Response {
	t.Helper()
	req, _ := http.NewRequest("GET", baseURL()+path, nil)
	if token != "" {
		req.Header.Set("Authorization", "Bearer "+token)
	}
	for k, v := range header {
		req.Header.Set(k, v)
	}
	client := &http.Client{Transport: &http.Transport{DisableCompression: true}}
	res, err := client.Do(req)
	if err != nil {
		t.Fatal(err)
	}
	t.Cleanup(func() { res.Body.Close() })
	return res
}

func unreadOf(t *testing.T, token, convID string) int {
	t.Helper()
	var list []convRes
	want(t, "list conversations", call(t, "GET", "/api/conversations", token, nil, &list), 200)
	for _, c := range list {
		if c.ID == convID {
			return c.Unread
		}
	}
	t.Fatalf("conversation %s not in list", convID)
	return 0
}

// A1: the unread shortcut and the _id range filter must still count exactly, also for messages sent
// within the same second as the read.
func TestE2EHardeningUnreadCount(t *testing.T) {
	alice, bob := register(t, "Alice"), register(t, "Bob")
	dm := openDM(t, alice, bob)
	path := "/api/conversations/" + dm
	send := func(text string) {
		want(t, "send "+text, call(t, "POST", path+"/messages", alice.Token, map[string]string{"text": text}, nil), 201)
	}
	send("one")
	send("two")
	send("three")
	if got := unreadOf(t, bob.Token, dm); got != 3 {
		t.Fatalf("unread before read: %d, want 3", got)
	}
	want(t, "bob reads", call(t, "POST", path+"/read", bob.Token, nil, nil), 204)
	if got := unreadOf(t, bob.Token, dm); got != 0 {
		t.Fatalf("unread after read: %d, want 0", got)
	}
	send("four")
	send("five")
	if got := unreadOf(t, bob.Token, dm); got != 2 {
		t.Fatalf("unread for messages sent right after the read: %d, want 2", got)
	}
	if got := unreadOf(t, alice.Token, dm); got != 0 {
		t.Fatalf("own messages must not count as unread: %d", got)
	}
}

// A5: security headers, no-store on the API, and gzip only for large JSON.
func TestE2EHardeningHeadersAndGzip(t *testing.T) {
	alice, bob := register(t, "Alice"), register(t, "Bob")
	res := rawGet(t, "/api/me", alice.Token, nil)
	for k, v := range map[string]string{
		"X-Content-Type-Options":  "nosniff",
		"Referrer-Policy":         "no-referrer",
		"X-Frame-Options":         "DENY",
		"Content-Security-Policy": "default-src 'none'; frame-ancestors 'none'",
		"Cache-Control":           "no-store",
	} {
		if got := res.Header.Get(k); got != v {
			t.Errorf("%s: %q, want %q", k, got, v)
		}
	}
	if res.Header.Get("Content-Encoding") != "" {
		t.Errorf("small body must not be gzipped (no Accept-Encoding sent)")
	}

	dm := openDM(t, alice, bob)
	path := "/api/conversations/" + dm + "/messages"
	long := strings.TrimSpace(strings.Repeat("hardening ", 300)) // ~3 KB; the server trims message text
	want(t, "send long", call(t, "POST", path, alice.Token, map[string]string{"text": long}, nil), 201)

	gz := rawGet(t, path, alice.Token, map[string]string{"Accept-Encoding": "gzip"})
	if gz.Header.Get("Content-Encoding") != "gzip" || !strings.Contains(gz.Header.Get("Vary"), "Accept-Encoding") {
		t.Fatalf("large JSON should be gzipped with Vary: %v", gz.Header)
	}
	zr, err := gzip.NewReader(gz.Body)
	if err != nil {
		t.Fatal(err)
	}
	var msgs []map[string]any
	if err := json.NewDecoder(zr).Decode(&msgs); err != nil || len(msgs) != 1 || msgs[0]["text"] != long {
		t.Fatalf("gzipped body: %v, %d messages", err, len(msgs))
	}

	plain := rawGet(t, path, alice.Token, nil)
	if plain.Header.Get("Content-Encoding") != "" {
		t.Fatalf("no gzip without Accept-Encoding: %v", plain.Header)
	}
}

// A6: 8 characters to 72 bytes, 400 (not 500) above it; Thai characters count as 3 bytes.
func TestE2EHardeningPasswordRules(t *testing.T) {
	reg := func(pw string) int {
		email := "pw." + strconv.FormatInt(time.Now().UnixNano(), 10) + "@test.dev"
		return call(t, "POST", "/api/auth/register", "", map[string]string{"name": "Pw", "email": email, "password": pw}, nil)
	}
	want(t, "7 characters", reg("1234567"), 400)
	want(t, "8 characters", reg("12345678"), 201)
	want(t, "72 bytes", reg(strings.Repeat("a", 72)), 201)
	want(t, "73 bytes", reg(strings.Repeat("a", 73)), 400)
	want(t, "8 Thai characters (24 bytes)", reg(strings.Repeat("ก", 8)), 201)
	want(t, "25 Thai characters (75 bytes)", reg(strings.Repeat("ก", 25)), 400)
	want(t, "7 Thai characters", reg(strings.Repeat("ก", 7)), 400)

	alice := register(t, "Alice")
	want(t, "login with a 100-byte password", call(t, "POST", "/api/auth/login", "",
		map[string]string{"email": alice.User.Email, "password": strings.Repeat("x", 100)}, nil), 401)
	var e struct {
		Error string `json:"error"`
	}
	want(t, "change to a short password", call(t, "POST", "/api/me/password", alice.Token,
		map[string]string{"current": "secret123", "next": "short"}, &e), 400)
	if e.Error != "new password must be at least 8 characters" {
		t.Fatalf("error text: %q", e.Error)
	}
	want(t, "change to a 73-byte password", call(t, "POST", "/api/me/password", alice.Token,
		map[string]string{"current": "secret123", "next": strings.Repeat("a", 73)}, nil), 400)
	want(t, "token still valid after rejected changes", call(t, "GET", "/api/me", alice.Token, nil, nil), 200)
}

// A3: 30 messages per 10 s per user, shared by REST and WS; the WS error event carries code,
// retryAfter and the rejected clientId. Typing has its own budget per conversation.
func TestE2EHardeningMessageRateLimit(t *testing.T) {
	ctx, cancel := context.WithTimeout(context.Background(), 20*time.Second)
	defer cancel()
	alice, bob := register(t, "Alice"), register(t, "Bob")
	dm := openDM(t, alice, bob)
	path := "/api/conversations/" + dm + "/messages"

	for i := range 30 {
		want(t, "send "+strconv.Itoa(i), call(t, "POST", path, alice.Token, map[string]string{"text": "m"}, nil), 201)
	}
	req, _ := http.NewRequest("POST", baseURL()+path, strings.NewReader(`{"text":"over"}`))
	req.Header.Set("Authorization", "Bearer "+alice.Token)
	res, err := http.DefaultClient.Do(req)
	if err != nil {
		t.Fatal(err)
	}
	body, _ := io.ReadAll(res.Body)
	res.Body.Close()
	retry, _ := strconv.Atoi(res.Header.Get("Retry-After"))
	if res.StatusCode != 429 || retry < 1 || retry > 10 || !strings.Contains(string(body), "sending too fast, try again in") {
		t.Fatalf("31st REST send: %d Retry-After=%q %s", res.StatusCode, res.Header.Get("Retry-After"), body)
	}

	ws := dial(t, ctx, alice.Token)
	defer ws.CloseNow()
	write(t, ctx, ws, map[string]string{"type": "message.send", "conversationId": dm, "text": "ws over", "clientId": "c-limit"})
	e := next(t, ctx, ws, "error")
	if e["code"] != "rate_limited" || e["clientId"] != "c-limit" {
		t.Fatalf("rate-limited WS send: %v", e)
	}
	if ra, ok := e["retryAfter"].(float64); !ok || ra < 1 || ra > 10 {
		t.Fatalf("retryAfter: %v", e["retryAfter"])
	}

	// Validation errors echo clientId too, without a code. Bob still has his own budget.
	wsB := dial(t, ctx, bob.Token)
	defer wsB.CloseNow()
	write(t, ctx, wsB, map[string]string{"type": "message.send", "conversationId": dm, "text": "  ", "clientId": "c-empty"})
	e = next(t, ctx, wsB, "error")
	if e["clientId"] != "c-empty" || e["code"] != nil || e["retryAfter"] != nil {
		t.Fatalf("empty message error: %v", e)
	}

	for range 10 {
		write(t, ctx, wsB, map[string]string{"type": "typing", "conversationId": dm})
	}
	write(t, ctx, wsB, map[string]string{"type": "typing", "conversationId": dm})
	e = next(t, ctx, wsB, "error")
	if e["code"] != "rate_limited" || e["clientId"] != nil {
		t.Fatalf("11th typing frame: %v", e)
	}
}

// A3: at most 10 sockets per user; the 11th is accepted and closed with 1008.
func TestE2EHardeningSocketCap(t *testing.T) {
	ctx, cancel := context.WithTimeout(context.Background(), 20*time.Second)
	defer cancel()
	alice := register(t, "Alice")
	for range 10 {
		ws := dial(t, ctx, alice.Token)
		defer ws.CloseNow()
	}
	extra := dial(t, ctx, alice.Token)
	defer extra.CloseNow()
	_, _, err := extra.Read(ctx)
	var ce websocket.CloseError
	if !errors.As(err, &ce) || ce.Code != websocket.StatusPolicyViolation || ce.Reason != "too many connections" {
		t.Fatalf("11th socket: %v", err)
	}
}

// A7: optional invite expiry, rotation on every leave (expiry kept), reset without expiry clears it.
func TestE2EHardeningInviteExpiryAndRotation(t *testing.T) {
	owner, bob, cat := register(t, "Owner"), register(t, "Bob"), register(t, "Cat")
	var g convRes
	want(t, "create", call(t, "POST", "/api/groups", owner.Token,
		map[string]any{"name": "inv", "userIds": []string{bob.User.ID}}, &g), 201)
	path := "/api/conversations/" + g.ID

	want(t, "negative hours", call(t, "POST", path+"/invite", owner.Token, map[string]any{"expiresInHours": -1}, nil), 400)
	want(t, "721 hours", call(t, "POST", path+"/invite", owner.Token, map[string]any{"expiresInHours": 721}, nil), 400)
	want(t, "string hours", call(t, "POST", path+"/invite", owner.Token, map[string]any{"expiresInHours": "2"}, nil), 400)

	var exp convRes
	want(t, "reset with expiry", call(t, "POST", path+"/invite", owner.Token, map[string]any{"expiresInHours": 2}, &exp), 200)
	if exp.InviteExpiresAt == nil || time.Until(*exp.InviteExpiresAt) < 110*time.Minute || time.Until(*exp.InviteExpiresAt) > 130*time.Minute {
		t.Fatalf("inviteExpiresAt: %v", exp.InviteExpiresAt)
	}
	want(t, "preview unexpired", call(t, "POST", "/api/invites/preview", cat.Token, map[string]string{"code": exp.InviteCode}, nil), 200)

	want(t, "bob leaves", call(t, "DELETE", path+"/members/"+bob.User.ID, bob.Token, nil, nil), 204)
	var list []convRes
	call(t, "GET", "/api/conversations", owner.Token, nil, &list)
	if len(list) != 1 || list[0].InviteCode == exp.InviteCode || list[0].InviteCode == "" {
		t.Fatalf("invite must rotate on a leave: before %q, after %+v", exp.InviteCode, list)
	}
	if list[0].InviteExpiresAt == nil || !list[0].InviteExpiresAt.Equal(*exp.InviteExpiresAt) {
		t.Fatalf("expiry must survive the rotation: %v vs %v", list[0].InviteExpiresAt, exp.InviteExpiresAt)
	}
	want(t, "old code after leave", call(t, "POST", "/api/invites/join", cat.Token, map[string]string{"code": exp.InviteCode}, nil), 404)

	var plain convRes
	want(t, "reset without body", call(t, "POST", path+"/invite", owner.Token, nil, &plain), 200)
	if plain.InviteExpiresAt != nil {
		t.Fatalf("reset without expiry must clear it: %v", plain.InviteExpiresAt)
	}
	want(t, "join", call(t, "POST", "/api/invites/join", cat.Token, map[string]string{"code": plain.InviteCode}, nil), 200)
}

// A7: a webhook stops working once its creator leaves the group, and the list marks it disabled.
func TestE2EHardeningWebhookDisabledWhenCreatorLeaves(t *testing.T) {
	owner, bob := register(t, "Owner"), register(t, "Bob")
	var g convRes
	want(t, "create group", call(t, "POST", "/api/groups", owner.Token,
		map[string]any{"name": "hooks", "userIds": []string{bob.User.ID}}, &g), 201)
	path := "/api/conversations/" + g.ID
	var h struct {
		ID   string `json:"id"`
		Path string `json:"path"`
	}
	want(t, "create hook", call(t, "POST", path+"/webhooks", owner.Token, map[string]string{"name": "ci"}, &h), 201)
	post := func() int {
		res, err := http.Post(baseURL()+h.Path, "text/plain", strings.NewReader("ping"))
		if err != nil {
			t.Fatal(err)
		}
		res.Body.Close()
		return res.StatusCode
	}
	want(t, "post while creator is in", post(), 204)

	want(t, "owner leaves", call(t, "DELETE", path+"/members/"+owner.User.ID, owner.Token, nil, nil), 204)
	want(t, "post after creator left", post(), 404)

	var hooks []struct {
		ID       string `json:"id"`
		Disabled bool   `json:"disabled"`
	}
	want(t, "new owner lists", call(t, "GET", path+"/webhooks", bob.Token, nil, &hooks), 200)
	if len(hooks) != 1 || hooks[0].ID != h.ID || !hooks[0].Disabled {
		t.Fatalf("hook must be listed as disabled: %+v", hooks)
	}
}

// A resend with the same clientId must not add a copy, over REST or the socket.
func TestE2EHardeningResendIsStoredOnce(t *testing.T) {
	a, b := register(t, "Ada"), register(t, "Ben")
	dm := openDM(t, a, b)
	path := "/api/conversations/" + dm + "/messages"
	type msg struct{ ID, Text, ClientID string }
	send := func(token, text, clientID string) (m msg, code int) {
		code = call(t, "POST", path, token, map[string]string{"text": text, "clientId": clientID}, &m)
		return m, code
	}

	first, code := send(a.Token, "once", "c1")
	if code != 201 || first.ClientID != "c1" {
		t.Fatalf("send: %d %+v", code, first)
	}
	if again, code := send(a.Token, "once", "c1"); code != 201 || again.ID != first.ID {
		t.Fatalf("resend: %d, id %s, want %s", code, again.ID, first.ID)
	}

	ctx, cancel := context.WithTimeout(t.Context(), 10*time.Second)
	defer cancel()
	ws := dial(t, ctx, a.Token)
	defer ws.CloseNow()
	write(t, ctx, ws, map[string]string{"type": "message.send", "conversationId": dm, "text": "once", "clientId": "c1"})
	for {
		_, data, err := ws.Read(ctx)
		if err != nil {
			t.Fatalf("no confirmation for the resend: %v", err)
		}
		var e struct {
			Type, ClientID string
			Message        msg
		}
		json.Unmarshal(data, &e)
		if e.Type == "message.new" {
			if e.ClientID != "c1" || e.Message.ID != first.ID {
				t.Fatalf("confirmation = %s", data)
			}
			break
		}
	}

	// The id only counts for its sender, and messages without one are never merged.
	send(b.Token, "ben", "c1")
	send(a.Token, "plain", "")
	send(a.Token, "plain", "")
	var list []msg
	call(t, "GET", path, b.Token, nil, &list)
	if len(list) != 4 {
		t.Fatalf("stored %d messages, want 4: %+v", len(list), list)
	}
	if _, code := send(a.Token, "x", strings.Repeat("c", 65)); code != 400 {
		t.Errorf("oversized clientId: %d, want 400", code)
	}
}

func TestE2EHardeningEditHistoryAndChangeLimit(t *testing.T) {
	a, b := register(t, "Ada"), register(t, "Ben")
	var m struct{ ID string }
	path := "/api/conversations/" + openDM(t, a, b) + "/messages"
	call(t, "POST", path, a.Token, map[string]string{"text": "v0"}, &m)
	for i := 1; i <= 25; i++ {
		if code := call(t, "PATCH", "/api/messages/"+m.ID, a.Token, map[string]string{"text": "v" + strconv.Itoa(i)}, nil); code != 200 {
			t.Fatalf("edit %d: %d", i, code)
		}
	}
	type message struct {
		Text  string
		Edits []struct{ Text string }
	}
	var list []message
	call(t, "GET", path, b.Token, nil, &list)
	if e := list[0].Edits; list[0].Text != "v25" || len(e) != 20 || e[0].Text != "v5" || e[19].Text != "v24" {
		t.Errorf("history = %+v", list[0])
	}
	var chats []struct{ LastMessage message }
	call(t, "GET", "/api/conversations", b.Token, nil, &chats)
	if p := chats[0].LastMessage; p.Text != "v25" || len(p.Edits) != 0 {
		t.Errorf("preview = %+v, want v25 without history", p)
	}

	// 25 of 30 changes are used up; reactions share the budget, per user.
	codes := map[int]int{}
	for range 7 {
		codes[call(t, "POST", "/api/messages/"+m.ID+"/reactions", a.Token, map[string]string{"emoji": "🚀"}, nil)]++
	}
	if codes[200] != 5 || codes[429] != 2 {
		t.Errorf("reactions after 25 edits: %v, want 5 allowed and 2 limited", codes)
	}
	if code := call(t, "POST", "/api/messages/"+m.ID+"/reactions", b.Token, map[string]string{"emoji": "🚀"}, nil); code != 200 {
		t.Errorf("another user is limited too: %d", code)
	}
}
