package store

import (
	"context"
	"crypto/rand"
	"crypto/sha256"
	"encoding/hex"
	"errors"
	"time"

	"go.mongodb.org/mongo-driver/v2/bson"
	"go.mongodb.org/mongo-driver/v2/mongo"
	"go.mongodb.org/mongo-driver/v2/mongo/options"
)

// MaxWebhooks is the most webhooks one group can have.
const MaxWebhooks = 10

var ErrTooManyWebhooks = errors.New("too many webhooks")

// Webhook lets anything that can make an HTTP request post into a group.
// Only a hash of the token is stored, so a database leak doesn't hand out working URLs.
type Webhook struct {
	ID             bson.ObjectID `bson:"_id,omitempty"`
	ConversationID bson.ObjectID `bson:"conversationId"`
	Name           string        `bson:"name"`
	TokenHash      string        `bson:"tokenHash"`
	CreatedBy      bson.ObjectID `bson:"createdBy"`
	CreatedAt      time.Time     `bson:"createdAt"`
	Disabled       bool          `bson:"disabled,omitempty"` // its creator left the group
}

func hashToken(token string) string {
	h := sha256.Sum256([]byte(token))
	return hex.EncodeToString(h[:])
}

// CreateWebhook returns the webhook and its token, which can't be recovered later.
func (s *Store) CreateWebhook(ctx context.Context, convID, by bson.ObjectID, name string) (*Webhook, string, error) {
	n, err := s.hooks.CountDocuments(ctx, bson.M{"conversationId": convID})
	if err != nil {
		return nil, "", err
	}
	if n >= MaxWebhooks {
		return nil, "", ErrTooManyWebhooks
	}
	token := rand.Text()
	h := &Webhook{
		ID: bson.NewObjectID(), ConversationID: convID, Name: name,
		TokenHash: hashToken(token), CreatedBy: by, CreatedAt: time.Now().UTC(),
	}
	_, err = s.hooks.InsertOne(ctx, h)
	return h, token, err
}

func (s *Store) Webhooks(ctx context.Context, convID bson.ObjectID) ([]Webhook, error) {
	cur, err := s.hooks.Find(ctx, bson.M{"conversationId": convID}, options.Find().SetSort(bson.D{{Key: "_id", Value: 1}}))
	if err != nil {
		return nil, err
	}
	hooks := []Webhook{}
	return hooks, cur.All(ctx, &hooks)
}

// WebhookByToken finds an enabled webhook; a disabled one is reported as ErrNotFound.
func (s *Store) WebhookByToken(ctx context.Context, token string) (*Webhook, error) {
	var h Webhook
	err := s.hooks.FindOne(ctx, bson.M{"tokenHash": hashToken(token), "disabled": bson.M{"$ne": true}}).Decode(&h)
	if errors.Is(err, mongo.ErrNoDocuments) {
		return nil, ErrNotFound
	}
	return &h, err
}

func (s *Store) DeleteWebhook(ctx context.Context, convID, id bson.ObjectID) error {
	res, err := s.hooks.DeleteOne(ctx, bson.M{"_id": id, "conversationId": convID})
	if err == nil && res.DeletedCount == 0 {
		return ErrNotFound
	}
	return err
}

// DisableWebhooksBy turns off the webhooks creator made in a group. Called when they leave: they still
// know the URLs, and nothing else would stop them posting into a group they are no longer in.
func (s *Store) DisableWebhooksBy(ctx context.Context, convID, creator bson.ObjectID) error {
	_, err := s.hooks.UpdateMany(ctx,
		bson.M{"conversationId": convID, "createdBy": creator},
		bson.M{"$set": bson.M{"disabled": true}})
	return err
}
