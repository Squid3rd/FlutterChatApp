//go:build e2e

package main

import (
	"context"
	"strings"
	"testing"
	"time"
)

type quote struct {
	ID, SenderID, Text string
	Deleted            bool
}

type replyMsg struct {
	ID, Text string
	ReplyTo  *quote
}

func TestE2EReplies(t *testing.T) {
	ctx, cancel := context.WithTimeout(t.Context(), 20*time.Second)
	defer cancel()
	a, b, eve := register(t, "Ada"), register(t, "Ben"), register(t, "Eve")
	path := "/api/conversations/" + openDM(t, a, b) + "/messages"
	send := func(token, path, text, replyTo string) (m replyMsg, code int) {
		code = call(t, "POST", path, token, map[string]string{"text": text, "replyTo": replyTo}, &m)
		return m, code
	}
	last := func() replyMsg {
		var list []replyMsg
		want(t, "list", call(t, "GET", path, b.Token, nil, &list), 200)
		return list[len(list)-1]
	}

	original, _ := send(a.Token, path, "ship it? "+strings.Repeat("ก", 300), "")
	ws := dial(t, ctx, a.Token)
	defer ws.CloseNow()

	reply, code := send(b.Token, path, "yes", original.ID)
	want(t, "reply", code, 201)
	for name, q := range map[string]*quote{"response": reply.ReplyTo, "list": last().ReplyTo} {
		if q == nil || q.ID != original.ID || q.SenderID != a.User.ID || !strings.HasPrefix(q.Text, "ship it?") || len([]rune(q.Text)) != 200 {
			t.Errorf("%s: quote = %+v", name, q)
		}
	}
	event := next(t, ctx, ws, "message.new")["message"].(map[string]any)
	if q, _ := event["replyTo"].(map[string]any); q == nil || q["id"] != original.ID {
		t.Errorf("event quote = %v", event["replyTo"])
	}

	// The quote follows the original.
	want(t, "edit", call(t, "PATCH", "/api/messages/"+original.ID, a.Token, map[string]string{"text": "ship now?"}, nil), 200)
	if q := last().ReplyTo; q.Text != "ship now?" {
		t.Errorf("after edit: %+v", q)
	}
	// Reacting to a reply must not lose its quote.
	var reacted replyMsg
	want(t, "react", call(t, "POST", "/api/messages/"+reply.ID+"/reactions", a.Token, map[string]string{"emoji": "🚀"}, &reacted), 200)
	if reacted.ReplyTo == nil {
		t.Error("quote lost after a reaction")
	}
	want(t, "delete", call(t, "DELETE", "/api/messages/"+original.ID, a.Token, nil, nil), 200)
	if q := last().ReplyTo; q == nil || !q.Deleted || q.Text != "" {
		t.Errorf("a deleted original must not stay readable: %+v", q)
	}

	// Messages elsewhere can't be quoted, or a reply would reveal them.
	other := "/api/conversations/" + openDM(t, eve, b) + "/messages"
	for _, id := range []string{reply.ID, "nope", "000000000000000000000000"} {
		if _, code := send(eve.Token, other, "peek", id); code != 400 {
			t.Errorf("reply to %q: %d, want 400", id, code)
		}
	}
}
