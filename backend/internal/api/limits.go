package api

import (
	"errors"
	"fmt"
	"math"
	"net/http"
	"strconv"
	"time"
)

// Abuse limits. All are per process, like the login limits.
const (
	// Register costs a bcrypt hash and creates an account, so it is limited per client address.
	// Config.RegistersPerHour overrides it (e2e runs register dozens of users from one address).
	defaultRegistersPerHour = 10

	// Messages from one user across all their sockets and REST. Generous for a person typing,
	// tight enough that one account can't fill the DB or flood a 50-member group.
	messagesPerWindow = 30
	messageWindow     = 10 * time.Second

	// Typing frames per user per conversation. The app sends at most one every 2 seconds.
	typingPerWindow = 10
	typingWindow    = 10 * time.Second
	// Typing frames per user across all conversations, checked before the conversation lookup, so
	// made-up conversation ids can neither dodge the limit nor reach the DB more than this.
	typingPerUserPerWindow = 30

	// Read marks per user, WS and REST. Each one is a DB write and a push to every participant.
	readsPerWindow = 20
	readWindow     = 10 * time.Second

	// Socket tickets per user. Each connect may fan out presence to every contact, so reconnect
	// loops are capped. Allows the 10-socket cap plus a few quick reconnects.
	ticketsPerWindow = 20
	ticketWindow     = time.Minute

	// Frames of any type per socket: about 20 a second, with bursts. A socket that keeps sending
	// through another full budget of rate_limited errors is closed with 1008.
	framesPerWindow = 40
	frameWindow     = 2 * time.Second
)

var errFrameFlood = errors.New("too many frames")

// rateLimitedCode marks error events and responses caused by a rate limit, so clients can back off.
const rateLimitedCode = "rate_limited"

// retrySeconds rounds d up to whole seconds, at least 1, as Retry-After needs.
func retrySeconds(d time.Duration) int {
	return max(int(math.Ceil(d.Seconds())), 1)
}

func sendingTooFast(d time.Duration) string {
	return fmt.Sprintf("sending too fast, try again in %d s", retrySeconds(d))
}

// writeRateLimited answers 429 with Retry-After.
func writeRateLimited(w http.ResponseWriter, retry time.Duration, msg string) {
	w.Header().Set("Retry-After", strconv.Itoa(retrySeconds(retry)))
	writeError(w, http.StatusTooManyRequests, msg)
}

// throttleFrame takes one unit of a WS frame's per-user budget and returns how long to wait when
// there is none left, or zero. It runs before the conversation lookup, so a flood never reaches the
// DB. Every key is a user id, so the maps grow only with real accounts.
func (s *Server) throttleFrame(uid string, f clientFrame) time.Duration {
	switch f.Type {
	case "message.send":
		return s.messagesByUser.wait(uid)
	case "typing":
		return s.typingByUser.wait(uid)
	case "read":
		return s.readsByUser.wait(uid)
	}
	return 0
}

// frameBudget limits the frames one socket sends, whatever their type or validity. It belongs to a
// single readLoop, so its limiters only ever hold one key.
type frameBudget struct {
	normal, grace *limiter
}

func newFrameBudget() frameBudget {
	return frameBudget{
		normal: newLimiter(framesPerWindow, frameWindow),
		grace:  newLimiter(framesPerWindow, frameWindow),
	}
}

// take counts one frame. It returns zero when the frame may be handled, how long to wait when it is
// over budget, and errFrameFlood once the client kept going through the grace budget as well.
func (b frameBudget) take() (time.Duration, error) {
	wait := b.normal.wait("")
	if wait == 0 {
		return 0, nil
	}
	if !b.grace.take("") {
		return 0, errFrameFlood
	}
	return wait, nil
}
