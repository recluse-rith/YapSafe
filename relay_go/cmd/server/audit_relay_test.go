package main

// Independent audit tests for the relay server (added during the YapSafe
// security audit). They exercise the real handle()/login path over net.Pipe and
// document relay-level authentication behaviour and the demo attack-mode switch.

import (
	"encoding/json"
	"net"
	"path/filepath"
	"strings"
	"testing"
	"time"

	ys "yapsafe/crypto"
)

func resetRelayState(t *testing.T) {
	t.Helper()
	mu.Lock()
	users = map[string]*conn{}
	known = ys.Contacts{}
	attackMode = ""
	mu.Unlock()
	*demoAttacks = false
	p := filepath.Join(t.TempDir(), "users.json")
	usersFile = &p
}

type relayClient struct {
	nc  net.Conn
	dec *json.Decoder
	enc *json.Encoder
}

func dialHandle(t *testing.T) *relayClient {
	t.Helper()
	srv, cli := net.Pipe()
	go handle(srv)
	return &relayClient{nc: cli, dec: json.NewDecoder(cli), enc: json.NewEncoder(cli)}
}

func (c *relayClient) read(t *testing.T) Envelope {
	t.Helper()
	var e Envelope
	if err := c.dec.Decode(&e); err != nil {
		t.Fatalf("decoding relay envelope: %v", err)
	}
	return e
}

// login performs the real challenge/sign-login exchange and returns the relay's
// next envelope (presence on success, error on rejection).
func (c *relayClient) login(t *testing.T, id *ys.Identity, claimedName string) Envelope {
	t.Helper()
	ch := c.read(t)
	if ch.Type != "challenge" {
		t.Fatalf("first envelope = %q, want challenge", ch.Type)
	}
	var challenge []byte
	if err := json.Unmarshal(ch.Body, &challenge); err != nil {
		t.Fatalf("bad challenge body: %v", err)
	}
	proof, _ := json.Marshal(id.SignLogin(challenge))
	if err := c.enc.Encode(Envelope{Type: "login", From: claimedName, Body: proof}); err != nil {
		t.Fatalf("sending login: %v", err)
	}
	return c.read(t)
}

func (c *relayClient) close() { _ = c.nc.Close() }

// SEC-03 (relay layer): after first use, a name is bound to its first key, so a
// second key claiming the same name is rejected.
func TestAuditRelayRejectsSecondKeyForRegisteredName(t *testing.T) {
	resetRelayState(t)

	first := mustIdentity(t, "alice")
	c1 := dialHandle(t)
	if got := c1.login(t, first, "alice"); got.Type != "presence" {
		t.Fatalf("first login rejected: %q %s", got.Type, got.Text)
	}
	c1.close()

	second := mustIdentity(t, "alice") // same name, different key
	c2 := dialHandle(t)
	if got := c2.login(t, second, "alice"); got.Type != "error" ||
		!strings.Contains(got.Text, "different key") {
		t.Fatalf("second key for alice accepted: type=%q text=%q", got.Type, got.Text)
	}
	c2.close()
}

// SEC-03 limitation (documented): trust-on-first-use means an attacker who is
// first to use a name owns it; the real owner is then locked out until manual
// recovery. This test records the limitation rather than asserting it is safe.
func TestAuditFirstContactTOFUAllowsNameSquatting(t *testing.T) {
	resetRelayState(t)

	attacker := mustIdentity(t, "bob") // attacker registers "bob" first
	c1 := dialHandle(t)
	if got := c1.login(t, attacker, "bob"); got.Type != "presence" {
		t.Fatalf("first-contact login unexpectedly rejected: %q", got.Type)
	}
	c1.close()

	realBob := mustIdentity(t, "bob")
	c2 := dialHandle(t)
	got := c2.login(t, realBob, "bob")
	if got.Type != "error" {
		t.Fatalf("TOFU limitation not observed: real bob type=%q", got.Type)
	}
	t.Logf("CONFIRMED LIMITATION: first-contact TOFU lets an earlier user hold the name: %q", got.Text)
	c2.close()
}

// SEC-03 control: a client that signs for one name cannot log in as another.
func TestAuditRelayRejectsNameMismatchLogin(t *testing.T) {
	resetRelayState(t)
	id := mustIdentity(t, "alice")
	c := dialHandle(t)
	got := c.login(t, id, "bob") // proof is over "...alice", claim is "bob"
	if got.Type != "error" {
		t.Fatalf("mismatched name login accepted: %q", got.Type)
	}
	c.close()
}

