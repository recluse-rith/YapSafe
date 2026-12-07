package main

import (
	"encoding/json"
	"errors"
	"fmt"
	"os"

	ys "yapsafe/crypto"
)

func main() {
	step("1. Alice and Bob create identity keys (Ed25519)")
	alice := must(ys.GenerateIdentity("alice"))
	bob := must(ys.GenerateIdentity("bob"))
	fmt.Println("   alice fingerprint:", ys.Fingerprint(alice.PublicKey()))
	fmt.Println("   bob   fingerprint:", ys.Fingerprint(bob.PublicKey()))
	fmt.Println("   They compare fingerprints in person, then trust each other's key.")
	aliceContacts := ys.Contacts{"bob": bob.PublicKey()}
	bobContacts := ys.Contacts{"alice": alice.PublicKey()}

	step("2. Signed X25519 handshake")
	in, hello := must2(ys.StartHandshake(alice, "bob"))
	show("   alice -> bob  hello:", hello)
	bobSess, reply := must2(ys.Respond(bob, bobContacts, hello))
	show("   bob -> alice  reply:", reply)
	aliceSess := must(in.Finish(aliceContacts, reply))
	fmt.Println("   Both sides verified the other's signature and derived the same session keys.")

	step("3. Encrypted message (AES-256-GCM)")
	msg := must(aliceSess.Encrypt([]byte("meet at the library at 6")))
	show("   what the server sees:", msg)
	fmt.Printf("   bob decrypts: %q\n", must(bobSess.Decrypt(msg)))
	back := must(bobSess.Encrypt([]byte("ok, see you there")))
	fmt.Printf("   alice decrypts bob's reply: %q\n", must(aliceSess.Decrypt(back)))

	step("4. Attacks")
	m2 := must(aliceSess.Encrypt([]byte("transfer 10 euros")))
	bad := *m2
	bad.Ciphertext = append([]byte(nil), m2.Ciphertext...)
	bad.Ciphertext[0] ^= 1
	attack("Server flips one bit of the ciphertext", ys.ErrDecrypt, decryptErr(bobSess, &bad))
	must(bobSess.Decrypt(m2)) 

	m3 := must(aliceSess.Encrypt([]byte("hi")))
	bumped := *m3
	bumped.Seq += 100
	attack("Server changes the seq number (AAD)", ys.ErrDecrypt, decryptErr(bobSess, &bumped))

	attack("Server replays an old message", ys.ErrReplay, decryptErr(bobSess, m2))

	mallory := must(ys.GenerateIdentity("alice"))
	_, fake := must2(ys.StartHandshake(mallory, "bob"))
	attack("Mallory sends a hello claiming to be alice", ys.ErrBadSignature, respondErr(bob, bobContacts, fake))

	_, mitm := must2(ys.StartHandshake(mallory, "bob"))
	swapped := *hello
	swapped.EphPub = mitm.EphPub
	attack("MITM swaps alice's ephemeral key", ys.ErrBadSignature, respondErr(bob, bobContacts, &swapped))

	eve := must(ys.GenerateIdentity("eve"))
	_, eveHello := must2(ys.StartHandshake(eve, "bob"))
	attack("Unknown user eve tries to start a chat", ys.ErrUnknownPeer, respondErr(bob, bobContacts, eveHello))

	_, toCarol := must2(ys.StartHandshake(alice, "carol"))
	attack("Hello addressed to carol is delivered to bob", ys.ErrWrongRecipient, respondErr(bob, bobContacts, toCarol))

	fmt.Println("\nAll attacks were rejected.")
}

func decryptErr(s *ys.Session, m *ys.Message) error { _, err := s.Decrypt(m); return err }

func respondErr(me *ys.Identity, c ys.Contacts, h *ys.HandshakeMsg) error {
	_, _, err := ys.Respond(me, c, h)
	return err
}

func attack(name string, want, got error) {
	if !errors.Is(got, want) {
		fmt.Printf("   FAIL  %s: expected %v, got %v\n", name, want, got)
		os.Exit(1)
	}
	fmt.Printf("   BLOCKED  %s\n            -> %v\n", name, got)
}

func step(s string) { fmt.Println("\n== " + s) }

func show(label string, v any) {
	b, _ := json.Marshal(v)
	fmt.Println(label, string(b))
}

func must[T any](v T, err error) T {
	if err != nil {
		fmt.Println("error:", err)
		os.Exit(1)
	}
	return v
}

func must2[A, B any](a A, b B, err error) (A, B) {
	if err != nil {
		fmt.Println("error:", err)
		os.Exit(1)
	}
	return a, b
}
