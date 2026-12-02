package crypto

import (
	"bytes"
	"encoding/hex"
	"errors"
	"path/filepath"
	"testing"
)

// setup makes Alice and Bob, each trusting the other's real public key.
func setup(t *testing.T) (alice, bob *Identity, aliceContacts, bobContacts Contacts) {
	t.Helper()
	alice, _ = GenerateIdentity("alice")
	bob, _ = GenerateIdentity("bob")
	return alice, bob, Contacts{"bob": bob.PublicKey()}, Contacts{"alice": alice.PublicKey()}
}

// handshake runs the full handshake and returns both ends.
func handshake(t *testing.T) (a, b *Session) {
	t.Helper()
	alice, bob, ac, bc := setup(t)
	in, hello, err := StartHandshake(alice, "bob")
	if err != nil {
		t.Fatal(err)
	}
	b, reply, err := Respond(bob, bc, hello)
	if err != nil {
		t.Fatal(err)
	}
	a, err = in.Finish(ac, reply)
	if err != nil {
		t.Fatal(err)
	}
	return a, b
}

func TestHandshakeAndMessagesBothWays(t *testing.T) {
	a, b := handshake(t)
	for i, text := range []string{"hi bob", "how are you?", ""} {
		m, _ := a.Encrypt([]byte(text))
		if m.Seq != uint64(i+1) {
			t.Fatalf("seq = %d, want %d", m.Seq, i+1)
		}
		got, err := b.Decrypt(m)
		if err != nil || string(got) != text {
			t.Fatalf("bob got %q, %v", got, err)
		}
	}
	m, _ := b.Encrypt([]byte("hi alice"))
	if got, err := a.Decrypt(m); err != nil || string(got) != "hi alice" {
		t.Fatalf("alice got %q, %v", got, err)
	}
}

func TestCiphertextHidesPlaintext(t *testing.T) {
	a, _ := handshake(t)
	m, _ := a.Encrypt([]byte("secret password"))
	if bytes.Contains(m.Ciphertext, []byte("secret")) {
		t.Fatal("plaintext visible in ciphertext")
	}
}

func TestTamperedCiphertextRejected(t *testing.T) {
	a, b := handshake(t)
	m, _ := a.Encrypt([]byte("pay 10 dollars"))
	m.Ciphertext[0] ^= 1
	if _, err := b.Decrypt(m); !errors.Is(err, ErrDecrypt) {
		t.Fatalf("err = %v, want ErrDecrypt", err)
	}
}

func TestTamperedHeaderRejected(t *testing.T) {
	a, b := handshake(t)
	m, _ := a.Encrypt([]byte("hello"))
	m.Seq = 99 // seq is in the AAD, so changing it breaks the tag
	if _, err := b.Decrypt(m); !errors.Is(err, ErrDecrypt) {
		t.Fatalf("err = %v, want ErrDecrypt", err)
	}
	// The forged message must not have advanced the counter: the real one still works.
	m.Seq = 1
	if _, err := b.Decrypt(m); err != nil {
		t.Fatalf("genuine message rejected after forgery: %v", err)
	}
}

func TestReplayRejected(t *testing.T) {
	a, b := handshake(t)
	m1, _ := a.Encrypt([]byte("one"))
	m2, _ := a.Encrypt([]byte("two"))
	if _, err := b.Decrypt(m1); err != nil {
		t.Fatal(err)
	}
	if _, err := b.Decrypt(m1); !errors.Is(err, ErrReplay) {
		t.Fatalf("replay: err = %v, want ErrReplay", err)
	}
	if _, err := b.Decrypt(m2); err != nil {
		t.Fatal(err)
	}
	if _, err := b.Decrypt(m1); !errors.Is(err, ErrReplay) {
		t.Fatalf("old message: err = %v, want ErrReplay", err)
	}
}

func TestWrongKeyRejected(t *testing.T) {
	a, _ := handshake(t)
	_, otherBob := handshake(t) // a different session, so different keys
	m, _ := a.Encrypt([]byte("hello"))
	if _, err := otherBob.Decrypt(m); !errors.Is(err, ErrDecrypt) {
		t.Fatalf("err = %v, want ErrDecrypt", err)
	}
}

func TestOwnMessageCannotBeReflected(t *testing.T) {
	a, _ := handshake(t)
	m, _ := a.Encrypt([]byte("hello"))
	if _, err := a.Decrypt(m); err == nil {
		t.Fatal("alice accepted her own message reflected back")
	}
}

