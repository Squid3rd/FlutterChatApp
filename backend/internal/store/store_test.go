package store

import (
	"strings"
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

func TestTrimEditsKeepsTheNewestThatFit(t *testing.T) {
	history := func(n, runes int) (out []Edit) {
		for i := range n {
			out = append(out, Edit{Text: strings.Repeat("ก", runes), At: time.Unix(int64(i), 0)})
		}
		return out
	}
	for _, c := range []struct{ n, runes, want int }{{0, 0, 0}, {3, 10, 3}, {20, 10, 20}, {25, 10, 20}, {25, 4000, 4}} {
		in := history(c.n, c.runes)
		got := TrimEdits(in)
		if len(got) != c.want {
			t.Errorf("%d edits of %d characters: kept %d, want %d", c.n, c.runes, len(got), c.want)
		}
		if len(got) > 0 && !got[len(got)-1].At.Equal(in[c.n-1].At) {
			t.Errorf("%d edits: the newest was dropped", c.n)
		}
	}
}
