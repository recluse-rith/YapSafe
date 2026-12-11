import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:math';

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

/// A real, structured event emitted by the protocol engine. Consumed by the
/// Connection Explorer and Security Dashboard. Never contains secrets.
class CryptoEvent {
  final String type; // e.g. SESSION_ESTABLISHED
  final String phase; // Network / Approval / Handshake / Messaging
  final String summary;
  final Map<String, dynamic> data; // public, non-secret metadata only
  final String? explain; // educational one-liner
  final bool? ok; // true = success, false = rejected/failed, null = neutral
  final DateTime time;
  CryptoEvent(this.type, this.phase, this.summary,
      {this.data = const {}, this.explain, this.ok})
      : time = DateTime.now();
}

const labelConnReq = 'YapSafe-v1|connreq';
const labelConnAccept = 'YapSafe-v1|connaccept';

List<int> randomBytes(int n) {
  final r = Random.secure();
  return List<int>.generate(n, (_) => r.nextInt(256));
}

List<int> tsBe8(int millis) =>
    [for (var i = 7; i >= 0; i--) (millis >> (i * 8)) & 0xff];

List<int> hexToBytes(String s) => [
      for (var i = 0; i < s.length; i += 2)
        int.parse(s.substring(i, i + 2), radix: 16)
    ];

/// An inbound, authenticated connection request awaiting the user's decision.
class IncomingRequest {
  final String from;
  final String requestId; // hex
  final DateTime received;
  final bool signatureValid;
  final bool peerVerified;
  final String fingerprint;
  IncomingRequest({
    required this.from,
    required this.requestId,
    required this.signatureValid,
    required this.peerVerified,
    required this.fingerprint,
  }) : received = DateTime.now();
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

  // Authenticated connection approval (per session; a saved contact is NOT enough)
  bool approved = false; // this session was explicitly approved
  bool awaitingApproval = false; // initiator waiting for connaccept
  IncomingRequest? incomingRequest; // responder must Accept/Reject
  String? _pendingRequestId; // our outgoing request id (hex)
  DateTime? _pendingRequestAt;
  final Set<String> _seenRequestIds = {};

  // Structured, real crypto/protocol events + real counters for the dashboard.
  final List<CryptoEvent> events = [];
  int messagesEncrypted = 0;
  int messagesDecrypted = 0;
  int replayRejected = 0;
  int authFailures = 0;
  int handshakesRejected = 0;
  int requestsRejected = 0;
  DateTime? sessionStartedAt;

