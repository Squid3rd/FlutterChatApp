package api

import (
	"encoding/json"
	"errors"
	"fmt"
	"io"
	"log/slog"
	"net/http"
	"slices"
	"strings"
	"time"
	"unicode/utf8"

	"go.mongodb.org/mongo-driver/v2/bson"

	"github.com/flutterchatapp/backend/internal/store"
)

const (
	maxGroupName = 40
	// maxInviteHours caps an invite's optional lifetime (30 days).
	maxInviteHours = 30 * 24
)

// respondGroup writes c as seen by uid.
func (s *Server) respondGroup(w http.ResponseWriter, r *http.Request, status int, c *store.Conversation, uid bson.ObjectID) {
	users, err := s.store.UsersByIDs(r.Context(), relatedUsers(c))
	if err != nil {
		s.internal(w, err)
		return
	}
	dto, err := s.conversationDTO(r.Context(), c, uid, users)
	if err != nil {
		s.internal(w, err)
		return
	}
	writeJSON(w, status, dto)
}

// notifyGroupChanged tells members to refetch; the payload differs per viewer, so it isn't included.
func (s *Server) notifyGroupChanged(c *store.Conversation) {
	s.hub.Send(conversationEvent{Type: "conversation.updated", ConversationID: c.ID.Hex()}, participantIDs(c)...)
}

func (s *Server) createGroup(w http.ResponseWriter, r *http.Request, uid bson.ObjectID) {
	var in struct {
		Name    string   `json:"name"`
		UserIDs []string `json:"userIds"`
	}
	if !readJSON(w, r, &in) {
		return
	}
	name := strings.TrimSpace(in.Name)
	if name == "" || utf8.RuneCountInString(name) > maxGroupName {
		writeError(w, http.StatusBadRequest, fmt.Sprintf("group name must be 1-%d characters", maxGroupName))
		return
	}
	members := []bson.ObjectID{}
	for _, h := range in.UserIDs {
		id, err := bson.ObjectIDFromHex(h)
		if err != nil {
			writeError(w, http.StatusBadRequest, "invalid userIds")
			return
		}
		if id != uid && !slices.Contains(members, id) {
			members = append(members, id)
		}
		if len(members) >= store.MaxGroupMembers {
			writeError(w, http.StatusBadRequest, fmt.Sprintf("a group can have at most %d members", store.MaxGroupMembers))
			return
		}
	}
	found, err := s.store.UsersByIDs(r.Context(), members)
	if err != nil {
		s.internal(w, err)
		return
	}
	if len(found) != len(members) {
		writeError(w, http.StatusBadRequest, "some users were not found")
		return
	}
	c, err := s.store.CreateGroup(r.Context(), uid, name, members)
	if err != nil {
		s.internal(w, err)
		return
	}
	s.notifyGroupChanged(c)
	s.respondGroup(w, r, http.StatusCreated, c, uid)
}

// Invite codes travel in the body, not the URL, so they never reach the request log.
type inviteBody struct {
	Code string `json:"code"`
}

func (s *Server) previewInvite(w http.ResponseWriter, r *http.Request, uid bson.ObjectID) {
	var in inviteBody
	if !readJSON(w, r, &in) {
		return
	}
	c, err := s.store.GroupByInvite(r.Context(), strings.TrimSpace(in.Code))
	if s.inviteFailed(w, err) {
		return
	}
	writeJSON(w, http.StatusOK, map[string]any{
		"name": c.Name, "members": len(c.Participants), "joined": c.HasParticipant(uid),
	})
}

func (s *Server) joinInvite(w http.ResponseWriter, r *http.Request, uid bson.ObjectID) {
	var in inviteBody
	if !readJSON(w, r, &in) {
		return
	}
	c, joined, err := s.store.JoinGroup(r.Context(), strings.TrimSpace(in.Code), uid)
	if s.inviteFailed(w, err) {
		return
	}
	if joined {
		s.notifyGroupChanged(c)
	}
	s.respondGroup(w, r, http.StatusOK, c, uid)
}

