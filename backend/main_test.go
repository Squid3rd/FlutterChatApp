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

func TestRedactURI(t *testing.T) {
	for in, want := range map[string]string{
		"mongodb://localhost:27027":                        "mongodb://localhost:27027",
		"mongodb://chat:pw@db1:1,db2:2/x?replicaSet=r":     "mongodb://***@db1:1,db2:2/x?replicaSet=r",
		"mongodb+srv://chat:p@ss/w0rd@cluster.example.net": "mongodb+srv://***@cluster.example.net", // not escaped as it should be
	} {
		if got := redactURI(in); got != want {
			t.Errorf("redactURI(%q) = %q, want %q", in, got, want)
		}
	}
}
