//go:build e2e

package main

import (
	"context"
	"net/http"
	"strings"
	"testing"
	"time"
)

func TestE2EWebhooks(t *testing.T) {
	ctx, cancel := context.WithTimeout(context.Background(), 20*time.Second)
	defer cancel()
	owner, bob, eve := register(t, "Owner"), register(t, "Bob"), register(t, "Eve")
	var g groupRes
	want(t, "create group", call(t, "POST", "/api/groups", owner.Token,
		map[string]any{"name": "ops", "userIds": []string{bob.User.ID}}, &g), 201)
	path := "/api/conversations/" + g.ID

	type hook struct {
		ID   string `json:"id"`
		Name string `json:"name"`
		Path string `json:"path"`
	}
	var h hook
	want(t, "member creates", call(t, "POST", path+"/webhooks", bob.Token, map[string]string{"name": "ci"}, nil), 403)
	want(t, "outsider creates", call(t, "POST", path+"/webhooks", eve.Token, map[string]string{"name": "ci"}, nil), 404)
	want(t, "blank name", call(t, "POST", path+"/webhooks", owner.Token, map[string]string{"name": " "}, nil), 400)
	want(t, "create", call(t, "POST", path+"/webhooks", owner.Token, map[string]string{"name": "GitHub CI"}, &h), 201)
	if !strings.HasPrefix(h.Path, "/api/hooks/") {
		t.Fatalf("hook: %+v", h)
	}
	var hooks []hook
	want(t, "member lists", call(t, "GET", path+"/webhooks", bob.Token, nil, nil), 403)
	want(t, "list", call(t, "GET", path+"/webhooks", owner.Token, nil, &hooks), 200)
	if len(hooks) != 1 || hooks[0].Path != "" {
		t.Fatalf("the token must only be shown once: %+v", hooks)
	}

	// Exactly what `curl -d` sends: no auth header, form content type, raw text.
	post := func(p, body string) int {
		res, err := http.Post(baseURL()+p, "application/x-www-form-urlencoded", strings.NewReader(body))
		if err != nil {
			t.Fatal(err)
		}
		res.Body.Close()
		return res.StatusCode
	}
	wsB := dial(t, ctx, bob.Token)
	defer wsB.CloseNow()
	time.Sleep(200 * time.Millisecond)
	want(t, "post", post(h.Path, "build passed"), 204)
	msg := next(t, ctx, wsB, "message.new")["message"].(map[string]any)
	if msg["text"] != "build passed" || msg["botName"] != "GitHub CI" {
		t.Fatalf("bot message: %v", msg)
	}
	want(t, "json post", post(h.Path, `{"text":"from json"}`), 204)
	want(t, "json without text", post(h.Path, `{"action":"opened"}`), 400)
	want(t, "huge log", post(h.Path, strings.Repeat("log line\n", 20_000)), 204)
	want(t, "huge json", post(h.Path, `{"text":"`+strings.Repeat("x", 100_000)+`"}`), 413)
	want(t, "wrong token", post("/api/hooks/NOPE", "x"), 404)
	var list []groupRes
	call(t, "GET", "/api/conversations", owner.Token, nil, &list)
	if list[0].Unread != 3 {
		t.Fatalf("webhook messages should count as unread: %+v", list[0])
	}

	// Bot messages can be cleaned up by the group owner, but nobody can put words in the bot's mouth.
	id := msg["id"].(string)
	want(t, "member deletes bot message", call(t, "DELETE", "/api/messages/"+id, bob.Token, nil, nil), 403)
	want(t, "owner edits bot message", call(t, "PATCH", "/api/messages/"+id, owner.Token, map[string]string{"text": "x"}, nil), 403)
	want(t, "owner deletes bot message", call(t, "DELETE", "/api/messages/"+id, owner.Token, nil, nil), 200)

	limited := 0
	for range 30 {
		if post(h.Path, "spam") == 429 {
			limited++
		}
	}
	if limited == 0 {
		t.Fatal("a flood should be rate limited")
	}

	// A hook can't be deleted through another group.
	var other groupRes
	call(t, "POST", "/api/groups", eve.Token, map[string]any{"name": "other"}, &other)
	want(t, "cross-group delete", call(t, "DELETE", "/api/conversations/"+other.ID+"/webhooks/"+h.ID, eve.Token, nil, nil), 404)
	want(t, "delete", call(t, "DELETE", path+"/webhooks/"+h.ID, owner.Token, nil, nil), 204)
	want(t, "post after delete", post(h.Path, "x"), 404)
}
