package crypto

import (
	"crypto/ecdh"
	"crypto/ed25519"
	"crypto/hmac"
	"crypto/rand"
	"crypto/sha256"
	"errors"
	"fmt"
)

var (
	ErrUnknownPeer    = errors.New("peer is not a trusted contact")
	ErrBadSignature   = errors.New("handshake signature is invalid")
	ErrWrongRecipient = errors.New("message is not addressed to me")
)

const (
	labelInit    = "YapSafe-v1|init"
	labelResp    = "YapSafe-v1|resp"
	sessionInfo  = "YapSafe session"
	sessionBytes = 64 
)

type HandshakeMsg struct {
	From   string `json:"from"`
	To     string `json:"to"`
	EphPub []byte `json:"eph_pub"`   
	Sig    []byte `json:"signature"` 
}

type Initiator struct {
	me      *Identity
	peerID  string
	ephPriv *ecdh.PrivateKey
}


func StartHandshake(me *Identity, peerID string) (*Initiator, *HandshakeMsg, error) {
	eph, err := ecdh.X25519().GenerateKey(rand.Reader)
	if err != nil {
		return nil, nil, err
	}
	ephPub := eph.PublicKey().Bytes()
	sig := ed25519.Sign(me.PrivateKey, concat([]byte(labelInit), ephPub, []byte(peerID)))
	msg := &HandshakeMsg{From: me.ID, To: peerID, EphPub: ephPub, Sig: sig}
	return &Initiator{me: me, peerID: peerID, ephPriv: eph}, msg, nil
}

func Respond(me *Identity, contacts Contacts, hello *HandshakeMsg) (*Session, *HandshakeMsg, error) {
	if hello.To != me.ID {
		return nil, nil, ErrWrongRecipient
	}
	peerKey, ok := contacts[hello.From]
	if !ok {
		return nil, nil, fmt.Errorf("%w: %q", ErrUnknownPeer, hello.From)
	}
	if !ed25519.Verify(peerKey, concat([]byte(labelInit), hello.EphPub, []byte(me.ID)), hello.Sig) {
		return nil, nil, ErrBadSignature
	}
	peerEph, err := ecdh.X25519().NewPublicKey(hello.EphPub)
	if err != nil {
		return nil, nil, fmt.Errorf("bad ephemeral key: %w", err)
	}

	eph, err := ecdh.X25519().GenerateKey(rand.Reader)
	if err != nil {
		return nil, nil, err
	}
	ephPub := eph.PublicKey().Bytes()
	sig := ed25519.Sign(me.PrivateKey, concat([]byte(labelResp), ephPub, []byte(hello.From), hello.EphPub))
	reply := &HandshakeMsg{From: me.ID, To: hello.From, EphPub: ephPub, Sig: sig}

	shared, err := eph.ECDH(peerEph)
	if err != nil {
		return nil, nil, err
	}
	s, err := newSession(me.ID, hello.From, shared, hello.EphPub, ephPub, false)
	return s, reply, err
}
func (in *Initiator) Finish(contacts Contacts, reply *HandshakeMsg) (*Session, error) {
	if in.ephPriv == nil {
		return nil, errors.New("handshake already finished")
	}
	if reply.From != in.peerID || reply.To != in.me.ID {
		return nil, ErrWrongRecipient
	}
	peerKey, ok := contacts[reply.From]
	if !ok {
		return nil, fmt.Errorf("%w: %q", ErrUnknownPeer, reply.From)
	}
	myEph := in.ephPriv.PublicKey().Bytes()
	if !ed25519.Verify(peerKey, concat([]byte(labelResp), reply.EphPub, []byte(in.me.ID), myEph), reply.Sig) {
		return nil, ErrBadSignature
	}
	peerEph, err := ecdh.X25519().NewPublicKey(reply.EphPub)
	if err != nil {
		return nil, fmt.Errorf("bad ephemeral key: %w", err)
	}
	shared, err := in.ephPriv.ECDH(peerEph)
	in.ephPriv = nil 
	if err != nil {
		return nil, err
	}
	return newSession(in.me.ID, in.peerID, shared, myEph, reply.EphPub, true)
}

func deriveKeys(shared, ephA, ephB []byte) (keyAtoB, keyBtoA []byte, err error) {
	okm := hkdfSHA256(shared, concat(ephA, ephB), []byte(sessionInfo), sessionBytes)
	return okm[:32], okm[32:], nil
}

func hkdfSHA256(secret, salt, info []byte, length int) []byte {
	mac := hmac.New(sha256.New, salt)
	mac.Write(secret)
	prk := mac.Sum(nil)

	var out, t []byte
	for i := byte(1); len(out) < length; i++ {
		mac = hmac.New(sha256.New, prk)
		mac.Write(t)
		mac.Write(info)
		mac.Write([]byte{i})
		t = mac.Sum(nil)
		out = append(out, t...)
	}
	return out[:length]
}

func concat(parts ...[]byte) []byte {
	var out []byte
	for _, p := range parts {
		out = append(out, p...)
	}
	return out
}
