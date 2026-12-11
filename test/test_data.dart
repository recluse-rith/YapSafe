import 'dart:convert';

import 'package:flutter/material.dart';
import 'package:yapsafe_app/crypto/ys_crypto.dart';
import 'package:yapsafe_app/main.dart';
import 'package:yapsafe_app/relay/relay_controller.dart';
import 'package:yapsafe_app/ui/theme.dart';

/// A controller that looks like a live, established session. Used by widget
/// tests so the real screens can be exercised without a relay.
Future<RelayController> populatedController() async {
  final c = RelayController();
  c.identity = await Identity.generate('alice');
  c.myId = 'alice';
  c.peerId = 'bob';
  c.storedIdentities = {
    'alice': c.identity!.seed,
    'bob': List<int>.filled(32, 9),
  };
  c.contacts = {'bob': List<int>.filled(32, 7)};
  c.verifiedPeers.add('bob');
  c.connected = true;
  c.loggedIn = true;
  c.approved = true;
  c.secure = true;
  c.sessionGeneration = 1;
  c.sessionStartedAt = DateTime.now();
  c.messagesEncrypted = 3;
  c.messagesDecrypted = 2;
  c.replayRejected = 1;
  c.handshakeVerifiedFingerprint = fingerprintOf(c.contacts['bob']!);
  c.events.addAll([
    CryptoEvent('IDENTITY_LOADED', 'Identity', 'Loaded identity'),
    CryptoEvent('RELAY_CONNECTED', 'Network', 'Connected to relay'),
    CryptoEvent('RELAY_LOGGED_IN', 'Network', 'Logged in'),
    CryptoEvent('PEER_KEY_FETCHED', 'Identity', 'Fetched key',
        data: {'public_key': b64(c.contacts['bob']!), 'fingerprint': 'aa'}),
    CryptoEvent('PEER_IDENTITY_VERIFIED', 'Identity', 'Verified'),
    CryptoEvent('CONNECTION_REQUEST_SENT', 'Approval', 'Request sent',
        data: {'request_id': 'abcd', 'signature': 'c2ln'}),
    CryptoEvent('CONNECTION_APPROVED', 'Approval', 'Approved', ok: true),
    CryptoEvent('EPHEMERAL_KEY_GENERATED', 'Handshake', 'Eph key',
        data: {'eph_pub': 'ZXBo'}),
    CryptoEvent('SHARED_SECRET_COMPUTED', 'Handshake', 'Shared secret'),
    CryptoEvent('SESSION_KEYS_DERIVED', 'Handshake', 'Keys derived'),
    CryptoEvent('SESSION_ESTABLISHED', 'Session', 'Established', ok: true,
        data: {'session_id': 'deadbeef'}),
  ]);
  final ins = MessageInspector(
    direction: 'sent',
    keyLabel: 'key A→B',
    seq: 1,
    nonce: List<int>.filled(12, 1),
    tag: List<int>.filled(16, 2),
    aad: List<int>.filled(9, 3),
    ciphertextB64: base64Encode(List<int>.filled(40, 4)),
    peerFingerprint: c.handshakeVerifiedFingerprint!,
  );
  c.messages.addAll([
    ChatMessage(MsgKind.system, 'secure session established'),
    ChatMessage(MsgKind.mine, 'hello bob', inspector: ins),
    ChatMessage(MsgKind.theirs, 'hi alice'),
  ]);
  return c;
}

Widget shell(RelayController c, {bool reduceMotion = true}) => MaterialApp(
      theme: YS.theme(Brightness.dark),
      home: MainShell(
        c: c,
        reduceMotion: reduceMotion,
        onTheme: (_) {},
        onReduceMotion: (_) {},
        dark: true,
      ),
    );
