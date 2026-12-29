package api

import (
	"strings"
	"testing"
	"unicode/utf8"
)

func TestHookText(t *testing.T) {
	for body, want := range map[string]string{
		"build passed ✅":               "build passed ✅",
		`{"text":"from slack"}`:        "from slack",
		`{"content":"from discord"}`:   "from discord",
		`{"text":"","content":"used"}`: "used",
		"[1] not an object":            "[1] not an object",
		"{ broken json":                "{ broken json",
		"null":                         "null",
		"bad \xff byte":                "bad \uFFFD byte",
	} {
		if got, err := hookText([]byte(body)); err != nil || got != want {
			t.Errorf("%q: got %q, %v", body, got, err)
		}
	}
	for _, body := range []string{"", "  \n", "{}", `{"text":5}`, `{"text":"  "}`, `{"action":"opened"}`} {
		if got, err := hookText([]byte(body)); err == nil {
			t.Errorf("%q should be rejected, got %q", body, got)
		}
	}
	got, err := hookText([]byte(strings.Repeat("ก", maxMessageLen+1)))
	if err != nil || utf8.RuneCountInString(got) != maxMessageLen || !strings.HasSuffix(got, "(truncated)") {
		t.Errorf("long text: %d runes, %v", utf8.RuneCountInString(got), err)
	}
}

func TestLogPathHidesWebhookToken(t *testing.T) {
	for path, want := range map[string]string{
		"/api/hooks/SECRET":  "/api/hooks/***",
		"//api/hooks/SECRET": "/api/hooks/***",
		"/api//hooks/SECRET": "/api/hooks/***",
		"/api/conversations": "/api/conversations",
	} {
		if got := logPath(path); got != want {
			t.Errorf("%s: got %s", path, got)
		}
	}
}
