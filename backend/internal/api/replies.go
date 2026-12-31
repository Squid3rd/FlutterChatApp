package api

import (
	"context"
	"errors"
	"log/slog"

	"go.mongodb.org/mongo-driver/v2/bson"

	"github.com/flutterchatapp/backend/internal/store"
)

// maxQuoteLen is how much of the original a reply carries; the app shows one line of it.
const maxQuoteLen = 200

var errReplyNotFound = errors.New("the message you replied to was not found")

// replyTarget checks that id names a message in c. A deleted one is fine: it may have gone while the
// reply was being written.
func (s *Server) replyTarget(ctx context.Context, c *store.Conversation, id string) (*bson.ObjectID, error) {
	if id == "" {
		return nil, nil
	}
	oid, err := bson.ObjectIDFromHex(id)
	if err != nil {
		return nil, errReplyNotFound
	}
	found, err := s.store.MessagesByIDs(ctx, c.ID, []bson.ObjectID{oid})
	if err != nil {
		slog.Error("load reply target", "err", err)
		return nil, errors.New("could not save message")
	}
	if _, ok := found[oid]; !ok {
		return nil, errReplyNotFound
	}
	return &oid, nil
}

// messageDTOs renders messages of one conversation, with the current text of what they reply to.
func (s *Server) messageDTOs(ctx context.Context, convID bson.ObjectID, msgs ...store.Message) ([]messageDTO, error) {
	var ids []bson.ObjectID
	for _, m := range msgs {
		if m.ReplyTo != nil && !m.Deleted {
			ids = append(ids, *m.ReplyTo)
		}
	}
	originals, err := s.store.MessagesByIDs(ctx, convID, ids)
	if err != nil {
		return nil, err
	}
	out := make([]messageDTO, 0, len(msgs))
	for _, m := range msgs {
		dto := toMessage(m)
		if m.ReplyTo != nil && !m.Deleted {
			if o, ok := originals[*m.ReplyTo]; ok {
				dto.ReplyTo = toQuote(o)
			}
		}
		out = append(out, dto)
	}
	return out, nil
}

// messageDTO renders one message that is already stored. If the quote can't be loaded it goes without.
func (s *Server) messageDTO(ctx context.Context, m store.Message) messageDTO {
	dtos, err := s.messageDTOs(ctx, m.ConversationID, m)
	if err != nil {
		slog.Warn("load quote", "err", err)
		return toMessage(m)
	}
	return dtos[0]
}

func toQuote(m store.Message) *quoteDTO {
	text := []rune(m.Text)
	if len(text) > maxQuoteLen {
		text = text[:maxQuoteLen]
	}
	return &quoteDTO{ID: m.ID.Hex(), SenderID: m.SenderID.Hex(), BotName: m.BotName, Text: string(text), Deleted: m.Deleted}
}
