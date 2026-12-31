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

	"github.com/flutterchatapp/backend/internal/auth"
	"github.com/flutterchatapp/backend/internal/realtime"
	"github.com/flutterchatapp/backend/internal/store"
)

const (
	pingEvery    = 25 * time.Second
	writeTimeout = 10 * time.Second
	// sessionRevokedStatus closes sockets whose token was revoked (logout-all, password change).
	sessionRevokedStatus websocket.StatusCode = 4001
)

// websocket upgrades GET /ws?ticket=... and runs the per-connection read/write loops. The ticket
// comes from POST /api/ws/ticket; the bearer token itself is not accepted here, since URLs end up
// in proxy logs.
func (s *Server) websocket(w http.ResponseWriter, r *http.Request) {
	uid, version, err := s.userFromTicket(r.Context(), r.URL.Query().Get("ticket"))
	if errors.Is(err, errUnauthorized) {
		writeError(w, http.StatusUnauthorized, auth.ErrInvalidTicket.Error())
		return
	}
	if err != nil {
		s.internal(w, err)
		return
	}
	clearDeadlines(w)
	ws, err := websocket.Accept(w, r, &websocket.AcceptOptions{
		InsecureSkipVerify: true, // auth is the ticket; allow any origin (Flutter web/dev)
	})
	if err != nil {
		return
	}
	ws.SetReadLimit(32 << 10)

	ctx, cancel := context.WithCancel(r.Context())
	defer cancel()

	conn := realtime.NewConn(uid.Hex())
	first, err := s.admit(ctx, conn, uid, version)
	switch {
	case errors.Is(err, realtime.ErrTooManyConns):
		ws.Close(websocket.StatusPolicyViolation, "too many connections")
		return
	case errors.Is(err, errUnauthorized):
		ws.Close(sessionRevokedStatus, "session revoked")
		return
	case err != nil: // a store hiccup must not look like a revocation, which signs the app out
		slog.Warn("ws admit", "err", err)
		ws.Close(websocket.StatusTryAgainLater, "try again later")
		return
	}
	if first {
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

// clearDeadlines lifts the server's read/write timeouts, which are meant for plain requests, from a
// socket's connection: it lives for the whole session and keeps itself alive with pings. net/http
// clears them on hijack today, but http.Hijacker documents that deadlines may survive it. Errors only
// mean the writer has no connection underneath, so there is nothing to clear.
func clearDeadlines(w http.ResponseWriter) {
	rc := http.NewResponseController(w)
	_ = rc.SetReadDeadline(time.Time{})
	_ = rc.SetWriteDeadline(time.Time{})
}

func (s *Server) writeLoop(ctx context.Context, cancel context.CancelFunc, ws *websocket.Conn, conn *realtime.Conn) {
	defer cancel()
	ticker := time.NewTicker(pingEvery)
	defer ticker.Stop()
	for {
		select {
		case <-ctx.Done():
			return
		case <-conn.Revoked():
			ws.Close(sessionRevokedStatus, "session revoked")
			return
		case <-conn.Overflowed():
			// The client missed an event. Closing makes it reconnect and resync instead of showing stale state.
			ws.Close(websocket.StatusTryAgainLater, "client too slow, reconnect")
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
	lookup := s.newConversationLookup(ctx, uid)
	budget := newFrameBudget()
	for {
		_, data, err := ws.Read(ctx)
		if err != nil {
			return err
		}
		var f clientFrame
		parseErr := json.Unmarshal(data, &f)
		wait, err := budget.take()
		if err != nil {
			ws.Close(websocket.StatusPolicyViolation, err.Error())
			return err
		}
		if wait == 0 && parseErr == nil {
			wait = s.throttleFrame(conn.UserID, f)
		}
		switch {
		case wait > 0:
			s.sendRateLimited(conn, wait, f.ClientID)
		case parseErr != nil:
			s.hub.SendConn(conn, errorEvent{Type: "error", Error: "invalid frame"})
		default:
			s.handleFrame(ctx, conn, uid, lookup, f)
		}
	}
}

func (s *Server) handleFrame(ctx context.Context, conn *realtime.Conn, uid bson.ObjectID, lookup conversationLookup, f clientFrame) {
	fail := func(msg string) {
		// clientId lets the app mark its optimistic message as failed; it is empty for other frames.
		s.hub.SendConn(conn, errorEvent{Type: "error", Error: msg, ClientID: f.ClientID})
	}
	c, err := lookup(f.ConversationID)
	if err != nil {
		fail(err.Error())
		return
	}
	switch f.Type {
	case "message.send":
		if _, err := s.sendMessage(ctx, c, uid, f.Text, f.ClientID, f.ReplyTo); err != nil {
			fail(err.Error())
		}
	case "typing":
		// Keyed only now that membership is confirmed, so made-up ids can't add entries.
		if wait := s.typingByConv.wait(conn.UserID + " " + c.ID.Hex()); wait > 0 {
			s.sendRateLimited(conn, wait, "")
			return
		}
		s.hub.Send(typingEvent{Type: "typing", ConversationID: f.ConversationID, UserID: conn.UserID},
			slices.DeleteFunc(participantIDs(c), func(id string) bool { return id == conn.UserID })...)
	case "read":
		if err := s.doMarkRead(ctx, c, uid); err != nil {
			slog.Warn("mark read", "err", err)
		}
	default:
		fail("unknown frame type")
	}
}

func (s *Server) sendRateLimited(conn *realtime.Conn, wait time.Duration, clientID string) {
	s.hub.SendConn(conn, errorEvent{
		Type: "error", Error: sendingTooFast(wait), Code: rateLimitedCode,
		RetryAfter: retrySeconds(wait), ClientID: clientID,
	})
}

// conversationLookup resolves a conversation id from a frame and checks the user takes part in it.
type conversationLookup func(id string) (*store.Conversation, error)

// newConversationLookup caches the 1:1 conversations one socket has touched, to avoid a DB hit per
// typing event. Groups are never cached: a removed member must lose access immediately.
func (s *Server) newConversationLookup(ctx context.Context, uid bson.ObjectID) conversationLookup {
	convs := map[string]*store.Conversation{}
	return func(id string) (*store.Conversation, error) {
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
}
