import 'dart:convert';
import 'package:cryptography/cryptography.dart';

import 'ys_crypto.dart';

// ---------------------------------------------------------------------------
// Security Lab engine.
//
// Every experiment runs the *real* protocol code (X25519, Ed25519, HKDF,
// AES-256-GCM, sequence checks) against an isolated in-process session. Nothing
// here touches a live conversation, the relay controller or stored contacts.
// ---------------------------------------------------------------------------

enum LabStatus { ok, fail, info }

class LabStep {
  final LabStatus status;
  final String title;
  final String? detail; // public packet data / numbers (never secrets)
  const LabStep(this.status, this.title, {this.detail});
}

class LabResult {
  final String title;
  final List<LabStep> steps;
  final String verdict;
  final bool attackRejected;
  const LabResult({
    required this.title,
    required this.steps,
    required this.verdict,
    required this.attackRejected,
  });
}

class Laboratory {
  Laboratory._();

  /// Builds a genuine Alice↔Bob session with real keys and a real handshake.
  static Future<({YSession alice, YSession bob, Identity a, Identity b})>
      _isolatedPair() async {
    final a = await Identity.generate('lab-alice');
    final b = await Identity.generate('lab-bob');
    final (init, hello) = await Initiator.start(a, 'lab-bob');
    final res = await respond(b, {'lab-alice': a.publicKey}, hello);
    final alice =
        await init.finish({'lab-bob': b.publicKey}, res.reply);
    return (alice: alice, bob: res.session, a: a, b: b);
  }

  static String _short(String s, [int n = 64]) =>
      s.length <= n ? s : '${s.substring(0, n)}…';

  static String _packetPreview(EncryptedMsg m) =>
      '{"type":"msg","from":"${m.from}","to":"${m.to}",'
      '"seq":${m.seq},"nonce":"${_short(b64(m.nonce), 24)}",'
      '"ciphertext":"${_short(b64(m.ciphertext), 48)}"}';

  /// Modify one bit inside an authentic ciphertext and try to decrypt it.
  static Future<LabResult> tamper() async {
    final p = await _isolatedPair();
    const plaintext = 'Transfer 100 to Bob';
    final sent = await p.alice.encrypt(utf8.encode(plaintext));
    final steps = <LabStep>[
      LabStep(LabStatus.info, 'Isolated session created',
          detail: 'session id ${p.alice.id}'),
      LabStep(LabStatus.info, 'Plaintext', detail: plaintext),
      LabStep(LabStatus.info, 'Sequence number', detail: '${sent.wire.seq}'),
      LabStep(LabStatus.info, 'Nonce (12 B)', detail: b64(sent.wire.nonce)),
      LabStep(LabStatus.info, 'AAD (from,to,seq)', detail: b64(sent.aad)),
      LabStep(LabStatus.info, 'Authentic packet',
          detail: _packetPreview(sent.wire)),
    ];

    // Sanity: the authentic packet decrypts.
    final okClear = await p.bob.decrypt(sent.wire);
    steps.add(LabStep(LabStatus.ok, 'Authentic decryption succeeds',
        detail: 'plaintext recovered: "${utf8.decode(okClear.$1)}"'));

    // Attacker flips one ciphertext bit (classic in-transit tampering).
    final modified = List<int>.of(sent.wire.ciphertext);
    final flipAt = modified.length > 4 ? 4 : 0;
    modified[flipAt] ^= 0x01;
    final forged = EncryptedMsg(
        sent.wire.from, sent.wire.to, sent.wire.seq, sent.wire.nonce, modified);
    steps.add(LabStep(LabStatus.info, 'Tampered packet',
        detail: _packetPreview(forged)));
    steps.add(LabStep(LabStatus.info,
        'Bit flipped at ciphertext byte $flipAt',
        detail:
            'before ${sent.wire.ciphertext[flipAt]} → after ${modified[flipAt]}'));

    var rejected = false;
    try {
      await p.bob.decrypt(forged);
    } on SessionException catch (e) {
      rejected = true;
      steps.add(LabStep(LabStatus.fail, 'Authenticated decryption rejected',
          detail: e.message));
    }
    steps.add(LabStep(rejected ? LabStatus.ok : LabStatus.fail,
        rejected
            ? 'Attack rejected: the GCM tag did not verify'
            : 'FAIL: tampered message was accepted'));
    return LabResult(
      title: 'Message tampering',
      steps: steps,
      verdict: rejected
          ? 'AES-256-GCM authenticates the whole packet. Changing even one bit makes the tag check fail, so the receiver discards the message.'
          : 'The tampered message was accepted — this would be a real vulnerability.',
      attackRejected: rejected,
    );
  }

