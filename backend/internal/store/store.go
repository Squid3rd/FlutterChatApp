// Package store wraps all MongoDB access for the chat backend.
package store

import (
	"context"
	"encoding/binary"
	"errors"
	"log/slog"
	"regexp"
	"slices"
	"strings"
	"time"
	"unicode/utf8"

	"go.mongodb.org/mongo-driver/v2/bson"
	"go.mongodb.org/mongo-driver/v2/mongo"
	"go.mongodb.org/mongo-driver/v2/mongo/options"
)

var (
	ErrNotFound   = errors.New("not found")
	ErrEmailTaken = errors.New("email already registered")
	ErrForbidden  = errors.New("forbidden")
	ErrConflict   = errors.New("conflict")
)

type User struct {
	ID           bson.ObjectID `bson:"_id,omitempty"`
	Name         string        `bson:"name"`
	Email        string        `bson:"email"`
	PasswordHash string        `bson:"passwordHash"`
	Bio          string        `bson:"bio,omitempty"`
	CreatedAt    time.Time     `bson:"createdAt"`
	LastSeen     time.Time     `bson:"lastSeen"`
	// TokenVersion is the tv claim a token needs to be valid. Bumping it revokes every token issued
	// before. Accounts created before revocation have no field, which decodes as 0.
	TokenVersion int `bson:"tokenVersion"`
}

type Message struct {
	ID             bson.ObjectID `bson:"_id,omitempty"`
	ConversationID bson.ObjectID `bson:"conversationId"`
	SenderID       bson.ObjectID `bson:"senderId"`
	BotName        string        `bson:"botName,omitempty"` // set when a webhook sent it; SenderID is then the webhook
	Text           string        `bson:"text"`
	CreatedAt      time.Time     `bson:"createdAt"`
	// ClientID is the sender's own id for this message. Unique per sender and conversation, so a resend
	// after a lost confirmation finds the stored message instead of adding a copy.
	ClientID string `bson:"clientId,omitempty"`
	// ReplyTo is the message this one answers. Only its id is kept, so a quote never outlives an edit or delete.
	ReplyTo *bson.ObjectID `bson:"replyTo,omitempty"`

	// Reactions maps an emoji (from an allow-list) to the users who reacted with it.
	Reactions map[string][]bson.ObjectID `bson:"reactions,omitempty"`
	Edits     []Edit                     `bson:"edits,omitempty"` // previous versions, oldest first
	EditedAt  *time.Time                 `bson:"editedAt,omitempty"`
	Deleted   bool                       `bson:"deleted,omitempty"`
}

// Edit is a previous version of a message's text.
type Edit struct {
	Text string    `bson:"text"`
	At   time.Time `bson:"at"`
}

type Conversation struct {
	ID           bson.ObjectID   `bson:"_id,omitempty"`
	Key          string          `bson:"key"` // sorted participant ids, unique per pair
	Participants []bson.ObjectID `bson:"participants"`
	LastMessage  *Message        `bson:"lastMessage,omitempty"`
	// LastRead maps participant hex id -> time they last read the conversation.
	LastRead  map[string]time.Time `bson:"lastRead"`
	CreatedAt time.Time            `bson:"createdAt"`
	UpdatedAt time.Time            `bson:"updatedAt"`

	// Groups only.
	Group           bool            `bson:"group,omitempty"`
	Name            string          `bson:"name,omitempty"`
	OwnerID         bson.ObjectID   `bson:"ownerId,omitempty"`
	InviteCode      string          `bson:"inviteCode,omitempty"`
	InviteExpiresAt *time.Time      `bson:"inviteExpiresAt,omitempty"` // unset: never expires
	Former          []bson.ObjectID `bson:"former,omitempty"`          // left or removed; needed to name old messages
}

// Peer returns the participant that is not uid. Only meaningful for 1:1 conversations.
func (c *Conversation) Peer(uid bson.ObjectID) bson.ObjectID {
	for _, p := range c.Participants {
		if p != uid {
			return p
		}
	}
	return uid
}

func (c *Conversation) HasParticipant(uid bson.ObjectID) bool {
	return slices.Contains(c.Participants, uid)
}

// opTimeout bounds every DB call whose context has no deadline of its own (e.g. a socket's read loop),
// so a slow Mongo makes requests fail instead of piling up goroutines and pool connections.
const opTimeout = 5 * time.Second

// indexTimeout is for startup only: building a new index on a big collection takes longer than opTimeout.
const indexTimeout = 2 * time.Minute

type Store struct {
	client *mongo.Client
	users  *mongo.Collection
	convs  *mongo.Collection
	msgs   *mongo.Collection
	hooks  *mongo.Collection
}

