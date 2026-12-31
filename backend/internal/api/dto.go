package api

import (
	"time"

	"github.com/flutterchatapp/backend/internal/store"
)

type userDTO struct {
	ID       string    `json:"id"`
	Name     string    `json:"name"`
	Email    string    `json:"email,omitempty"` // only ever set for the account owner
	Bio      string    `json:"bio"`
	Online   bool      `json:"online"`
	LastSeen time.Time `json:"lastSeen"`
}

type messageDTO struct {
	ID             string        `json:"id"`
	ConversationID string        `json:"conversationId"`
	SenderID       string        `json:"senderId"`
	BotName        string        `json:"botName,omitempty"` // sent by a webhook
	Text           string        `json:"text"`
	CreatedAt      time.Time     `json:"createdAt"`
	Reactions      []reactionDTO `json:"reactions,omitempty"`
	Edits          []editDTO     `json:"edits,omitempty"`
	EditedAt       *time.Time    `json:"editedAt,omitempty"`
	Deleted        bool          `json:"deleted,omitempty"`
	ClientID       string        `json:"clientId,omitempty"` // lets the sender's app match it to an unconfirmed send
	ReplyTo        *quoteDTO     `json:"replyTo,omitempty"`
}

// quoteDTO is the message a reply answers, as it is now. Text is cut to maxQuoteLen and empty once deleted.
type quoteDTO struct {
	ID       string `json:"id"`
	SenderID string `json:"senderId"`
	BotName  string `json:"botName,omitempty"`
	Text     string `json:"text"`
	Deleted  bool   `json:"deleted,omitempty"`
}

type conversationDTO struct {
	ID           string      `json:"id"`
	Peer         *userDTO    `json:"peer,omitempty"` // 1:1 only
	LastMessage  *messageDTO `json:"lastMessage"`
	Unread       int64       `json:"unread"`
	PeerLastRead *time.Time  `json:"peerLastRead"`
	UpdatedAt    time.Time   `json:"updatedAt"`

	// Groups only.
	Group           bool       `json:"group,omitempty"`
	Name            string     `json:"name,omitempty"`
	OwnerID         string     `json:"ownerId,omitempty"`
	InviteCode      string     `json:"inviteCode,omitempty"`
	InviteExpiresAt *time.Time `json:"inviteExpiresAt,omitempty"` // unset: the code never expires
	Members         []userDTO  `json:"members,omitempty"`
	Former          []userDTO  `json:"former,omitempty"`
}

type authResponse struct {
	Token string  `json:"token"`
	User  userDTO `json:"user"`
}

type wsTicketResponse struct {
	Ticket    string `json:"ticket"`
	ExpiresIn int    `json:"expiresIn"` // seconds
}

// toUser is a user as other people see them: no email.
func (s *Server) toUser(u store.User) userDTO {
	return userDTO{
		ID:       u.ID.Hex(),
		Name:     u.Name,
		Bio:      u.Bio,
		Online:   s.hub.Online(u.ID.Hex()),
		LastSeen: u.LastSeen,
	}
}

// toSelf is the caller's own account, including private fields.
func (s *Server) toSelf(u store.User) userDTO {
	dto := s.toUser(u)
	dto.Email = u.Email
	return dto
}

type reactionDTO struct {
	Emoji   string   `json:"emoji"`
	UserIDs []string `json:"userIds"`
}

type editDTO struct {
	Text string    `json:"text"`
	At   time.Time `json:"at"`
}

// allowedReactions is both the allow-list and the display order.
var allowedReactions = []string{"👍", "🚀", "👀", "❤️", "😂", "LGTM"}

// toMessage renders m without what it replies to; see messageDTOs.
func toMessage(m store.Message) messageDTO {
	dto := messageDTO{
		ID:             m.ID.Hex(),
		ConversationID: m.ConversationID.Hex(),
		SenderID:       m.SenderID.Hex(),
		BotName:        m.BotName,
		Text:           m.Text,
		CreatedAt:      m.CreatedAt,
		EditedAt:       m.EditedAt,
		Deleted:        m.Deleted,
		ClientID:       m.ClientID,
	}
	for _, e := range allowedReactions {
		if ids := m.Reactions[e]; len(ids) > 0 {
			r := reactionDTO{Emoji: e}
			for _, id := range ids {
				r.UserIDs = append(r.UserIDs, id.Hex())
			}
			dto.Reactions = append(dto.Reactions, r)
		}
	}
	for _, e := range store.TrimEdits(m.Edits) { // messages edited before the limits may hold more
		dto.Edits = append(dto.Edits, editDTO(e))
	}
	return dto
}

// ---------- websocket frames ----------

// clientFrame is anything the app sends over the socket.
type clientFrame struct {
	Type           string `json:"type"` // message.send | typing | read
	ConversationID string `json:"conversationId"`
	Text           string `json:"text,omitempty"`
	ClientID       string `json:"clientId,omitempty"`
	ReplyTo        string `json:"replyTo,omitempty"`
}

type messageEvent struct {
	Type     string     `json:"type"` // message.new
	Message  messageDTO `json:"message"`
	ClientID string     `json:"clientId,omitempty"`
}

type typingEvent struct {
	Type           string `json:"type"` // typing
	ConversationID string `json:"conversationId"`
	UserID         string `json:"userId"`
}

type readEvent struct {
	Type           string    `json:"type"` // read
	ConversationID string    `json:"conversationId"`
	UserID         string    `json:"userId"`
	At             time.Time `json:"at"`
}

type presenceEvent struct {
	Type     string    `json:"type"` // presence
	UserID   string    `json:"userId"`
	Online   bool      `json:"online"`
	LastSeen time.Time `json:"lastSeen"`
}

type messageUpdatedEvent struct {
	Type    string     `json:"type"` // message.updated (reaction, edit or delete)
	Message messageDTO `json:"message"`
}

type userUpdatedEvent struct {
	Type string  `json:"type"` // user.updated
	User userDTO `json:"user"`
}

type conversationEvent struct {
	Type           string `json:"type"` // conversation.updated (refetch) | conversation.removed (you're out)
	ConversationID string `json:"conversationId"`
}

// errorEvent reports a problem with a frame the socket sent. Code, RetryAfter and ClientID are
// additive: older clients only read Error.
type errorEvent struct {
	Type       string `json:"type"` // error
	Error      string `json:"error"`
	Code       string `json:"code,omitempty"`       // rate_limited
	RetryAfter int    `json:"retryAfter,omitempty"` // seconds, with rate_limited
	ClientID   string `json:"clientId,omitempty"`   // the rejected message.send, so the client can mark it failed
}
