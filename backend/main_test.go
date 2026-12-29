package main

import (
	"strings"
	"testing"
)

func TestCheckSecret(t *testing.T) {
	for _, bad := range []string{"", "change-me", "dev-secret-change-me", "change-me-in-production"} {
		if checkSecret(bad) == nil {
			t.Errorf("%q should be rejected", bad)
		}
	}
	if err := checkSecret(strings.Repeat("x", 32)); err != nil {
		t.Errorf("32 characters should be accepted: %v", err)
	}
}