func New(ctx context.Context, uri, dbName string) (*Store, error) {
	client, err := mongo.Connect(options.Client().ApplyURI(uri).SetTimeout(opTimeout))
	if err != nil {
		return nil, err
	}
	pingCtx, cancel := context.WithTimeout(ctx, 10*time.Second)
	defer cancel()
	if err := client.Ping(pingCtx, nil); err != nil {
		return nil, err
	}
	db := client.Database(dbName)
	s := &Store{
		client: client,
		users:  db.Collection("users"),
		convs:  db.Collection("conversations"),
		msgs:   db.Collection("messages"),
		hooks:  db.Collection("webhooks"),
	}
	idxCtx, cancelIdx := context.WithTimeout(ctx, indexTimeout)
	defer cancelIdx()
	return s, s.ensureIndexes(idxCtx)
}

func (s *Store) Close(ctx context.Context) error { return s.client.Disconnect(ctx) }

func (s *Store) ensureIndexes(ctx context.Context) error {
	if _, err := s.users.Indexes().CreateMany(ctx, []mongo.IndexModel{
		{Keys: bson.D{{Key: "email", Value: 1}}, Options: options.Index().SetUnique(true)},
		// SearchUsers sorts by name and stops at its limit; with this index it walks index keys in order
		// instead of scanning and sorting the whole collection.
		{Keys: bson.D{{Key: "name", Value: 1}}},
	}); err != nil {
		return err
	}
	if _, err := s.convs.Indexes().CreateMany(ctx, []mongo.IndexModel{
		{Keys: bson.D{{Key: "key", Value: 1}}, Options: options.Index().SetUnique(true)},
		{Keys: bson.D{{Key: "participants", Value: 1}, {Key: "updatedAt", Value: -1}}},
		{Keys: bson.D{{Key: "inviteCode", Value: 1}}, Options: options.Index().SetUnique(true).
			SetPartialFilterExpression(bson.M{"inviteCode": bson.M{"$exists": true}})},
	}); err != nil {
		return err
	}
	if _, err := s.hooks.Indexes().CreateMany(ctx, []mongo.IndexModel{
		{Keys: bson.D{{Key: "tokenHash", Value: 1}}, Options: options.Index().SetUnique(true)},
		{Keys: bson.D{{Key: "conversationId", Value: 1}}},
	}); err != nil {
		return err
	}
	_, err := s.msgs.Indexes().CreateMany(ctx, []mongo.IndexModel{
		{Keys: bson.D{{Key: "conversationId", Value: 1}, {Key: "_id", Value: -1}}},
		// Partial: webhook messages and those stored before resend detection have no clientId.
		{Keys: bson.D{{Key: "conversationId", Value: 1}, {Key: "senderId", Value: 1}, {Key: "clientId", Value: 1}},
			Options: options.Index().SetUnique(true).
				SetPartialFilterExpression(bson.M{"clientId": bson.M{"$exists": true}})},
	})
	return err
}

// ---------- users ----------

func (s *Store) CreateUser(ctx context.Context, u *User) error {
	now := time.Now().UTC()
	u.CreatedAt, u.LastSeen = now, now
	res, err := s.users.InsertOne(ctx, u)
	if mongo.IsDuplicateKeyError(err) {
		return ErrEmailTaken
	}
	if err != nil {
		return err
	}
	u.ID = res.InsertedID.(bson.ObjectID)
	return nil
}

func (s *Store) findUser(ctx context.Context, filter any) (*User, error) {
	var u User
	err := s.users.FindOne(ctx, filter).Decode(&u)
	if errors.Is(err, mongo.ErrNoDocuments) {
		return nil, ErrNotFound
	}
	return &u, err
}

func (s *Store) UserByEmail(ctx context.Context, email string) (*User, error) {
	return s.findUser(ctx, bson.M{"email": email})
}

func (s *Store) UserByID(ctx context.Context, id bson.ObjectID) (*User, error) {
	return s.findUser(ctx, bson.M{"_id": id})
}

func (s *Store) UsersByIDs(ctx context.Context, ids []bson.ObjectID) (map[bson.ObjectID]User, error) {
	out := make(map[bson.ObjectID]User, len(ids))
	if len(ids) == 0 {
		return out, nil
	}
	cur, err := s.users.Find(ctx, bson.M{"_id": bson.M{"$in": ids}})
	if err != nil {
		return nil, err
	}
	var users []User
	if err := cur.All(ctx, &users); err != nil {
		return nil, err
	}
	for _, u := range users {
		out[u.ID] = u
	}
	return out, nil
}