  void _emit(String type, String phase, String summary,
      {Map<String, dynamic> data = const {}, String? explain, bool? ok}) {
    events.add(CryptoEvent(type, phase, summary,
        data: data, explain: explain, ok: ok));
    if (events.length > 600) events.removeRange(0, 200);
  }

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
    events.clear();
    secure = false;
    connected = false;
    needsVerification = false;
    fetchingKey = false;
    _resetApproval();
    _emit('IDENTITY_LOADED', 'Identity', 'Loaded Ed25519 identity "$myId"',
        data: {'fingerprint': identity!.fingerprint},
        explain: 'Your long-term Ed25519 key proves who you are; the private key never leaves the device.');
    notifyListeners();
  }

  void _resetApproval() {
    approved = false;
    awaitingApproval = false;
    incomingRequest = null;
    _pendingRequestId = null;
    _pendingRequestAt = null;
    _seenRequestIds.clear();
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
    _resetApproval();

    final parts = serverAddr.split(':');
    final host = parts[0].isEmpty ? 'localhost' : parts[0];
    final port = parts.length > 1 ? int.parse(parts[1]) : 7001;

    final sock = await Socket.connect(host, port, timeout: const Duration(seconds: 8));
    _socket = sock;
    connected = true;
    status = 'connected to $serverAddr';
    _emit('RELAY_CONNECTED', 'Network', 'TCP connection to relay $serverAddr',
        data: {'host': host, 'port': port},
        explain: 'Both clients reach a relay over TCP. The relay only forwards bytes; it is untrusted.');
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
    if (secure) {
      _emit('SESSION_TERMINATED', 'Session', 'Session ended; keys discarded.',
          explain: 'On disconnect the session keys are dropped. Reconnecting needs fresh keys and a new approval.');
      sessionStartedAt = null;
    }
    _pending = null;
    _pendingHello = null;
    needsVerification = false;
    fetchingKey = false;
    _resetApproval();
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
        _emit('RELAY_LOGGED_IN', 'Network', 'Authenticated to relay as "$myId"',
            explain: 'The relay checks a signature over its random challenge, so a name cannot be hijacked while the real owner is registered.');
        notifyListeners();
        await _ensurePeerKey();
        break;
      case 'key':
        if (from == peerId && body is String) {
          contacts[peerId] = unb64(body);
          await saveContacts(myId, contacts);
          fetchingKey = false;
          _system('fetched $peerId public key from the relay (trust on first use)');
          _emit('PEER_KEY_FETCHED', 'Identity',
              'Fetched $peerId public key from relay',
              data: {'fingerprint': fingerprintOf(contacts[peerId]!)},
              explain: 'Keys come from the relay on first contact (TOFU). Verify the fingerprint before trusting it.');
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
              !approved &&
              _session == null) {
            await _requestConnection();
          }
        }
        break;
      case 'connreq':
        await _onConnReq(from, body as Map<String, dynamic>);
        break;
      case 'connaccept':
        await _onConnAccept(from, body as Map<String, dynamic>);
        break;
      case 'connreject':
        _pendingRequestId = null;
        awaitingApproval = false;
        requestsRejected++;
        _error('$peerId rejected your connection request: $text');
        _emit('CONNECTION_REJECTED', 'Approval', 'Peer rejected the connection request',
            ok: false,
            explain: 'Without approval no keys are derived and no messages can flow.');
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
    if (!approved) {
      if (initiator) {
        await _requestConnection();
      } else {
        status = 'waiting for $peerId to request a connection';
        notifyListeners();
      }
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
    _emit('PEER_IDENTITY_VERIFIED', 'Identity', 'Verified $peerId fingerprint',
        data: {'fingerprint': peerFingerprint ?? ''},
        explain: 'Pinning the fingerprint binds the name to a specific key, defeating relay key-substitution.');
    await _afterKeyReady();
    notifyListeners();
  }

  Future<void> rejectPeer() async {
    needsVerification = false;
    await disconnect();
  }

  // ---- Authenticated connection approval ----------------------------------
  Future<void> _requestConnection() async {
    final rid = randomBytes(16);
    final ridHex = hex(rid);
    final now = DateTime.now().millisecondsSinceEpoch;
    final msg = concat([
      utf8.encode(labelConnReq),
      rid,
      utf8.encode(myId),
      utf8.encode(peerId),
      tsBe8(now),
    ]);
    final sig = await identity!.sign(msg);
    _pendingRequestId = ridHex;
    _pendingRequestAt = DateTime.fromMillisecondsSinceEpoch(now);
    awaitingApproval = true;
    approved = false;
    _send({
      'type': 'connreq',
      'to': peerId,
      'body': {'request_id': ridHex, 'ts': now, 'signature': b64(sig)}
    });
    _emit('CONNECTION_REQUEST_SENT', 'Approval',
        'Sent an authenticated connection request to $peerId',
        data: {'request_id': ridHex},
        explain:
            'The request is signed with your Ed25519 key, so the relay cannot forge who is asking.');
    status = 'waiting for $peerId to approve the connection';
    notifyListeners();
  }

  Future<void> _onConnReq(String from, Map<String, dynamic> body) async {
    if (from != peerId) return;
    final ridHex = body['request_id'];
    final ts = (body['ts'] as num?)?.toInt() ?? 0;
    final sigB64 = body['signature'];
    final key = contacts[peerId];
    if (ridHex is! String || sigB64 is! String || key == null) return;

    final rid = hexToBytes(ridHex);
    final msg = concat([
      utf8.encode(labelConnReq),
      rid,
      utf8.encode(from),
      utf8.encode(myId),
      tsBe8(ts),
    ]);
    final ok = await verifyEd25519(key, msg, unb64(sigB64));
    final expired = (DateTime.now().millisecondsSinceEpoch - ts).abs() > 120000;
    final dup = _seenRequestIds.contains(ridHex);

    if (!ok) {
      authFailures++;
      _emit('SIGNATURE_REJECTED', 'Approval',
          'Connection request signature invalid',
          ok: false,
          explain: 'A forged request cannot produce a valid Ed25519 signature.');
      _send({'type': 'connreject', 'to': from, 'text': 'invalid request signature'});
      return;
    }
    if (expired) {
      _send({'type': 'connreject', 'to': from, 'text': 'request expired'});
      _emit('CONNECTION_EXPIRED', 'Approval', 'Ignored an expired request',
          ok: false);
      return;
    }
    if (dup) {
      _send({'type': 'connreject', 'to': from, 'text': 'duplicate request'});
      return;
    }
    _seenRequestIds.add(ridHex);
    incomingRequest = IncomingRequest(
      from: from,
      requestId: ridHex,
      signatureValid: ok,
      peerVerified: verifiedPeers.contains(from),
      fingerprint: fingerprintOf(key),
    );
    _emit('CONNECTION_REQUEST_RECEIVED', 'Approval',
        '$from requests a secure session',
        data: {
          'request_id': ridHex,
          'signature_valid': ok,
          'peer_verified': verifiedPeers.contains(from),
        },
        explain:
            'A saved contact still requires explicit approval for every new session.');
    notifyListeners();
  }

  Future<void> acceptRequest() async {
    final req = incomingRequest;
    incomingRequest = null;
    if (req == null) return;
    final rid = hexToBytes(req.requestId);
    final msg = concat([
      utf8.encode(labelConnAccept),
      rid,
      utf8.encode(myId),
      utf8.encode(req.from),
    ]);
    final sig = await identity!.sign(msg);
    _send({
      'type': 'connaccept',
      'to': req.from,
      'body': {'request_id': req.requestId, 'signature': b64(sig)}
    });
    approved = true;
    _emit('CONNECTION_APPROVED', 'Approval',
        'You approved the connection with ${req.from}',
        ok: true,
        data: {'request_id': req.requestId},
        explain:
            'Your signed approval is bound to this request id, so the relay cannot forge or replay it.');
    status = 'approved — waiting for $peerId to start the handshake';
    notifyListeners();
  }

  void rejectRequest() {
    final req = incomingRequest;
    incomingRequest = null;
    if (req == null) return;
    _send({'type': 'connreject', 'to': req.from, 'text': 'rejected by user'});
    requestsRejected++;
    _emit('CONNECTION_REJECTED', 'Approval',
        'You rejected the connection request from ${req.from}',
        ok: false);
    notifyListeners();
  }

  Future<void> _onConnAccept(String from, Map<String, dynamic> body) async {
    if (from != peerId) return;
    final key = contacts[peerId];
    final ridHex = body['request_id'];
    final sigB64 = body['signature'];
    if (key == null || ridHex is! String || sigB64 is! String) return;
    if (_pendingRequestId == null || ridHex != _pendingRequestId) {
      authFailures++;
      _emit('APPROVAL_REJECTED', 'Approval',
          'Approval did not match any pending request', ok: false);
      return;
    }
    final msg = concat([
      utf8.encode(labelConnAccept),
      hexToBytes(ridHex),
      utf8.encode(from),
      utf8.encode(myId),
    ]);
    final ok = await verifyEd25519(key, msg, unb64(sigB64));
    if (!ok) {
      authFailures++;
      _error('REJECTED approval from "$from": invalid signature (forged?)');
      _emit('SIGNATURE_REJECTED', 'Approval',
          'Approval signature invalid (possible forgery)', ok: false);
      return;
    }
    _pendingRequestId = null;
    awaitingApproval = false;
    approved = true;
    _emit('CONNECTION_APPROVED', 'Approval',
        '$from approved the connection',
        ok: true,
        data: {'signature_valid': true},
        explain:
            'The approval is authenticated with the peer key and bound to the request id.');
    await _startHandshake();
  }

  Future<void> _startHandshake() async {
    if (!approved) return; // never start a session without explicit approval
    final (in_, hello) = await Initiator.start(identity!, peerId);
    _pending = in_;
    _session = null;
    _next = null;
    secure = false;
    handshakeVerifiedFingerprint = null;
    _emit('EPHEMERAL_KEY_GENERATED', 'Handshake',
        'Generated fresh ephemeral X25519 key pair',
        data: {'eph_pub': b64(hello.ephPub)},
        explain:
            'Fresh ephemeral keys give forward secrecy: they are discarded after the session.');
    steps.add(HandshakeStep('X25519 key exchange (init)',
        'Generated an ephemeral X25519 key pair and signed it with the Ed25519 identity key.'));
    _emit('HANDSHAKE_SIGNED', 'Handshake',
        'Signed ephemeral key with Ed25519 identity',
        explain:
            'Signing the ephemeral key binds this session to your long-term identity.');
    _send({'type': 'hello', 'to': peerId, 'body': hello.toJson()});
    _emit('HANDSHAKE_SENT', 'Handshake', 'Sent signed handshake to $peerId');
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
    if (!approved) {
      // No session without explicit approval, even for a saved contact.
      handshakesRejected++;
      _error('REJECTED handshake from "$peerId": connection not approved');
      _emit('HANDSHAKE_REJECTED', 'Handshake',
          'Rejected handshake from $peerId: no approval', ok: false,
          explain: 'A stored contact does not authorize a session; approval is required each time.');
      return;
    }
    _emit('HANDSHAKE_RECEIVED', 'Handshake', 'Received signed handshake from $peerId',
        data: {'eph_pub': b64(hello.ephPub)},
        explain: 'The ephemeral public key is signed with the peer identity key.');
    try {
      final res = await respond(identity!, contacts, hello);
      _next = res.session;
      _emit('SIGNATURE_VERIFIED', 'Handshake',
          'Verified initiator Ed25519 signature', ok: true);
      _emit('EPHEMERAL_KEY_GENERATED', 'Handshake',
          'Generated responder ephemeral X25519 key pair',
          data: {'eph_pub': b64(res.reply.ephPub)});
      _emit('SHARED_SECRET_COMPUTED', 'Handshake',
          'Computed X25519 shared secret', explain:
              'X25519 lets both sides derive the same secret without sending it.');
      _emit('SESSION_KEYS_DERIVED', 'Handshake',
          'Derived directional AES-256-GCM keys with HKDF-SHA256', explain:
              'Two separate keys (A→B and B→A) prevent nonce/key reuse across directions.');
      _send({'type': 'reply', 'to': peerId, 'body': res.reply.toJson()});
      _emit('HANDSHAKE_SENT', 'Handshake', 'Sent signed handshake reply');
      steps.add(HandshakeStep('X25519 key exchange (resp)',
          'Verified the initiator signature against the trusted contact key, generated own X25519 pair.'));
      _system('handshake from $peerId, waiting for their confirmation');
    } catch (err) {
      authFailures++;
      _error('REJECTED handshake from "$peerId": $err');
      _emit('AUTHENTICATION_FAILED', 'Handshake',
          'Handshake rejected from $peerId', ok: false, data: {'reason': '$err'});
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
      sessionStartedAt = DateTime.now();
      handshakeVerifiedFingerprint = fingerprintOf(contacts[reply.from]!);
      _emit('SIGNATURE_VERIFIED', 'Handshake',
          'Verified responder Ed25519 signature', ok: true);
      _emit('SHARED_SECRET_COMPUTED', 'Handshake',
          'Computed X25519 shared secret');
      _emit('SESSION_KEYS_DERIVED', 'Handshake',
          'Derived directional AES-256-GCM keys with HKDF-SHA256');
      steps.add(HandshakeStep('Signature verified',
          'Reply signature verified against trusted key. Fingerprint ${handshakeVerifiedFingerprint!}'));
      steps.add(HandshakeStep('HKDF → session keys',
          'Derived key A→B and key B→A (64 bytes) from X25519 shared secret. Each direction has its own AES-256-GCM key.'));
      final confirm = await s.encrypt(const []);
      _send({'type': 'msg', 'to': peerId, 'body': confirm.wire.toJson()});
      _emit('KEY_CONFIRMATION_SENT', 'Handshake',
          'Sent encrypted key-confirmation (empty message, seq 1)');
      steps.add(HandshakeStep('Key confirmation',
          'Sent an encrypted empty message (seq 1) proving we hold the new keys.'));
      _emit('SESSION_ESTABLISHED', 'Session',
          'Secure session established with $peerId', ok: true,
          data: {'fingerprint': handshakeVerifiedFingerprint},
          explain:
              'Keys are confirmed and the session is active. Messages are now end-to-end encrypted.');
      _system('secure session established with $peerId');
      notifyListeners();
    } catch (err) {
      handshakesRejected++;
      _error('REJECTED handshake reply: $err');
      _emit('AUTHENTICATION_FAILED', 'Handshake',
          'Handshake reply rejected', ok: false, data: {'reason': '$err'});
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
        sessionStartedAt = DateTime.now();
        handshakeVerifiedFingerprint = fingerprintOf(contacts[m.from]!);
        _emit('KEY_CONFIRMATION_VERIFIED', 'Handshake',
            'Verified peer key confirmation', ok: true,
            explain:
                'A message that decrypts under the new keys proves the peer holds them.');
        _emit('SESSION_ESTABLISHED', 'Session',
            'Secure session established with ${m.from}', ok: true,
            data: {'fingerprint': handshakeVerifiedFingerprint});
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
        final msg = err.toString();
        if (msg.contains('replayed') || msg.contains('seq too old')) {
          replayRejected++;
          _emit('REPLAY_REJECTED', 'Messaging',
              'Rejected replayed message seq ${m.seq}', ok: false,
              explain:
                  'Sequence numbers in the AAD and a last-seen check stop replays.');
        } else {
          authFailures++;
          _emit('AUTHENTICATION_FAILED', 'Messaging',
              'Rejected message seq ${m.seq} (bad tag / tampered)', ok: false);
        }
        _error('REJECTED message seq ${m.seq}: $msg');
        return;
      }
    }
    if (clear == null) {
      authFailures++;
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
    messagesDecrypted++;
    _emit('MESSAGE_AUTHENTICATED', 'Messaging',
        'Authenticated message seq ${m.seq}', ok: true,
        data: {'seq': m.seq, 'bytes': clear.length});
    _emit('MESSAGE_DECRYPTED', 'Messaging', 'Decrypted message seq ${m.seq}',
        data: {'seq': m.seq});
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
    messagesEncrypted++;
    _emit('MESSAGE_ENCRYPTED', 'Messaging',
        'Encrypted message seq ${sent.wire.seq} with ${s.sendKeyLabel}',
        data: {
          'seq': sent.wire.seq,
          'plaintext_bytes': utf8.encode(text).length,
          'ciphertext_bytes': sent.wire.ciphertext.length,
          'nonce': b64(sent.wire.nonce),
        },
        explain:
            'AES-256-GCM produces ciphertext plus a 16-byte tag; the seq is bound in the AAD.');
    _send({'type': 'msg', 'to': peerId, 'body': sent.wire.toJson()});
    _emit('PACKET_SENT', 'Network', 'Sent encrypted packet seq ${sent.wire.seq}',
        data: {'seq': sent.wire.seq});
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
    approved = false;
    sessionStartedAt = null;
    _emit('SESSION_TERMINATED', 'Session',
        'Session keys destroyed (forward secrecy demo)', ok: true,
        explain:
            'Captured ciphertext from this session can no longer be decrypted.');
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
