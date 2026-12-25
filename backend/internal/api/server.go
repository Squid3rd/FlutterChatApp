// Package api exposes the REST + WebSocket interface of the chat backend.
package api

import (
	"context"
	"encoding/json"
	"errors"
	"log/slog"
	"net/http"
	"net/mail"
	"slices"
	"strconv"
	"strings"
	"time"
	"unicode/utf8"

	"go.mongodb.org/mongo-driver/v2/bson"

	"github.com/flutterchatapp/backend/internal/auth"
	"github.com/flutterchatapp/backend/internal/realtime"
	"github.com/flutterchatapp/backend/internal/store"
)

const maxMessageLen = 4000

type Server struct {
	store *store.Store
	auth  *auth.Auth
	hub   *realtime.Hub
}

func New(st *store.Store, a *auth.Auth, hub *realtime.Hub) *Server {
	return &Server{store: st, auth: a, hub: hub}
}

func (s *Server) Routes() http.Handler {
	mux := http.NewServeMux()
	mux.HandleFunc("GET /healthz", func(w http.ResponseWriter, _ *http.Request) { w.Write([]byte("ok")) })

	mux.HandleFunc("POST /api/auth/register", s.register)
	mux.HandleFunc("POST /api/auth/login", s.login)

	mux.Handle("GET /api/me", s.requireAuth(s.me))
	mux.Handle("PATCH /api/me", s.requireAuth(s.updateMe))
	mux.Handle("POST /api/me/password", s.requireAuth(s.changePassword))
	mux.Handle("GET /api/users", s.requireAuth(s.searchUsers))
	mux.Handle("GET /api/conversations", s.requireAuth(s.listConversations))
	mux.Handle("POST /api/conversations", s.requireAuth(s.openConversation))
	mux.Handle("GET /api/conversations/{id}/messages", s.requireAuth(s.listMessages))
	mux.Handle("POST /api/conversations/{id}/messages", s.requireAuth(s.postMessage))
	mux.Handle("POST /api/conversations/{id}/read", s.requireAuth(s.markRead))
	mux.Handle("POST /api/messages/{id}/reactions", s.requireAuth(s.react))
	mux.Handle("PATCH /api/messages/{id}", s.requireAuth(s.editMessage))
	mux.Handle("DELETE /api/messages/{id}", s.requireAuth(s.deleteMessage))

	mux.HandleFunc("GET /ws", s.websocket)
	return withCORS(withLogging(mux))
}

// ---------- auth ----------

type credentials struct {
	Name     string `json:"name"`
	Email    string `json:"email"`
	Password string `json:"password"`
}

func (s *Server) register(w http.ResponseWriter, r *http.Request) {
	var in credentials
	if !readJSON(w, r, &in) {
		return
	}
	in.Name = strings.TrimSpace(in.Name)
	in.Email = strings.ToLower(strings.TrimSpace(in.Email))
	switch {
	case in.Name == "" || utf8.RuneCountInString(in.Name) > 40:
		writeError(w, http.StatusBadRequest, "name must be 1-40 characters")
		return
	case !validEmail(in.Email):
		writeError(w, http.StatusBadRequest, "invalid email")
		return
	case len(in.Password) < 6:
		writeError(w, http.StatusBadRequest, "password must be at least 6 characters")
		return
	}
	hash, err := auth.HashPassword(in.Password)
	if err != nil {
		s.internal(w, err)
		return
	}
	u := &store.User{Name: in.Name, Email: in.Email, PasswordHash: hash}
	if err := s.store.CreateUser(r.Context(), u); errors.Is(err, store.ErrEmailTaken) {
		writeError(w, http.StatusConflict, "this email is already registered")
		return
	} else if err != nil {
		s.internal(w, err)
		return
	}
	s.respondWithToken(w, http.StatusCreated, *u)
}

func (s *Server) login(w http.ResponseWriter, r *http.Request) {
	var in credentials
	if !readJSON(w, r, &in) {
		return
	}
	u, err := s.store.UserByEmail(r.Context(), strings.ToLower(strings.TrimSpace(in.Email)))
	if errors.Is(err, store.ErrNotFound) || (err == nil && !auth.CheckPassword(u.PasswordHash, in.Password)) {
		writeError(w, http.StatusUnauthorized, "wrong email or password")
		return
	}
	if err != nil {
		s.internal(w, err)
		return
	}
	s.respondWithToken(w, http.StatusOK, *u)
}

