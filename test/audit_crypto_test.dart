import 'dart:convert';

import 'package:flutter_test/flutter_test.dart';
import 'package:yapsafe_app/crypto/ys_crypto.dart';

// Independent audit tests (added during the YapSafe security audit). These
// exercise the production Dart crypto directly and pin cross-language vectors
// shared with the Go audit tests. No application source is modified.

Future<(YSession, YSession, Identity, Identity)> pair({
  String a = 'alice',
  String b = 'bob',
}) async {
  final alice = await Identity.generate(a);
  final bob = await Identity.generate(b);
  final (init, hello) = await Initiator.start(alice, b);
  final res = await respond(bob, {a: alice.publicKey}, hello);
  final as = await init.finish({b: bob.publicKey}, res.reply);
  return (as, res.session, alice, bob);
}

Matcher throwsSession() => throwsA(isA<SessionException>());

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  test('SEC-05 parity: HKDF-SHA256 matches RFC 5869 (same vector as Go)', () {
    final ikm = List<int>.filled(22, 0x0b);
    final salt = [
      0x00,
      0x01,
      0x02,
      0x03,
      0x04,
      0x05,
      0x06,
      0x07,
      0x08,
      0x09,
      0x0a,
      0x0b,
      0x0c,
    ];
    final info = [0xf0, 0xf1, 0xf2, 0xf3, 0xf4, 0xf5, 0xf6, 0xf7, 0xf8, 0xf9];
    final got = hex(hkdfSha256(ikm, salt, info, 42));
    expect(
      got,
      '3cb25f25faacd57a90434f64d0362f2a2d2d0a90cf1a5a4c5db02d56ecc4c5bf34007208d5b887185865',
    );
  });

  test('SEC-02 parity: AAD byte encoding matches Go for ASCII IDs', () {
    expect(
      hex(YSession.aad('alice', 'bob', 1)),
      '0005616c6963650003626f620000000000000001',
    );
  });

  test(
    'SEC-09 parity: AAD uses UTF-8 byte length, matching Go for non-ASCII IDs',
    () {
      // Go produced 0002c3a9... (byte length). This previously diverged because
      // "é".codeUnits.length == 1 while its UTF-8 encoding is 2 bytes (F-04).
      final dartHex = hex(YSession.aad('é', 'bob', 0));
      const goHex =
          '0002c3a9'
          '0003626f62'
          '0000000000000000';
      expect(dartHex, goHex);
      // ASCII encoding must remain byte-identical to the pinned vector.
      expect(
        hex(YSession.aad('alice', 'bob', 1)),
        '0005616c6963650003626f620000000000000001',
      );
    },
  );

  test(
    'SEC-01/SEC-05: both endpoints derive matching directional keys that differ',
    () async {
      final (alice, bob, _, _) = await pair();
      expect(alice.keyAB, equals(bob.keyAB));
      expect(alice.keyBA, equals(bob.keyBA));
      expect(alice.keyAB, isNot(equals(alice.keyBA)));
      expect(alice.keyAB.length, 32);
      expect(alice.keyBA.length, 32);
      expect(alice.id, equals(bob.id));
      expect(alice.id.length, 32);
    },
  );

  test(
    'SEC-01: ciphertext and wire JSON do not contain the plaintext',
    () async {
      final (alice, _, _, _) = await pair();
      const secret = 'MEET-ME-AT-THE-LIBRARY-42';
      final sent = await alice.encrypt(utf8.encode(secret));
      expect(
        utf8
            .decode(sent.wire.ciphertext, allowMalformed: true)
            .contains(secret),
        isFalse,
      );
      final json = jsonEncode(sent.wire.toJson());
      expect(json.contains(secret), isFalse);
      expect(json.contains(base64.encode(utf8.encode(secret))), isFalse);
    },
  );

  test(
    'SEC-02: tampered ciphertext, nonce, seq, from and to are rejected',
    () async {
      final (alice, bob, _, _) = await pair();
      final sent = await alice.encrypt(utf8.encode('bind me'));
      expect(
        (await bob.decrypt(sent.wire)).$1,
        utf8.encode('bind me'),
      ); // control

      final ct = List<int>.of(sent.wire.ciphertext)..[0] ^= 0x01;
      await expectLater(
        bob.decrypt(
          EncryptedMsg(
            sent.wire.from,
            sent.wire.to,
            sent.wire.seq,
            List<int>.of(sent.wire.nonce),
            ct,
          ),
        ),
        throwsSession(),
      );

      final badNonce = List<int>.of(sent.wire.nonce)..[0] ^= 0xff;
      await expectLater(
        bob.decrypt(
          EncryptedMsg(
            sent.wire.from,
            sent.wire.to,
            sent.wire.seq,
            badNonce,
            List<int>.of(sent.wire.ciphertext),
          ),
        ),
        throwsSession(),
      );

      final badSeq = await alice.encrypt(utf8.encode('seq'));
      await expectLater(
        bob.decrypt(
          EncryptedMsg(
            badSeq.wire.from,
            badSeq.wire.to,
            badSeq.wire.seq + 10,
            badSeq.wire.nonce,
            badSeq.wire.ciphertext,
          ),
        ),
        throwsSession(),
      );

      final who = await alice.encrypt(utf8.encode('who'));
      await expectLater(
        bob.decrypt(
          EncryptedMsg(
            'mallory',
            who.wire.to,
            who.wire.seq,
            who.wire.nonce,
            who.wire.ciphertext,
          ),
        ),
        throwsSession(),
      );
      await expectLater(
        bob.decrypt(
          EncryptedMsg(
            who.wire.from,
            'carol',
            who.wire.seq,
            who.wire.nonce,
            who.wire.ciphertext,
          ),
        ),
        throwsSession(),
      );
    },
  );

  test(
    'SEC-04: same-session replay rejected, repeated plaintext accepted',
    () async {
      final (alice, bob, _, _) = await pair();
      final m1 = await alice.encrypt(utf8.encode('Hello'));
      final m2 = await alice.encrypt(utf8.encode('Hello'));
      expect((await bob.decrypt(m1.wire)).$1, utf8.encode('Hello'));
      await expectLater(
        bob.decrypt(m1.wire),
        throwsSession(),
      ); // exact packet replay
      expect(
        (await bob.decrypt(m2.wire)).$1,
        utf8.encode('Hello'),
      ); // new packet, same text
      expect(m2.wire.seq, m1.wire.seq + 1);
    },
  );

  test(
    'SEC-04/SEC-05: cross-session replay rejected with fresh keys',
    () async {
      final (a1, b1, _, _) = await pair();
      final captured = await a1.encrypt(utf8.encode('session one'));
      final (a2, b2, _, _) = await pair();

      expect(
        (await b1.decrypt(captured.wire)).$1,
        utf8.encode('session one'),
      ); // control
      expect(a2.keyAB, isNot(equals(a1.keyAB)));
      expect(a2.id, isNot(equals(a1.id)));
      await expectLater(b2.decrypt(captured.wire), throwsSession());
    },
  );

  test(
    'SEC-01: GCM nonces are 12 random bytes and unique over 5000 messages',
    () async {
      final (alice, _, _, _) = await pair();
      final seen = <String>{};
      for (var i = 0; i < 5000; i++) {
        final s = await alice.encrypt(const [1]);
        expect(s.wire.nonce.length, 12);
        expect(
          seen.add(base64.encode(s.wire.nonce)),
          isTrue,
          reason: 'nonce collision at $i',
        );
      }
    },
  );

  test(
    'SEC-06: two sessions between the same identities use fresh keys',
    () async {
      final (s1, _, _, _) = await pair();
      final (s2, _, _, _) = await pair();
      expect(s1.keyAB, isNot(equals(s2.keyAB)));
      expect(s1.id, isNot(equals(s2.id)));
    },
  );

  test(
    'SEC-03: a login proof does not authenticate a different name',
    () async {
      final alice = await Identity.generate('alice');
      final ch = List<int>.generate(32, (i) => i);
      final proof = await alice.signLogin(ch);
      final sig = unb64(proof['signature'] as String);
      final pub = unb64(proof['public_key'] as String);
      expect(
        await verifyEd25519(
          pub,
          concat([utf8.encode(labelLogin), ch, utf8.encode('alice')]),
          sig,
        ),
        isTrue,
      );
      expect(
        await verifyEd25519(
          pub,
          concat([utf8.encode(labelLogin), ch, utf8.encode('bob')]),
          sig,
        ),
        isFalse,
      );
    },
  );
  test(
    'V2: tampered handshake signatures are rejected before session establishment',
    () async {
      final alice = await Identity.generate('alice');
      final bob = await Identity.generate('bob');
      final (init, hello) = await Initiator.start(alice, 'bob');
      final badHello = HandshakeMsg(
        hello.from,
        hello.to,
        hello.ephPub,
        List<int>.of(hello.sig)..[0] ^= 0x01,
      );
      await expectLater(
        respond(bob, {'alice': alice.publicKey}, badHello),
        throwsA(isA<HandshakeException>()),
      );
      final res = await respond(bob, {'alice': alice.publicKey}, hello);
      final badReply = HandshakeMsg(
        res.reply.from,
        res.reply.to,
        res.reply.ephPub,
        List<int>.of(res.reply.sig)..[0] ^= 0x01,
      );
      await expectLater(
        init.finish({'bob': bob.publicKey}, badReply),
        throwsA(isA<HandshakeException>()),
      );
    },
  );
}
