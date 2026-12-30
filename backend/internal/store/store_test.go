package store

import (
	"testing"
	"time"

	"go.mongodb.org/mongo-driver/v2/bson"
)

func TestFirstIDAtBoundsMessageIDsOfThatSecond(t *testing.T) {
	read := time.Date(2026, 12, 30, 10, 0, 5, 900_000_000, time.UTC)
	lower := firstIDAt(read)

	if got := lower.Timestamp(); !got.Equal(read.Truncate(time.Second)) {
		t.Fatalf("timestamp = %v, want %v", got, read.Truncate(time.Second))
	}
	// A message created later in the same second, or after, must be inside the $gte range.
	for _, created := range []time.Time{read.Add(50 * time.Millisecond), read.Add(time.Hour)} {
		if id := bson.NewObjectIDFromTimestamp(created); id.Hex() < lower.Hex() {
			t.Errorf("message at %v (%s) falls below %s", created, id.Hex(), lower.Hex())
		}
	}
	if id := bson.NewObjectIDFromTimestamp(read.Add(-time.Second)); id.Hex() >= lower.Hex() {
		t.Errorf("a message from the previous second should be skipped by the index range")
	}
}
