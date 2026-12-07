package main

import (
	"bufio"
	"crypto/ed25519"
	"encoding/base64"
	"encoding/json"
	"flag"
	"fmt"
	"net"
	"os"
	"strings"
	"sync"

	ys "yapsafe/crypto"
)
type Envelope struct {
	Type string          `json:"type"`
	From string          `json:"from,omitempty"`
	To   string          `json:"to,omitempty"`
	Body json.RawMessage `json:"body,omitempty"`
	Text string          `json:"text,omitempty"`
}

func main() {
	if len(os.Args) < 2 {
		usage()
	}
	args := os.Args[2:]
	switch os.Args[1] {
	case "init":
		cmdInit(args)
	case "add":
		cmdAdd(args)
	case "chat":
		cmdChat(args)
	default:
		usage()
	}
}

func usage() {
	fmt.Fprintln(os.Stderr, `usage:
  client init <id>
  client add -id <me> <peer> <public-key>
  client chat -id <me> -peer <peer> [-server localhost:7000]`)
	os.Exit(2)
}

func fail(format string, a ...any) {
	fmt.Fprintf(os.Stderr, format+"\n", a...)
	os.Exit(1)
}

func keyFile(id string) string      { return id + ".key" }
func contactsFile(id string) string { return id + "-contacts.json" }

func cmdInit(args []string) {
	if len(args) != 1 {
		usage()
	}
	id := args[0]
	if _, err := os.Stat(keyFile(id)); err == nil {
		fail("%s already exists; delete it first if you really want a new identity", keyFile(id))
	}
	me, err := ys.GenerateIdentity(id)
	if err != nil {
		fail("%v", err)
	}
	if err := me.Save(keyFile(id)); err != nil {
		fail("%v", err)
	}
	pub := base64.StdEncoding.EncodeToString(me.PublicKey())
	fmt.Printf("Saved your private key to %s (keep it secret).\n", keyFile(id))
	fmt.Printf("Fingerprint: %s\n", ys.Fingerprint(me.PublicKey()))
	fmt.Printf("Public key:  %s\n", pub)
	fmt.Printf("Your contact runs:  client add -id <their id> %s %s\n", id, pub)
}

func cmdAdd(args []string) {
	fs := flag.NewFlagSet("add", flag.ExitOnError)
	me := fs.String("id", "", "your user ID")
	fs.Parse(args)
	if *me == "" || fs.NArg() != 2 {
		usage()
	}
	peer, keyB64 := fs.Arg(0), fs.Arg(1)
	key, err := base64.StdEncoding.DecodeString(keyB64)
	if err != nil || len(key) != ed25519.PublicKeySize {
		fail("not a valid public key (expected base64 of 32 bytes)")
	}
	contacts, err := ys.LoadContacts(contactsFile(*me))
	if err != nil {
		fail("%v", err)
	}
	contacts[peer] = key
	if err := contacts.Save(contactsFile(*me)); err != nil {
		fail("%v", err)
	}
	fmt.Printf("Added %s to %s.\n", peer, contactsFile(*me))
	fmt.Printf("Fingerprint: %s\n", ys.Fingerprint(key))
	fmt.Printf("Check it matches what %s sees on their screen, in person.\n", peer)
}

