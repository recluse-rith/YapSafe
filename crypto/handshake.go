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

// Errors a caller may want to tell apart (use errors.Is).
var (
	ErrUnknownPeer    = errors.New("peer is not a trusted contact")
	ErrBadSignature   = errors.New("handshake signature is invalid")
	ErrWrongRecipient = errors.New("message is not addressed to me")
)

// Domain-separation labels. Each starts with the protocol version and names
// the role, so an initiator's signature can never be reused as a responder's.
const (
	labelInit    = "YapSafe-v1|init"
	labelResp    = "YapSafe-v1|resp"
	sessionInfo  = "YapSafe session"
	sessionBytes = 64 // 32 bytes key A->B + 32 bytes key B->A
)

// HandshakeMsg is sent in both directions during the handshake.
// It is safe for the server to see: it holds only public data.
type HandshakeMsg struct {
	From   string `json:"from"`
	To     string `json:"to"`
	EphPub []byte `json:"eph_pub"`   // 32-byte X25519 ephemeral public key
	Sig    []byte `json:"signature"` // Ed25519 signature, see PROTOCOL.md
}

// Initiator holds Alice's state between sending her hello and getting Bob's reply.
type Initiator struct {
	me      *Identity
	peerID  string
	ephPriv *ecdh.PrivateKey
}

// StartHandshake is step 1 for the initiator (Alice). Send the returned
// message to peerID, then pass the reply to Finish.
func StartHandshake(me *Identity, peerID string) (*Initiator, *HandshakeMsg, error) {
	eph, err := ecdh.X25519().GenerateKey(rand.Reader)
	if err != nil {
		return nil, nil, err
	}
	ephPub := eph.PublicKey().Bytes()
	// sig_A = Sign(alice_key, "YapSafe-v1|init" || eph_A || bob_id)
	sig := ed25519.Sign(me.PrivateKey, concat([]byte(labelInit), ephPub, []byte(peerID)))
	msg := &HandshakeMsg{From: me.ID, To: peerID, EphPub: ephPub, Sig: sig}
	return &Initiator{me: me, peerID: peerID, ephPriv: eph}, msg, nil
}

// Respond is steps 2-6 for the responder (Bob): verify Alice's hello against
// her trusted key, reply with his own signed ephemeral key, and derive the session.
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
	// sig_B = Sign(bob_key, "YapSafe-v1|resp" || eph_B || alice_id || eph_A)
	// Including eph_A binds Bob's reply to this one session.
	sig := ed25519.Sign(me.PrivateKey, concat([]byte(labelResp), ephPub, []byte(hello.From), hello.EphPub))
	reply := &HandshakeMsg{From: me.ID, To: hello.From, EphPub: ephPub, Sig: sig}

	shared, err := eph.ECDH(peerEph)
	if err != nil {
		return nil, nil, err
	}
	// salt = eph_A || eph_B (initiator's key first on both sides)
	s, err := newSession(me.ID, hello.From, shared, hello.EphPub, ephPub, false)
	// eph goes out of scope here; Go has no reliable way to wipe it from memory,
	// but nothing keeps a reference, so it is never reused (forward secrecy).
	return s, reply, err
}

// Finish is the initiator's last step: verify Bob's reply and derive the session.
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
	in.ephPriv = nil // drop the ephemeral private key: forward secrecy
	if err != nil {
		return nil, err
	}
	return newSession(in.me.ID, in.peerID, shared, myEph, reply.EphPub, true)
}

// deriveKeys runs HKDF-SHA256 and splits the output into one key per direction.
func deriveKeys(shared, ephA, ephB []byte) (keyAtoB, keyBtoA []byte, err error) {
	okm := hkdfSHA256(shared, concat(ephA, ephB), []byte(sessionInfo), sessionBytes)
	return okm[:32], okm[32:], nil
}

// hkdfSHA256 is HKDF (RFC 5869) written out so it works on any Go version
// and shows the two steps. Checked against the RFC test vector in the tests.
func hkdfSHA256(secret, salt, info []byte, length int) []byte {
	// Extract: PRK = HMAC(salt, secret)
	mac := hmac.New(sha256.New, salt)
	mac.Write(secret)
	prk := mac.Sum(nil)

	// Expand: T(i) = HMAC(PRK, T(i-1) || info || i), output = T(1) || T(2) || ...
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