func (s *Server) respondWithToken(w http.ResponseWriter, status int, u store.User) {
	token, err := s.auth.Issue(u.ID.Hex())
	if err != nil {
		s.internal(w, err)
		return
	}
	writeJSON(w, status, authResponse{Token: token, User: s.toUser(u)})
}

func (s *Server) me(w http.ResponseWriter, r *http.Request, uid bson.ObjectID) {
	u, err := s.store.UserByID(r.Context(), uid)
	if errors.Is(err, store.ErrNotFound) {
		writeError(w, http.StatusUnauthorized, "user no longer exists")
		return
	}
	if err != nil {
		s.internal(w, err)
		return
	}
	writeJSON(w, http.StatusOK, s.toUser(*u))
}

// updateMe edits the caller's name/bio and tells everyone else about it.
func (s *Server) updateMe(w http.ResponseWriter, r *http.Request, uid bson.ObjectID) {
	var in struct {
		Name *string `json:"name"`
		Bio  *string `json:"bio"`
	}
	if !readJSON(w, r, &in) {
		return
	}
	cur, err := s.store.UserByID(r.Context(), uid)
	if errors.Is(err, store.ErrNotFound) {
		writeError(w, http.StatusUnauthorized, "user no longer exists")
		return
	}
	if err != nil {
		s.internal(w, err)
		return
	}
	name, bio := cur.Name, cur.Bio
	if in.Name != nil {
		name = strings.TrimSpace(*in.Name)
	}
	if in.Bio != nil {
		bio = strings.TrimSpace(*in.Bio)
	}
	if name == "" || utf8.RuneCountInString(name) > 40 {
		writeError(w, http.StatusBadRequest, "name must be 1-40 characters")
		return
	}
	if utf8.RuneCountInString(bio) > 140 {
		writeError(w, http.StatusBadRequest, "bio must be at most 140 characters")
		return
	}
	u, err := s.store.UpdateProfile(r.Context(), uid, name, bio)
	if err != nil {
		s.internal(w, err)
		return
	}
	dto := s.toUser(*u)
	s.hub.Broadcast(userUpdatedEvent{Type: "user.updated", User: dto}, "")
	writeJSON(w, http.StatusOK, dto)
}

func (s *Server) changePassword(w http.ResponseWriter, r *http.Request, uid bson.ObjectID) {
	var in struct {
		Current string `json:"current"`
		Next    string `json:"next"`
	}
	if !readJSON(w, r, &in) {
		return
	}
	if len(in.Next) < 6 {
		writeError(w, http.StatusBadRequest, "new password must be at least 6 characters")
		return
	}
	u, err := s.store.UserByID(r.Context(), uid)
	if err != nil {
		writeError(w, http.StatusUnauthorized, "user no longer exists")
		return
	}
	if !auth.CheckPassword(u.PasswordHash, in.Current) {
		writeError(w, http.StatusForbidden, "current password is incorrect")
		return
	}
	hash, err := auth.HashPassword(in.Next)
	if err != nil {
		s.internal(w, err)
		return
	}
	if err := s.store.UpdatePassword(r.Context(), uid, hash); err != nil {
		s.internal(w, err)
		return
	}
	w.WriteHeader(http.StatusNoContent)
}

// ---------- users ----------

func (s *Server) searchUsers(w http.ResponseWriter, r *http.Request, uid bson.ObjectID) {
	users, err := s.store.SearchUsers(r.Context(), r.URL.Query().Get("q"), uid, 50)
	if err != nil {
		s.internal(w, err)
		return
	}
	out := make([]userDTO, 0, len(users))
	for _, u := range users {
		out = append(out, s.toUser(u))
	}
	writeJSON(w, http.StatusOK, out)
}

// ---------- conversations ----------

func (s *Server) conversationDTO(ctx context.Context, c *store.Conversation, uid bson.ObjectID, peer store.User) (conversationDTO, error) {
	dto := conversationDTO{ID: c.ID.Hex(), Peer: s.toUser(peer), UpdatedAt: c.UpdatedAt}
	if c.LastMessage != nil {
		m := toMessage(*c.LastMessage)
		dto.LastMessage = &m
	}
	if t, ok := c.LastRead[peer.ID.Hex()]; ok {
		dto.PeerLastRead = &t
	}
	n, err := s.store.UnreadCount(ctx, c, uid)
	dto.Unread = n
	return dto, err
}

