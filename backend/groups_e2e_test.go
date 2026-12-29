//go:build e2e

package main

import (
	"context"
	"encoding/json"
	"fmt"
	"io"
	"net/http"
	"strings"
	"testing"
	"time"

	"github.com/coder/websocket"
)

type groupRes struct {
	ID         string `json:"id"`
	Group      bool   `json:"group"`
	Name       string `json:"name"`
	OwnerID    string `json:"ownerId"`
	InviteCode string `json:"inviteCode"`
	Unread     int    `json:"unread"`
	Members    []struct {
		ID    string `json:"id"`
		Email string `json:"email"`
	} `json:"members"`
	Former []struct {
		ID   string `json:"id"`
		Name string `json:"name"`
	} `json:"former"`
}

func write(t *testing.T, ctx context.Context, ws *websocket.Conn, v any) {
	t.Helper()
	b, _ := json.Marshal(v)
	if err := ws.Write(ctx, websocket.MessageText, b); err != nil {
		t.Fatal(err)
	}
}

func want(t *testing.T, what string, got, code int) {
	t.Helper()
	if got != code {
		t.Fatalf("%s: want %d, got %d", what, code, got)
	}
}

func TestE2EGroups(t *testing.T) {
	ctx, cancel := context.WithTimeout(context.Background(), 20*time.Second)
	defer cancel()
	owner, bob, cat, eve := register(t, "Owner"), register(t, "Bob"), register(t, "Cat"), register(t, "Eve")

	want(t, "blank name", call(t, "POST", "/api/groups", owner.Token, map[string]any{"name": " "}, nil), 400)
	want(t, "unknown member", call(t, "POST", "/api/groups", owner.Token,
		map[string]any{"name": "x", "userIds": []string{"000000000000000000000000"}}, nil), 400)

	var g groupRes
	want(t, "create", call(t, "POST", "/api/groups", owner.Token,
		map[string]any{"name": "backend", "userIds": []string{bob.User.ID, bob.User.ID, owner.User.ID}}, &g), 201)
	if !g.Group || g.Name != "backend" || g.OwnerID != owner.User.ID || len(g.Members) != 2 || g.InviteCode == "" {
		t.Fatalf("created group: %+v", g)
	}
	path := "/api/conversations/" + g.ID

	// A group shows up before it has any message.
	var list []groupRes
	call(t, "GET", "/api/conversations", bob.Token, nil, &list)
	if len(list) != 1 || list[0].ID != g.ID {
		t.Fatalf("bob's list: %+v", list)
	}

	// Outsiders see nothing until they hold a valid invite.
	want(t, "outsider read", call(t, "GET", path+"/messages", cat.Token, nil, nil), 404)
	want(t, "bad invite", call(t, "POST", "/api/invites/join", cat.Token, map[string]string{"code": "nope"}, nil), 404)
	want(t, "empty invite", call(t, "POST", "/api/invites/join", cat.Token, map[string]string{"code": ""}, nil), 404)
	want(t, "message before cat", call(t, "POST", path+"/messages", owner.Token, map[string]string{"text": "old news"}, nil), 201)

	var preview struct {
		Name    string `json:"name"`
		Members int    `json:"members"`
		Joined  bool   `json:"joined"`
	}
	want(t, "preview", call(t, "POST", "/api/invites/preview", cat.Token, map[string]string{"code": g.InviteCode}, &preview), 200)
	if preview.Name != "backend" || preview.Members != 2 || preview.Joined {
		t.Fatalf("preview: %+v", preview)
	}
	var joined groupRes
	want(t, "join", call(t, "POST", "/api/invites/join", cat.Token, map[string]string{"code": g.InviteCode}, &joined), 200)
	if len(joined.Members) != 3 || joined.Unread != 0 {
		t.Fatalf("joined: %+v", joined)
	}
	joined = groupRes{}
	want(t, "join twice", call(t, "POST", "/api/invites/join", cat.Token, map[string]string{"code": g.InviteCode}, &joined), 200)
	if len(joined.Members) != 3 {
		t.Fatalf("joining twice must not duplicate: %+v", joined)
	}

	// Messages and typing reach every other member.
	wsO, wsB, wsC := dial(t, ctx, owner.Token), dial(t, ctx, bob.Token), dial(t, ctx, cat.Token)
	defer wsO.CloseNow()
	defer wsB.CloseNow()
	defer wsC.CloseNow()
	time.Sleep(200 * time.Millisecond)
	write(t, ctx, wsC, map[string]string{"type": "typing", "conversationId": g.ID})
	next(t, ctx, wsO, "typing")
	next(t, ctx, wsB, "typing")
	write(t, ctx, wsC, map[string]string{"type": "message.send", "conversationId": g.ID, "text": "hi all"})
	next(t, ctx, wsO, "message.new")
	next(t, ctx, wsB, "message.new")
	next(t, ctx, wsC, "message.new")

	// Only the owner manages the group.
	want(t, "member kicks", call(t, "DELETE", path+"/members/"+cat.User.ID, bob.Token, nil, nil), 403)
	want(t, "member resets invite", call(t, "POST", path+"/invite", bob.Token, nil, nil), 403)
	want(t, "outsider resets invite", call(t, "POST", path+"/invite", eve.Token, nil, nil), 404)
	// A send started before the kick, with its body held back, must not get through afterwards.
	body, finish := io.Pipe()
	req, _ := http.NewRequestWithContext(ctx, "POST", baseURL()+path+"/messages", body)
	req.Header.Set("Authorization", "Bearer "+cat.Token)
	stalled := make(chan int, 1)
	go func() {
		res, err := http.DefaultClient.Do(req)
		if err != nil {
			stalled <- -1
			return
		}
		res.Body.Close()
		stalled <- res.StatusCode
	}()
	io.WriteString(finish, `{"text":`)
	time.Sleep(200 * time.Millisecond)
	want(t, "owner kicks", call(t, "DELETE", path+"/members/"+cat.User.ID, owner.Token, nil, nil), 204)
	next(t, ctx, wsC, "conversation.removed")
	io.WriteString(finish, `"sneaky"}`)
	finish.Close()
	want(t, "stalled send", <-stalled, 404)

	// The kicked member's open socket and old invite stop working at once.
	write(t, ctx, wsC, map[string]string{"type": "message.send", "conversationId": g.ID, "text": "still here?"})
	next(t, ctx, wsC, "error")
	want(t, "kicked read", call(t, "GET", path+"/messages", cat.Token, nil, nil), 404)
	want(t, "kicked rejoin", call(t, "POST", "/api/invites/join", cat.Token, map[string]string{"code": g.InviteCode}, nil), 404)
	var msgs []map[string]any
	call(t, "GET", path+"/messages", owner.Token, nil, &msgs)
	if len(msgs) != 2 {
		t.Fatalf("kicked member's message must not be stored: %v", msgs)
	}

	// Resetting kills the previous code; the new one works, and history keeps ex-members' names.
	list = nil
	call(t, "GET", "/api/conversations", owner.Token, nil, &list)
	afterKick := list[0]
	if afterKick.InviteCode == g.InviteCode || len(afterKick.Former) != 1 || afterKick.Former[0].Name != "Cat" {
		t.Fatalf("after kick: %+v", afterKick)
	}
	var reset groupRes
	want(t, "reset", call(t, "POST", path+"/invite", owner.Token, nil, &reset), 200)
	want(t, "old code", call(t, "POST", "/api/invites/join", eve.Token, map[string]string{"code": afterKick.InviteCode}, nil), 404)

	// Ownership passes on; a group everyone left can't be joined again.
	want(t, "owner leaves", call(t, "DELETE", path+"/members/"+owner.User.ID, owner.Token, nil, nil), 204)
	list = nil
	call(t, "GET", "/api/conversations", bob.Token, nil, &list)
	if list[0].OwnerID != bob.User.ID || len(list[0].Members) != 1 {
		t.Fatalf("bob should own the group: %+v", list[0])
	}
	want(t, "last leaves", call(t, "DELETE", path+"/members/"+bob.User.ID, bob.Token, nil, nil), 204)
	want(t, "join empty group", call(t, "POST", "/api/invites/join", eve.Token, map[string]string{"code": reset.InviteCode}, nil), 404)

	// Group routes don't work on 1:1 chats.
	var dm groupRes
	call(t, "POST", "/api/conversations", owner.Token, map[string]string{"userId": bob.User.ID}, &dm)
	want(t, "leave a DM", call(t, "DELETE", "/api/conversations/"+dm.ID+"/members/"+owner.User.ID, owner.Token, nil, nil), 400)
}