// Finding F-02 (remediated): the demo attack mode can no longer be toggled by
// an ordinary authenticated user when the relay runs in its default mode.
func TestAuditAnyLoggedInUserCanEnableAttackMode(t *testing.T) {
	resetRelayState(t)
	id := mustIdentity(t, "eve")
	c := dialHandle(t)
	if got := c.login(t, id, "eve"); got.Type != "presence" {
		t.Fatalf("login failed: %q", got.Type)
	}
	if err := c.enc.Encode(Envelope{Type: "setattack", Text: "tamper"}); err != nil {
		t.Fatalf("send setattack: %v", err)
	}
	if e := c.read(t); e.Type != "error" {
		t.Fatalf("setattack was not rejected in default mode: %q/%q", e.Type, e.Text)
	}
	if got := currentAttack(); got != "" {
		t.Fatalf("attack mode = %q, want empty after rejection", got)
	}
	t.Log("REMEDIATED: setattack rejected while demo attacks are disabled")
	c.close()
}

// Demo preservation: with -allow-demo-attacks the switch still works.
func TestAuditDemoAttacksWorkWhenExplicitlyEnabled(t *testing.T) {
	resetRelayState(t)
	*demoAttacks = true
	id := mustIdentity(t, "eve")
	c := dialHandle(t)
	if got := c.login(t, id, "eve"); got.Type != "presence" {
		t.Fatalf("login failed: %q", got.Type)
	}
	if err := c.enc.Encode(Envelope{Type: "setattack", Text: "tamper"}); err != nil {
		t.Fatalf("send setattack: %v", err)
	}
	if e := c.read(t); e.Type != "attackstatus" || e.Text != "tamper" {
		t.Fatalf("attackstatus broadcast = %q/%q", e.Type, e.Text)
	}
	if got := currentAttack(); got != "tamper" {
		t.Fatalf("attack mode = %q, want tamper", got)
	}
	t.Log("demo attack switch still works when explicitly enabled")
	c.close()
}

// Finding F-03 (remediated): the attackstatus broadcast must not hold the
// global mutex, so a client that stops reading cannot stall other users.
func TestAuditBlockedBroadcastDoesNotStallGlobalLock(t *testing.T) {
	resetRelayState(t)
	*demoAttacks = true

	attacker := dialHandle(t)
	defer attacker.close()
	if got := attacker.login(t, mustIdentity(t, "attacker"), "attacker"); got.Type != "presence" {
		t.Fatalf("attacker login failed: %q", got.Type)
	}

	vID := mustIdentity(t, "victim")
	victim := dialHandle(t)
	defer victim.close()

	// Attacker triggers the broadcast but never reads the attackstatus reply.
	if err := attacker.enc.Encode(Envelope{Type: "setattack", Text: "mitm"}); err != nil {
		t.Fatalf("attacker setattack: %v", err)
	}
	time.Sleep(150 * time.Millisecond) // let the server reach the blocked write

	// Victim logs in on a goroutine. It must complete even though the attacker's
	// socket write is still blocked.
	done := make(chan struct{}, 1)
	go func() {
		var ch Envelope
		if victim.dec.Decode(&ch) != nil {
			done <- struct{}{}
			return
		}
		var chBytes []byte
		_ = json.Unmarshal(ch.Body, &chBytes)
		proof, _ := json.Marshal(vID.SignLogin(chBytes))
		_ = victim.enc.Encode(Envelope{Type: "login", From: "victim", Body: proof})
		var e Envelope
		if victim.dec.Decode(&e) == nil {
			done <- struct{}{}
		}
	}()

	select {
	case <-done:
		t.Log("REMEDIATED: victim login completed; the broadcast no longer holds the global lock")
	case <-time.After(1200 * time.Millisecond):
		t.Fatalf("victim login stalled >1.2s; global lock still held across blocking write")
	}
}

func TestAuditRelayRejectsOverlongLoginName(t *testing.T) {
	resetRelayState(t)
	id := mustIdentity(t, "alice")
	c := dialHandle(t)
	defer c.close()
	longName := strings.Repeat("a", 65)
	got := c.login(t, id, longName)
	if got.Type != "error" || !strings.Contains(got.Text, "up to 64 bytes") {
		t.Fatalf("overlong login name accepted: type=%q text=%q", got.Type, got.Text)
	}
}

func mustIdentity(t *testing.T, id string) *ys.Identity {
	t.Helper()
	i, err := ys.GenerateIdentity(id)
	if err != nil {
		t.Fatal(err)
	}
	return i
}
