// Package api exposes the REST + WebSocket interface of the chat backend.
package api

import (
	"bytes"
	"context"
	"encoding/json"
	"errors"
	"log/slog"
	"maps"
	"net/http"
	"net/mail"
	"net/netip"
	"path"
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

	loginByAccount *limiter // client address + email
	loginByAddr    *limiter // client address, against trying many emails
	passwordByUser *limiter
	hookByID       *limiter
	registerByAddr *limiter
	messagesByUser *limiter // shared by WS message.send and REST, so switching transport doesn't double it
	changesByUser  *limiter // edits, deletes and reactions
	readsByUser    *limiter // shared by WS read and REST, like messagesByUser
	typingByUser   *limiter // user, across conversations; checked before the conversation lookup
	typingByConv   *limiter // user + conversation; keyed only after membership is confirmed
	ticketsByUser  *limiter

	trustedProxies []netip.Prefix

	versions *versionCache
	tickets  *auth.Tickets
}

// Config holds tunables that come from the environment. Zero values mean the defaults.
type Config struct {
	RegistersPerHour int
	// TrustedProxies are the reverse proxies whose X-Forwarded-For names the client (see clientAddr).
	TrustedProxies []netip.Prefix
}

func New(st *store.Store, a *auth.Auth, hub *realtime.Hub, cfg Config) *Server {
	if cfg.RegistersPerHour <= 0 {
		cfg.RegistersPerHour = defaultRegistersPerHour
	}
	return &Server{
		store: st, auth: a, hub: hub,
		loginByAccount: newLimiter(10, 15*time.Minute),
		loginByAddr:    newLimiter(100, 15*time.Minute),
		passwordByUser: newLimiter(10, 15*time.Minute),
		hookByID:       newLimiter(hooksPerMinute, time.Minute),
		registerByAddr: newLimiter(cfg.RegistersPerHour, time.Hour),
		messagesByUser: newLimiter(messagesPerWindow, messageWindow),
		changesByUser:  newLimiter(changesPerWindow, changeWindow),
		readsByUser:    newLimiter(readsPerWindow, readWindow),
		typingByUser:   newLimiter(typingPerUserPerWindow, typingWindow),
		typingByConv:   newLimiter(typingPerWindow, typingWindow),
		ticketsByUser:  newLimiter(ticketsPerWindow, ticketWindow),
		trustedProxies: cfg.TrustedProxies,
		versions:       newVersionCache(time.Now),
		tickets:        auth.NewTickets(),
	}
}

func (s *Server) Routes() http.Handler {
	mux := http.NewServeMux()
	mux.HandleFunc("GET /healthz", func(w http.ResponseWriter, _ *http.Request) { w.Write([]byte("ok")) })

	mux.HandleFunc("POST /api/auth/register", s.register)
	mux.HandleFunc("POST /api/auth/login", s.login)

	mux.Handle("GET /api/me", s.requireAuth(s.me))
	mux.Handle("PATCH /api/me", s.requireAuth(s.updateMe))
	mux.Handle("POST /api/me/password", s.requireAuth(s.changePassword))
	mux.Handle("POST /api/auth/logout-all", s.requireAuth(s.logoutAll))
	mux.Handle("POST /api/ws/ticket", s.requireAuth(s.issueWSTicket))
	mux.Handle("GET /api/users", s.requireAuth(s.searchUsers))
	mux.Handle("GET /api/conversations", s.requireAuth(s.listConversations))
	mux.Handle("POST /api/conversations", s.requireAuth(s.openConversation))
	mux.Handle("GET /api/conversations/{id}/messages", s.requireAuth(s.listMessages))
	mux.Handle("POST /api/conversations/{id}/messages", s.requireAuth(s.postMessage))
	mux.Handle("POST /api/conversations/{id}/read", s.requireAuth(s.markRead))
	mux.Handle("POST /api/groups", s.requireAuth(s.createGroup))
	mux.Handle("POST /api/invites/preview", s.requireAuth(s.previewInvite))
	mux.Handle("POST /api/invites/join", s.requireAuth(s.joinInvite))
	mux.Handle("POST /api/conversations/{id}/invite", s.requireAuth(s.resetInvite))
	mux.Handle("DELETE /api/conversations/{id}/members/{userId}", s.requireAuth(s.removeMember))
	mux.Handle("GET /api/conversations/{id}/webhooks", s.requireAuth(s.listWebhooks))
	mux.Handle("POST /api/conversations/{id}/webhooks", s.requireAuth(s.createWebhook))
	mux.Handle("DELETE /api/conversations/{id}/webhooks/{hookId}", s.requireAuth(s.deleteWebhook))
	mux.HandleFunc("POST "+hookPath+"{token}", s.receiveWebhook)
	mux.Handle("POST /api/messages/{id}/reactions", s.requireAuth(s.react))
	mux.Handle("PATCH /api/messages/{id}", s.requireAuth(s.editMessage))
	mux.Handle("DELETE /api/messages/{id}", s.requireAuth(s.deleteMessage))

	mux.HandleFunc("GET /ws", s.websocket)
	return withCORS(withSecurityHeaders(withLogging(withGzip(mux))))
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
	}
	if err := auth.ValidatePassword(in.Password); err != nil {
		writeError(w, http.StatusBadRequest, err.Error())
		return
	}
	// Counted after validation, so typos don't use up the budget, but before the bcrypt hash it protects.
	if wait := s.registerByAddr.wait(clientAddr(r, s.trustedProxies)); wait > 0 {
		writeRateLimited(w, wait, "too many sign-ups from this address, try again later")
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
	email := strings.ToLower(strings.TrimSpace(in.Email))
	if len(email) > 254 { // longer than any valid address; don't keep it as a limiter key
		writeError(w, http.StatusUnauthorized, "wrong email or password")
		return
	}
	addr := clientAddr(r, s.trustedProxies)
	account := addr + " " + email
	if !s.loginByAddr.take(addr) {
		tooMany(w)
		return
	}
	if !s.loginByAccount.take(account) {
		// Hammering one blocked account must not use up the budget of everyone behind this address.
		s.loginByAddr.refund(addr)
		tooMany(w)
		return
	}
	u, err := s.store.UserByEmail(r.Context(), email)
	if errors.Is(err, store.ErrNotFound) {
		auth.CheckDummyPassword(in.Password) // same time as a real check, so timing doesn't reveal accounts
	}
	if errors.Is(err, store.ErrNotFound) || (err == nil && !auth.CheckPassword(u.PasswordHash, in.Password)) {
		writeError(w, http.StatusUnauthorized, "wrong email or password")
		return
	}
	s.loginByAddr.refund(addr)
	if err != nil {
		s.loginByAccount.refund(account)
		s.internal(w, err)
		return
	}
	s.loginByAccount.clear(account)
	s.respondWithToken(w, http.StatusOK, *u)
}

