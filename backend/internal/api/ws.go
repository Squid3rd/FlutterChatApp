package api

import (
	"context"
	"encoding/json"
	"errors"
	"log/slog"
	"net/http"
	"slices"
	"time"

	"github.com/coder/websocket"
	"go.mongodb.org/mongo-driver/v2/bson"

	"github.com/flutterchatapp/backend/internal/realtime"
	"github.com/flutterchatapp/backend/internal/store"
)

const (
	pingEvery    = 25 * time.Second
	writeTimeout = 10 * time.Second
)

// websocket upgrades GET /ws?token=... and runs the per-connection read/write loops.
func (s *Server) websocket(w http.ResponseWriter, r *http.Request) {
	uid, ok := s.userFromToken(r.URL.Query().Get("token"))
	if !ok {
		writeError(w, http.StatusUnauthorized, "invalid or expired token")
		return
	}
	ws, err := websocket.Accept(w, r, &websocket.AcceptOptions{
		InsecureSkipVerify: true, // auth is the JWT; allow any origin (Flutter web/dev)
	})
	if err != nil {
		return
	}
	ws.SetReadLimit(32 << 10)

	ctx, cancel := context.WithCancel(r.Context())
	defer cancel()

	conn := realtime.NewConn(uid.Hex())
	if s.hub.Add(conn) {
		s.sendToContacts(ctx, uid, presenceEvent{Type: "presence", UserID: conn.UserID, Online: true, LastSeen: time.Now().UTC()}, false)
	}
	defer func() {
		if s.hub.Remove(conn) {
			now := time.Now().UTC()
			bg, done := context.WithTimeout(context.Background(), 5*time.Second)
			defer done()
			if err := s.store.TouchLastSeen(bg, uid, now); err != nil {
				slog.Warn("touch last seen", "err", err)
			}
			contacts := s.contactHexIDs(bg, uid)
			// A page refresh may have reconnected during the queries above; "offline" would then be stale.
			if !s.hub.Online(conn.UserID) {
				s.hub.Send(presenceEvent{Type: "presence", UserID: conn.UserID, Online: false, LastSeen: now}, contacts...)
			}
		}
	}()

	go s.writeLoop(ctx, cancel, ws, conn)
	err = s.readLoop(ctx, ws, conn, uid)
	if status := websocket.CloseStatus(err); status != websocket.StatusNormalClosure && status != websocket.StatusGoingAway && !errors.Is(err, context.Canceled) {
		slog.Debug("ws closed", "user", conn.UserID, "err", err)
	}
	ws.CloseNow()
}

func (s *Server) writeLoop(ctx context.Context, cancel context.CancelFunc, ws *websocket.Conn, conn *realtime.Conn) {
	defer cancel()
	ticker := time.NewTicker(pingEvery)
	defer ticker.Stop()
	for {
		select {
		case <-ctx.Done():
			return
		case b := <-conn.Send:
			wctx, done := context.WithTimeout(ctx, writeTimeout)
			err := ws.Write(wctx, websocket.MessageText, b)
			done()
			if err != nil {
				return
			}
		case <-ticker.C:
			pctx, done := context.WithTimeout(ctx, writeTimeout)
			err := ws.Ping(pctx)
			done()
			if err != nil {
				return
			}
		}
	}
}

func (s *Server) readLoop(ctx context.Context, ws *websocket.Conn, conn *realtime.Conn, uid bson.ObjectID) error {
	// Cache of 1:1 conversations this socket has touched, to avoid a DB hit per typing event.
	// Groups are never cached: a removed member must lose access immediately.
	convs := map[string]*store.Conversation{}
	lookup := func(id string) (*store.Conversation, error) {
		if c, ok := convs[id]; ok {
			return c, nil
		}
		oid, err := bson.ObjectIDFromHex(id)
		if err != nil {
			return nil, errors.New("invalid conversation id")
		}
		c, err := s.store.ConversationByID(ctx, oid)
		if err != nil || !c.HasParticipant(uid) {
			return nil, errors.New("conversation not found")
		}
		if !c.Group {
			convs[id] = c
		}
		return c, nil
	}
	reply := func(msg string) {
		s.hub.Send(errorEvent{Type: "error", Error: msg}, conn.UserID)
	}

	for {
		_, data, err := ws.Read(ctx)
		if err != nil {
			return err
		}
		var f clientFrame
		if err := json.Unmarshal(data, &f); err != nil {
			reply("invalid frame")
			continue
		}
		c, err := lookup(f.ConversationID)
		if err != nil {
			reply(err.Error())
			continue
		}
		switch f.Type {
		case "message.send":
			if _, err := s.sendMessage(ctx, c, uid, f.Text, f.ClientID); err != nil {
				reply(err.Error())
			}
		case "typing":
			s.hub.Send(typingEvent{Type: "typing", ConversationID: f.ConversationID, UserID: conn.UserID},
				slices.DeleteFunc(participantIDs(c), func(id string) bool { return id == conn.UserID })...)
		case "read":
			if err := s.doMarkRead(ctx, c, uid); err != nil {
				slog.Warn("mark read", "err", err)
			}
		default:
			reply("unknown frame type")
		}
	}
}