func cmdChat(args []string) {
	fs := flag.NewFlagSet("chat", flag.ExitOnError)
	myID := fs.String("id", "", "your user ID")
	peer := fs.String("peer", "", "who to talk to")
	server := fs.String("server", "localhost:7000", "relay address")
	fs.Parse(args)
	if *myID == "" || *peer == "" {
		usage()
	}
	if *myID == *peer {
		fail("-id and -peer must be different users")
	}
	me, err := ys.LoadIdentity(keyFile(*myID))
	if err != nil {
		fail("cannot load identity (run 'client init %s' first): %v", *myID, err)
	}
	contacts, err := ys.LoadContacts(contactsFile(*myID))
	if err != nil {
		fail("%v", err)
	}
	if _, ok := contacts[*peer]; !ok {
		fmt.Printf("warning: %s is not in %s, the handshake will be rejected\n", *peer, contactsFile(*myID))
	}

	nc, err := net.Dial("tcp", *server)
	if err != nil {
		fail("cannot reach relay: %v", err)
	}
	var (
		wmu     sync.Mutex
		enc     = json.NewEncoder(nc)
		mu      sync.Mutex
		sess    *ys.Session
		pending *ys.Initiator
		next    *ys.Session // responder: new session, used once the initiator's first message decrypts with it
	)
	send := func(typ string, body any) {
		b, _ := json.Marshal(body)
		wmu.Lock()
		defer wmu.Unlock()
		if err := enc.Encode(Envelope{Type: typ, To: *peer, Body: b}); err != nil {
			fail("connection lost: %v", err)
		}
	}

	// Tells the peer why we dropped their handshake. Unauthenticated: the relay can forge or drop it, so it is only a hint.
	reject := func(err error) {
		wmu.Lock()
		defer wmu.Unlock()
		enc.Encode(Envelope{Type: "reject", To: *peer, Text: err.Error()})
	}

	initiator := me.ID < *peer
	startHandshake := func() {
		in, hello, err := ys.StartHandshake(me, *peer)
		if err != nil {
			fail("%v", err)
		}
		pending = in
		sess = nil // the peer restarted, so the old session is dead; stop sending on it
		send("hello", hello)
		fmt.Printf("* sent handshake to %s\n", *peer)
	}

	sc := bufio.NewScanner(nc)
	sc.Buffer(make([]byte, 64*1024), 1024*1024)
	var ch Envelope
	var challenge []byte
	if !sc.Scan() || json.Unmarshal(sc.Bytes(), &ch) != nil || ch.Type != "challenge" || json.Unmarshal(ch.Body, &challenge) != nil {
		fail("relay did not send a login challenge")
	}
	proof, _ := json.Marshal(me.SignLogin(challenge))
	wmu.Lock()
	enc.Encode(Envelope{Type: "login", From: me.ID, Body: proof})
	wmu.Unlock()
	fmt.Printf("Connected to %s as %s. Your fingerprint: %s\n", *server, me.ID, ys.Fingerprint(me.PublicKey()))
	if initiator {
		mu.Lock()
		startHandshake()
		mu.Unlock()
	} else {
		fmt.Printf("* waiting for %s to start the handshake\n", *peer)
	}

	go func() {
		for sc.Scan() {
			var e Envelope
			if json.Unmarshal(sc.Bytes(), &e) != nil {
				continue
			}
			mu.Lock()
			switch e.Type {
			case "online":
				if e.From == *peer && initiator {
					startHandshake()
				}
			case "reject":
				if e.From == *peer {
					fmt.Printf("!! %s rejected the handshake: %s (unverified notice from the relay)\n", e.From, e.Text)
				}
			case "error":
				fmt.Printf("* relay: %s\n", e.Text)
			case "hello":
				var h ys.HandshakeMsg
				json.Unmarshal(e.Body, &h)
				if h.From != *peer {
					fmt.Printf("!! REJECTED handshake from %q: not the person you are chatting with\n", h.From)
					break
				}
				s, reply, err := ys.Respond(me, contacts, &h)
				if err != nil {
					fmt.Printf("!! REJECTED handshake from %q: %v\n", h.From, err)
					reject(err)
					break
				}
				// Keep the current session: a replayed hello must not replace it.
				next = s
				send("reply", reply)
				fmt.Printf("* handshake from %s, waiting for their confirmation\n", h.From)
			case "reply":
				var h ys.HandshakeMsg
				json.Unmarshal(e.Body, &h)
				if pending == nil {
					fmt.Printf("!! REJECTED handshake reply: no handshake in progress\n")
					break
				}
				s, err := pending.Finish(contacts, &h)
				if err != nil {
					fmt.Printf("!! REJECTED handshake reply from %q: %v\n", h.From, err)
					reject(err)
					break
				}
				sess, pending = s, nil
				// Empty message proves to the responder that we hold the new keys.
				confirm, err := s.Encrypt(nil)
				if err != nil {
					fail("%v", err)
				}
				send("msg", confirm)
				fmt.Printf("* secure session with %s. Their fingerprint: %s\n", h.From, ys.Fingerprint(contacts[h.From]))
			case "msg":
				var m ys.Message
				json.Unmarshal(e.Body, &m)
				if sess == nil && next == nil {
					fmt.Printf("!! REJECTED message: no secure session yet\n")
					break
				}
				var text []byte
				err := ys.ErrDecrypt
				if next != nil {
					if text, err = next.Decrypt(&m); err == nil {
						sess, next = next, nil
						fmt.Printf("* secure session with %s. Their fingerprint: %s\n", m.From, ys.Fingerprint(contacts[m.From]))
					}
				}
				if err != nil && sess != nil {
					text, err = sess.Decrypt(&m)
				}
				if err != nil {
					fmt.Printf("!! REJECTED message seq %d: %v\n", m.Seq, err)
					break
				}
				if len(text) > 0 { // empty = the initiator's handshake confirmation
					fmt.Printf("%s: %s\n", m.From, text)
				}
			}
			mu.Unlock()
		}
		fmt.Println("* disconnected from relay")
		os.Exit(0)
	}()

	in := bufio.NewScanner(os.Stdin)
	for in.Scan() {
		line := strings.TrimSpace(in.Text())
		if line == "" {
			continue
		}
		mu.Lock()
		s := sess
		mu.Unlock()
		if s == nil {
			fmt.Println("* no secure session yet, wait for the handshake")
			continue
		}
		m, err := s.Encrypt([]byte(line))
		if err != nil {
			fmt.Printf("!! %v\n", err)
			continue
		}
		send("msg", m)
	}
}