func TestE2EGroupCapacity(t *testing.T) {
	owner := register(t, "Host")
	var g groupRes
	want(t, "create", call(t, "POST", "/api/groups", owner.Token, map[string]any{"name": "full"}, &g), 201)
	const joiners = 52 // 49 seats are left
	users := make([]authRes, joiners)
	for i := range users {
		users[i] = register(t, fmt.Sprintf("U%d", i))
	}
	codes := make(chan int, joiners)
	for _, u := range users {
		go func() {
			codes <- call(t, "POST", "/api/invites/join", u.Token, map[string]string{"code": g.InviteCode}, nil)
		}()
	}
	n := map[int]int{}
	for range users {
		n[<-codes]++
	}
	if n[200] != 49 || n[409] != 3 {
		t.Fatalf("parallel joins must stop at 50 members: %v", n)
	}
}

func TestE2EPrivacy(t *testing.T) {
	name := fmt.Sprintf("Priv%d", time.Now().UnixNano())
	email := strings.ToLower(name) + "@secret.dev"
	var target authRes
	want(t, "register", call(t, "POST", "/api/auth/register", "",
		map[string]string{"name": name, "email": email, "password": "secret123"}, &target), 201)
	stranger := register(t, "Stranger")

	search := func(q string) (out []map[string]any) {
		want(t, "search", call(t, "GET", "/api/users?q="+q, stranger.Token, nil, &out), 200)
		return out
	}
	if got := search(""); len(got) != 0 {
		t.Fatalf("a new account must not see other users: %v", got)
	}
	if got := search("@secret"); len(got) != 0 {
		t.Fatalf("partial email must not match: %v", got)
	}
	for _, q := range []string{name, email} {
		got := search(q)
		if len(got) != 1 || got[0]["id"] != target.User.ID {
			t.Fatalf("search %q: %v", q, got)
		}
		if _, leaked := got[0]["email"]; leaked {
			t.Fatalf("email leaked: %v", got)
		}
	}
	var me map[string]any
	call(t, "GET", "/api/me", target.Token, nil, &me)
	if me["email"] != email {
		t.Fatalf("own email should be visible: %v", me)
	}
}

func TestE2ELoginRateLimit(t *testing.T) {
	email := fmt.Sprintf("victim.%d@test.dev", time.Now().UnixNano())
	try := func() int {
		return call(t, "POST", "/api/auth/login", "", map[string]string{"email": email, "password": "wrong"}, nil)
	}
	for range 10 {
		want(t, "wrong password", try(), 401)
	}
	want(t, "11th attempt", try(), 429)
}
