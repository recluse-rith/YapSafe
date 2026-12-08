import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:flutter/foundation.dart';
import 'package:path_provider/path_provider.dart';

import '../crypto/ys_crypto.dart';

class MessageInspector {
  final String direction; // 'sent' | 'received'
  final String keyLabel;
  final int seq;
  final List<int> nonce, tag, aad;
  final String ciphertextB64;
  final String peerFingerprint;
  MessageInspector({
    required this.direction,
    required this.keyLabel,
    required this.seq,
    required this.nonce,
    required this.tag,
    required this.aad,
    required this.ciphertextB64,
    required this.peerFingerprint,
  });
}

enum MsgKind { mine, theirs, system, error }

class ChatMessage {
  final MsgKind kind;
  final String text;
  final DateTime time;
  final MessageInspector? inspector;
  ChatMessage(this.kind, this.text, {MessageInspector? inspector})
      : time = DateTime.now(),
        inspector = inspector;
}

class HandshakeStep {
  final String title;
  final String detail;
  final DateTime time;
  HandshakeStep(this.title, this.detail) : time = DateTime.now();
}

Future<Directory> _dataDir() async {
  final d = await getApplicationSupportDirectory();
  final y = Directory('${d.path}/yapsafe');
  if (!await y.exists()) await y.create(recursive: true);
  return y;
}

Future<Map<String, List<int>>> loadIdentities() async {
  try {
    final f = File('${(await _dataDir()).path}/identities.json');
    if (!await f.exists()) return {};
    final raw = jsonDecode(await f.readAsString()) as Map<String, dynamic>;
    return raw.map((k, v) => MapEntry(k, unb64(v as String)));
  } catch (_) {
    return {};
  }
}

Future<void> saveIdentityToStore(Identity id) async {
  final all = await loadIdentities();
  all[id.id] = id.seed;
  final f = File('${(await _dataDir()).path}/identities.json');
  await f.writeAsString(jsonEncode(all.map((k, v) => MapEntry(k, b64(v)))));
}

Future<Map<String, List<int>>> loadContacts(String id) async {
  try {
    final f = File('${(await _dataDir()).path}/contacts_$id.json');
    if (!await f.exists()) return {};
    final raw = jsonDecode(await f.readAsString()) as Map<String, dynamic>;
    return raw.map((k, v) => MapEntry(k, unb64(v as String)));
  } catch (_) {
    return {};
  }
}

Future<void> saveContacts(String id, Map<String, List<int>> c) async {
  final f = File('${(await _dataDir()).path}/contacts_$id.json');
  await f.writeAsString(jsonEncode(c.map((k, v) => MapEntry(k, b64(v)))));
}

Future<Set<String>> loadVerified(String id) async {
  try {
    final f = File('${(await _dataDir()).path}/verified_$id.json');
    if (!await f.exists()) return {};
    final raw = jsonDecode(await f.readAsString()) as List<dynamic>;
    return raw.map((e) => e as String).toSet();
  } catch (_) {
    return {};
  }
}

Future<void> saveVerified(String id, Set<String> peers) async {
  final f = File('${(await _dataDir()).path}/verified_$id.json');
  await f.writeAsString(jsonEncode(peers.toList()));
}

class RelayController extends ChangeNotifier {
  Identity? identity;
  Map<String, List<int>> contacts = {};
  String myId = '';
  String peerId = '';
  String serverAddr = 'localhost:7001';

  Socket? _socket;
  StreamSubscription? _sub;

  bool connected = false;
  bool loggedIn = false;
  bool secure = false;
  bool peerOnline = false;
  String attackMode = '';
  String? status;

  YSession? _session;
  YSession? _next;
  Initiator? _pending;
  HandshakeMsg? _pendingHello; // hello received before we verified the peer
  bool get initiator => myId.compareTo(peerId) < 0;

  /// If there is exactly one other identity on this device, suggest it as peer.
  String get suggestedPeer {
    final others = storedIdentities.keys.where((k) => k != myId).toList();
    return others.length == 1 ? others.first : '';
  }

  final List<ChatMessage> messages = [];
  final List<HandshakeStep> steps = [];
  final List<String> wireLog = []; // raw envelopes, both directions
  String? handshakeVerifiedFingerprint;

  // TOFU key exchange + "require verify before chatting"
  final Set<String> verifiedPeers = {};
  bool needsVerification = false;
  bool fetchingKey = false;

  Map<String, List<int>> storedIdentities = {};

  Future<void> init() async {
    storedIdentities = await loadIdentities();
    notifyListeners();
  }