// SearchUsers finds users by part of their name or by their exact email, excluding one id.
// Partial email matches would let anyone discover addresses piece by piece.
func (s *Store) SearchUsers(ctx context.Context, q string, exclude bson.ObjectID, limit int64) ([]User, error) {
	filter := bson.M{
		"_id": bson.M{"$ne": exclude},
		"$or": bson.A{
			bson.M{"name": bson.Regex{Pattern: regexp.QuoteMeta(q), Options: "i"}},
			bson.M{"email": strings.ToLower(q)},
		},
	}
	cur, err := s.users.Find(ctx, filter,
		options.Find().SetSort(bson.D{{Key: "name", Value: 1}}).SetLimit(limit))
	if err != nil {
		return nil, err
	}
	users := []User{}
	return users, cur.All(ctx, &users)
}

// UpdateProfile sets name and bio and returns the updated user.
func (s *Store) UpdateProfile(ctx context.Context, id bson.ObjectID, name, bio string) (*User, error) {
	var u User
	err := s.users.FindOneAndUpdate(ctx, bson.M{"_id": id},
		bson.M{"$set": bson.M{"name": name, "bio": bio}},
		options.FindOneAndUpdate().SetReturnDocument(options.After),
	).Decode(&u)
	if errors.Is(err, mongo.ErrNoDocuments) {
		return nil, ErrNotFound
	}
	return &u, err
}

// UpdatePassword stores the new hash and bumps the token version in one write, so no old token
// outlives the old password. It returns the new version.
func (s *Store) UpdatePassword(ctx context.Context, id bson.ObjectID, hash string) (int, error) {
	return s.updateTokenVersion(ctx, id, bson.M{
		"$set": bson.M{"passwordHash": hash},
		"$inc": bson.M{"tokenVersion": 1},
	})
}

// BumpTokenVersion revokes every token issued to the user so far and returns the new version.
func (s *Store) BumpTokenVersion(ctx context.Context, id bson.ObjectID) (int, error) {
	return s.updateTokenVersion(ctx, id, bson.M{"$inc": bson.M{"tokenVersion": 1}})
}

// TokenVersion reads only the version, for the per-request token check.
func (s *Store) TokenVersion(ctx context.Context, id bson.ObjectID) (int, error) {
	var u User
	err := s.users.FindOne(ctx, bson.M{"_id": id}, options.FindOne().SetProjection(tokenVersionOnly)).Decode(&u)
	if errors.Is(err, mongo.ErrNoDocuments) {
		return 0, ErrNotFound
	}
	return u.TokenVersion, err
}

var tokenVersionOnly = bson.M{"tokenVersion": 1}

func (s *Store) updateTokenVersion(ctx context.Context, id bson.ObjectID, update bson.M) (int, error) {
	var u User
	err := s.users.FindOneAndUpdate(ctx, bson.M{"_id": id}, update,
		options.FindOneAndUpdate().SetReturnDocument(options.After).SetProjection(tokenVersionOnly)).Decode(&u)
	if errors.Is(err, mongo.ErrNoDocuments) {
		return 0, ErrNotFound
	}
	return u.TokenVersion, err
}

func (s *Store) TouchLastSeen(ctx context.Context, id bson.ObjectID, at time.Time) error {
	_, err := s.users.UpdateByID(ctx, id, bson.M{"$set": bson.M{"lastSeen": at}})
	return err
}

// ---------- conversations ----------

func pairKey(a, b bson.ObjectID) string {
	ids := []string{a.Hex(), b.Hex()}
	slices.Sort(ids)
	return ids[0] + ":" + ids[1]
}

// GetOrCreateDirect returns the 1:1 conversation between a and b, creating it if needed.
func (s *Store) GetOrCreateDirect(ctx context.Context, a, b bson.ObjectID) (*Conversation, error) {
	now := time.Now().UTC()
	var c Conversation
	err := s.convs.FindOneAndUpdate(ctx,
		bson.M{"key": pairKey(a, b)},
		bson.M{"$setOnInsert": bson.M{
			"participants": bson.A{a, b},
			"lastRead":     bson.M{},
			"createdAt":    now,
			"updatedAt":    now,
		}},
		options.FindOneAndUpdate().SetUpsert(true).SetReturnDocument(options.After),
	).Decode(&c)
	return &c, err
}

func (s *Store) ConversationByID(ctx context.Context, id bson.ObjectID) (*Conversation, error) {
	var c Conversation
	err := s.convs.FindOne(ctx, bson.M{"_id": id}).Decode(&c)
	if errors.Is(err, mongo.ErrNoDocuments) {
		return nil, ErrNotFound
	}
	return &c, err
}

