import 'dart:convert';
import 'dart:math';
import 'dart:typed_data';

import 'package:crypto/crypto.dart' as crypto;
import 'package:cryptography/cryptography.dart';

// ---------------------------------------------------------------------------
// This mirrors the Go package `yapsafe/crypto` byte-for-byte so a Flutter
// client can talk to the Go relay (and even the Go CLI client).
// ---------------------------------------------------------------------------

const labelLogin = 'YapSafe-v1|login';
const labelInit = 'YapSafe-v1|init';
const labelResp = 'YapSafe-v1|resp';
const sessionInfo = 'YapSafe session';
// Separate HKDF info string used only to derive the public session identifier.
const sessionIdInfo = 'YapSafe session id';

String hex(List<int> b) =>
    b.map((x) => x.toRadixString(16).padLeft(2, '0')).join();

String hexSpaced(List<int> b) {
  final h = hex(b);
  final out = <String>[];
  for (var i = 0; i < h.length; i += 4) {
    out.add(h.substring(i, min(i + 4, h.length)));
  }
  return out.join(' ');
}

String b64(List<int> b) => base64.encode(b);
List<int> unb64(String s) => base64.decode(s);

List<int> concat(List<List<int>> parts) {
  final out = <int>[];
  for (final p in parts) {
    out.addAll(p);
  }
  return out;
}

/// Length-prefixed encoding (big-endian 16-bit length + bytes).
///
/// Signed protocol messages concatenate several variable-length fields; plain
/// concatenation is ambiguous (`"ab" + "c"` == `"a" + "bc"`). Prefixing every
/// field with its length makes the signed byte string unambiguous.
List<int> lp(List<int> bytes) {
  final n = bytes.length;
  if (n > 0xffff) throw ArgumentError('field too long to encode');
  return [(n >> 8) & 0xff, n & 0xff, ...bytes];
}

List<int> lpStr(String s) => lp(utf8.encode(s));

// HKDF-SHA256, identical to the Go implementation in handshake.go.
List<int> hkdfSha256(
  List<int> secret,
  List<int> salt,
  List<int> info,
  int length,
) {
  final prk = crypto.Hmac(crypto.sha256, salt).convert(secret).bytes;
  final out = <int>[];
  var t = <int>[];
  for (var i = 1; out.length < length; i++) {
    final mac = crypto.Hmac(crypto.sha256, prk);
    final data = <int>[...t, ...info, i & 0xff];
    t = mac.convert(data).bytes;
    out.addAll(t);
  }
  return out.sublist(0, length);
}

// ---------------------------------------------------------------------------
// Identity (Ed25519)
// ---------------------------------------------------------------------------
class Identity {
  final String id;
  final SimpleKeyPair keyPair;
  final List<int> seed;
  final List<int> publicKey;

  Identity._(this.id, this.keyPair, this.seed, this.publicKey);

  static Future<Identity> generate(String id) async {
    final kp = await Ed25519().newKeyPair();
    final seed = await kp.extractPrivateKeyBytes();
    final pub = (await kp.extractPublicKey()).bytes;
    return Identity._(id, kp, seed, pub);
  }

  static Future<Identity> fromSeed(String id, List<int> seed) async {
    final kp = await Ed25519().newKeyPairFromSeed(seed);
    final pub = (await kp.extractPublicKey()).bytes;
    return Identity._(id, kp, seed, pub);
  }

  String get fingerprint => fingerprintOf(publicKey);

  Future<List<int>> sign(List<int> message) async {
    final sig = await Ed25519().sign(message, keyPair: keyPair);
    return sig.bytes;
  }

  Future<Map<String, dynamic>> signLogin(List<int> challenge) async {
    final sig = await sign(
      concat([utf8.encode(labelLogin), challenge, utf8.encode(id)]),
    );
    return {'public_key': b64(publicKey), 'signature': b64(sig)};
  }

  Map<String, dynamic> toJson() => {'id': id, 'seed': b64(seed)};

  static Future<Identity> fromJson(Map<String, dynamic> j) =>
      fromSeed(j['id'] as String, unb64(j['seed'] as String));
}

String fingerprintOf(List<int> publicKey) {
  final sum = crypto.sha256.convert(publicKey).bytes;
  return hexSpaced(sum.sublist(0, 16));
}

Future<bool> verifyEd25519(
  List<int> publicKey,
  List<int> message,
  List<int> signature,
) async {
  if (publicKey.length != 32 || signature.length != 64) return false;
  try {
    return await Ed25519().verify(
      message,
      signature: Signature(
        signature,
        publicKey: SimplePublicKey(publicKey, type: KeyPairType.ed25519),
      ),
    );
  } catch (_) {
    return false;
  }
}

// ---------------------------------------------------------------------------
// Handshake messages
// ---------------------------------------------------------------------------
class HandshakeMsg {
  final String from, to;
  final List<int> ephPub, sig;
  HandshakeMsg(this.from, this.to, this.ephPub, this.sig);