func tooMany(w http.ResponseWriter) {
	w.Header().Set("Retry-After", "900")
	writeError(w, http.StatusTooManyRequests, "too many attempts, try again in 15 minutes")
}

func (s *Server) respondWithToken(w http.ResponseWriter, status int, u store.User) {
	token, err := s.auth.Issue(u.ID.Hex(), u.TokenVersion)
	if err != nil {
		s.internal(w, err)
		return
	}
	writeJSON(w, status, authResponse{Token: token, User: s.toSelf(u)})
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
	writeJSON(w, http.StatusOK, s.toSelf(*u))
}

// updateMe edits the caller's name/bio and tells their contacts about it.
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
	s.sendToContacts(r.Context(), uid, userUpdatedEvent{Type: "user.updated", User: s.toUser(*u)}, true)
	writeJSON(w, http.StatusOK, s.toSelf(*u))
}

func (s *Server) changePassword(w http.ResponseWriter, r *http.Request, uid bson.ObjectID) {
	var in struct {
		Current string `json:"current"`
		Next    string `json:"next"`
	}
	if !readJSON(w, r, &in) {
		return
	}
	if err := auth.ValidatePassword(in.Next); err != nil {
		writeError(w, http.StatusBadRequest, "new "+err.Error())
		return
	}
	u, err := s.store.UserByID(r.Context(), uid)
	if errors.Is(err, store.ErrNotFound) {
		writeError(w, http.StatusUnauthorized, "user no longer exists")
		return
	}
	if err != nil {
		s.internal(w, err)
		return
	}
	if !s.passwordByUser.take(uid.Hex()) {
		tooMany(w)
		return
	}
	if !auth.CheckPassword(u.PasswordHash, in.Current) {
		writeError(w, http.StatusForbidden, "current password is incorrect")
		return
	}
	s.passwordByUser.clear(uid.Hex())
	hash, err := auth.HashPassword(in.Next)
	if err != nil {
		s.internal(w, err)
		return
	}
	version, err := s.store.UpdatePassword(r.Context(), uid, hash)
	if err != nil {
		s.internal(w, err)
		return
	}
	s.revoked(uid, version)
	// Every other session is now signed out; this one carries on with a token at the new version.
	u.TokenVersion = version
	s.respondWithToken(w, http.StatusOK, *u)
}

// ---------- users ----------

