package crypto

import (
	"crypto/aes"
	"crypto/cipher"
	"crypto/rand"
	"encoding/binary"
	"errors"
	"sync"
)

var (
	ErrReplay  = errors.New("replayed or out-of-order message (seq too old)")
	ErrDecrypt = errors.New("decryption failed: message was tampered with or used the wrong key")
)

// Message is an encrypted chat message. The server can see every field
// but cannot read or undetectably change the plaintext.
type Message struct {
	From       string `json:"from"`
	To         string `json:"to"`
	Seq        uint64 `json:"seq"`
	Nonce      []byte `json:"nonce"`      // 12 random bytes
	Ciphertext []byte `json:"ciphertext"` // AES-256-GCM output, tag included
}

// Session is an established secure channel with one peer.
// It is safe to call Encrypt and Decrypt from different goroutines.
type Session struct {
	MyID, PeerID string

	mu      sync.Mutex
	send    cipher.AEAD // key for my -> peer
	recv    cipher.AEAD // key for peer -> my
	sendSeq uint64      // last seq I sent
	lastSeq uint64      // last seq I accepted from peer
}

func newSession(myID, peerID string, shared, ephA, ephB []byte, iAmInitiator bool) (*Session, error) {
	kAB, kBA, err := deriveKeys(shared, ephA, ephB)
	if err != nil {
		return nil, err
	}
	sendKey, recvKey := kBA, kAB
	if iAmInitiator {
		sendKey, recvKey = kAB, kBA
	}
	send, err := newGCM(sendKey)
	if err != nil {
		return nil, err
	}
	recv, err := newGCM(recvKey)
	if err != nil {
		return nil, err
	}
	return &Session{MyID: myID, PeerID: peerID, send: send, recv: recv}, nil
}

func newGCM(key []byte) (cipher.AEAD, error) {
	block, err := aes.NewCipher(key) // 32-byte key -> AES-256
	if err != nil {
		return nil, err
	}
	return cipher.NewGCM(block)
}

// Encrypt seals plaintext into a Message for the peer.
func (s *Session) Encrypt(plaintext []byte) (*Message, error) {
	s.mu.Lock()
	defer s.mu.Unlock()
	s.sendSeq++
	nonce := make([]byte, s.send.NonceSize())
	if _, err := rand.Read(nonce); err != nil {
		return nil, err
	}
	m := &Message{From: s.MyID, To: s.PeerID, Seq: s.sendSeq, Nonce: nonce}
	m.Ciphertext = s.send.Seal(nil, nonce, plaintext, aad(m.From, m.To, m.Seq))
	return m, nil
}

// Decrypt checks and opens a Message from the peer. Order matters:
//  1. reject old seq (replay),
//  2. GCM Open with the AAD (tampering / wrong key),
//  3. only then remember seq, so a forged message can't push the counter forward.
func (s *Session) Decrypt(m *Message) ([]byte, error) {
	s.mu.Lock()
	defer s.mu.Unlock()
	if m.From != s.PeerID || m.To != s.MyID {
		return nil, ErrWrongRecipient
	}
	if m.Seq <= s.lastSeq {
		return nil, ErrReplay
	}
	if len(m.Nonce) != s.recv.NonceSize() {
		return nil, ErrDecrypt
	}
	pt, err := s.recv.Open(nil, m.Nonce, m.Ciphertext, aad(m.From, m.To, m.Seq))
	if err != nil {
		return nil, ErrDecrypt
	}
	s.lastSeq = m.Seq
	return pt, nil
}

// aad = len(from) || from || len(to) || to || seq.
// Length prefixes stop "ab"+"c" and "a"+"bc" from producing the same bytes.
func aad(from, to string, seq uint64) []byte {
	b := binary.BigEndian.AppendUint16(nil, uint16(len(from)))
	b = append(b, from...)
	b = binary.BigEndian.AppendUint16(b, uint16(len(to)))
	b = append(b, to...)
	return binary.BigEndian.AppendUint64(b, seq)
}