  Future<void> createIdentity(String id) async {
    final sid = id.trim();
    if (sid.isEmpty) throw Exception('enter an ID');
    final ident = await Identity.generate(sid);
    await saveIdentityToStore(ident);
    storedIdentities = await loadIdentities();
    await selectIdentity(sid);
    steps.add(HandshakeStep('Identity created',
        'Ed25519 identity key generated for "$myId". Fingerprint ${identity!.fingerprint}'));
    notifyListeners();
  }

  Future<void> selectIdentity(String id) async {
    final seed = storedIdentities[id];
    if (seed == null) throw Exception('unknown identity "$id"');
    identity = await Identity.fromSeed(id, seed);
    myId = id;
    contacts = await loadContacts(id);
    verifiedPeers
      ..clear()
      ..addAll(await loadVerified(id));
    messages.clear();
    steps.clear();
    wireLog.clear();
    secure = false;
    connected = false;
    needsVerification = false;
    fetchingKey = false;
    notifyListeners();
  }

  void signOut() {
    disconnect();
    identity = null;
    myId = '';
    contacts = {};
    verifiedPeers.clear();
    notifyListeners();
  }

  Future<void> addContact(String peer, String pubB64) async {
    final pub = unb64(pubB64.trim());
    if (pub.length != 32) throw Exception('not a valid public key (need base64 of 32 bytes)');
    contacts[peer.trim()] = pub;
    await saveContacts(myId, contacts);
    notifyListeners();
  }

  void _send(Map<String, dynamic> env) {
    if (_socket == null) return;
    final line = jsonEncode(env);
    _socket!.add(utf8.encode('$line\n'));
    wireLog.add('→ ${_short(line)}');
    notifyListeners();
  }

  String _short(String s) => s.length > 240 ? '${s.substring(0, 240)}…' : s;

  Future<void> connect({required String server, required String peer}) async {
    if (identity == null) throw Exception('create an identity first');
    await disconnect();
    peerId = peer.trim();
    serverAddr = server.trim();
    if (peerId.isEmpty) throw Exception('enter a peer ID');
    if (peerId == myId) {
      throw Exception('Peer ID must be different from your own ID ("$myId")');
    }
    messages.clear();
    steps.clear();
    wireLog.clear();
    handshakeVerifiedFingerprint = null;
    needsVerification = false;
    fetchingKey = false;
    _pendingHello = null;

    final parts = serverAddr.split(':');
    final host = parts[0].isEmpty ? 'localhost' : parts[0];
    final port = parts.length > 1 ? int.parse(parts[1]) : 7001;

    final sock = await Socket.connect(host, port, timeout: const Duration(seconds: 8));
    _socket = sock;
    connected = true;
    status = 'connected to $serverAddr';
    notifyListeners();
    _sub = sock
        .cast<List<int>>()
        .transform(utf8.decoder)
        .transform(const LineSplitter())
        .listen(_onLine, onDone: _onDisconnect, onError: (e) => _onDisconnect());
  }

  Future<void> disconnect() async {
    await _sub?.cancel();
    _sub = null;
    try {
      await _socket?.close();
    } catch (_) {}
    _socket = null;
    connected = false;
    loggedIn = false;
    secure = false;
    _session = null;
    _next = null;
    _pending = null;
    _pendingHello = null;
    needsVerification = false;
    fetchingKey = false;
    notifyListeners();
  }

  void _onDisconnect() {
    if (!connected) return;
    connected = false;
    loggedIn = false;
    secure = false;
    status = 'disconnected from relay';
    notifyListeners();
  }

  Future<void> _chain = Future.value();
  void _onLine(String line) {
    _chain = _chain.then((_) => _handle(line));
  }