// searchUsers returns the caller's contacts when q is empty, so the user base can't simply be listed.
func (s *Server) searchUsers(w http.ResponseWriter, r *http.Request, uid bson.ObjectID) {
	var users []store.User
	var err error
	q := strings.TrimSpace(r.URL.Query().Get("q"))
	switch n := utf8.RuneCountInString(q); {
	case n == 0:
		users, err = s.contacts(r.Context(), uid)
	case n >= 2:
		users, err = s.store.SearchUsers(r.Context(), q, uid, 20)
	}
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

func (s *Server) contacts(ctx context.Context, uid bson.ObjectID) ([]store.User, error) {
	ids, err := s.store.ContactIDs(ctx, uid)
	if err != nil {
		return nil, err
	}
	byID, err := s.store.UsersByIDs(ctx, ids)
	if err != nil {
		return nil, err
	}
	return slices.SortedFunc(maps.Values(byID), func(a, b store.User) int { return strings.Compare(a.Name, b.Name) }), nil
}

// sendToContacts delivers v to everyone sharing a conversation with uid, and to uid when self is set.
func (s *Server) sendToContacts(ctx context.Context, uid bson.ObjectID, v any, self bool) {
	ids := s.contactHexIDs(ctx, uid)
	if self {
		ids = append(ids, uid.Hex())
	}
	s.hub.Send(v, ids...)
}

func (s *Server) contactHexIDs(ctx context.Context, uid bson.ObjectID) []string {
	contacts, err := s.store.ContactIDs(ctx, uid)
	if err != nil {
		slog.Warn("load contacts", "err", err)
	}
	ids := make([]string, len(contacts))
	for i, id := range contacts {
		ids[i] = id.Hex()
	}
	return ids
}

// ---------- conversations ----------

// relatedUsers lists every user conversationDTO needs to describe c.
func relatedUsers(c *store.Conversation) []bson.ObjectID {
	return slices.Concat(c.Participants, c.Former)
}

// conversationDTO renders c for uid. users must contain relatedUsers(c); deleted accounts may be missing.
func (s *Server) conversationDTO(ctx context.Context, c *store.Conversation, uid bson.ObjectID, users map[bson.ObjectID]store.User) (conversationDTO, error) {
	dto := conversationDTO{ID: c.ID.Hex(), UpdatedAt: c.UpdatedAt}
	if c.Group {
		dto.Group, dto.Name, dto.OwnerID, dto.InviteCode = true, c.Name, c.OwnerID.Hex(), c.InviteCode
		dto.InviteExpiresAt = c.InviteExpiresAt
		for _, id := range c.Participants {
			if u, ok := users[id]; ok {
				dto.Members = append(dto.Members, s.toUser(u))
			}
		}
		for _, id := range c.Former {
			if u, ok := users[id]; ok { // only what's needed to label their old messages
				dto.Former = append(dto.Former, userDTO{ID: id.Hex(), Name: u.Name})
			}
		}
	} else {
		peerID := c.Peer(uid)
		peer := s.toUser(users[peerID])
		dto.Peer = &peer
		if t, ok := c.LastRead[peerID.Hex()]; ok {
			dto.PeerLastRead = &t
		}
	}
	if c.LastMessage != nil {
		last := *c.LastMessage
		last.Edits = nil // previews stored before updateMessage dropped them
		m := toMessage(last)
		dto.LastMessage = &m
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
	ids := []bson.ObjectID{}
	for i := range convs {
		ids = append(ids, relatedUsers(&convs[i])...)
	}
	slices.SortFunc(ids, func(a, b bson.ObjectID) int { return bytes.Compare(a[:], b[:]) })
	users, err := s.store.UsersByIDs(ctx, slices.Compact(ids))
	if err != nil {
		s.internal(w, err)
		return
	}
	out := make([]conversationDTO, 0, len(convs))
	for i := range convs {
		if _, ok := users[convs[i].Peer(uid)]; !ok && !convs[i].Group {
			continue // peer account was deleted
		}
		dto, err := s.conversationDTO(ctx, &convs[i], uid, users)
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
	dto, err := s.conversationDTO(ctx, c, uid, map[bson.ObjectID]store.User{peerID: *peer})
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
	out, err := s.messageDTOs(r.Context(), c.ID, msgs...)
	if err != nil {
		s.internal(w, err)
		return
	}
	writeJSON(w, http.StatusOK, out)
}

func (s *Server) postMessage(w http.ResponseWriter, r *http.Request, uid bson.ObjectID) {
	if wait := s.messagesByUser.wait(uid.Hex()); wait > 0 {
		writeRateLimited(w, wait, sendingTooFast(wait))
		return
	}
	var in struct {
		Text     string `json:"text"`
		ClientID string `json:"clientId"`
		ReplyTo  string `json:"replyTo"`
	}
	// Read the body first: a client could stall it, and membership must be checked after that.
	if !readJSON(w, r, &in) {
		return
	}
	c, ok := s.conversationFor(w, r, uid)
	if !ok {
		return
	}
	m, err := s.sendMessage(r.Context(), c, uid, in.Text, in.ClientID, in.ReplyTo)
	if err != nil {
		writeError(w, http.StatusBadRequest, err.Error())
		return
	}
	writeJSON(w, http.StatusCreated, m)
}

func (s *Server) markRead(w http.ResponseWriter, r *http.Request, uid bson.ObjectID) {
	if wait := s.readsByUser.wait(uid.Hex()); wait > 0 {
		writeRateLimited(w, wait, sendingTooFast(wait))
		return
	}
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

// sendMessage persists a message and fans it out to every participant's sockets. A resend with a clientID
// that is already stored only confirms the stored message to its sender: the others have it.
func (s *Server) sendMessage(ctx context.Context, c *store.Conversation, uid bson.ObjectID, text, clientID, replyTo string) (*messageDTO, error) {
	text = strings.TrimSpace(text)
	if text == "" {
		return nil, errors.New("message is empty")
	}
	if utf8.RuneCountInString(text) > maxMessageLen {
		return nil, errors.New("message is too long")
	}
	if len(clientID) > maxClientIDLen {
		return nil, errors.New("clientId is too long")
	}
	target, err := s.replyTarget(ctx, c, replyTo)
	if err != nil {
		return nil, err
	}
	m := &store.Message{ConversationID: c.ID, SenderID: uid, Text: text, ClientID: clientID, ReplyTo: target}
	resent, err := s.store.InsertMessage(ctx, m)
	if err != nil {
		slog.Error("insert message", "err", err)
		return nil, errors.New("could not save message")
	}
	to := participantIDs(c)
	if resent {
		to = []string{uid.Hex()}
	}
	dto := s.messageDTO(context.WithoutCancel(ctx), *m)
	s.hub.Send(messageEvent{Type: "message.new", Message: dto, ClientID: clientID}, to...)
	return &dto, nil
}

func (s *Server) doMarkRead(ctx context.Context, c *store.Conversation, uid bson.ObjectID) error {
	now := time.Now().UTC()
	if err := s.store.MarkRead(ctx, c.ID, uid, now); err != nil {
		return err
	}
	to := participantIDs(c)
	if c.Group { // groups show no read receipts; this only syncs the reader's other devices
		to = []string{uid.Hex()}
	}
	s.hub.Send(readEvent{Type: "read", ConversationID: c.ID.Hex(), UserID: uid.Hex(), At: now}, to...)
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

func (s *Server) respondMessageUpdate(w http.ResponseWriter, r *http.Request, c *store.Conversation, m *store.Message, err error) {
	if errors.Is(err, store.ErrConflict) {
		writeError(w, http.StatusConflict, "message changed meanwhile, try again")
		return
	}
	if err != nil {
		s.internal(w, err)
		return
	}
	dto := s.messageDTO(r.Context(), *m)
	s.hub.Send(messageUpdatedEvent{Type: "message.updated", Message: dto}, participantIDs(c)...)
	writeJSON(w, http.StatusOK, dto)
}

func (s *Server) react(w http.ResponseWriter, r *http.Request, uid bson.ObjectID) {
	if !s.changeAllowed(w, uid) {
		return
	}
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
	s.respondMessageUpdate(w, r, c, out, err)
}

func (s *Server) editMessage(w http.ResponseWriter, r *http.Request, uid bson.ObjectID) {
	if !s.changeAllowed(w, uid) {
		return
	}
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
		writeJSON(w, http.StatusOK, s.messageDTO(r.Context(), *m))
		return
	}
	out, err := s.store.EditMessage(r.Context(), m, text)
	s.respondMessageUpdate(w, r, c, out, err)
}

// deleteMessage lets senders delete their own messages, and group owners delete webhook messages.
func (s *Server) deleteMessage(w http.ResponseWriter, r *http.Request, uid bson.ObjectID) {
	if !s.changeAllowed(w, uid) {
		return
	}
	m, c, ok := s.messageFor(w, r, uid, false)
	if !ok {
		return
	}
	if m.SenderID != uid && (m.BotName == "" || c.OwnerID != uid) {
		writeError(w, http.StatusForbidden, "you can only change your own messages")
		return
	}
	out, err := s.store.DeleteMessage(r.Context(), m)
	s.respondMessageUpdate(w, r, c, out, err)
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

// logPath hides webhook tokens, which are credentials. The path is cleaned first because
// requests like //api/hooks/x reach the log before the mux redirects them.
func logPath(p string) string {
	if strings.HasPrefix(path.Clean("/"+p), hookPath) {
		return hookPath + "***"
	}
	return p
}

func withLogging(next http.Handler) http.Handler {
	return http.HandlerFunc(func(w http.ResponseWriter, r *http.Request) {
		start := time.Now()
		next.ServeHTTP(w, r)
		if r.URL.Path != "/ws" { // websocket requests live for the whole session
			slog.Info("http", "method", r.Method, "path", logPath(r.URL.Path), "dur", time.Since(start).Round(time.Millisecond))
		}
	})
}
