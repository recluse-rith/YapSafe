// Package crypto is the YapSafe crypto core: identity keys, the signed
// handshake, session key derivation and message encryption.
// See PROTOCOL.md for the protocol this code implements.
package crypto

import (
	"crypto/ed25519"
	"crypto/rand"
	"crypto/sha256"
	"encoding/hex"
	"encoding/json"
	"errors"
	"fmt"
	"os"
	"strings"
)

// Identity is a user's long-term Ed25519 key pair plus their user ID.
type Identity struct {
	ID         string
	PrivateKey ed25519.PrivateKey
}

// PublicKey returns the public half, which is what you share with contacts.
func (id *Identity) PublicKey() ed25519.PublicKey {
	return id.PrivateKey.Public().(ed25519.PublicKey)
}

// GenerateIdentity makes a fresh Ed25519 identity for userID.
func GenerateIdentity(userID string) (*Identity, error) {
	if userID == "" {
		return nil, errors.New("user ID must not be empty")
	}
	_, priv, err := ed25519.GenerateKey(rand.Reader)
	if err != nil {
		return nil, err
	}
	return &Identity{ID: userID, PrivateKey: priv}, nil
}

type identityFile struct {
	ID   string `json:"id"`
	Seed []byte `json:"seed"` // 32-byte Ed25519 seed, base64 in JSON
}

// Save writes the identity to path, readable only by the owner (0600).
// The file holds the private key: never commit it or send it anywhere.
func (id *Identity) Save(path string) error {
	data, err := json.MarshalIndent(identityFile{ID: id.ID, Seed: id.PrivateKey.Seed()}, "", "  ")
	if err != nil {
		return err
	}
	return os.WriteFile(path, data, 0o600)
}

// LoadIdentity reads an identity written by Save.
func LoadIdentity(path string) (*Identity, error) {
	data, err := os.ReadFile(path)
	if err != nil {
		return nil, err
	}
	var f identityFile
	if err := json.Unmarshal(data, &f); err != nil {
		return nil, fmt.Errorf("bad identity file: %w", err)
	}
	if f.ID == "" || len(f.Seed) != ed25519.SeedSize {
		return nil, errors.New("bad identity file: missing id or wrong seed size")
	}
	return &Identity{ID: f.ID, PrivateKey: ed25519.NewKeyFromSeed(f.Seed)}, nil
}

// Fingerprint is a short, human-comparable form of a public key
// (first 16 bytes of SHA-256, hex, in groups of 4). Users compare these
// in person before adding each other as trusted contacts.
func Fingerprint(pub ed25519.PublicKey) string {
	sum := sha256.Sum256(pub)
	h := hex.EncodeToString(sum[:16])
	var groups []string
	for i := 0; i < len(h); i += 4 {
		groups = append(groups, h[i:i+4])
	}
	return strings.Join(groups, " ")
}

// Contacts maps a user ID to the Ed25519 public key we trust for them.
// A handshake from anyone not in here, or signed by a different key, is rejected.
type Contacts map[string]ed25519.PublicKey

// LoadContacts reads a JSON file of {"user_id": "<base64 public key>"}.
// A missing file gives an empty contact list.
func LoadContacts(path string) (Contacts, error) {
	data, err := os.ReadFile(path)
	if errors.Is(err, os.ErrNotExist) {
		return Contacts{}, nil
	}
	if err != nil {
		return nil, err
	}
	raw := map[string][]byte{}
	if err := json.Unmarshal(data, &raw); err != nil {
		return nil, fmt.Errorf("bad contacts file: %w", err)
	}
	c := Contacts{}
	for id, k := range raw {
		if len(k) != ed25519.PublicKeySize {
			return nil, fmt.Errorf("bad contacts file: key for %q has wrong size", id)
		}
		c[id] = ed25519.PublicKey(k)
	}
	return c, nil
}

// Save writes the contacts to path as JSON.
func (c Contacts) Save(path string) error {
	raw := map[string][]byte{}
	for id, k := range c {
		raw[id] = k
	}
	data, err := json.MarshalIndent(raw, "", "  ")
	if err != nil {
		return err
	}
	return os.WriteFile(path, data, 0o644)
}
