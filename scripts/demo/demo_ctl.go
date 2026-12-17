// Demo-only fault controller for the isolated YapSafe GUI demonstration relay.
//
// It logs in with a throwaway identity and sends the relay's existing
// `setattack` control envelope. The target relay must have been started with
// `-allow-demo-attacks`; normal relays reject this command.
package main

import (
	"bufio"
	"crypto/rand"
	"encoding/hex"
	"encoding/json"
	"errors"
	"flag"
	"fmt"
	"net"
	"os"
	"strings"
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

func main() {
	server := flag.String("server", "10.211.55.2:17001", "isolated demo relay host:port")
	flag.Usage = func() {
		fmt.Fprintf(flag.CommandLine.Output(),
			"usage: %s -server 10.211.55.2:17001 <tamper|mitm|replay|clear>\n", os.Args[0])
		flag.PrintDefaults()
	}
	flag.Parse()
	if flag.NArg() != 1 {
		flag.Usage()
		os.Exit(2)
	}
	mode := strings.TrimSpace(flag.Arg(0))
	if mode == "clear" {
		mode = ""
	}
	switch mode {
	case "", "tamper", "mitm", "replay":
	default:
		fmt.Fprintf(os.Stderr, "unknown fault mode %q (use tamper, mitm, replay or clear)\n", mode)
		os.Exit(2)
	}
	if err := run(*server, mode); err != nil {
		fmt.Fprintln(os.Stderr, "demo-ctl:", err)
		os.Exit(1)
	}
}

func run(server, mode string) error {
	conn, err := net.DialTimeout("tcp", server, 3*time.Second)
	if err != nil {
		return fmt.Errorf("cannot reach demo relay at %s: %w", server, err)
	}
	defer conn.Close()
	_ = conn.SetDeadline(time.Now().Add(8 * time.Second))
	enc := json.NewEncoder(conn)
	sc := bufio.NewScanner(conn)
	sc.Buffer(make([]byte, 4*1024), 64*1024)

	read := func() (Envelope, error) {
		if !sc.Scan() {
			if err := sc.Err(); err != nil {
				return Envelope{}, err
			}
			return Envelope{}, errors.New("relay closed the connection")
		}
		var e Envelope
		if err := json.Unmarshal(sc.Bytes(), &e); err != nil {
			return Envelope{}, fmt.Errorf("bad relay response: %w", err)
		}
		return e, nil
	}

	ch, err := read()
	if err != nil {
		return err
	}
	if ch.Type != "challenge" || json.Unmarshal(ch.Body, new([]byte)) != nil {
		return errors.New("relay did not send a login challenge")
	}
	var challenge []byte
	_ = json.Unmarshal(ch.Body, &challenge)

	var suffix [4]byte
	if _, err := rand.Read(suffix[:]); err != nil {
		return err
	}
	me, err := ys.GenerateIdentity("demo-ctl-" + hex.EncodeToString(suffix[:]))
	if err != nil {
		return err
	}
	proof, _ := json.Marshal(me.SignLogin(challenge))
	if err := enc.Encode(Envelope{Type: "login", From: me.ID, Body: proof}); err != nil {
		return err
	}
	for {
		e, err := read()
		if err != nil {
			return err
		}
		switch e.Type {
		case "presence":
			// Logged in. Ask the isolated relay to change its fault mode.
			if err := enc.Encode(Envelope{Type: "setattack", Text: mode}); err != nil {
				return err
			}
		case "error":
			if strings.Contains(e.Text, "demo attacks are disabled") {
				return errors.New("demo attacks are disabled on this relay (start the isolated demo relay with -allow-demo-attacks)")
			}
			return fmt.Errorf("relay error: %s", e.Text)
		case "attackstatus":
			if e.Text != mode {
				return fmt.Errorf("relay reported mode %q, wanted %q", e.Text, mode)
			}
			label := mode
			if label == "" {
				label = "clear (normal forwarding)"
			}
			fmt.Printf("Relay confirmed attack mode: %s\n", label)
			return nil
		}
	}
}
