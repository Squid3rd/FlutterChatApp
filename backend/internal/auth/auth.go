// Package auth handles password hashing and JWT issuing/verification.
package auth

import (
	"errors"
	"time"
	"unicode/utf8"

	"github.com/golang-jwt/jwt/v5"
	"golang.org/x/crypto/bcrypt"
)

const tokenTTL = 30 * 24 * time.Hour

// Password limits. bcrypt only accepts 72 bytes, which is 24 Thai characters at 3 bytes each.
const (
	MinPasswordLen   = 8
	MaxPasswordBytes = 72
)

var (
	ErrPasswordTooShort = errors.New("password must be at least 8 characters")
	ErrPasswordTooLong  = errors.New("password must be at most 72 bytes (a Thai character counts as 3)")
)

// dummyHash is a DefaultCost bcrypt hash of a password nobody uses. Comparing against it makes a login
// for an unknown email take as long as one for a real account, so timing doesn't reveal who has one.
const dummyHash = "$2a$10$2XFo4c26QZnlPY0JYuGlW.Wy3fZZw61Rufc4JtWaWNaeyjGatV11i"

type Auth struct{ secret []byte }

func New(secret string) *Auth { return &Auth{secret: []byte(secret)} }

// ValidatePassword enforces the length rules for a new password.
func ValidatePassword(pw string) error {
	switch {
	case utf8.RuneCountInString(pw) < MinPasswordLen:
		return ErrPasswordTooShort
	case len(pw) > MaxPasswordBytes:
		return ErrPasswordTooLong
	}
	return nil
}

func HashPassword(pw string) (string, error) {
	b, err := bcrypt.GenerateFromPassword([]byte(pw), bcrypt.DefaultCost)
	return string(b), err
}

func CheckPassword(hash, pw string) bool {
	return bcrypt.CompareHashAndPassword([]byte(hash), []byte(pw)) == nil
}

// CheckDummyPassword spends the same time as CheckPassword, for an account that doesn't exist.
func CheckDummyPassword(pw string) {
	CheckPassword(dummyHash, pw)
}

// ErrNoTokenVersion marks a token issued before revocation existed. It is rejected like any other
// stale token, so every such session signs in once more.
var ErrNoTokenVersion = errors.New("token has no version")

// claims adds the user's token version (tv) to the standard claims. A token is only valid while tv
// equals the user's current tokenVersion; bumping that version revokes every token issued before.
type claims struct {
	jwt.RegisteredClaims
	TokenVersion *int `json:"tv,omitempty"`
}

// Identity is what a verified token says about its holder.
type Identity struct {
	UserID       string // hex id
	TokenVersion int
}

// Issue creates a signed token for the user's hex id at their current token version.
func (a *Auth) Issue(userID string, tokenVersion int) (string, error) {
	now := time.Now()
	c := claims{
		RegisteredClaims: jwt.RegisteredClaims{
			Subject:   userID,
			IssuedAt:  jwt.NewNumericDate(now),
			ExpiresAt: jwt.NewNumericDate(now.Add(tokenTTL)),
		},
		TokenVersion: &tokenVersion,
	}
	return jwt.NewWithClaims(jwt.SigningMethodHS256, c).SignedString(a.secret)
}

// Verify checks the signature and expiry. The caller must still compare TokenVersion with the
// user's current one.
func (a *Auth) Verify(token string) (Identity, error) {
	var c claims
	_, err := jwt.ParseWithClaims(token, &c, func(*jwt.Token) (any, error) {
		return a.secret, nil
	}, jwt.WithValidMethods([]string{jwt.SigningMethodHS256.Alg()}), jwt.WithExpirationRequired())
	if err != nil {
		return Identity{}, err
	}
	if c.Subject == "" {
		return Identity{}, errors.New("token has no subject")
	}
	if c.TokenVersion == nil {
		return Identity{}, ErrNoTokenVersion
	}
	return Identity{UserID: c.Subject, TokenVersion: *c.TokenVersion}, nil
}