func (s *Server) inviteFailed(w http.ResponseWriter, err error) bool {
	switch {
	case err == nil:
		return false
	case errors.Is(err, store.ErrNotFound):
		writeError(w, http.StatusNotFound, "invite is invalid or was reset")
	case errors.Is(err, store.ErrGroupFull):
		writeError(w, http.StatusConflict, "this group is full")
	default:
		s.internal(w, err)
	}
	return true
}

// groupFor is conversationFor limited to groups, optionally to the group's owner.
func (s *Server) groupFor(w http.ResponseWriter, r *http.Request, uid bson.ObjectID, ownerOnly bool) (*store.Conversation, bool) {
	c, ok := s.conversationFor(w, r, uid)
	if !ok {
		return nil, false
	}
	if !c.Group {
		writeError(w, http.StatusBadRequest, "not a group")
		return nil, false
	}
	if ownerOnly && c.OwnerID != uid {
		writeError(w, http.StatusForbidden, "only the group owner can do this")
		return nil, false
	}
	return c, true
}

// resetInvite issues a new invite code. An optional {"expiresInHours": n} makes it expire; without it
// (or with 0) the code lasts until the next reset, leave or kick.
func (s *Server) resetInvite(w http.ResponseWriter, r *http.Request, uid bson.ObjectID) {
	var in struct {
		ExpiresInHours int `json:"expiresInHours"`
	}
	if !readOptionalJSON(w, r, &in) {
		return
	}
	if in.ExpiresInHours < 0 || in.ExpiresInHours > maxInviteHours {
		writeError(w, http.StatusBadRequest, fmt.Sprintf("expiresInHours must be 0-%d", maxInviteHours))
		return
	}
	c, ok := s.groupFor(w, r, uid, true)
	if !ok {
		return
	}
	var expiresAt *time.Time
	if in.ExpiresInHours > 0 {
		t := time.Now().UTC().Add(time.Duration(in.ExpiresInHours) * time.Hour)
		expiresAt = &t
	}
	out, err := s.store.ResetInvite(r.Context(), c.ID, uid, expiresAt)
	if errors.Is(err, store.ErrNotFound) {
		writeError(w, http.StatusConflict, "group changed meanwhile, try again")
		return
	}
	if err != nil {
		s.internal(w, err)
		return
	}
	s.notifyGroupChanged(out)
	s.respondGroup(w, r, http.StatusOK, out, uid)
}

// removeMember handles both leaving (userId is the caller) and kicking (owner only).
func (s *Server) removeMember(w http.ResponseWriter, r *http.Request, uid bson.ObjectID) {
	target, err := bson.ObjectIDFromHex(r.PathValue("userId"))
	if err != nil {
		writeError(w, http.StatusBadRequest, "invalid userId")
		return
	}
	c, ok := s.groupFor(w, r, uid, target != uid)
	if !ok {
		return
	}
	out, err := s.store.RemoveMember(r.Context(), c.ID, uid, target)
	if errors.Is(err, store.ErrNotFound) {
		writeError(w, http.StatusNotFound, "member not found")
		return
	}
	if err != nil {
		s.internal(w, err)
		return
	}
	// The member is already out, so a failure here must not turn the leave into an error; it is logged
	// because the webhook would keep working until the owner deletes it.
	if err := s.store.DisableWebhooksBy(r.Context(), c.ID, target); err != nil {
		slog.Error("disable webhooks of departed member", "conversation", c.ID.Hex(), "err", err)
	}
	s.hub.Send(conversationEvent{Type: "conversation.removed", ConversationID: c.ID.Hex()}, target.Hex())
	s.notifyGroupChanged(out)
	w.WriteHeader(http.StatusNoContent)
}

// readOptionalJSON is readJSON for bodies that may be missing entirely.
func readOptionalJSON(w http.ResponseWriter, r *http.Request, v any) bool {
	r.Body = http.MaxBytesReader(w, r.Body, 64<<10)
	if err := json.NewDecoder(r.Body).Decode(v); err != nil && !errors.Is(err, io.EOF) {
		writeError(w, http.StatusBadRequest, "invalid JSON body")
		return false
	}
	return true
}