  Map<String, dynamic> toJson() => {
    'from': from,
    'to': to,
    'eph_pub': b64(ephPub),
    'signature': b64(sig),
  };

  factory HandshakeMsg.fromJson(Map<String, dynamic> j) => HandshakeMsg(
    j['from'] as String,
    j['to'] as String,
    unb64(j['eph_pub'] as String),
    unb64(j['signature'] as String),
  );
}

class HandshakeException implements Exception {
  final String message;
  HandshakeException(this.message);
  @override
  String toString() => message;
}

class Initiator {
  final Identity me;
  final String peerId;
  final SimpleKeyPair eph;
  final List<int> ephPub;
  bool _done = false;
  Initiator(this.me, this.peerId, this.eph, this.ephPub);

  static Future<(Initiator, HandshakeMsg)> start(
    Identity me,
    String peerId,
  ) async {
    final eph = await X25519().newKeyPair();
    final ephPub = (await eph.extractPublicKey()).bytes;
    final sig = await me.sign(
      concat([utf8.encode(labelInit), ephPub, utf8.encode(peerId)]),
    );
    return (
      Initiator(me, peerId, eph, ephPub),
      HandshakeMsg(me.id, peerId, ephPub, sig),
    );
  }

  Future<YSession> finish(
    Map<String, List<int>> contacts,
    HandshakeMsg reply,
  ) async {
    if (_done) throw HandshakeException('handshake already finished');
    if (reply.from != peerId || reply.to != me.id) {
      throw HandshakeException('message is not addressed to me');
    }
    final peerKey = contacts[reply.from];
    if (peerKey == null) {
      throw HandshakeException(
        'peer is not a trusted contact: "${reply.from}"',
      );
    }
    final ok = await verifyEd25519(
      peerKey,
      concat([
        utf8.encode(labelResp),
        reply.ephPub,
        utf8.encode(me.id),
        ephPub,
      ]),
      reply.sig,
    );
    if (!ok) throw HandshakeException('handshake signature is invalid');

    final shared = await X25519().sharedSecretKey(
      keyPair: eph,
      remotePublicKey: SimplePublicKey(reply.ephPub, type: KeyPairType.x25519),
    );
    _done = true;
    return YSession.create(
      myId: me.id,
      peerId: peerId,
      shared: _checkShared(await shared.extractBytes()),
      ephA: ephPub,
      ephB: reply.ephPub,
      iAmInitiator: true,
    );
  }
}

class RespondResult {
  final YSession session;
  final HandshakeMsg reply;
  RespondResult(this.session, this.reply);
}

Future<RespondResult> respond(
  Identity me,
  Map<String, List<int>> contacts,
  HandshakeMsg hello,
) async {
  if (hello.to != me.id) {
    throw HandshakeException('message is not addressed to me');
  }
  final peerKey = contacts[hello.from];
  if (peerKey == null) {
    throw HandshakeException('peer is not a trusted contact: "${hello.from}"');
  }
  final ok = await verifyEd25519(
    peerKey,
    concat([utf8.encode(labelInit), hello.ephPub, utf8.encode(me.id)]),
    hello.sig,
  );
  if (!ok) throw HandshakeException('handshake signature is invalid');

  final eph = await X25519().newKeyPair();
  final ephPub = (await eph.extractPublicKey()).bytes;
  final sig = await me.sign(
    concat([
      utf8.encode(labelResp),
      ephPub,
      utf8.encode(hello.from),
      hello.ephPub,
    ]),
  );
  final reply = HandshakeMsg(me.id, hello.from, ephPub, sig);

  final shared = await X25519().sharedSecretKey(
    keyPair: eph,
    remotePublicKey: SimplePublicKey(hello.ephPub, type: KeyPairType.x25519),
  );
  final session = await YSession.create(
    myId: me.id,
    peerId: hello.from,
    shared: _checkShared(await shared.extractBytes()),
    ephA: hello.ephPub,
    ephB: ephPub,
    iAmInitiator: false,
  );
  return RespondResult(session, reply);
}

// ---------------------------------------------------------------------------
// Session (AES-256-GCM + replay protection)
// ---------------------------------------------------------------------------
class SessionException implements Exception {
  final String message;
  SessionException(this.message);
  @override
  String toString() => message;
}

class EncryptedMsg {
  final String from, to;
  final int seq;
  final List<int> nonce, ciphertext;
  EncryptedMsg(this.from, this.to, this.seq, this.nonce, this.ciphertext);

  Map<String, dynamic> toJson() => {
    'from': from,
    'to': to,
    'seq': seq,
    'nonce': b64(nonce),
    'ciphertext': b64(ciphertext),
  };

  factory EncryptedMsg.fromJson(Map<String, dynamic> j) => EncryptedMsg(
    j['from'] as String,
    j['to'] as String,
    (j['seq'] as num).toInt(),
    unb64(j['nonce'] as String),
    unb64(j['ciphertext'] as String),
  );
}

class SentMsg {
  final EncryptedMsg wire;
  final List<int> aad;
  final List<int> tag;
  SentMsg(this.wire, this.aad, this.tag);
}

