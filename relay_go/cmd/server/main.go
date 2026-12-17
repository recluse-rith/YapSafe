package main

import (
	"bufio"
	"crypto/ecdh"
	"crypto/rand"
	"encoding/json"
	"flag"
	"log"
	"net"
	"sync"
	"time"

	ys "yapsafe/crypto"
)

type Envelope struct {
	Type string          `json:"type"`
	From string          `json:"from,omitempty"`
	To   string          `json:"to,omitempty"`
	Body json.RawMessage `json:"body,omitempty"`
	Text string          `json:"text,omitempty"`
}

type conn struct {
	mu  sync.Mutex
	enc *json.Encoder
}

func (c *conn) send(e Envelope) {
	c.mu.Lock()
	defer c.mu.Unlock()
	c.enc.Encode(e)
}

var (
	mu         sync.Mutex
	users      = map[string]*conn{}
	known      ys.Contacts // name -> first key that logged in with it (trust on first use)
	usersFile  = flag.String("users", "relay-users.json", "file that remembers each user's key")
	attackFlag = flag.String("attack", "", "act maliciously: tamper, replay or mitm")
	// Demo attacks let a client trigger the relay's built-in tamper/replay/mitm
	// behaviour. They are off by default so a normal client cannot sabotage other
	// users' sessions (F-02); enable only for controlled demonstrations.
	demoAttacks = flag.Bool("allow-demo-attacks", false, "allow a logged-in client to toggle the demo attack mode")
	attackMode  string
)

func currentAttack() string {
	mu.Lock()
	defer mu.Unlock()
	return attackMode
}

func setAttack(m string) {
	mu.Lock()
	attackMode = m
	mu.Unlock()
}

func main() {
	addr := flag.String("addr", ":7001", "listen address")
	flag.Parse()
	var err error
	if known, err = ys.LoadContacts(*usersFile); err != nil {
		log.Fatal(err)
	}
	if *attackFlag != "" && *attackFlag != "tamper" && *attackFlag != "replay" && *attackFlag != "mitm" {
		log.Fatalf("unknown -attack %q (use tamper, replay or mitm)", *attackFlag)
	}
	setAttack(*attackFlag)
	var ln net.Listener
	ln, err = net.Listen("tcp", *addr)
	if err != nil {
		log.Fatal(err)
	}
	log.Printf("relay listening on %s (attack mode: %q)", *addr, currentAttack())
	for {
		nc, err := ln.Accept()
		if err != nil {
			log.Print(err)
			continue
		}
		go handle(nc)
	}
}