  Future<void> _handle(String line) async {
    if (line.trim().isEmpty) return;
    wireLog.add('← ${_short(line)}');
    Map<String, dynamic> e;
    try {
      e = jsonDecode(line) as Map<String, dynamic>;
    } catch (_) {
      return;
    }
    final type = e['type'] as String? ?? '';
    final from = e['from'] as String? ?? '';
    final text = e['text'] as String? ?? '';
    final body = e['body'];

    switch (type) {
      case 'challenge':
        final challenge = unb64(body as String);
        final proof = await identity!.signLogin(challenge);
        _send({'type': 'login', 'from': myId, 'body': proof});
        loggedIn = true;
        status = 'logged in as $myId';
        steps.add(HandshakeStep('Relay login',
            'Signed the relay challenge with the Ed25519 identity key (proof of key ownership).'));
        notifyListeners();
        await _ensurePeerKey();
        break;
      case 'key':
        if (from == peerId && body is String) {
          contacts[peerId] = unb64(body);
          await saveContacts(myId, contacts);
          fetchingKey = false;
          _system('fetched $peerId public key from the relay (trust on first use)');
          await _afterKeyReady();
        }
        break;
      case 'online':
        if (from == peerId) {
          peerOnline = true;
          if (contacts[peerId] == null) {
            // Peer just came online and we don't have their key yet — fetch it.
            await _ensurePeerKey();
          } else if (initiator &&
              verifiedPeers.contains(peerId) &&
              !needsVerification &&
              _session == null) {
            await _startHandshake();
          }
        }
        break;
      case 'attackstatus':
        attackMode = text;
        _system('Relay attack mode: ${text.isEmpty ? "off" : text}');
        break;
      case 'reject':
        if (from == peerId) {
          _error('$from rejected the handshake: $text (unverified notice)');
        }
        break;
      case 'error':
        status = 'relay: $text';
        notifyListeners();
        break;
      case 'hello':
        await _onHello(HandshakeMsg.fromJson(body as Map<String, dynamic>));
        break;
      case 'reply':
        await _onReply(HandshakeMsg.fromJson(body as Map<String, dynamic>));
        break;
      case 'msg':
        await _onMsg(EncryptedMsg.fromJson(body as Map<String, dynamic>));
        break;
    }
    notifyListeners();
  }

  // Ask the relay for the peer's public key if we don't already store one.
  Future<void> _ensurePeerKey() async {
    if (contacts[peerId] != null) {
      await _afterKeyReady();
      return;
    }
    fetchingKey = true;
    needsVerification = false;
    status = 'fetching $peerId public key from relay…';
    _send({'type': 'getkey', 'text': peerId});
    notifyListeners();
  }

  // Decide whether we must verify the peer key before starting the handshake.
  Future<void> _afterKeyReady() async {
    fetchingKey = false;
    if (!verifiedPeers.contains(peerId)) {
      needsVerification = true;
      status = 'verify $peerId fingerprint before chatting';
      notifyListeners();
      return;
    }
    needsVerification = false;
    if (initiator) {
      await _startHandshake();
    } else {
      status = 'waiting for $peerId to start the handshake';
      notifyListeners();
    }
  }

  String? get peerFingerprint =>
      contacts[peerId] == null ? null : fingerprintOf(contacts[peerId]!);

  bool get peerVerified => verifiedPeers.contains(peerId);

  Future<void> verifyPeer() async {
    verifiedPeers.add(peerId);
    await saveVerified(myId, verifiedPeers);
    needsVerification = false;
    _system('you verified $peerId fingerprint — trusting this key');
    final h = _pendingHello;
    _pendingHello = null;
    if (h != null) {
      // The peer already tried to start; answer now that we trust their key.
      await _onHello(h);
    } else if (initiator) {
      await _startHandshake();
    } else {
      status = 'waiting for $peerId to start the handshake';
    }
    notifyListeners();
  }

  Future<void> rejectPeer() async {
    needsVerification = false;
    await disconnect();
  }

  Future<void> _startHandshake() async {
    final (in_, hello) = await Initiator.start(identity!, peerId);
    _pending = in_;
    _session = null;
    _next = null;
    secure = false;
    handshakeVerifiedFingerprint = null;
    steps.add(HandshakeStep('X25519 key exchange (init)',
        'Generated an ephemeral X25519 key pair and signed it with the Ed25519 identity key.'));
    _send({'type': 'hello', 'to': peerId, 'body': hello.toJson()});
    notifyListeners();
  }

  Future<void> _onHello(HandshakeMsg hello) async {
    if (hello.from != peerId) {
      _error('REJECTED handshake from "${hello.from}": not the person you are chatting with');
      return;
    }
    if (contacts[peerId] == null) {
      _error('REJECTED handshake from "${hello.from}": no trusted key yet');
      return;
    }
    if (!verifiedPeers.contains(peerId)) {
      // Don't drop the handshake — hold it until we verify the fingerprint.
      _pendingHello = hello;
      needsVerification = true;
      status = 'verify $peerId fingerprint to accept the handshake';
      notifyListeners();
      return;
    }
    try {
      final res = await respond(identity!, contacts, hello);
      _next = res.session;
      _send({'type': 'reply', 'to': peerId, 'body': res.reply.toJson()});
      steps.add(HandshakeStep('X25519 key exchange (resp)',
          'Verified the initiator signature against the trusted contact key, generated own X25519 pair.'));
      _system('handshake from $peerId, waiting for their confirmation');
    } catch (err) {
      _error('REJECTED handshake from "$peerId": $err');
      _send({'type': 'reject', 'to': peerId, 'text': err.toString()});
    }
    notifyListeners();
  }

