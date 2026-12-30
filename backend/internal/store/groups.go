package store

import (
	"context"
	"crypto/rand"
	"errors"
	"fmt"
	"time"

	"go.mongodb.org/mongo-driver/v2/bson"
	"go.mongodb.org/mongo-driver/v2/mongo"
	"go.mongodb.org/mongo-driver/v2/mongo/options"
)

// MaxGroupMembers bounds fan-out and the size of a conversation document.
const MaxGroupMembers = 50

var ErrGroupFull = errors.New("group is full")

// newInviteCode returns an unguessable code: anyone holding it can join and read the group.
func newInviteCode() string { return rand.Text() }

// inviteUsable matches the group whose invite is code, unless that invite has expired.
func inviteUsable(code string, now time.Time) bson.M {
	return bson.M{"inviteCode": code, "$or": bson.A{
		bson.M{"inviteExpiresAt": bson.M{"$exists": false}},
		bson.M{"inviteExpiresAt": bson.M{"$gt": now}},
	}}
}

func after() *options.FindOneAndUpdateOptionsBuilder {
	return options.FindOneAndUpdate().SetReturnDocument(options.After)
}

// CreateGroup creates a group owned by owner. members must not contain owner or duplicates.
func (s *Store) CreateGroup(ctx context.Context, owner bson.ObjectID, name string, members []bson.ObjectID) (*Conversation, error) {
	now := time.Now().UTC()
	id := bson.NewObjectID()
	c := &Conversation{
		ID:           id,
		Key:          "group:" + id.Hex(), // the unique key index is shared with 1:1 chats
		Participants: append([]bson.ObjectID{owner}, members...),
		LastRead:     map[string]time.Time{},
		CreatedAt:    now,
		UpdatedAt:    now,
		Group:        true,
		Name:         name,
		OwnerID:      owner,
		InviteCode:   newInviteCode(),
	}
	for _, p := range c.Participants {
		c.LastRead[p.Hex()] = now
	}
	_, err := s.convs.InsertOne(ctx, c)
	return c, err
}

// GroupByInvite finds the group for a usable invite code. A group everyone left can't be revived.
func (s *Store) GroupByInvite(ctx context.Context, code string) (*Conversation, error) {
	if code == "" {
		return nil, ErrNotFound
	}
	var c Conversation
	filter := inviteUsable(code, time.Now().UTC())
	filter["participants.0"] = bson.M{"$exists": true}
	err := s.convs.FindOne(ctx, filter).Decode(&c)
	if errors.Is(err, mongo.ErrNoDocuments) {
		return nil, ErrNotFound
	}
	return &c, err
}

// JoinGroup adds uid through an invite code. joined is false when uid was already a member.
func (s *Store) JoinGroup(ctx context.Context, code string, uid bson.ObjectID) (c *Conversation, joined bool, err error) {
	if code == "" {
		return nil, false, ErrNotFound
	}
	// Membership, capacity and the code are checked in the same atomic update as the join.
	now := time.Now().UTC()
	filter := inviteUsable(code, now)
	filter["participants"] = bson.M{"$ne": uid}
	filter["$and"] = bson.A{
		bson.M{"participants.0": bson.M{"$exists": true}},
		bson.M{fmt.Sprintf("participants.%d", MaxGroupMembers-1): bson.M{"$exists": false}},
	}
	var out Conversation
	err = s.convs.FindOneAndUpdate(ctx, filter,
		bson.M{
			"$push": bson.M{"participants": uid},
			"$pull": bson.M{"former": uid},
			// Existing history is readable but doesn't count as unread.
			"$set": bson.M{"lastRead." + uid.Hex(): now},
		}, after()).Decode(&out)
	if err == nil {
		return &out, true, nil
	}
	if !errors.Is(err, mongo.ErrNoDocuments) {
		return nil, false, err
	}
	c, err = s.GroupByInvite(ctx, code)
	if err != nil {
		return nil, false, err
	}
	if !c.HasParticipant(uid) {
		return nil, false, ErrGroupFull
	}
	return c, false, nil
}

// RemoveMember takes target out of a group. actor is either target (leaving) or the owner (kicking).
// When the owner leaves, the longest-standing member takes over. The invite code always rotates: whoever
// is out still knows the old one, and joining grants the whole history.
func (s *Store) RemoveMember(ctx context.Context, id, actor, target bson.ObjectID) (*Conversation, error) {
	filter := bson.M{"_id": id, "group": true, "participants": target}
	set := bson.M{
		"participants": bson.M{"$filter": bson.M{"input": "$participants", "cond": bson.M{"$ne": bson.A{"$$this", target}}}},
		"former":       bson.M{"$setUnion": bson.A{bson.M{"$ifNull": bson.A{"$former", bson.A{}}}, bson.A{target}}},
		"inviteCode":   newInviteCode(),
	}
	if actor != target {
		filter["ownerId"] = actor
	}
	var c Conversation
	err := s.convs.FindOneAndUpdate(ctx, filter, mongo.Pipeline{
		{{Key: "$set", Value: set}},
		{{Key: "$set", Value: bson.M{"ownerId": bson.M{"$cond": bson.A{
			bson.M{"$eq": bson.A{"$ownerId", target}},
			bson.M{"$ifNull": bson.A{bson.M{"$first": "$participants"}, "$ownerId"}},
			"$ownerId",
		}}}}},
	}, after()).Decode(&c)
	if errors.Is(err, mongo.ErrNoDocuments) {
		return nil, ErrNotFound
	}
	return &c, err
}

// ResetInvite replaces the invite code; only the owner may do it. A nil expiresAt means the new code never expires.
func (s *Store) ResetInvite(ctx context.Context, id, owner bson.ObjectID, expiresAt *time.Time) (*Conversation, error) {
	set := bson.M{"inviteCode": newInviteCode()}
	update := bson.M{"$set": set}
	if expiresAt != nil {
		set["inviteExpiresAt"] = *expiresAt
	} else {
		update["$unset"] = bson.M{"inviteExpiresAt": ""}
	}
	var c Conversation
	err := s.convs.FindOneAndUpdate(ctx,
		bson.M{"_id": id, "group": true, "ownerId": owner, "participants": owner}, update, after()).Decode(&c)
	if errors.Is(err, mongo.ErrNoDocuments) {
		return nil, ErrNotFound
	}
	return &c, err
}

// ContactIDs lists everyone who shares a visible conversation with uid (excluding uid).
func (s *Store) ContactIDs(ctx context.Context, uid bson.ObjectID) ([]bson.ObjectID, error) {
	filter := visibleTo(uid)
	ids := []bson.ObjectID{}
	if err := s.convs.Distinct(ctx, "participants", filter).Decode(&ids); err != nil {
		return nil, err
	}
	out := ids[:0]
	for _, id := range ids {
		if id != uid {
			out = append(out, id)
		}
	}
	return out, nil
}