func handle(nc net.Conn) {
	defer nc.Close()
	c := &conn{enc: json.NewEncoder(nc)}
	sc := bufio.NewScanner(nc)
	sc.Buffer(make([]byte, 64*1024), 1024*1024)

	challenge := make([]byte, 32)
	if _, err := rand.Read(challenge); err != nil {
		log.Print(err)
		return
	}
	body, _ := json.Marshal(challenge)
	c.send(Envelope{Type: "challenge", Body: body})

	var login Envelope
	var proof ys.LoginProof
	if !sc.Scan() || json.Unmarshal(sc.Bytes(), &login) != nil || login.Type != "login" || login.From == "" || len(login.From) > 64 ||
		json.Unmarshal(login.Body, &proof) != nil || !ys.VerifyLogin(login.From, challenge, &proof) {
		c.send(Envelope{Type: "error", Text: "first message must be a login (name up to 64 bytes) signed with your identity key"})
		return
	}
	name := login.From
	mu.Lock()
	if k, ok := known[name]; ok && !k.Equal(proof.PublicKey) {
		mu.Unlock()
		log.Printf("REJECTED login as %q: key does not match the one first used with that name", name)
		c.send(Envelope{Type: "error", Text: name + " is registered with a different key"})
		return
	} else if !ok {
		known[name] = proof.PublicKey
		if err := known.Save(*usersFile); err != nil {
			log.Printf("cannot save %s: %v", *usersFile, err)
		}
	}
	users[name] = c
	others := []*conn{}
	online := []string{}
	for n, o := range users {
		if n != name {
			others = append(others, o)
			online = append(online, n)
		}
	}
	mu.Unlock()
	log.Printf("%s logged in", name)
	// Reply to the new client first: notifying an existing peer that stops
	// reading must not delay the login response.
	presence, _ := json.Marshal(online)
	c.send(Envelope{Type: "presence", Body: presence})
	for _, o := range others {
		o.send(Envelope{Type: "online", From: name})
	}

	for sc.Scan() {
		var e Envelope
		if err := json.Unmarshal(sc.Bytes(), &e); err != nil {
			c.send(Envelope{Type: "error", Text: "bad JSON"})
			continue
		}
		if e.Type == "getkey" {
			target := e.Text
			mu.Lock()
			k, ok := known[target]
			mu.Unlock()
			if !ok {
				c.send(Envelope{Type: "error", Text: "no key known for " + target + " yet (they must log in once)"})
				continue
			}
			b, _ := json.Marshal(k)
			c.send(Envelope{Type: "key", From: target, Body: b})
			continue
		}
		if e.Type == "setattack" {
			m := e.Text
			if m != "" && m != "tamper" && m != "replay" && m != "mitm" {
				c.send(Envelope{Type: "error", Text: "unknown attack mode"})
				continue
			}
			if !*demoAttacks {
				log.Printf("REJECTED setattack %q from %s: demo attacks disabled (start relay with -allow-demo-attacks)", m, name)
				c.send(Envelope{Type: "error", Text: "demo attacks are disabled on this relay"})
				continue
			}
			setAttack(m)
			log.Printf("attack mode set to %q by %s", m, name)
			// Snapshot targets under the lock, then broadcast without holding it so
			// a slow/non-reading client cannot stall every other user (F-03).
			mu.Lock()
			targets := make([]*conn, 0, len(users))
			for _, o := range users {
				targets = append(targets, o)
			}
			mu.Unlock()
			for _, o := range targets {
				o.send(Envelope{Type: "attackstatus", Text: m})
			}
			continue
		}
		e.From = name
		log.Printf("%s -> %s [%s] %s", e.From, e.To, e.Type, e.Body)
		forward(c, e)
	}

	mu.Lock()
	removed := users[name] == c
	if removed {
		delete(users, name)
	}
	remaining := []*conn{}
	if removed {
		for n, o := range users {
			if n != name {
				remaining = append(remaining, o)
			}
		}
	}
	mu.Unlock()
	for _, o := range remaining {
		o.send(Envelope{Type: "offline", From: name})
	}
	log.Printf("%s disconnected", name)
}

func forward(sender *conn, e Envelope) {
	mu.Lock()
	dst := users[e.To]
	mu.Unlock()
	if dst == nil {
		sender.send(Envelope{Type: "offline", From: e.To})
		return
	}

	mode := currentAttack()
	switch {
	case mode == "tamper" && e.Type == "msg":
		var m ys.Message
		if json.Unmarshal(e.Body, &m) == nil && len(m.Ciphertext) > 0 {
			m.Ciphertext[0] ^= 1
			e.Body, _ = json.Marshal(m)
			log.Printf("   ATTACK: flipped one ciphertext bit")
		}
	case mode == "mitm" && (e.Type == "hello" || e.Type == "reply"):
		var h ys.HandshakeMsg
		if json.Unmarshal(e.Body, &h) == nil {
			eph, _ := ecdh.X25519().GenerateKey(rand.Reader)
			h.EphPub = eph.PublicKey().Bytes()
			e.Body, _ = json.Marshal(h)
			log.Printf("   ATTACK: replaced the ephemeral key with the server's own")
		}
	case mode == "replay" && e.Type == "msg":
		dst.send(e)
		time.Sleep(500 * time.Millisecond)
		log.Printf("   ATTACK: sending the same message again")
	}
	dst.send(e)
}
