package api

import (
	"bytes"
	"encoding/json"
	"errors"
	"fmt"
	"io"
	"log/slog"
	"net/http"
	"strings"
	"time"
	"unicode/utf8"

	"go.mongodb.org/mongo-driver/v2/bson"

	"github.com/flutterchatapp/backend/internal/store"
)

const (
	hookPath        = "/api/hooks/"
	maxHookBody     = 64 << 10
	maxHookName     = 40
	hooksPerMinute  = 30
	hookTruncateEnd = "\n… (truncated)"
)

type webhookDTO struct {
	ID        string    `json:"id"`
	Name      string    `json:"name"`
	CreatedAt time.Time `json:"createdAt"`
	Path      string    `json:"path,omitempty"`     // contains the token; only in the create response
	Disabled  bool      `json:"disabled,omitempty"` // its creator left the group; it rejects posts
}

func toWebhook(h store.Webhook) webhookDTO {
	return webhookDTO{ID: h.ID.Hex(), Name: h.Name, CreatedAt: h.CreatedAt, Disabled: h.Disabled}
}

func (s *Server) listWebhooks(w http.ResponseWriter, r *http.Request, uid bson.ObjectID) {
	c, ok := s.groupFor(w, r, uid, true)
	if !ok {
		return
	}
	hooks, err := s.store.Webhooks(r.Context(), c.ID)
	if err != nil {
		s.internal(w, err)
		return
	}
	out := make([]webhookDTO, 0, len(hooks))
	for _, h := range hooks {
		out = append(out, toWebhook(h))
	}
	writeJSON(w, http.StatusOK, out)
}

func (s *Server) createWebhook(w http.ResponseWriter, r *http.Request, uid bson.ObjectID) {
	var in struct {
		Name string `json:"name"`
	}
	if !readJSON(w, r, &in) {
		return
	}
	name := strings.TrimSpace(in.Name)
	if name == "" || utf8.RuneCountInString(name) > maxHookName {
		writeError(w, http.StatusBadRequest, fmt.Sprintf("webhook name must be 1-%d characters", maxHookName))
		return
	}
	c, ok := s.groupFor(w, r, uid, true)
	if !ok {
		return
	}
	h, token, err := s.store.CreateWebhook(r.Context(), c.ID, uid, name)
	if errors.Is(err, store.ErrTooManyWebhooks) {
		writeError(w, http.StatusConflict, fmt.Sprintf("a group can have at most %d webhooks", store.MaxWebhooks))
		return
	}
	if err != nil {
		s.internal(w, err)
		return
	}
	dto := toWebhook(*h)
	dto.Path = hookPath + token
	writeJSON(w, http.StatusCreated, dto)
}

func (s *Server) deleteWebhook(w http.ResponseWriter, r *http.Request, uid bson.ObjectID) {
	id, err := bson.ObjectIDFromHex(r.PathValue("hookId"))
	if err != nil {
		writeError(w, http.StatusBadRequest, "invalid webhook id")
		return
	}
	c, ok := s.groupFor(w, r, uid, true)
	if !ok {
		return
	}
	if err := s.store.DeleteWebhook(r.Context(), c.ID, id); errors.Is(err, store.ErrNotFound) {
		writeError(w, http.StatusNotFound, "webhook not found")
		return
	} else if err != nil {
		s.internal(w, err)
		return
	}
	w.WriteHeader(http.StatusNoContent)
}

// receiveWebhook posts the request body into the webhook's group. The token in the URL is the only credential.
func (s *Server) receiveWebhook(w http.ResponseWriter, r *http.Request) {
	// Read the body first, so a stalled request can't outlive the webhook's deletion.
	body, err := io.ReadAll(http.MaxBytesReader(w, r.Body, maxHookBody))
	if tooBig := new(http.MaxBytesError); errors.As(err, &tooBig) {
		// Plain text is cut to the message limit anyway, but half a JSON object is useless.
		if bytes.HasPrefix(bytes.TrimSpace(body), []byte("{")) {
			writeError(w, http.StatusRequestEntityTooLarge, "JSON body must be at most 64 KB")
			return
		}
	} else if err != nil {
		writeError(w, http.StatusBadRequest, "could not read body")
		return
	}
	h, err := s.store.WebhookByToken(r.Context(), r.PathValue("token"))
	if errors.Is(err, store.ErrNotFound) {
		writeError(w, http.StatusNotFound, "unknown webhook")
		return
	}
	if err != nil {
		s.internal(w, err)
		return
	}
	if !s.hookByID.take(h.ID.Hex()) {
		w.Header().Set("Retry-After", "60")
		writeError(w, http.StatusTooManyRequests, fmt.Sprintf("at most %d messages per minute", hooksPerMinute))
		return
	}
	text, err := hookText(body)
	if err != nil {
		writeError(w, http.StatusBadRequest, err.Error())
		return
	}
	c, err := s.store.ConversationByID(r.Context(), h.ConversationID)
	if errors.Is(err, store.ErrNotFound) || (err == nil && len(c.Participants) == 0) {
		writeError(w, http.StatusNotFound, "unknown webhook")
		return
	}
	if err != nil {
		s.internal(w, err)
		return
	}
	m := &store.Message{ConversationID: c.ID, SenderID: h.ID, BotName: h.Name, Text: text}
	if _, err := s.store.InsertMessage(r.Context(), m); err != nil {
		slog.Error("insert webhook message", "err", err)
		writeError(w, http.StatusInternalServerError, "could not save message")
		return
	}
	s.hub.Send(messageEvent{Type: "message.new", Message: toMessage(*m)}, participantIDs(c)...)
	w.WriteHeader(http.StatusNoContent)
}

// hookText extracts the message from a webhook body: {"text": …} (Slack), {"content": …} (Discord),
// or anything that isn't a JSON object as plain text. Long text such as a build log is cut, not rejected.
func hookText(body []byte) (string, error) {
	text := string(body)
	var obj map[string]json.RawMessage
	if json.Unmarshal(body, &obj) == nil && obj != nil {
		text = ""
		for _, k := range []string{"text", "content"} {
			if json.Unmarshal(obj[k], &text) == nil && text != "" {
				break
			}
		}
		if text == "" {
			return "", errors.New(`JSON body needs a "text" string`)
		}
	}
	text = strings.TrimSpace(strings.ToValidUTF8(text, "\uFFFD"))
	if text == "" {
		return "", errors.New("message is empty")
	}
	if r := []rune(text); len(r) > maxMessageLen {
		text = string(r[:maxMessageLen-utf8.RuneCountInString(hookTruncateEnd)]) + hookTruncateEnd
	}
	return text, nil
}
