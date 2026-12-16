package crypto

// Independent audit tests (added during the YapSafe security audit).
// These do NOT modify application source; they only exercise the existing
// exported/unexported API from inside the package to produce reproducible
// evidence for the SEC-01..SEC-10 verification matrix.

import (
	"bytes"
	"encoding/hex"
	"encoding/json"
	"errors"
	"os"
	"path/filepath"
	"testing"
)

func auditPair(t *testing.T) (alice, bob *Identity, ac, bc Contacts) {
	t.Helper()
	alice, _ = GenerateIdentity("alice")
	bob, _ = GenerateIdentity("bob")
	return alice, bob, Contacts{"bob": bob.PublicKey()}, Contacts{"alice": alice.PublicKey()}
}

func auditHandshake(t *testing.T) (a, b *Session) {
	t.Helper()
	alice, bob, ac, bc := auditPair(t)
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

// SEC-02/SEC-01: AAD is a stable, exact byte encoding for ASCII identities.
// The same vector is asserted from Dart to prove cross-language parity.
func TestAuditAADExactBytesASCII(t *testing.T) {
	got := hex.EncodeToString(aad("alice", "bob", 1))
	// be16(5) "alice" be16(3) "bob" be64(1)
	want := "0005" + "616c696365" + "0003" + "626f62" + "0000000000000001"
	if got != want {
		t.Fatalf("AAD mismatch:\n got %s\nwant %s", got, want)
	}
}

// Documents Go's byte-length prefix semantics (relevant to the Dart non-ASCII
// interop limitation recorded in docs/audit/FINDINGS.md).
func TestAuditAADUsesUTF8ByteLength(t *testing.T) {
	// "é" is 2 UTF-8 bytes but a single UTF-16 code unit. Go must prefix 0x0002.
	got := hex.EncodeToString(aad("é", "bob", 0))
	want := "0002c3a9" + "0003626f62" + "0000000000000000"
	if got != want {
		t.Fatalf("non-ASCII AAD mismatch:\n got %s\nwant %s", got, want)
	}
}

// SEC-05: the two directional keys are distinct and 32 bytes each.
func TestAuditDirectionalKeysDiffer(t *testing.T) {
	shared := bytes.Repeat([]byte{0x42}, 32)
	ephA := bytes.Repeat([]byte{0x11}, 32)
	ephB := bytes.Repeat([]byte{0x22}, 32)
	kAB, kBA, err := deriveKeys(shared, ephA, ephB)
	if err != nil {
		t.Fatal(err)
	}
	if len(kAB) != 32 || len(kBA) != 32 {
		t.Fatalf("key lengths = %d/%d, want 32/32", len(kAB), len(kBA))
	}
	if bytes.Equal(kAB, kBA) {
		t.Fatal("A->B key equals B->A key; direction separation failed")
	}
	// Deterministic: same inputs derive the same directional keys.
	kAB2, kBA2, _ := deriveKeys(shared, ephA, ephB)
	if !bytes.Equal(kAB, kAB2) || !bytes.Equal(kBA, kBA2) {
		t.Fatal("key derivation is not deterministic")
	}
}

// SEC-04/SEC-05: separate handshakes derive fresh keys, so a packet captured in
// session 1 cannot be decrypted in session 2 (cross-session replay).
func TestAuditCrossSessionReplayRejected(t *testing.T) {
	alice, bob, ac, bc := auditPair(t)

	in1, hello1, _ := StartHandshake(alice, "bob")
	b1, reply1, err := Respond(bob, bc, hello1)
	if err != nil {
		t.Fatal(err)
	}
	a1, err := in1.Finish(ac, reply1)
	if err != nil {
		t.Fatal(err)
	}
	captured, _ := a1.Encrypt([]byte("session one secret"))

	// Fresh handshake for the same two identities => completely new keys.
	in2, hello2, _ := StartHandshake(alice, "bob")
	b2, reply2, err := Respond(bob, bc, hello2)
	if err != nil {
		t.Fatal(err)
	}
	a2, err := in2.Finish(ac, reply2)
	if err != nil {
		t.Fatal(err)
	}

	if _, err := b2.Decrypt(captured); !errors.Is(err, ErrDecrypt) {
		t.Fatalf("cross-session replay: err = %v, want ErrDecrypt", err)
	}
	// Control: the packet still decrypts in its own session.
	if _, err := b1.Decrypt(captured); err != nil {
		t.Fatalf("positive control: fresh session should decrypt: %v", err)
	}
	// And the new session carries real, independent traffic.
	m, _ := a2.Encrypt([]byte("session two"))
	if got, err := b2.Decrypt(m); err != nil || string(got) != "session two" {
		t.Fatalf("session two message failed: %q %v", got, err)
	}
}

// SEC-01: AES-GCM nonces are 12 random bytes and were unique over 5000 draws.
func TestAuditNonceUniqueness(t *testing.T) {
	a, _ := auditHandshake(t)
	seen := make(map[string]struct{}, 5000)
	for i := 0; i < 5000; i++ {
		m, err := a.Encrypt([]byte("x"))
		if err != nil {
			t.Fatal(err)
		}
		if len(m.Nonce) != 12 {
			t.Fatalf("nonce length = %d, want 12", len(m.Nonce))
		}
		k := string(m.Nonce)
		if _, dup := seen[k]; dup {
			t.Fatalf("nonce collision after %d messages", i)
		}
		seen[k] = struct{}{}
	}
}

// SEC-02/SEC-04: every authenticated header field is bound; mutations fail.
func TestAuditMetadataBinding(t *testing.T) {
	a, b := auditHandshake(t)
	base, _ := a.Encrypt([]byte("bind me"))
	if _, err := b.Decrypt(base); err != nil {
		t.Fatalf("positive control: genuine message rejected: %v", err)
	}

	// Sequential mutations after the genuine message was consumed.
	cases := []struct {
		name string
		mut  func(m *Message)
	}{
		{"seq changed", func(m *Message) { m.Seq = 7 }},
		{"nonce changed", func(m *Message) { m.Nonce[0] ^= 0xff }},
		{"ciphertext changed", func(m *Message) { m.Ciphertext[0] ^= 0x01 }},
		{"nonce truncated", func(m *Message) { m.Nonce = m.Nonce[:8] }},
	}
	for _, c := range cases {
		m, _ := a.Encrypt([]byte("payload"))
		c.mut(m)
		if _, err := b.Decrypt(m); err == nil {
			t.Fatalf("%s: tampered message was accepted", c.name)
		}
	}

	// From/To fields are rejected before AEAD even runs.
	orig, _ := a.Encrypt([]byte("who"))
	f := *orig
	f.From = "mallory"
	if _, err := b.Decrypt(&f); !errors.Is(err, ErrWrongRecipient) {
		t.Fatalf("forged From: err = %v, want ErrWrongRecipient", err)
	}
	to := *orig
	to.To = "carol"
	if _, err := b.Decrypt(&to); !errors.Is(err, ErrWrongRecipient) {
		t.Fatalf("forged To: err = %v, want ErrWrongRecipient", err)
	}
}

// SEC-06: the initiator's ephemeral private key is cleared after Finish, and a
// finished handshake cannot be re-run (no key revival).
func TestAuditEphemeralKeyClearedAfterFinish(t *testing.T) {
	alice, bob, ac, bc := auditPair(t)
	in, hello, _ := StartHandshake(alice, "bob")
	if in.ephPriv == nil {
		t.Fatal("ephemeral private key missing before finish")
	}
	res, reply, err := Respond(bob, bc, hello)
	if err != nil {
		t.Fatal(err)
	}
	_ = res
	if _, err := in.Finish(ac, reply); err != nil {
		t.Fatal(err)
	}
	if in.ephPriv != nil {
		t.Fatal("ephemeral private key was not cleared after Finish")
	}
	if _, err := in.Finish(ac, reply); err == nil {
		t.Fatal("second Finish unexpectedly succeeded")
	}
}

// SEC-01/SEC-10 supporting: the on-the-wire JSON for a message and a handshake
// contains no plaintext and no identity private seed.
func TestAuditWireJSONHidesSecrets(t *testing.T) {
	alice, bob, ac, bc := auditPair(t)
	in, hello, _ := StartHandshake(alice, "bob")
	bobSess, reply, err := Respond(bob, bc, hello)
	if err != nil {
		t.Fatal(err)
	}
	aliceSess, err := in.Finish(ac, reply)
	if err != nil {
		t.Fatal(err)
	}
	_ = bobSess

	const secret = "MEET-ME-AT-THE-LIBRARY-42"
	msg, _ := aliceSess.Encrypt([]byte(secret))
	wire, _ := json.Marshal(msg)
	if bytes.Contains(wire, []byte(secret)) {
		t.Fatal("plaintext leaked into message JSON")
	}
	hs, _ := json.Marshal(hello)
	for _, banned := range [][]byte{alice.PrivateKey.Seed(), bob.PrivateKey.Seed()} {
		if bytes.Contains(hs, banned) {
			t.Fatal("identity private seed leaked into handshake JSON")
		}
		if bytes.Contains(wire, banned) {
			t.Fatal("identity private seed leaked into message JSON")
		}
	}
}

// SEC-06 / storage: the Go CLI writes identity seeds with mode 0600.
func TestAuditIdentityFileMode0600(t *testing.T) {
	dir := t.TempDir()
	id, _ := GenerateIdentity("alice")
	p := filepath.Join(dir, "alice.key")
	if err := id.Save(p); err != nil {
		t.Fatal(err)
	}
	fi, err := os.Stat(p)
	if err != nil {
		t.Fatal(err)
	}
	if got := fi.Mode().Perm(); got != 0o600 {
		t.Fatalf("identity file mode = %o, want 600", got)
	}
}