func (s *Server) listConversations(w http.ResponseWriter, r *http.Request, uid bson.ObjectID) {
	ctx := r.Context()
	convs, err := s.store.ConversationsFor(ctx, uid)
	if err != nil {
		s.internal(w, err)
		return
	}
	peerIDs := make([]bson.ObjectID, 0, len(convs))
	for i := range convs {
		peerIDs = append(peerIDs, convs[i].Peer(uid))
	}
	peers, err := s.store.UsersByIDs(ctx, peerIDs)
	if err != nil {
		s.internal(w, err)
		return
	}
	out := make([]conversationDTO, 0, len(convs))
	for i := range convs {
		peer, ok := peers[convs[i].Peer(uid)]
		if !ok {
			continue // peer account was deleted
		}
		dto, err := s.conversationDTO(ctx, &convs[i], uid, peer)
		if err != nil {
			s.internal(w, err)
			return
		}
		out = append(out, dto)
	}
	writeJSON(w, http.StatusOK, out)
}

func (s *Server) openConversation(w http.ResponseWriter, r *http.Request, uid bson.ObjectID) {
	var in struct {
		UserID string `json:"userId"`
	}
	if !readJSON(w, r, &in) {
		return
	}
	peerID, err := bson.ObjectIDFromHex(in.UserID)
	if err != nil || peerID == uid {
		writeError(w, http.StatusBadRequest, "invalid userId")
		return
	}
	ctx := r.Context()
	peer, err := s.store.UserByID(ctx, peerID)
	if errors.Is(err, store.ErrNotFound) {
		writeError(w, http.StatusNotFound, "user not found")
		return
	}
	if err != nil {
		s.internal(w, err)
		return
	}
	c, err := s.store.GetOrCreateDirect(ctx, uid, peerID)
	if err != nil {
		s.internal(w, err)
		return
	}
	dto, err := s.conversationDTO(ctx, c, uid, *peer)
	if err != nil {
		s.internal(w, err)
		return
	}
	writeJSON(w, http.StatusOK, dto)
}

// conversationFor loads the {id} conversation and checks uid participates in it.
func (s *Server) conversationFor(w http.ResponseWriter, r *http.Request, uid bson.ObjectID) (*store.Conversation, bool) {
	id, err := bson.ObjectIDFromHex(r.PathValue("id"))
	if err != nil {
		writeError(w, http.StatusBadRequest, "invalid conversation id")
		return nil, false
	}
	c, err := s.store.ConversationByID(r.Context(), id)
	if errors.Is(err, store.ErrNotFound) || (err == nil && !c.HasParticipant(uid)) {
		writeError(w, http.StatusNotFound, "conversation not found")
		return nil, false
	}
	if err != nil {
		s.internal(w, err)
		return nil, false
	}
	return c, true
}

func (s *Server) listMessages(w http.ResponseWriter, r *http.Request, uid bson.ObjectID) {
	c, ok := s.conversationFor(w, r, uid)
	if !ok {
		return
	}
	limit := int64(50)
	if n, err := strconv.Atoi(r.URL.Query().Get("limit")); err == nil && n > 0 && n <= 200 {
		limit = int64(n)
	}
	var before *bson.ObjectID
	if b := r.URL.Query().Get("before"); b != "" {
		id, err := bson.ObjectIDFromHex(b)
		if err != nil {
			writeError(w, http.StatusBadRequest, "invalid before")
			return
		}
		before = &id
	}
	msgs, err := s.store.Messages(r.Context(), c.ID, before, limit)
	if err != nil {
		s.internal(w, err)
		return
	}
	out := make([]messageDTO, 0, len(msgs))
	for _, m := range msgs {
		out = append(out, toMessage(m))
	}
	writeJSON(w, http.StatusOK, out)
}

func (s *Server) postMessage(w http.ResponseWriter, r *http.Request, uid bson.ObjectID) {
	c, ok := s.conversationFor(w, r, uid)
	if !ok {
		return
	}
	var in struct {
		Text     string `json:"text"`
		ClientID string `json:"clientId"`
	}
	if !readJSON(w, r, &in) {
		return
	}
	m, err := s.sendMessage(r.Context(), c, uid, in.Text, in.ClientID)
	if err != nil {
		writeError(w, http.StatusBadRequest, err.Error())
		return
	}
	writeJSON(w, http.StatusCreated, toMessage(*m))
}

