//go:build e2e

// End-to-end smoke test against a running server:
//
//	E2E_URL=http://localhost:8088 go test -tags e2e -run TestE2E -v .
package main

import (
	"bytes"
	"context"
	"encoding/json"
	"fmt"
	"net/http"
	"os"
	"strings"
	"testing"
	"time"

	"github.com/coder/websocket"
)

func baseURL() string {
	if u := os.Getenv("E2E_URL"); u != "" {
		return u
	}
	return "http://localhost:8088"
}

func call(t *testing.T, method, path, token string, body any, out any) int {
	t.Helper()
	var buf bytes.Buffer
	if body != nil {
		json.NewEncoder(&buf).Encode(body)
	}
	req, _ := http.NewRequest(method, baseURL()+path, &buf)
	req.Header.Set("Content-Type", "application/json")
	if token != "" {
		req.Header.Set("Authorization", "Bearer "+token)
	}
	res, err := http.DefaultClient.Do(req)
	if err != nil {
		t.Fatal(err)
	}
	defer res.Body.Close()
	if out != nil {
		json.NewDecoder(res.Body).Decode(out)
	}
	return res.StatusCode
}

type authRes struct {
	Token string `json:"token"`
	User  struct {
		ID    string `json:"id"`
		Name  string `json:"name"`
		Email string `json:"email"`
	} `json:"user"`
}

func register(t *testing.T, name string) authRes {
	var r authRes
	email := fmt.Sprintf("%s.%d@test.dev", strings.ToLower(name), time.Now().UnixNano())
	if code := call(t, "POST", "/api/auth/register", "", map[string]string{"name": name, "email": email, "password": "secret123"}, &r); code != 201 {
		t.Fatalf("register %s: status %d", name, code)
	}
	return r
}

// dial opens a socket the way the app does: trade the bearer token for a one-time ticket first.
func dial(t *testing.T, ctx context.Context, token string) *websocket.Conn {
	t.Helper()
	ws, status, err := dialTicket(ctx, wsTicket(t, token))
	if err != nil {
		t.Fatalf("dial: status %d, %v", status, err)
	}
	return ws
}

func wsTicket(t *testing.T, token string) string {
	t.Helper()
	var r struct {
		Ticket    string `json:"ticket"`
		ExpiresIn int    `json:"expiresIn"`
	}
	if code := call(t, "POST", "/api/ws/ticket", token, nil, &r); code != 200 || r.Ticket == "" || r.ExpiresIn <= 0 {
		t.Fatalf("ws ticket: status %d, %+v", code, r)
	}
	return r.Ticket
}

// dialTicket returns the HTTP status of a refused upgrade, so tests can assert on it.
func dialTicket(ctx context.Context, ticket string) (*websocket.Conn, int, error) {
	return dialQuery(ctx, "ticket="+ticket)
}

func dialQuery(ctx context.Context, query string) (*websocket.Conn, int, error) {
	ws, res, err := websocket.Dial(ctx, strings.Replace(baseURL(), "http", "ws", 1)+"/ws?"+query, nil)
	status := 0
	if res != nil {
		status = res.StatusCode
	}
	return ws, status, err
}

// next reads frames until one of the wanted type arrives.
func next(t *testing.T, ctx context.Context, ws *websocket.Conn, typ string) map[string]any {
	t.Helper()
	for {
		_, data, err := ws.Read(ctx)
		if err != nil {
			t.Fatalf("waiting for %s: %v", typ, err)
		}
		var m map[string]any
		json.Unmarshal(data, &m)
		if m["type"] == typ {
			return m
		}
	}
}