// visibleTo matches uid's groups, and 1:1 chats once they have a message.
func visibleTo(uid bson.ObjectID) bson.M {
	return bson.M{"participants": uid, "$or": bson.A{
		bson.M{"group": true},
		bson.M{"lastMessage": bson.M{"$exists": true}},
	}}
}

// ConversationsFor lists the conversations visible to uid, newest first.
func (s *Store) ConversationsFor(ctx context.Context, uid bson.ObjectID) ([]Conversation, error) {
	cur, err := s.convs.Find(ctx,
		visibleTo(uid),
		options.Find().SetSort(bson.D{{Key: "updatedAt", Value: -1}}).SetLimit(200))
	if err != nil {
		return nil, err
	}
	convs := []Conversation{}
	return convs, cur.All(ctx, &convs)
}

func (s *Store) MarkRead(ctx context.Context, convID, uid bson.ObjectID, at time.Time) error {
	_, err := s.convs.UpdateByID(ctx, convID, bson.M{"$max": bson.M{"lastRead." + uid.Hex(): at}})
	return err
}

// UnreadCount counts (up to 100) messages from others that uid hasn't read in c.
func (s *Store) UnreadCount(ctx context.Context, c *Conversation, uid bson.ObjectID) (int64, error) {
	if c.LastMessage == nil || c.LastMessage.SenderID == uid {
		return 0, nil
	}
	filter := bson.M{"conversationId": c.ID, "senderId": bson.M{"$ne": uid}}
	if t, ok := c.LastRead[uid.Hex()]; ok {
		if !c.LastMessage.CreatedAt.After(t) {
			return 0, nil // read up to the latest message: most chats, and no query needed
		}
		// Message ids carry their creation second (InsertMessage), so the _id range lets the
		// {conversationId, _id} index skip read history; createdAt makes it exact within that second.
		filter["_id"] = bson.M{"$gte": firstIDAt(t)}
		filter["createdAt"] = bson.M{"$gt": t}
	}
	return s.msgs.CountDocuments(ctx, filter, options.Count().SetLimit(100))
}

// firstIDAt returns the smallest ObjectID created in t's second.
func firstIDAt(t time.Time) bson.ObjectID {
	var id bson.ObjectID
	binary.BigEndian.PutUint32(id[:4], uint32(t.Unix()))
	return id
}

// ---------- messages ----------

// InsertMessage stores m and updates the conversation preview + sender read marker. If the sender
// already stored a message with the same ClientID here, m becomes that one and resent is true.
func (s *Store) InsertMessage(ctx context.Context, m *Message) (resent bool, err error) {
	m.CreatedAt = time.Now().UTC()
	m.ID = bson.NewObjectIDFromTimestamp(m.CreatedAt)
	_, err = s.msgs.InsertOne(ctx, m)
	if mongo.IsDuplicateKeyError(err) && m.ClientID != "" {
		var stored Message
		err = s.msgs.FindOne(ctx, bson.M{
			"conversationId": m.ConversationID, "senderId": m.SenderID, "clientId": m.ClientID,
		}).Decode(&stored)
		if err == nil {
			*m = stored
		}
		return err == nil, err
	}
	if err != nil {
		return false, err
	}
	set := bson.M{"lastMessage": m, "updatedAt": m.CreatedAt}
	if m.BotName == "" {
		set["lastRead."+m.SenderID.Hex()] = m.CreatedAt
	}
	// The message is stored, so it counts as sent even if this fails or the sender disconnects now.
	if _, err := s.convs.UpdateByID(context.WithoutCancel(ctx), m.ConversationID, bson.M{"$set": set}); err != nil {
		slog.Error("update conversation preview", "conversation", m.ConversationID.Hex(), "err", err)
	}
	return false, nil
}

// Messages returns up to limit messages older than `before` (if set), oldest first.
func (s *Store) Messages(ctx context.Context, convID bson.ObjectID, before *bson.ObjectID, limit int64) ([]Message, error) {
	filter := bson.M{"conversationId": convID}
	if before != nil {
		filter["_id"] = bson.M{"$lt": *before}
	}
	cur, err := s.msgs.Find(ctx, filter,
		options.Find().SetSort(bson.D{{Key: "_id", Value: -1}}).SetLimit(limit))
	if err != nil {
		return nil, err
	}
	msgs := []Message{}
	if err := cur.All(ctx, &msgs); err != nil {
		return nil, err
	}
	slices.Reverse(msgs)
	return msgs, nil
}