func TestImpersonationRejected(t *testing.T) {
	_, bob, _, bc := setup(t)
	mallory, _ := GenerateIdentity("alice") // claims to be alice, but has her own key
	_, hello, _ := StartHandshake(mallory, "bob")
	if _, _, err := Respond(bob, bc, hello); !errors.Is(err, ErrBadSignature) {
		t.Fatalf("err = %v, want ErrBadSignature", err)
	}
}

func TestUnknownPeerRejected(t *testing.T) {
	_, bob, _, bc := setup(t)
	eve, _ := GenerateIdentity("eve")
	_, hello, _ := StartHandshake(eve, "bob")
	if _, _, err := Respond(bob, bc, hello); !errors.Is(err, ErrUnknownPeer) {
		t.Fatalf("err = %v, want ErrUnknownPeer", err)
	}
}

func TestMITMSwappedEphemeralKeyRejected(t *testing.T) {
	alice, bob, ac, bc := setup(t)
	mitm, _ := GenerateIdentity("alice")

	// Server swaps Alice's ephemeral key for its own but keeps Alice's signature.
	in, hello, _ := StartHandshake(alice, "bob")
	_, fake, _ := StartHandshake(mitm, "bob")
	hello2 := *hello
	hello2.EphPub = fake.EphPub
	if _, _, err := Respond(bob, bc, &hello2); !errors.Is(err, ErrBadSignature) {
		t.Fatalf("swapped hello: err = %v, want ErrBadSignature", err)
	}

	// Server swaps Bob's ephemeral key in the reply.
	_, reply, _ := Respond(bob, bc, hello)
	reply2 := *reply
	reply2.EphPub = fake.EphPub
	if _, err := in.Finish(ac, &reply2); !errors.Is(err, ErrBadSignature) {
		t.Fatalf("swapped reply: err = %v, want ErrBadSignature", err)
	}
}

func TestReplyFromOldSessionRejected(t *testing.T) {
	alice, bob, ac, bc := setup(t)
	_, oldHello, _ := StartHandshake(alice, "bob")
	_, oldReply, _ := Respond(bob, bc, oldHello)

	in, _, _ := StartHandshake(alice, "bob") // new session
	if _, err := in.Finish(ac, oldReply); !errors.Is(err, ErrBadSignature) {
		t.Fatalf("err = %v, want ErrBadSignature", err)
	}
}

func TestIdentityAndContactsSaveLoad(t *testing.T) {
	dir := t.TempDir()
	alice, _ := GenerateIdentity("alice")
	if err := alice.Save(filepath.Join(dir, "alice.key")); err != nil {
		t.Fatal(err)
	}
	loaded, err := LoadIdentity(filepath.Join(dir, "alice.key"))
	if err != nil || loaded.ID != "alice" || !loaded.PrivateKey.Equal(alice.PrivateKey) {
		t.Fatalf("identity round trip failed: %v", err)
	}

	c := Contacts{"alice": alice.PublicKey()}
	if err := c.Save(filepath.Join(dir, "contacts.json")); err != nil {
		t.Fatal(err)
	}
	c2, err := LoadContacts(filepath.Join(dir, "contacts.json"))
	if err != nil || !c2["alice"].Equal(alice.PublicKey()) {
		t.Fatalf("contacts round trip failed: %v", err)
	}
	if Fingerprint(alice.PublicKey()) != Fingerprint(loaded.PublicKey()) {
		t.Fatal("fingerprint changed after reload")
	}
}

func TestHKDFMatchesRFC5869(t *testing.T) {
	// RFC 5869, Appendix A.1 (test case 1)
	ikm := bytes.Repeat([]byte{0x0b}, 22)
	salt, _ := hex.DecodeString("000102030405060708090a0b0c")
	info, _ := hex.DecodeString("f0f1f2f3f4f5f6f7f8f9")
	want := "3cb25f25faacd57a90434f64d0362f2a2d2d0a90cf1a5a4c5db02d56ecc4c5bf34007208d5b887185865"
	if got := hex.EncodeToString(hkdfSHA256(ikm, salt, info, 42)); got != want {
		t.Fatalf("HKDF output wrong:\n got %s\nwant %s", got, want)
	}
}
