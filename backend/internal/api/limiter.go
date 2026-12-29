package api

import (
	"sync"
	"time"
)

// limiter is an in-memory fixed-window counter. Counts are per process and reset on restart.
type limiter struct {
	mu     sync.Mutex
	max    int
	window time.Duration
	now    func() time.Time
	hits   map[string]*bucket
	sweep  time.Time // when to drop expired buckets next
}

type bucket struct {
	n     int
	reset time.Time
}

func newLimiter(max int, window time.Duration) *limiter {
	return &limiter{max: max, window: window, now: time.Now, hits: map[string]*bucket{}}
}

// take counts one attempt and reports whether it is allowed. Counting happens before the
// password check so parallel guesses can't slip through.
func (l *limiter) take(key string) bool {
	l.mu.Lock()
	defer l.mu.Unlock()
	now := l.now()
	if !now.Before(l.sweep) {
		for k, v := range l.hits {
			if !now.Before(v.reset) {
				delete(l.hits, k)
			}
		}
		l.sweep = now.Add(l.window)
	}
	b := l.hits[key]
	if b == nil || !now.Before(b.reset) {
		b = &bucket{reset: now.Add(l.window)}
		l.hits[key] = b
	}
	if b.n >= l.max {
		return false
	}
	b.n++
	return true
}

// refund gives back one attempt, for attempts that turned out to be legitimate.
func (l *limiter) refund(key string) {
	l.mu.Lock()
	defer l.mu.Unlock()
	if b := l.hits[key]; b != nil && b.n > 0 {
		b.n--
	}
}

func (l *limiter) clear(key string) {
	l.mu.Lock()
	defer l.mu.Unlock()
	delete(l.hits, key)
}