class YSession {
  final String myId, peerId;
  final bool iAmInitiator;
  final List<int> keyAB, keyBA;

  /// Public, symmetric identifier for this session. Derived independently from
  /// the X25519 shared secret with a dedicated HKDF info label, so it is
  /// domain-separated from the AES keys and reveals no key material.
  final String id;

  late final SecretKey _sendKey, _recvKey;
  int _sendSeq = 0;
  int _lastSeq = 0;
  bool destroyed = false;

  YSession._(
    this.myId,
    this.peerId,
    this.iAmInitiator,
    this.keyAB,
    this.keyBA,
    this.id,
  ) {
    _sendKey = SecretKey(iAmInitiator ? keyAB : keyBA);
    _recvKey = SecretKey(iAmInitiator ? keyBA : keyAB);
  }

  /// Marks this session destroyed so subsequent encrypt/decrypt calls fail,
  /// and best-effort clears raw key byte buffers.
  void destroy() {
    destroyed = true;
    keyAB.fillRange(0, keyAB.length, 0);
    keyBA.fillRange(0, keyBA.length, 0);
  }

  static Future<YSession> create({
    required String myId,
    required String peerId,
    required List<int> shared,
    required List<int> ephA,
    required List<int> ephB,
    required bool iAmInitiator,
  }) async {
    final salt = concat([ephA, ephB]);
    final okm = hkdfSha256(shared, salt, utf8.encode(sessionInfo), 64);
    // A distinct HKDF output; both endpoints derive the same value.
    final sidBytes = hkdfSha256(shared, salt, utf8.encode(sessionIdInfo), 16);
    final sid = hex(sidBytes);
    return YSession._(
      myId,
      peerId,
      iAmInitiator,
      okm.sublist(0, 32),
      okm.sublist(32, 64),
      sid,
    );
  }

  String get sendKeyLabel => iAmInitiator ? 'key A→B' : 'key B→A';
  String get recvKeyLabel => iAmInitiator ? 'key B→A' : 'key A→B';

  static List<int> aad(String from, String to, int seq) {
    final b = BytesBuilder();
    // Length prefixes are UTF-8 byte counts, matching the Go relay
    // (uint16(len(from))). Using codeUnits.length here would break AEAD
    // authentication across implementations for non-ASCII IDs.
    final fromBytes = utf8.encode(from);
    final lenF = fromBytes.length;
    b.add([(lenF >> 8) & 0xff, lenF & 0xff]);
    b.add(fromBytes);
    final toBytes = utf8.encode(to);
    final lenT = toBytes.length;
    b.add([(lenT >> 8) & 0xff, lenT & 0xff]);
    b.add(toBytes);
    final s = seq;
    for (var i = 7; i >= 0; i--) {
      b.add([(s >> (i * 8)) & 0xff]);
    }
    return b.toBytes();
  }

  Future<SentMsg> encrypt(List<int> plaintext) async {
    if (destroyed) throw SessionException('session keys were destroyed');
    _sendSeq++;
    final aadBytes = aad(myId, peerId, _sendSeq);
    final nonce = _randomBytes(12);
    final box = await AesGcm.with256bits().encrypt(
      plaintext,
      secretKey: _sendKey,
      nonce: nonce,
      aad: aadBytes,
    );
    final ct = <int>[...box.cipherText, ...box.mac.bytes];
    return SentMsg(
      EncryptedMsg(myId, peerId, _sendSeq, nonce, ct),
      aadBytes,
      box.mac.bytes,
    );
  }

  Future<(List<int>, List<int> aadBytes, List<int> tag)> decrypt(
    EncryptedMsg m,
  ) async {
    if (destroyed) throw SessionException('session keys were destroyed');
    if (m.from != peerId || m.to != myId) {
      throw SessionException('message is not addressed to me');
    }
    if (m.seq <= _lastSeq) {
      throw SessionException('replayed or out-of-order message (seq too old)');
    }
    if (m.ciphertext.length < 16) {
      throw SessionException('decryption failed (too short)');
    }
    final aadBytes = aad(m.from, m.to, m.seq);
    final mac = m.ciphertext.sublist(m.ciphertext.length - 16);
    final ct = m.ciphertext.sublist(0, m.ciphertext.length - 16);
    try {
      final clear = await AesGcm.with256bits().decrypt(
        SecretBox(ct, nonce: m.nonce, mac: Mac(mac)),
        secretKey: _recvKey,
        aad: aadBytes,
      );
      _lastSeq = m.seq;
      return (clear, aadBytes, mac);
    } catch (_) {
      throw SessionException(
        'decryption failed (GCM tag invalid): message was tampered with or used the wrong key',
      );
    }
  }
}

List<int> _checkShared(List<int> shared) {
  if (shared.every((b) => b == 0)) {
    throw HandshakeException('bad ephemeral key');
  }
  return shared;
}

List<int> _randomBytes(int n) {
  final rnd = Random.secure();
  return List<int>.generate(n, (_) => rnd.nextInt(256));
}