func (s *Server) markRead(w http.ResponseWriter, r *http.Request, uid bson.ObjectID) {
	c, ok := s.conversationFor(w, r, uid)
	if !ok {
		return
	}
	if err := s.doMarkRead(r.Context(), c, uid); err != nil {
		s.internal(w, err)
		return
	}
	w.WriteHeader(http.StatusNoContent)
}

// sendMessage persists a message and fans it out to every participant's sockets.
func (s *Server) sendMessage(ctx context.Context, c *store.Conversation, uid bson.ObjectID, text, clientID string) (*store.Message, error) {
	text = strings.TrimSpace(text)
	if text == "" {
		return nil, errors.New("message is empty")
	}
	if utf8.RuneCountInString(text) > maxMessageLen {
		return nil, errors.New("message is too long")
	}
	m := &store.Message{ConversationID: c.ID, SenderID: uid, Text: text}
	if err := s.store.InsertMessage(ctx, m); err != nil {
		slog.Error("insert message", "err", err)
		return nil, errors.New("could not save message")
	}
	s.hub.Send(messageEvent{Type: "message.new", Message: toMessage(*m), ClientID: clientID}, participantIDs(c)...)
	return m, nil
}

func (s *Server) doMarkRead(ctx context.Context, c *store.Conversation, uid bson.ObjectID) error {
	now := time.Now().UTC()
	if err := s.store.MarkRead(ctx, c.ID, uid, now); err != nil {
		return err
	}
	s.hub.Send(readEvent{Type: "read", ConversationID: c.ID.Hex(), UserID: uid.Hex(), At: now}, participantIDs(c)...)
	return nil
}

// messageFor loads the {id} message and its conversation, checking uid participates.
// When ownOnly is set, only the sender may proceed.
func (s *Server) messageFor(w http.ResponseWriter, r *http.Request, uid bson.ObjectID, ownOnly bool) (*store.Message, *store.Conversation, bool) {
	id, err := bson.ObjectIDFromHex(r.PathValue("id"))
	if err != nil {
		writeError(w, http.StatusBadRequest, "invalid message id")
		return nil, nil, false
	}
	ctx := r.Context()
	m, err := s.store.MessageByID(ctx, id)
	if errors.Is(err, store.ErrNotFound) {
		writeError(w, http.StatusNotFound, "message not found")
		return nil, nil, false
	}
	if err != nil {
		s.internal(w, err)
		return nil, nil, false
	}
	c, err := s.store.ConversationByID(ctx, m.ConversationID)
	if err != nil || !c.HasParticipant(uid) {
		writeError(w, http.StatusNotFound, "message not found")
		return nil, nil, false
	}
	if m.Deleted {
		writeError(w, http.StatusGone, "message was deleted")
		return nil, nil, false
	}
	if ownOnly && m.SenderID != uid {
		writeError(w, http.StatusForbidden, "you can only change your own messages")
		return nil, nil, false
	}
	return m, c, true
}

func (s *Server) respondMessageUpdate(w http.ResponseWriter, c *store.Conversation, m *store.Message, err error) {
	if errors.Is(err, store.ErrConflict) {
		writeError(w, http.StatusConflict, "message changed meanwhile, try again")
		return
	}
	if err != nil {
		s.internal(w, err)
		return
	}
	dto := toMessage(*m)
	s.hub.Send(messageUpdatedEvent{Type: "message.updated", Message: dto}, participantIDs(c)...)
	writeJSON(w, http.StatusOK, dto)
}

func (s *Server) react(w http.ResponseWriter, r *http.Request, uid bson.ObjectID) {
	var in struct {
		Emoji string `json:"emoji"`
	}
	if !readJSON(w, r, &in) {
		return
	}
	if !slices.Contains(allowedReactions, in.Emoji) {
		writeError(w, http.StatusBadRequest, "unsupported reaction")
		return
	}
	m, c, ok := s.messageFor(w, r, uid, false)
	if !ok {
		return
	}
	out, err := s.store.ToggleReaction(r.Context(), m, uid, in.Emoji)
	s.respondMessageUpdate(w, c, out, err)
}