func TestE2E(t *testing.T) {
	ctx, cancel := context.WithTimeout(context.Background(), 20*time.Second)
	defer cancel()

	alice, bob := register(t, "Alice"), register(t, "Bob")

	if code := call(t, "POST", "/api/auth/login", "", map[string]string{"email": "nobody@x.dev", "password": "nope123"}, nil); code != 401 {
		t.Fatalf("bad login should be 401, got %d", code)
	}
	if code := call(t, "GET", "/api/me", "garbage", nil, nil); code != 401 {
		t.Fatalf("bad token should be 401, got %d", code)
	}

	var conv struct {
		ID string `json:"id"`
	}
	if code := call(t, "POST", "/api/conversations", alice.Token, map[string]string{"userId": bob.User.ID}, &conv); code != 200 {
		t.Fatalf("open conversation: %d", code)
	}
	var again struct {
		ID string `json:"id"`
	}
	call(t, "POST", "/api/conversations", bob.Token, map[string]string{"userId": alice.User.ID}, &again)
	if again.ID != conv.ID {
		t.Fatalf("same pair should reuse conversation: %s vs %s", conv.ID, again.ID)
	}

	wsA, wsB := dial(t, ctx, alice.Token), dial(t, ctx, bob.Token)
	defer wsA.CloseNow()
	defer wsB.CloseNow()
	time.Sleep(200 * time.Millisecond)

	send := func(ws *websocket.Conn, v any) {
		b, _ := json.Marshal(v)
		if err := ws.Write(ctx, websocket.MessageText, b); err != nil {
			t.Fatal(err)
		}
	}

	send(wsA, map[string]string{"type": "typing", "conversationId": conv.ID})
	if ev := next(t, ctx, wsB, "typing"); ev["userId"] != alice.User.ID {
		t.Fatalf("typing event: %v", ev)
	}

	send(wsA, map[string]string{"type": "message.send", "conversationId": conv.ID, "text": "สวัสดี Bob 👋", "clientId": "c1"})
	echo := next(t, ctx, wsA, "message.new")
	if echo["clientId"] != "c1" {
		t.Fatalf("sender echo should carry clientId: %v", echo)
	}
	got := next(t, ctx, wsB, "message.new")
	if got["message"].(map[string]any)["text"] != "สวัสดี Bob 👋" {
		t.Fatalf("bob got: %v", got)
	}

	var convs []struct {
		ID     string `json:"id"`
		Unread int    `json:"unread"`
	}
	call(t, "GET", "/api/conversations", bob.Token, nil, &convs)
	if len(convs) != 1 || convs[0].Unread != 1 {
		t.Fatalf("bob should have 1 unread: %+v", convs)
	}

	send(wsB, map[string]string{"type": "read", "conversationId": conv.ID})
	if ev := next(t, ctx, wsA, "read"); ev["userId"] != bob.User.ID {
		t.Fatalf("read event: %v", ev)
	}
	call(t, "GET", "/api/conversations", bob.Token, nil, &convs)
	if convs[0].Unread != 0 {
		t.Fatalf("unread should reset: %+v", convs)
	}

	// REST send path + history.
	call(t, "POST", "/api/conversations/"+conv.ID+"/messages", bob.Token, map[string]string{"text": "hi Alice"}, nil)
	next(t, ctx, wsA, "message.new")
	var msgs []map[string]any
	call(t, "GET", "/api/conversations/"+conv.ID+"/messages", alice.Token, nil, &msgs)
	if len(msgs) != 2 || msgs[1]["text"] != "hi Alice" {
		t.Fatalf("history: %v", msgs)
	}

	// Outsiders can't read the conversation.
	eve := register(t, "Eve")
	if code := call(t, "GET", "/api/conversations/"+conv.ID+"/messages", eve.Token, nil, nil); code != 404 {
		t.Fatalf("outsider should get 404, got %d", code)
	}

	// Reactions, edits and deletes are broadcast as message.updated.
	msgID := msgs[1]["id"].(string) // Bob's "hi Alice"
	var reacted map[string]any
	if code := call(t, "POST", "/api/messages/"+msgID+"/reactions", alice.Token, map[string]string{"emoji": "🚀"}, &reacted); code != 200 {
		t.Fatalf("react: %d", code)
	}
	if rs, _ := reacted["reactions"].([]any); len(rs) != 1 || rs[0].(map[string]any)["emoji"] != "🚀" {
		t.Fatalf("reactions: %v", reacted)
	}
	if ev := next(t, ctx, wsB, "message.updated"); ev["message"].(map[string]any)["id"] != msgID {
		t.Fatalf("message.updated: %v", ev)
	}
	reacted = nil
	call(t, "POST", "/api/messages/"+msgID+"/reactions", alice.Token, map[string]string{"emoji": "🚀"}, &reacted)
	if reacted["reactions"] != nil {
		t.Fatalf("second toggle should remove reaction: %v", reacted)
	}
	if code := call(t, "POST", "/api/messages/"+msgID+"/reactions", alice.Token, map[string]string{"emoji": "💩"}, nil); code != 400 {
		t.Fatalf("unknown emoji should be 400, got %d", code)
	}
	if code := call(t, "POST", "/api/messages/"+msgID+"/reactions", eve.Token, map[string]string{"emoji": "👍"}, nil); code != 404 {
		t.Fatalf("outsider reaction should be 404, got %d", code)
	}
	if code := call(t, "PATCH", "/api/messages/"+msgID, alice.Token, map[string]string{"text": "hijack"}, nil); code != 403 {
		t.Fatalf("editing someone else's message should be 403, got %d", code)
	}
	var edited map[string]any
	if code := call(t, "PATCH", "/api/messages/"+msgID, bob.Token, map[string]string{"text": "hi Alice!!"}, &edited); code != 200 {
		t.Fatalf("edit: %d", code)
	}
	if edits, _ := edited["edits"].([]any); edited["text"] != "hi Alice!!" || len(edits) != 1 || edits[0].(map[string]any)["text"] != "hi Alice" {
		t.Fatalf("edit history: %v", edited)
	}
	var deleted map[string]any
	if code := call(t, "DELETE", "/api/messages/"+msgID, bob.Token, nil, &deleted); code != 200 {
		t.Fatalf("delete: %d", code)
	}
	if deleted["deleted"] != true || deleted["text"] != "" || deleted["edits"] != nil {
		t.Fatalf("deleted message should be wiped: %v", deleted)
	}
	if code := call(t, "PATCH", "/api/messages/"+msgID, bob.Token, map[string]string{"text": "back"}, nil); code != 410 {
		t.Fatalf("editing a deleted message should be 410, got %d", code)
	}
	var convsAfter []map[string]any
	call(t, "GET", "/api/conversations", alice.Token, nil, &convsAfter)
	if last := convsAfter[0]["lastMessage"].(map[string]any); last["deleted"] != true {
		t.Fatalf("conversation preview should reflect deletion: %v", last)
	}

	// Profile edit is broadcast to other sockets.
	var updated map[string]any
	if code := call(t, "PATCH", "/api/me", alice.Token, map[string]string{"name": "Alice W.", "bio": "shipping code"}, &updated); code != 200 {
		t.Fatalf("update profile: %d", code)
	}
	if updated["bio"] != "shipping code" {
		t.Fatalf("updated: %v", updated)
	}
	for {
		ev := next(t, ctx, wsB, "user.updated")
		if u := ev["user"].(map[string]any); u["id"] == alice.User.ID && u["name"] == "Alice W." {
			break
		}
	}
	if code := call(t, "PATCH", "/api/me", alice.Token, map[string]string{"name": "  "}, nil); code != 400 {
		t.Fatalf("blank name should be 400, got %d", code)
	}
	// Presence: Bob disconnects → Alice sees offline.
	wsB.Close(websocket.StatusNormalClosure, "")
	for {
		ev := next(t, ctx, wsA, "presence")
		if ev["userId"] == bob.User.ID && ev["online"] == false {
			break
		}
	}
}