func (s *Store) MessageByID(ctx context.Context, id bson.ObjectID) (*Message, error) {
	var m Message
	err := s.msgs.FindOne(ctx, bson.M{"_id": id}).Decode(&m)
	if errors.Is(err, mongo.ErrNoDocuments) {
		return nil, ErrNotFound
	}
	return &m, err
}

// MessagesByIDs returns those of the given messages that belong to the conversation.
func (s *Store) MessagesByIDs(ctx context.Context, convID bson.ObjectID, ids []bson.ObjectID) (map[bson.ObjectID]Message, error) {
	out := make(map[bson.ObjectID]Message, len(ids))
	if len(ids) == 0 {
		return out, nil
	}
	cur, err := s.msgs.Find(ctx, bson.M{"_id": bson.M{"$in": ids}, "conversationId": convID},
		options.Find().SetProjection(bson.M{"edits": 0, "reactions": 0}))
	if err != nil {
		return nil, err
	}
	var msgs []Message
	if err := cur.All(ctx, &msgs); err != nil {
		return nil, err
	}
	for _, m := range msgs {
		out[m.ID] = m
	}
	return out, nil
}

func (s *Store) updateMessage(ctx context.Context, filter, update any) (*Message, error) {
	var m Message
	err := s.msgs.FindOneAndUpdate(ctx, filter, update,
		options.FindOneAndUpdate().SetReturnDocument(options.After)).Decode(&m)
	if errors.Is(err, mongo.ErrNoDocuments) {
		return nil, ErrConflict
	}
	if err != nil {
		return nil, err
	}
	// Keep the conversation preview in sync when the changed message is the latest one. The preview has no
	// edit history: it is loaded with every chat list.
	preview := m
	preview.Edits = nil
	_, err = s.convs.UpdateOne(ctx,
		bson.M{"_id": m.ConversationID, "lastMessage._id": m.ID},
		bson.M{"$set": bson.M{"lastMessage": preview}})
	return &m, err
}

// ToggleReaction adds uid's reaction if absent, removes it if present.
func (s *Store) ToggleReaction(ctx context.Context, m *Message, uid bson.ObjectID, emoji string) (*Message, error) {
	field := "reactions." + emoji
	if slices.Contains(m.Reactions[emoji], uid) {
		out, err := s.updateMessage(ctx, bson.M{"_id": m.ID}, bson.M{"$pull": bson.M{field: uid}})
		if err != nil || len(out.Reactions[emoji]) > 0 {
			return out, err
		}
		// Drop the empty list so the emoji disappears from the message.
		// Only while it is still empty: someone may have added the same emoji meanwhile.
		cleaned, err := s.updateMessage(ctx,
			bson.M{"_id": m.ID, field: bson.M{"$size": 0}}, bson.M{"$unset": bson.M{field: ""}})
		if errors.Is(err, ErrConflict) {
			return s.MessageByID(ctx, m.ID)
		}
		return cleaned, err
	}
	return s.updateMessage(ctx, bson.M{"_id": m.ID}, bson.M{"$addToSet": bson.M{field: uid}})
}

// Limits on the edit history of one message. It travels with the message, so without them one user
// could make a chat heavy for everyone in it.
const (
	maxEdits     = 20
	maxEditRunes = 16000
)

// TrimEdits drops the oldest versions that don't fit the history limits.
func TrimEdits(edits []Edit) []Edit {
	runes := 0
	for i := len(edits) - 1; i >= 0; i-- {
		runes += utf8.RuneCountInString(edits[i].Text)
		if len(edits)-i > maxEdits || runes > maxEditRunes {
			return edits[i+1:]
		}
	}
	return edits
}

// EditMessage replaces the text and keeps the previous version in Edits.
// Filtering on the version that was read makes a concurrent edit fail with ErrConflict instead of losing history.
func (s *Store) EditMessage(ctx context.Context, m *Message, text string) (*Message, error) {
	now := time.Now().UTC()
	return s.updateMessage(ctx,
		bson.M{"_id": m.ID, "text": m.Text, "editedAt": m.EditedAt, "deleted": bson.M{"$ne": true}},
		bson.M{"$set": bson.M{
			"text": text, "editedAt": now,
			"edits": TrimEdits(append(slices.Clone(m.Edits), Edit{Text: m.Text, At: now})),
		}})
}

// DeleteMessage soft-deletes: the line stays (so the log keeps its shape) but content and history are wiped.
func (s *Store) DeleteMessage(ctx context.Context, m *Message) (*Message, error) {
	return s.updateMessage(ctx,
		bson.M{"_id": m.ID},
		bson.M{
			"$set":   bson.M{"deleted": true, "text": ""},
			"$unset": bson.M{"edits": "", "reactions": "", "editedAt": ""},
		})
}