func (s *Server) editMessage(w http.ResponseWriter, r *http.Request, uid bson.ObjectID) {
	var in struct {
		Text string `json:"text"`
	}
	if !readJSON(w, r, &in) {
		return
	}
	text := strings.TrimSpace(in.Text)
	if text == "" || utf8.RuneCountInString(text) > maxMessageLen {
		writeError(w, http.StatusBadRequest, "message must be 1-4000 characters")
		return
	}
	m, c, ok := s.messageFor(w, r, uid, true)
	if !ok {
		return
	}
	if text == m.Text {
		writeJSON(w, http.StatusOK, toMessage(*m))
		return
	}
	out, err := s.store.EditMessage(r.Context(), m, text)
	s.respondMessageUpdate(w, c, out, err)
}

func (s *Server) deleteMessage(w http.ResponseWriter, r *http.Request, uid bson.ObjectID) {
	m, c, ok := s.messageFor(w, r, uid, true)
	if !ok {
		return
	}
	out, err := s.store.DeleteMessage(r.Context(), m)
	s.respondMessageUpdate(w, c, out, err)
}

func participantIDs(c *store.Conversation) []string {
	ids := make([]string, len(c.Participants))
	for i, p := range c.Participants {
		ids[i] = p.Hex()
	}
	return ids
}

// ---------- helpers ----------

type authedHandler func(http.ResponseWriter, *http.Request, bson.ObjectID)

func (s *Server) requireAuth(h authedHandler) http.Handler {
	return http.HandlerFunc(func(w http.ResponseWriter, r *http.Request) {
		token, ok := strings.CutPrefix(r.Header.Get("Authorization"), "Bearer ")
		if !ok {
			writeError(w, http.StatusUnauthorized, "missing token")
			return
		}
		uid, ok := s.userFromToken(token)
		if !ok {
			writeError(w, http.StatusUnauthorized, "invalid or expired token")
			return
		}
		h(w, r, uid)
	})
}

func (s *Server) userFromToken(token string) (bson.ObjectID, bool) {
	sub, err := s.auth.Verify(token)
	if err != nil {
		return bson.ObjectID{}, false
	}
	uid, err := bson.ObjectIDFromHex(sub)
	return uid, err == nil
}

func validEmail(e string) bool {
	a, err := mail.ParseAddress(e)
	return err == nil && a.Address == e && strings.Contains(e, "@")
}

func readJSON(w http.ResponseWriter, r *http.Request, v any) bool {
	r.Body = http.MaxBytesReader(w, r.Body, 64<<10)
	if err := json.NewDecoder(r.Body).Decode(v); err != nil {
		writeError(w, http.StatusBadRequest, "invalid JSON body")
		return false
	}
	return true
}

func writeJSON(w http.ResponseWriter, status int, v any) {
	w.Header().Set("Content-Type", "application/json")
	w.WriteHeader(status)
	json.NewEncoder(w).Encode(v)
}

func writeError(w http.ResponseWriter, status int, msg string) {
	writeJSON(w, status, map[string]string{"error": msg})
}

func (s *Server) internal(w http.ResponseWriter, err error) {
	slog.Error("internal error", "err", err)
	writeError(w, http.StatusInternalServerError, "something went wrong")
}

func withCORS(next http.Handler) http.Handler {
	return http.HandlerFunc(func(w http.ResponseWriter, r *http.Request) {
		h := w.Header()
		h.Set("Access-Control-Allow-Origin", "*")
		h.Set("Access-Control-Allow-Headers", "Authorization, Content-Type")
		h.Set("Access-Control-Allow-Methods", "GET, POST, PATCH, DELETE, OPTIONS")
		if r.Method == http.MethodOptions {
			w.WriteHeader(http.StatusNoContent)
			return
		}
		next.ServeHTTP(w, r)
	})
}

func withLogging(next http.Handler) http.Handler {
	return http.HandlerFunc(func(w http.ResponseWriter, r *http.Request) {
		start := time.Now()
		next.ServeHTTP(w, r)
		if r.URL.Path != "/ws" { // websocket requests live for the whole session
			slog.Info("http", "method", r.Method, "path", r.URL.Path, "dur", time.Since(start).Round(time.Millisecond))
		}
	})
}