  /// Show that repeated *plaintext* is fine, but a reused *encrypted packet*
  /// (same sequence number) is rejected.
  static Future<LabResult> replay() async {
    final p = await _isolatedPair();
    final steps = <LabStep>[
      LabStep(LabStatus.info, 'Isolated session created',
          detail: 'session id ${p.alice.id}'),
    ];

    final first = await p.alice.encrypt(utf8.encode('Hello'));
    final plain1 = utf8.decode((await p.bob.decrypt(first.wire)).$1);
    steps.add(LabStep(LabStatus.ok,
        'Legitimate message #1 accepted (seq ${first.wire.seq})',
        detail: 'plaintext "$plain1" · ${_packetPreview(first.wire)}'));

    final second = await p.alice.encrypt(utf8.encode('Hello'));
    final plain2 = utf8.decode((await p.bob.decrypt(second.wire)).$1);
    steps.add(LabStep(LabStatus.ok,
        'Legitimate repeated plaintext accepted (seq ${second.wire.seq})',
        detail: 'plaintext "$plain2" · ${_packetPreview(second.wire)}'));
    steps.add(const LabStep(
        LabStatus.info,
        'Repeated words are not an attack',
        detail:
            'Same text, new nonce, new sequence number → a different valid packet.'));

    // The relay attacker re-delivers the exact original encrypted packet.
    var rejected = false;
    String reason = '';
    try {
      await p.bob.decrypt(first.wire);
    } on SessionException catch (e) {
      rejected = true;
      reason = e.message;
    }
    steps.add(LabStep(rejected ? LabStatus.fail : LabStatus.ok,
        rejected
            ? 'Replayed packet seq ${first.wire.seq} rejected'
            : 'FAIL: replayed packet accepted',
        detail: rejected
            ? '$reason · ${_packetPreview(first.wire)}'
            : _packetPreview(first.wire)));
    steps.add(LabStep(rejected ? LabStatus.ok : LabStatus.fail,
        rejected
            ? 'Attack rejected: the receiver already saw seq ${first.wire.seq}'
            : 'FAIL: sequence number reuse was not detected'));
    return LabResult(
      title: 'Replay attack',
      steps: steps,
      verdict:
          'Replay protection is about reusing an encrypted packet, not repeating words. '
          'Every message is bound to a strictly increasing authenticated sequence number, '
          'so an old packet cannot be accepted twice.',
      attackRejected: rejected,
    );
  }

  /// Two substitution attempts: replacing the ephemeral handshake key, and
  /// presenting a different identity key for the same name.
  static Future<LabResult> identitySubstitution() async {
    final a = await Identity.generate('lab-alice');
    final b = await Identity.generate('lab-bob');
    final steps = <LabStep>[
      LabStep(LabStatus.info, 'Pinned identity key for lab-bob',
          detail: 'fingerprint ${b.fingerprint}'),
    ];

    // 1) Relay replaces the ephemeral X25519 key in the hello message.
    final (_, hello) = await Initiator.start(a, 'lab-bob');
    final relayKey = await X25519().newKeyPair();
    final relayPub = (await relayKey.extractPublicKey()).bytes;
    final forgedHello = HandshakeMsg(
        hello.from, hello.to, relayPub, hello.sig);
    var ephRejected = false;
    String ephReason = '';
    try {
      await respond(b, {'lab-alice': a.publicKey}, forgedHello);
    } on HandshakeException catch (e) {
      ephRejected = true;
      ephReason = e.message;
    }
    steps.add(LabStep(LabStatus.info, 'Relay-substituted ephemeral key',
        detail:
            'original ${_short(b64(hello.ephPub))} → forged ${_short(b64(relayPub))}'));
    steps.add(LabStep(ephRejected ? LabStatus.ok : LabStatus.fail,
        ephRejected
            ? 'Rejected: signature no longer matches the ephemeral key'
            : 'FAIL: substituted ephemeral key accepted',
        detail: ephReason.isEmpty ? null : ephReason));

    // 2) An attacker signs a handshake claiming to be lab-alice, but the pinned
    //    key for that name is alice's real key.
    final attacker = await Identity.generate('lab-alice');
    final (_, attackerHello) = await Initiator.start(attacker, 'lab-bob');
    steps.add(LabStep(LabStatus.info, 'Presented identity for lab-alice',
        detail:
            'pinned ${a.fingerprint}\npresented ${attacker.fingerprint}'));
    var idRejected = false;
    String idReason = '';
    try {
      await respond(b, {'lab-alice': a.publicKey}, attackerHello);
    } on HandshakeException catch (e) {
      idRejected = true;
      idReason = e.message;
    }
    steps.add(LabStep(idRejected ? LabStatus.ok : LabStatus.fail,
        idRejected
            ? 'Rejected: presented key does not match the pinned fingerprint'
            : 'FAIL: substituted identity accepted',
        detail: idReason.isEmpty ? null : idReason));

    final rejected = ephRejected && idRejected;
    steps.add(const LabStep(
        LabStatus.info,
        'First-contact limitation',
        detail:
            'Pinning only protects you once the fingerprint was verified out of band. '
            'On very first contact the key is trust-on-first-use, so an active relay '
            'could substitute its own identity before you verify.'));
    return LabResult(
      title: 'Identity substitution / MITM',
      steps: steps,
      verdict: rejected
          ? 'Both substitutions fail because the ephemeral key is signed and the identity key is pinned. '
              'Verify fingerprints out of band to make that pinning meaningful.'
          : 'A substitution was accepted — this would be a real vulnerability.',
      attackRejected: rejected,
    );
  }
}
