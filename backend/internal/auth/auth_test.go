package auth

import (
	"errors"
	"strings"
	"testing"
	"time"

	"github.com/golang-jwt/jwt/v5"
	"golang.org/x/crypto/bcrypt"
)

func TestValidatePassword(t *testing.T) {
	for _, tc := range []struct {
		name string
		pw   string
		want error
	}{
		{"7 characters is too short", "1234567", ErrPasswordTooShort},
		{"8 characters is enough", "12345678", nil},
		{"8 Thai characters is enough", strings.Repeat("ก", 8), nil},
		{"72 bytes is the most", strings.Repeat("x", 72), nil},
		{"73 bytes is too long", strings.Repeat("x", 73), ErrPasswordTooLong},
		{"25 Thai characters are 75 bytes", strings.Repeat("ก", 25), ErrPasswordTooLong},
	} {
		if got := ValidatePassword(tc.pw); !errors.Is(got, tc.want) {
			t.Errorf("%s: got %v, want %v", tc.name, got, tc.want)
		}
	}
}

func TestValidPasswordsCanBeHashed(t *testing.T) {
	if _, err := HashPassword(strings.Repeat("x", MaxPasswordBytes)); err != nil {
		t.Fatalf("a password ValidatePassword accepts must hash: %v", err)
	}
}

func TestDummyHashCostsTheSameAsARealOne(t *testing.T) {
	cost, err := bcrypt.Cost([]byte(dummyHash))
	if err != nil || cost != bcrypt.DefaultCost {
		t.Fatalf("dummy hash cost = %d (%v), want %d", cost, err, bcrypt.DefaultCost)
	}
	if CheckPassword(dummyHash, "") {
		t.Fatal("the dummy hash must not match anything a client sends")
	}
}

func TestTokenCarriesVersion(t *testing.T) {
	a := New(strings.Repeat("s", 32))
	token, err := a.Issue("abc", 0)
	if err != nil {
		t.Fatal(err)
	}
	got, err := a.Verify(token)
	if err != nil || got != (Identity{UserID: "abc", TokenVersion: 0}) {
		t.Fatalf("Verify = %+v, %v", got, err)
	}
}

func TestTokenWithoutVersionIsRejected(t *testing.T) {
	a := New(strings.Repeat("s", 32))
	legacy, err := jwt.NewWithClaims(jwt.SigningMethodHS256, jwt.RegisteredClaims{
		Subject:   "abc",
		ExpiresAt: jwt.NewNumericDate(time.Now().Add(time.Hour)),
	}).SignedString(a.secret)
	if err != nil {
		t.Fatal(err)
	}
	if _, err := a.Verify(legacy); !errors.Is(err, ErrNoTokenVersion) {
		t.Fatalf("token issued before tv existed: err = %v, want ErrNoTokenVersion", err)
	}
}