  Future<void> _onReply(HandshakeMsg reply) async {
    if (_pending == null) {
      _error('REJECTED handshake reply: no handshake in progress');
      return;
    }
    try {
      final s = await _pending!.finish(contacts, reply);
      _session = s;
      _pending = null;
      _next = null;
      secure = true;
      handshakeVerifiedFingerprint = fingerprintOf(contacts[reply.from]!);
      steps.add(HandshakeStep('Signature verified',
          'Reply signature verified against trusted key. Fingerprint ${handshakeVerifiedFingerprint!}'));
      steps.add(HandshakeStep('HKDF → session keys',
          'Derived key A→B and key B→A (64 bytes) from X25519 shared secret. Each direction has its own AES-256-GCM key.'));
      final confirm = await s.encrypt(const []);
      _send({'type': 'msg', 'to': peerId, 'body': confirm.wire.toJson()});
      steps.add(HandshakeStep('Key confirmation',
          'Sent an encrypted empty message (seq 1) proving we hold the new keys.'));
      _system('secure session established with $peerId');
      notifyListeners();
    } catch (err) {
      _error('REJECTED handshake reply: $err');
      _send({'type': 'reject', 'to': peerId, 'text': err.toString()});
    }
  }

  Future<void> _onMsg(EncryptedMsg m) async {
    if (_session == null && _next == null) {
      _error('REJECTED message: no secure session yet');
      return;
    }
    List<int>? clear;
    List<int>? aadBytes;
    List<int>? tag;
    YSession? used;
    if (_next != null) {
      try {
        (clear, aadBytes, tag) = await _next!.decrypt(m);
        _session = _next;
        _next = null;
        used = _session;
        secure = true;
        handshakeVerifiedFingerprint = fingerprintOf(contacts[m.from]!);
        _system('secure session established with ${m.from} (confirmation received)');
      } catch (_) {
        clear = null;
      }
    }
    if (clear == null && _session != null) {
      try {
        (clear, aadBytes, tag) = await _session!.decrypt(m);
        used = _session;
      } catch (err) {
        _error('REJECTED message seq ${m.seq}: $err');
        return;
      }
    }
    if (clear == null) {
      _error('REJECTED message seq ${m.seq}: decryption failed');
      return;
    }
    if (clear.isEmpty) {
      secure = true;
      if (handshakeVerifiedFingerprint == null) {
        handshakeVerifiedFingerprint = fingerprintOf(contacts[m.from]!);
      }
      notifyListeners();
      return;
    }
    messages.add(ChatMessage(
      MsgKind.theirs,
      utf8.decode(clear),
      inspector: MessageInspector(
        direction: 'received',
        keyLabel: used!.recvKeyLabel,
        seq: m.seq,
        nonce: m.nonce,
        tag: tag!,
        aad: aadBytes!,
        ciphertextB64: b64(m.ciphertext),
        peerFingerprint: fingerprintOf(contacts[m.from] ?? const []),
      ),
    ));
    notifyListeners();
  }

  Future<void> sendText(String text) async {
    final s = _session;
    if (s == null || text.trim().isEmpty) return;
    final sent = await s.encrypt(utf8.encode(text));
    _send({'type': 'msg', 'to': peerId, 'body': sent.wire.toJson()});
    messages.add(ChatMessage(
      MsgKind.mine,
      text,
      inspector: MessageInspector(
        direction: 'sent',
        keyLabel: s.sendKeyLabel,
        seq: sent.wire.seq,
        nonce: sent.wire.nonce,
        tag: sent.tag,
        aad: sent.aad,
        ciphertextB64: b64(sent.wire.ciphertext),
        peerFingerprint: handshakeVerifiedFingerprint ?? '',
      ),
    ));
    notifyListeners();
  }

  void setAttack(String mode) {
    _send({'type': 'setattack', 'text': mode});
    status = 'requested relay attack mode: ${mode.isEmpty ? "off" : mode}';
    notifyListeners();
  }

  void destroyKeys() {
    _session = null;
    _next = null;
    secure = false;
    _system('🔒 Session keys destroyed. Captured ciphertext can no longer be decrypted (forward secrecy).');
    notifyListeners();
  }

  void _system(String s) {
    messages.add(ChatMessage(MsgKind.system, s));
    notifyListeners();
  }

  void _error(String s) {
    messages.add(ChatMessage(MsgKind.error, s));
    status = s;
    notifyListeners();
  }
}
