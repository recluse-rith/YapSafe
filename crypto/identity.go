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

type Identity struct {
	ID         string
	PrivateKey ed25519.PrivateKey
}

func (id *Identity) PublicKey() ed25519.PublicKey {
	return id.PrivateKey.Public().(ed25519.PublicKey)
}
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
	Seed []byte `json:"seed"`
}

func (id *Identity) Save(path string) error {
	data, err := json.MarshalIndent(identityFile{ID: id.ID, Seed: id.PrivateKey.Seed()}, "", "  ")
	if err != nil {
		return err
	}
	return os.WriteFile(path, data, 0o600)
}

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

func Fingerprint(pub ed25519.PublicKey) string {
	sum := sha256.Sum256(pub)
	h := hex.EncodeToString(sum[:16])
	var groups []string
	for i := 0; i < len(h); i += 4 {
		groups = append(groups, h[i:i+4])
	}
	return strings.Join(groups, " ")
}

type Contacts map[string]ed25519.PublicKey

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

const labelLogin = "YapSafe-v1|login"

// LoginProof answers the relay's challenge, so nobody can log in under someone else's name.
type LoginProof struct {
	PublicKey ed25519.PublicKey `json:"public_key"`
	Sig       []byte            `json:"signature"`
}

func (id *Identity) SignLogin(challenge []byte) *LoginProof {
	return &LoginProof{PublicKey: id.PublicKey(), Sig: ed25519.Sign(id.PrivateKey, concat([]byte(labelLogin), challenge, []byte(id.ID)))}
}

func VerifyLogin(name string, challenge []byte, p *LoginProof) bool {
	return len(p.PublicKey) == ed25519.PublicKeySize &&
		ed25519.Verify(p.PublicKey, concat([]byte(labelLogin), challenge, []byte(name)), p.Sig)
}
