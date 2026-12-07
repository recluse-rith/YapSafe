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

type Message struct {
	From       string `json:"from"`
	To         string `json:"to"`
	Seq        uint64 `json:"seq"`
	Nonce      []byte `json:"nonce"`      
	Ciphertext []byte `json:"ciphertext"` 
}

type Session struct {
	MyID, PeerID string

	mu      sync.Mutex
	send    cipher.AEAD 
	recv    cipher.AEAD 
	sendSeq uint64      
	lastSeq uint64      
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
	block, err := aes.NewCipher(key) 
	if err != nil {
		return nil, err
	}
	return cipher.NewGCM(block)
}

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

func aad(from, to string, seq uint64) []byte {
	b := binary.BigEndian.AppendUint16(nil, uint16(len(from)))
	b = append(b, from...)
	b = binary.BigEndian.AppendUint16(b, uint16(len(to)))
	b = append(b, to...)
	return binary.BigEndian.AppendUint64(b, seq)
}
