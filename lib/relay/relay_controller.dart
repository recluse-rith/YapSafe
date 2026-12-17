import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:math';

import 'package:crypto/crypto.dart' as crypto;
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
  String text;
  final DateTime time;
  final MessageInspector? inspector;
  final String msgId;

  // Disappearing message state (Phase 7).
  final bool disappearing;
  bool revealed;
  DateTime? revealedAt;
  bool expired;

  // Encrypted file message state (Phase 6).
  final bool isFile;
  final String? fileName;
  final int? fileSize;
  final String? fileSha256;
  List<int>? fileBytes;
  bool fileSaved;

  ChatMessage(
    this.kind,
    this.text, {
    this.inspector,
    String? msgId,
    this.disappearing = false,
    this.revealed = false,
    this.revealedAt,
    this.expired = false,
    this.isFile = false,
    this.fileName,
    this.fileSize,
    this.fileSha256,
    this.fileBytes,
    this.fileSaved = false,
  }) : time = DateTime.now(),
       msgId = msgId ?? hex(randomBytes(12));
}

const Set<String> allowedFileExtensions = {'pdf', 'png', 'jpg', 'jpeg', 'txt'};
const int maxFileBytes = 5 * 1024 * 1024;
const int fileChunkSize = 256 * 1024;

/// Strips path components, traversal sequences and control characters so a
/// received filename can never escape a chosen destination directory.
String sanitizeFileName(String raw) {
  var name = raw.split(RegExp(r'[/\\]')).last;
  name = name.replaceAll(RegExp(r'[\x00-\x1f\x7f]'), '');
  while (name.startsWith('.')) {
    name = name.substring(1);
  }
  name = name.replaceAll('..', '');
  name = name.trim();
  if (name.isEmpty) name = 'file';
  if (name.length > 120) {
    final dot = name.lastIndexOf('.');
    final ext = dot > 0 && name.length - dot <= 8 ? name.substring(dot) : '';
    name = name.substring(0, 120 - ext.length) + ext;
  }
  return name;
}

class _IncomingFile {
  final String transferId;
  final String name;
  final int size;
  final String sha256;
  final int chunks;
  final List<int> buffer = [];
  int nextIndex = 0;
  _IncomingFile(
    this.transferId,
    this.name,
    this.size,
    this.sha256,
    this.chunks,
  );
}

/// A real, structured event emitted by the protocol engine. Consumed by the
/// Secure Chat handshake feed. Never contains secrets.
class CryptoEvent {
  final String type; // e.g. SESSION_ESTABLISHED
  final String phase; // Network / Approval / Handshake / Messaging / Session
  final String summary;
  final Map<String, dynamic> data; // public, non-secret metadata only
  final String? explain; // educational one-liner
  final bool? ok; // true = success, false = rejected/failed, null = neutral
  final DateTime time;
  CryptoEvent(
    this.type,
    this.phase,
    this.summary, {
    this.data = const {},
    this.explain,
    this.ok,
  }) : time = DateTime.now();
}

const labelConnReq = 'YapSafe-v1|connreq';
const labelConnAccept = 'YapSafe-v1|connaccept';
const labelSessionEnd = 'YapSafe-v1|sessionend';
const labelRekeyReq = 'YapSafe-v2|rekey_req';

List<int> randomBytes(int n) {
  final r = Random.secure();
  return List<int>.generate(n, (_) => r.nextInt(256));
}

List<int> tsBe8(int millis) => [
  for (var i = 7; i >= 0; i--) (millis >> (i * 8)) & 0xff,
];

List<int> hexToBytes(String s) => [
  for (var i = 0; i < s.length; i += 2)
    int.parse(s.substring(i, i + 2), radix: 16),
];

bool _sameBytes(List<int> a, List<int> b) {
  if (a.length != b.length) return false;
  for (var i = 0; i < a.length; i++) {
    if (a[i] != b[i]) return false;
  }
  return true;
}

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

String initialRelayAddress({String? relay}) {
  final value = (relay ?? Platform.environment['YAPSAFE_RELAY'] ?? '').trim();
  return value.isEmpty ? 'localhost:7001' : value;
}

Future<Directory> _dataDir() async {
  final d = await getApplicationSupportDirectory();
  final subdir = Platform.environment['YAPSAFE_DATA_SUBDIR']?.trim() ?? '';
  final safe = RegExp(r'^[A-Za-z0-9_-]+$').hasMatch(subdir);
  final y = Directory('${d.path}/yapsafe${safe ? '-$subdir' : ''}');
  if (!await y.exists()) await y.create(recursive: true);
  await _restrictMode(y, '700');
  return y;
}

// Identity material lives here, so keep the directory and seed file private to
// the owner. Dart creates files with the process umask (typically 0644); the Go
// CLI already uses 0600. Windows has no POSIX mode bits, so this is a no-op.
Future<void> _restrictMode(FileSystemEntity e, String mode) async {
  if (Platform.isWindows) return;
  try {
    await Process.run('chmod', [mode, e.path]);
  } catch (_) {
    // Best effort: a failure here must not break identity persistence.
  }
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
  await _restrictMode(f, '600');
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
  await _restrictMode(f, '600');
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
  await _restrictMode(f, '600');
}

/// Connection, approval and session state for one local identity.
///
/// Relay connectivity is deliberately independent from peer sessions: you can
/// be connected to the relay, receive incoming requests automatically and only
/// then establish an encrypted session.
class RelayController extends ChangeNotifier {
  Identity? identity;
  Map<String, List<int>> contacts = {};
  String myId = '';
  String peerId = '';
  String serverAddr = initialRelayAddress();

  Socket? _socket;
  StreamSubscription? _sub;

  bool connected = false;
  bool loggedIn = false;
  bool secure = false;
  String? status;

  /// Peers currently connected to the relay (from the relay's presence
  /// snapshot and live online/offline notifications).
  final Set<String> onlinePeers = {};
  bool presenceLoaded = false;

  /// True while we are deliberately waiting for the selected peer to connect
  /// to the relay before starting the request.
  bool waitingForPeerOnline = false;
  bool get peerOnline => onlinePeers.contains(peerId);

  YSession? _session;
  YSession? _next;
  Initiator? _pending;
  bool get initiator => myId.compareTo(peerId) < 0;

  // Manual session rekeying (Phase 5).
  bool rekeyInProgress = false;
  final Set<String> _seenRekeyIds = {};

  /// A new value for every authenticated session, so the UI can reset its
  /// progressive handshake playback without replaying old sessions.
  int sessionGeneration = 0;

  /// Set when a session ends (either side) and cleared by a new request.
  bool sessionEnded = false;
  String? sessionEndNotice;
  String? get sessionId => _session?.id;

  /// If there is exactly one other stored identity, suggest it as peer.
  String get suggestedPeer {
    final others = storedIdentities.keys.where((k) => k != myId).toList();
    return others.length == 1 ? others.first : '';
  }

  final Map<String, List<ChatMessage>> _histories = {};
  List<ChatMessage> get messages =>
      _histories.putIfAbsent(peerId, () => <ChatMessage>[]);
  final List<CryptoEvent> events = [];

  // Phase 6: encrypted file transfer state (bounded, authenticated chunks).
  final Map<String, _IncomingFile> _incomingFiles = {};
  final Map<String, double> transferProgress = {};
  final Map<String, String> transferLabels = {};
  int maxRetainedAttachmentBytes = 20 * 1024 * 1024;
  bool historyDecisionPending = false;

  int get retainedAttachmentBytes {
    var total = 0;
    for (final list in _histories.values) {
      for (final m in list) {
        total += m.fileBytes?.length ?? 0;
      }
    }
    return total;
  }

  void _clearFileTransfers() {
    _incomingFiles.clear();
    transferProgress.clear();
    transferLabels.clear();
  }

  void _trimAttachmentBuffers() {
    var total = retainedAttachmentBytes;
    if (total <= maxRetainedAttachmentBytes) return;
    for (final list in _histories.values) {
      for (final m in list) {
        if (total <= maxRetainedAttachmentBytes) return;
        final bytes = m.fileBytes;
        if (bytes == null) continue;
        total -= bytes.length;
        m.fileBytes = null;
      }
    }
  }

  void _purgeDisappearing(String peer) {
    final list = _histories[peer];
    if (list == null) return;
    final removed = <String>{};
    var removedUnread = 0;
    list.removeWhere((m) {
      if (!m.disappearing) return false;
      _expiryTimers.remove(m.msgId)?.cancel();
      removed.add(m.msgId);
      if (m.kind == MsgKind.theirs) removedUnread++;
      return true;
    });
    if (removedUnread > 0) {
      final left = (unreadCounts[peer] ?? 0) - removedUnread;
      if (left > 0) {
        unreadCounts[peer] = left;
      } else {
        unreadCounts.remove(peer);
      }
    }
    if (removed.contains(firstUnreadMsgId[peer])) {
      firstUnreadMsgId.remove(peer);
    }
  }

  void _deleteHistory(String peer) {
    final list = _histories.remove(peer);
    if (list != null) {
      for (final m in list) {
        _expiryTimers.remove(m.msgId)?.cancel();
        m.fileBytes = null;
      }
    }
    unreadCounts.remove(peer);
    firstUnreadMsgId.remove(peer);
  }

  void keepHistoryAfterRemoteEnd() {
    historyDecisionPending = false;
    notifyListeners();
  }

  void deleteHistoryAfterRemoteEnd() {
    _deleteHistory(peerId);
    historyDecisionPending = false;
    notifyListeners();
  }

  void deleteHistory({String? peer}) {
    _deleteHistory(peer ?? peerId);
    notifyListeners();
  }

  // Phase 7: disappearing text messages.
  Duration disappearingTtl = const Duration(seconds: 10);
  final Map<String, Timer> _expiryTimers = {};

  // Phase 8: unread state is tracked separately from disappearing reveal state.
  final Map<String, int> unreadCounts = {};
  final Map<String, String> firstUnreadMsgId = {};

  void _noteUnread(String peer, ChatMessage msg) {
    unreadCounts[peer] = (unreadCounts[peer] ?? 0) + 1;
    firstUnreadMsgId.putIfAbsent(peer, () => msg.msgId);
  }

  /// Marks the current conversation read. Does not reveal or expire messages.
  void clearUnread() {
    final p = peerId;
    if (p.isEmpty) return;
    final changed = unreadCounts.remove(p) != null;
    firstUnreadMsgId.remove(p);
    if (changed) notifyListeners();
  }

  String? handshakeVerifiedFingerprint;

  // TOFU key exchange + "require verify before chatting" (initiator only).
  final Set<String> verifiedPeers = {};
  bool needsVerification = false;
  bool fetchingKey = false;

  // Authenticated connection approval (per session; a saved contact is NOT enough)
  bool approved = false; // this session was explicitly approved
  bool awaitingApproval = false; // initiator waiting for connaccept
  IncomingRequest? incomingRequest; // responder must Accept/Reject
  String? _pendingRequestId; // our outgoing request id (hex)
  // True when this endpoint explicitly asked for a session (either side may
  // initiate — the ID ordering only resolves simultaneous requests).
  bool _sessionRequestedByMe = false;
  final Set<String> _seenRequestIds = {};
  // Incoming requests received before we had the requester's key.
  final Map<String, Map<String, dynamic>> _pendingIncoming = {};
  // Session ids that already ended, so old termination notices are ignored.
  final Set<String> _terminatedSessionIds = {};

  // A relay-supplied key that differs from the pinned contact key. It is NOT
  // applied until the user explicitly verifies the new fingerprint.
  final Map<String, List<int>> pendingKeyReplacement = {};
  String? identityChangePeer;
  String? identityChangeOldFingerprint;
  String? identityChangeNewFingerprint;

  int messagesEncrypted = 0;
  int messagesDecrypted = 0;
  int replayRejected = 0;
  int authFailures = 0;
  int handshakesRejected = 0;
  int requestsRejected = 0;
  int keyChangeWarnings = 0;
  int sessionRenewals = 0;
  DateTime? sessionStartedAt;

  void _emit(
    String type,
    String phase,
    String summary, {
    Map<String, dynamic> data = const {},
    String? explain,
    bool? ok,
  }) {
    events.add(
      CryptoEvent(type, phase, summary, data: data, explain: explain, ok: ok),
    );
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
    _cancelExpiryTimers();
    for (final list in _histories.values) {
      for (final m in list) {
        m.fileBytes = null;
      }
    }
    _histories.clear();
    unreadCounts.clear();
    firstUnreadMsgId.clear();
    historyDecisionPending = false;
    events.clear();
    messagesEncrypted = 0;
    messagesDecrypted = 0;
    replayRejected = 0;
    authFailures = 0;
    handshakesRejected = 0;
    requestsRejected = 0;
    keyChangeWarnings = 0;
    sessionRenewals = 0;
    secure = false;
    connected = false;
    needsVerification = false;
    fetchingKey = false;
    _resetSessionState();
    _emit(
      'IDENTITY_LOADED',
      'Identity',
      'Loaded Ed25519 identity "$myId"',
      data: {'fingerprint': identity!.fingerprint},
      explain:
          'Your long-term Ed25519 key proves who you are; the private key never leaves the device.',
    );
    notifyListeners();
  }

  void _resetApproval() {
    approved = false;
    awaitingApproval = false;
    incomingRequest = null;
    _pendingRequestId = null;
    _seenRequestIds.clear();
    _pendingIncoming.clear();
  }

  void _resetRekeyState() {
    rekeyInProgress = false;
  }

  void _resetSessionState() {
    _clearFileTransfers();
    _resetRekeyState();
    _session?.destroy();
    _session = null;
    _next?.destroy();
    _next = null;
    _pending = null;
    secure = false;
    sessionStartedAt = null;
    waitingForPeerOnline = false;
    _sessionRequestedByMe = false;
    _resetApproval();
    _terminatedSessionIds.clear();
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
    if (pub.length != 32) {
      throw Exception('not a valid public key (need base64 of 32 bytes)');
    }
    contacts[peer.trim()] = pub;
    await saveContacts(myId, contacts);
    notifyListeners();
  }

  void _send(Map<String, dynamic> env) {
    if (_socket == null) return;
    final line = jsonEncode(env);
    _socket!.add(utf8.encode('$line\n'));
    notifyListeners();
  }

  /// Connects to the relay. Relay connectivity is independent of any peer
  /// session: start a conversation later with [requestSession], and incoming
  /// requests arrive automatically while connected.
  Future<void> connect({required String server, String? peer}) async {
    if (identity == null) throw Exception('create an identity first');
    await disconnect();
    peerId = (peer ?? '').trim();
    serverAddr = server.trim();
    if (peerId == myId && peerId.isNotEmpty) {
      throw Exception('Peer ID must be different from your own ID ("$myId")');
    }
    _cancelExpiryTimers();
    unreadCounts.clear();
    firstUnreadMsgId.clear();
    historyDecisionPending = false;
    events.clear();
    onlinePeers.clear();
    presenceLoaded = false;
    handshakeVerifiedFingerprint = null;
    needsVerification = false;
    fetchingKey = false;
    identityChangePeer = null;
    pendingKeyReplacement.clear();
    _resetSessionState();
    sessionEnded = false;
    sessionEndNotice = null;

    final parts = serverAddr.split(':');
    final host = parts[0].isEmpty ? 'localhost' : parts[0];
    final port = parts.length > 1 ? int.parse(parts[1]) : 7001;

    final sock = await Socket.connect(
      host,
      port,
      timeout: const Duration(seconds: 8),
    );
    _socket = sock;
    connected = true;
    status = 'connected to $serverAddr';
    _emit(
      'RELAY_CONNECTED',
      'Network',
      'TCP connection to relay $serverAddr',
      data: {'host': host, 'port': port},
      explain:
          'Both clients reach a relay over TCP. The relay only forwards bytes; it is untrusted.',
    );
    notifyListeners();
    _sub = sock
        .cast<List<int>>()
        .transform(utf8.decoder)
        .transform(const LineSplitter())
        .listen(
          _onLine,
          onDone: _onDisconnect,
          onError: (e) => _onDisconnect(),
        );
  }

  Future<void> disconnect() async {
    await _sub?.cancel();
    _sub = null;
    try {
      await _socket?.close();
    } catch (_) {}
    _socket = null;
    final wasSecure = secure;
    connected = false;
    loggedIn = false;
    onlinePeers.clear();
    presenceLoaded = false;
    _session?.destroy();
    _session = null;
    _next?.destroy();
    _next = null;
    _clearFileTransfers();
    secure = false;
    sessionStartedAt = null;
    _pending = null;
    needsVerification = false;
    fetchingKey = false;
    waitingForPeerOnline = false;
    _sessionRequestedByMe = false;
    _resetApproval();
    if (wasSecure) {
      _purgeDisappearing(peerId);
      sessionEnded = true;
      sessionEndNotice = 'Disconnected from the relay; session keys discarded.';
      _emit(
        'SESSION_TERMINATED',
        'Session',
        'Session ended; keys discarded.',
        explain:
            'On disconnect the session keys are dropped. Reconnecting needs fresh keys and a new approval.',
      );
    }
    notifyListeners();
  }

  void _onDisconnect() {
    if (!connected) return;
    final wasSecure = secure;
    connected = false;
    loggedIn = false;
    onlinePeers.clear();
    presenceLoaded = false;
    _session?.destroy();
    _session = null;
    _next?.destroy();
    _next = null;
    _clearFileTransfers();
    secure = false;
    sessionStartedAt = null;
    _resetApproval();
    if (wasSecure) {
      _purgeDisappearing(peerId);
      sessionEnded = true;
      sessionEndNotice =
          'Relay connection lost — the secure session was terminated.';
      _emit(
        'SESSION_TERMINATED',
        'Session',
        'Relay connection lost — session terminated.',
        ok: false,
        explain: 'The secure session is invalid without the live relay link.',
      );
      _system('relay connection lost — session ended');
    }
    status = 'disconnected from relay';
    notifyListeners();
  }

  Future<void> _chain = Future.value();
  void _onLine(String line) {
    _chain = _chain.then((_) => _handle(line));
  }

  Future<void> _handle(String line) async {
    if (!connected) return; // stale callbacks after disconnect are ignored
    if (line.trim().isEmpty) return;
    Map<String, dynamic> e;
    try {
      final decoded = jsonDecode(line);
      if (decoded is! Map<String, dynamic>) return;
      e = decoded;
    } catch (_) {
      return; // malformed protocol line: ignore
    }
    final type = e['type'] is String ? e['type'] as String : '';
    final from = e['from'] is String ? e['from'] as String : '';
    final text = e['text'] is String ? e['text'] as String : '';
    final body = e['body'];
    if (type.isEmpty) return;

    try {
      await _dispatch(type, from, text, body);
    } catch (_) {
      // A malformed or unexpected message must never break the read pipeline.
      _emit(
        'MALFORMED_MESSAGE',
        'Protocol',
        'Ignored a malformed "$type" message',
        ok: false,
        explain:
            'Invalid protocol input is dropped without affecting the live session.',
      );
      status = 'ignored a malformed protocol message';
      notifyListeners();
    }
  }

  Future<void> _dispatch(
    String type,
    String from,
    String text,
    dynamic body,
  ) async {
    switch (type) {
      case 'challenge':
        if (body is! String) return;
        final challenge = unb64(body);
        final proof = await identity!.signLogin(challenge);
        _send({'type': 'login', 'from': myId, 'body': proof});
        loggedIn = true;
        status = 'logged in as $myId';
        _emit(
          'RELAY_LOGGED_IN',
          'Network',
          'Authenticated to relay as "$myId"',
          explain:
              'The relay checks a signature over its random challenge, so a name cannot be hijacked while the real owner is registered.',
        );
        notifyListeners();
        // If the user pre-selected a peer, prepare that session; otherwise just
        // stay connected and wait for incoming requests (automatic delivery).
        if (peerId.isNotEmpty) await _ensurePeerKey();
        break;
      case 'key':
        if (body is! String) return;
        await _onKey(from, body);
        break;
      case 'sessionend':
        if (body is Map<String, dynamic>) {
          await handleSessionEnd(from, body);
        }
        break;
      case 'rekey_req':
        if (body is Map<String, dynamic>) {
          await handleRekeyReq(from, body);
        }
        break;
      case 'presence':
        presenceLoaded = true;
        onlinePeers.clear();
        if (body is List) {
          for (final n in body) {
            if (n is String && n.isNotEmpty && n != myId) onlinePeers.add(n);
          }
        }
        notifyListeners();
        break;
      case 'online':
        if (from.isNotEmpty && from != myId) onlinePeers.add(from);
        if (from == peerId && from.isNotEmpty) {
          if (waitingForPeerOnline) {
            waitingForPeerOnline = false;
            status = '$peerId is online — continuing the request';
            await _ensurePeerKey();
          } else if (contacts[peerId] == null) {
            await _ensurePeerKey();
          } else if (initiator &&
              verifiedPeers.contains(peerId) &&
              !needsVerification &&
              !approved &&
              _session == null &&
              !awaitingApproval) {
            await _requestConnection();
          }
        }
        notifyListeners();
        break;
      case 'offline':
        onlinePeers.remove(from);
        if (from == peerId) {
          if (awaitingApproval) {
            awaitingApproval = false;
            _pendingRequestId = null;
            waitingForPeerOnline = true;
            _emit(
              'PEER_OFFLINE',
              'Network',
              '$peerId is not active on the relay',
              ok: false,
              explain:
                  'The request is paused until the peer reconnects; no session can be established while they are offline.',
            );
            status = 'waiting for $peerId to connect to the relay';
          } else if (secure) {
            _system(
              '$peerId disconnected from the relay — session may be stale.',
            );
            _emit(
              'PEER_OFFLINE',
              'Network',
              '$peerId disconnected from the relay',
              ok: false,
              explain:
                  'The end-to-end session keys still exist, but the peer cannot receive packets until it reconnects. End the session to discard the keys.',
            );
            status = '$peerId is no longer connected to the relay';
          }
        }
        notifyListeners();
        break;
      case 'connreq':
        if (body is Map<String, dynamic>) await _onConnReq(from, body);
        break;
      case 'connaccept':
        if (body is Map<String, dynamic>) await _onConnAccept(from, body);
        break;
      case 'connreject':
        _pendingRequestId = null;
        awaitingApproval = false;
        waitingForPeerOnline = false;
        _sessionRequestedByMe = false;
        requestsRejected++;
        _error('$peerId rejected your connection request: $text');
        _emit(
          'CONNECTION_REJECTED',
          'Approval',
          'Peer rejected the connection request',
          ok: false,
          explain:
              'Without approval no keys are derived and no messages can flow.',
        );
        break;
      case 'reject':
        if (from == peerId) {
          _error('$from rejected the handshake: $text (unverified notice)');
          _pending = null;
          _next = null;
          approved = false;
        }
        break;
      case 'error':
        status = 'relay: $text';
        notifyListeners();
        break;
      case 'hello':
        if (body is Map<String, dynamic>) {
          await _onHello(HandshakeMsg.fromJson(body));
        }
        break;
      case 'reply':
        if (body is Map<String, dynamic>) {
          await _onReply(HandshakeMsg.fromJson(body));
        }
        break;
      case 'msg':
        if (body is Map<String, dynamic>) {
          await _onMsg(EncryptedMsg.fromJson(body));
        }
        break;
      case 'attackstatus':
        // The lab is local and self-contained; ignore relay-wide attack modes.
        break;
    }
    notifyListeners();
  }

  // ---- Identity pinning ---------------------------------------------------
  /// Handles a relay-provided public key **without ever silently overwriting a
  /// pinned identity**. A changed key is held back until the user explicitly
  /// verifies the new fingerprint.
  Future<void> _onKey(String from, String keyB64) async {
    if (from.isEmpty || from == myId) return;
    List<int> key;
    try {
      key = unb64(keyB64);
    } catch (_) {
      return;
    }
    if (key.length != 32) return;
    fetchingKey = false;

    final pinned = contacts[from];
    if (pinned != null && !_sameBytes(pinned, key)) {
      keyChangeWarnings++;
      pendingKeyReplacement[from] = key;
      identityChangePeer = from;
      identityChangeOldFingerprint = fingerprintOf(pinned);
      identityChangeNewFingerprint = fingerprintOf(key);
      // Abort anything half-started with that identity; a running session keeps
      // its authenticated keys (the directory cannot retroactively break it).
      if (!secure) {
        needsVerification = false;
        approved = false;
        awaitingApproval = false;
        _pendingRequestId = null;
        _pending = null;
        _next = null;
      }
      if (_pendingIncoming.remove(from) != null) {
        _send({
          'type': 'connreject',
          'to': from,
          'text': 'identity verification required',
        });
      }
      _emit(
        'IDENTITY_KEY_CHANGED',
        'Identity',
        'Relay supplied a DIFFERENT key for $from',
        ok: false,
        data: {
          'pinned_fingerprint': identityChangeOldFingerprint,
          'presented_fingerprint': identityChangeNewFingerprint,
        },
        explain:
            'A pinned public key never changes silently. Verify the new fingerprint out of band before trusting it.',
      );
      status = 'identity changed for $from — verification required';
      notifyListeners();
      return;
    }

    final isNew = pinned == null;
    contacts[from] = key;
    await saveContacts(myId, contacts);
    if (isNew) {
      _system('fetched $from public key from the relay (trust on first use)');
    }
    _emit(
      'PEER_KEY_FETCHED',
      'Identity',
      'Fetched $from public key from relay',
      data: {'public_key': b64(key), 'fingerprint': fingerprintOf(key)},
      explain:
          'Keys come from the relay on first contact (TOFU). Verify the fingerprint before trusting it.',
    );
    final pending = _pendingIncoming.remove(from);
    if (pending != null) {
      await _onConnReq(from, pending);
    } else if (from == peerId) {
      await _afterKeyReady();
    }
  }

  /// Handles a directory key update from the relay (also used by tests).
  Future<void> handleKeyMessage(String from, String keyB64) =>
      _onKey(from, keyB64);

  /// Explicit user decision to trust a *replacement* key after comparing the
  /// new fingerprint out of band.
  Future<void> trustReplacementKey() async {
    final peer = identityChangePeer;
    if (peer == null) return;
    final key = pendingKeyReplacement.remove(peer);
    if (key == null) return;
    contacts[peer] = key;
    verifiedPeers.add(peer);
    identityChangePeer = null;
    identityChangeOldFingerprint = null;
    identityChangeNewFingerprint = null;
    await saveContacts(myId, contacts);
    await saveVerified(myId, verifiedPeers);
    _emit(
      'IDENTITY_CHANGE_ACCEPTED',
      'Identity',
      'Explicitly trusted the new key for $peer',
      data: {'fingerprint': fingerprintOf(key)},
      explain:
          'Only an explicit fingerprint verification may replace a pinned identity key.',
    );
    notifyListeners();
  }

  /// Reject a changed identity and discard the replacement key.
  void rejectIdentityChange() {
    final peer = identityChangePeer;
    if (peer == null) return;
    pendingKeyReplacement.remove(peer);
    identityChangePeer = null;
    identityChangeOldFingerprint = null;
    identityChangeNewFingerprint = null;
    _send({'type': 'connreject', 'to': peer, 'text': 'identity key changed'});
    _emit(
      'IDENTITY_CHANGE_REJECTED',
      'Identity',
      'Rejected the changed key for $peer',
      ok: false,
    );
    _system('rejected the changed key for $peer — keeping the pinned identity');
    notifyListeners();
  }

  // Ask the relay for the peer's public key if we don't already store one.
  Future<void> _ensurePeerKey() async {
    if (peerId.isEmpty) return;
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

  /// Begin a session with [peer] while already connected to the relay.
  Future<void> requestSession(String peer) async {
    if (!connected) throw Exception('connect to the relay first');
    final p = peer.trim();
    if (p.isEmpty) throw Exception('choose a peer');
    if (p == myId) throw Exception('cannot request a session with yourself');
    if (secure) throw Exception('a secure session is already active');
    if (identityChangePeer == p) {
      throw Exception(
        'the identity key for $p changed — verify the new fingerprint first',
      );
    }
    // Presence is authoritative once the relay's snapshot has arrived. When the
    // peer is offline we simply wait for them (no exception, no popup).
    final peerIsOffline = presenceLoaded && !onlinePeers.contains(p);
    _sessionRequestedByMe = true;
    historyDecisionPending = false;
    peerId = p;
    _session = null;
    _next = null;
    _pending = null;
    secure = false;
    approved = false;
    awaitingApproval = false;
    needsVerification = false;
    handshakeVerifiedFingerprint = null;
    sessionEnded = false;
    sessionEndNotice = null;
    _pendingRequestId = null;
    _pendingIncoming.remove(p);
    if (peerIsOffline) {
      waitingForPeerOnline = true;
      fetchingKey = false;
      status = 'waiting for $p to connect to the relay';
      _emit(
        'PEER_OFFLINE',
        'Network',
        '$p is not active on the relay',
        ok: false,
        explain:
            'The request will continue automatically once they launch YapSafe and connect to the relay.',
      );
      notifyListeners();
      return;
    }
    waitingForPeerOnline = false;
    if (contacts[peerId] == null) {
      fetchingKey = true;
      status = 'fetching $peerId public key from relay…';
      _send({'type': 'getkey', 'text': peerId});
    } else {
      await _afterKeyReady();
    }
    notifyListeners();
  }

  /// Ends the active session locally and notifies the peer with an
  /// authenticated, session-bound termination message. History is kept in
  /// memory unless [keepHistory] is false; the peer decides independently.
  Future<void> endSession({bool keepHistory = true}) async {
    final s = _session;
    if (s == null) return;
    final sid = s.id;
    _terminatedSessionIds.add(sid);
    final sig = await identity!.sign(_terminationBytes(sid, myId, peerId));
    _send({
      'type': 'sessionend',
      'to': peerId,
      'body': {'session_id': sid, 'signature': b64(sig)},
    });
    _teardownSession(
      byPeer: false,
      reason: 'You ended the session.',
      keepHistory: keepHistory,
    );
  }

  /// Unambiguous, domain-separated byte string for a termination notice.
  static List<int> _terminationBytes(String sidHex, String from, String to) {
    if (sidHex.length != 32) throw ArgumentError('bad session id');
    return concat([
      lpStr(labelSessionEnd),
      lp(hexToBytes(sidHex)),
      lpStr(from),
      lpStr(to),
    ]);
  }

  /// Validates a termination notice. Public so tests can replay stale notices.
  Future<void> handleSessionEnd(String from, Map<String, dynamic> body) async {
    final s = _session;
    final sid = body['session_id'];
    final sigB64 = body['signature'];
    if (sid is! String || sid.length != 32 || sigB64 is! String) return;
    // Only a live session with that exact peer can be terminated.
    if (s == null || from != peerId) return;
    if (sid != s.id) {
      // Termination for a different (old or future) session must not kill the
      // current one.
      _emit(
        'STALE_TERMINATION_IGNORED',
        'Session',
        'Ignored a termination notice for a different session',
        ok: false,
        explain:
            'Termination messages are bound to the session id, so an old one cannot end a newer session.',
      );
      return;
    }
    if (_terminatedSessionIds.contains(sid)) return; // duplicate
    final key = contacts[from];
    if (key == null) return;
    List<int> sig;
    try {
      sig = unb64(sigB64);
    } catch (_) {
      return;
    }
    final ok = await verifyEd25519(
      key,
      _terminationBytes(sid, from, myId),
      sig,
    );
    if (!ok) {
      authFailures++;
      _emit(
        'AUTHENTICATION_FAILED',
        'Session',
        'Ignored unauthenticated session-end from $from',
        ok: false,
      );
      return;
    }
    _terminatedSessionIds.add(sid);
    _teardownSession(byPeer: true, reason: '$from ended the session.');
  }

  void _teardownSession({
    required bool byPeer,
    required String reason,
    bool keepHistory = true,
  }) {
    if (_session == null) return;
    final peer = peerId;
    _clearFileTransfers();
    _resetRekeyState();
    _sessionRequestedByMe = false;
    waitingForPeerOnline = false;
    _session?.destroy();
    _session = null;
    _next?.destroy();
    _next = null;
    _pending = null;
    incomingRequest = null;
    secure = false;
    approved = false;
    awaitingApproval = false;
    needsVerification = false;
    _pendingRequestId = null;
    sessionStartedAt = null;
    sessionEnded = true;
    sessionEndNotice = reason;
    if (keepHistory) {
      _purgeDisappearing(peer);
      if (_histories[peer]?.isNotEmpty ?? false) {
        _histories[peer]!.add(
          ChatMessage(
            MsgKind.system,
            '$reason Conversation history kept in RAM until app exit.',
          ),
        );
      }
    } else {
      _deleteHistory(peer);
    }
    historyDecisionPending = byPeer && keepHistory;
    _emit(
      'SESSION_TERMINATED',
      'Session',
      reason,
      ok: !byPeer,
      explain:
          'Session keys are discarded. A new session needs fresh approval, new ephemeral keys and a new session id.',
    );
    notifyListeners();
  }

  // Decide whether we must verify the peer key before starting the handshake.
  Future<void> _afterKeyReady() async {
    fetchingKey = false;
    if (identityChangePeer == peerId) {
      needsVerification = false;
      status = 'verify the changed key for $peerId';
      notifyListeners();
      return;
    }
    // Flag an unverified (TOFU) identity so the UI keeps showing the
    // fingerprint warning, but never block delivery of a request that the user
    // already asked for. The peer's popup also shows the trust status.
    final iAmRequester = _sessionRequestedByMe;
    needsVerification =
        (iAmRequester || initiator) && !verifiedPeers.contains(peerId);
    if (!approved && !secure && !awaitingApproval) {
      if (iAmRequester || initiator) {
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

  /// Explicit trust state for a peer: changed, verified, or first-contact TOFU.
  String trustState(String peer) {
    if (identityChangePeer == peer) return 'changed';
    if (verifiedPeers.contains(peer)) return 'verified';
    if (contacts.containsKey(peer)) return 'firstContact';
    return 'unknown';
  }

  Future<void> verifyPeer() async {
    if (identityChangePeer == peerId) {
      await trustReplacementKey();
      return;
    }
    verifiedPeers.add(peerId);
    await saveVerified(myId, verifiedPeers);
    needsVerification = false;
    _system('you verified $peerId fingerprint — trusting this key');
    _emit(
      'PEER_IDENTITY_VERIFIED',
      'Identity',
      'Verified $peerId fingerprint',
      data: {'fingerprint': peerFingerprint ?? ''},
      explain:
          'Pinning the fingerprint binds the name to a specific key, defeating relay key-substitution.',
    );
    await _afterKeyReady();
    notifyListeners();
  }

  Future<void> rejectPeer() async {
    if (needsVerification) {
      needsVerification = false;
      _system('rejected $peerId key — not trusted');
    } else if (incomingRequest != null) {
      rejectRequest();
    }
    notifyListeners();
  }

  // ---- Authenticated connection approval ----------------------------------
  Future<void> _requestConnection() async {
    final rid = randomBytes(16);
    final ridHex = hex(rid);
    final now = DateTime.now().millisecondsSinceEpoch;
    final msg = concat([
      lpStr(labelConnReq),
      lp(rid),
      lpStr(myId),
      lpStr(peerId),
      tsBe8(now),
    ]);
    final sig = await identity!.sign(msg);
    _pendingRequestId = ridHex;
    awaitingApproval = true;
    approved = false;
    historyDecisionPending = false;
    sessionEnded = false;
    sessionEndNotice = null;
    waitingForPeerOnline = false;
    _send({
      'type': 'connreq',
      'to': peerId,
      'body': {'request_id': ridHex, 'ts': now, 'signature': b64(sig)},
    });
    _emit(
      'CONNECTION_REQUEST_SENT',
      'Approval',
      'Sent an authenticated connection request to $peerId',
      data: {'request_id': ridHex, 'signature': b64(sig)},
      explain:
          'The request is signed with your Ed25519 key, so the relay cannot forge who is asking.',
    );
    status = 'waiting for $peerId to approve the connection';
    notifyListeners();
  }

  Future<void> _onConnReq(String from, Map<String, dynamic> body) async {
    if (from.isEmpty || from == myId) return;
    // Simultaneous requests: the alphabetically smaller id drives the session.
    if (awaitingApproval && from == peerId) {
      if (initiator) return; // we keep our own request on top
      // The other side should drive: abandon our own pending request.
      awaitingApproval = false;
      _pendingRequestId = null;
    }
    // Never disturb an active session or an in-progress handshake.
    if (secure || _pending != null || _next != null) {
      _send({'type': 'connreject', 'to': from, 'text': 'busy: active session'});
      return;
    }
    // Only one incoming request at a time.
    if (incomingRequest != null) {
      if (incomingRequest!.from != from) {
        _send({
          'type': 'connreject',
          'to': from,
          'text': 'busy: pending request',
        });
      }
      return;
    }
    final ridHex = body['request_id'];
    final ts = (body['ts'] as num?)?.toInt() ?? 0;
    final sigB64 = body['signature'];
    if (ridHex is! String || sigB64 is! String || ridHex.length != 32) return;
    final key = contacts[from];
    if (key == null) {
      // We don't have the requester's key yet: fetch it, then retry this request.
      _pendingIncoming[from] = body;
      _send({'type': 'getkey', 'text': from});
      return;
    }
    if (identityChangePeer == from) {
      // Pin mismatch: never process a request from a substituted identity.
      _send({
        'type': 'connreject',
        'to': from,
        'text': 'identity verification required',
      });
      return;
    }

    final rid = hexToBytes(ridHex);
    final msg = concat([
      lpStr(labelConnReq),
      lp(rid),
      lpStr(from),
      lpStr(myId),
      tsBe8(ts),
    ]);
    final ok = await verifyEd25519(key, msg, unb64(sigB64));
    final expired = (DateTime.now().millisecondsSinceEpoch - ts).abs() > 120000;
    final dup = _seenRequestIds.contains(ridHex);

    if (!ok) {
      authFailures++;
      _emit(
        'SIGNATURE_REJECTED',
        'Approval',
        'Connection request signature invalid',
        ok: false,
        explain: 'A forged request cannot produce a valid Ed25519 signature.',
      );
      _send({
        'type': 'connreject',
        'to': from,
        'text': 'invalid request signature',
      });
      return;
    }
    if (expired) {
      _send({'type': 'connreject', 'to': from, 'text': 'request expired'});
      _emit(
        'CONNECTION_EXPIRED',
        'Approval',
        'Ignored an expired request',
        ok: false,
      );
      return;
    }
    if (dup) {
      _send({'type': 'connreject', 'to': from, 'text': 'duplicate request'});
      return;
    }
    _seenRequestIds.add(ridHex);
    peerId = from; // automatically adopt the requester as current peer
    approved = false;
    await _emitAndShowRequest(from, ridHex, ok, fingerprintOf(key));
  }

  Future<void> _emitAndShowRequest(
    String from,
    String ridHex,
    bool ok,
    String fp,
  ) async {
    sessionEnded = false;
    sessionEndNotice = null;
    waitingForPeerOnline = false;
    incomingRequest = IncomingRequest(
      from: from,
      requestId: ridHex,
      signatureValid: ok,
      peerVerified: verifiedPeers.contains(from),
      fingerprint: fp,
    );
    _emit(
      'CONNECTION_REQUEST_RECEIVED',
      'Approval',
      '$from requests a secure session',
      data: {
        'request_id': ridHex,
        'signature_valid': ok,
        'peer_verified': verifiedPeers.contains(from),
      },
      explain:
          'A saved contact still requires explicit approval for every new session.',
    );
    status = 'incoming session request from $from';
    notifyListeners();
  }

  Future<void> acceptRequest() async {
    final req = incomingRequest;
    incomingRequest = null;
    if (req == null) return;
    _sessionRequestedByMe = false;
    historyDecisionPending = false;
    peerId = req.from; // ensure handshake targets the requester
    needsVerification = false;
    final rid = hexToBytes(req.requestId);
    final msg = concat([
      lpStr(labelConnAccept),
      lp(rid),
      lpStr(myId),
      lpStr(req.from),
    ]);
    final sig = await identity!.sign(msg);
    _send({
      'type': 'connaccept',
      'to': req.from,
      'body': {'request_id': req.requestId, 'signature': b64(sig)},
    });
    approved = true;
    handshakeVerifiedFingerprint = fingerprintOf(contacts[req.from]!);
    _emit(
      'CONNECTION_APPROVED',
      'Approval',
      'You approved the connection with ${req.from}',
      ok: true,
      data: {'request_id': req.requestId, 'signature': b64(sig)},
      explain:
          'Approval is bound to this request id. It is NOT identity verification — PIN the fingerprint separately.',
    );
    status = 'approved — waiting for $peerId to start the handshake';
    notifyListeners();
  }

  void rejectRequest() {
    final req = incomingRequest;
    incomingRequest = null;
    if (req == null) return;
    _sessionRequestedByMe = false;
    _send({'type': 'connreject', 'to': req.from, 'text': 'rejected by user'});
    requestsRejected++;
    _emit(
      'CONNECTION_REJECTED',
      'Approval',
      'You rejected the connection request from ${req.from}',
      ok: false,
    );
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
      _emit(
        'APPROVAL_REJECTED',
        'Approval',
        'Approval did not match any pending request',
        ok: false,
      );
      return;
    }
    final msg = concat([
      lpStr(labelConnAccept),
      lp(hexToBytes(ridHex)),
      lpStr(from),
      lpStr(myId),
    ]);
    final ok = await verifyEd25519(key, msg, unb64(sigB64));
    if (!ok) {
      authFailures++;
      _error('REJECTED approval from "$from": invalid signature (forged?)');
      _emit(
        'SIGNATURE_REJECTED',
        'Approval',
        'Approval signature invalid (possible forgery)',
        ok: false,
      );
      return;
    }
    _pendingRequestId = null;
    awaitingApproval = false;
    approved = true;
    _emit(
      'CONNECTION_APPROVED',
      'Approval',
      '$from approved the connection',
      ok: true,
      data: {'signature_valid': true},
      explain:
          'The approval is authenticated with the peer key and bound to the request id.',
    );
    await _startHandshake();
  }

  Future<void> _startHandshake({bool rekey = false}) async {
    if (!approved && !rekey) {
      return; // never start a session without explicit approval
    }
    final (in_, hello) = await Initiator.start(identity!, peerId);
    _pending = in_;
    if (!rekey) {
      _session = null;
    }
    _next = null;
    if (!rekey) {
      secure = false;
      handshakeVerifiedFingerprint = null;
    }
    _emit(
      'EPHEMERAL_KEY_GENERATED',
      'Handshake',
      'Generated fresh ephemeral X25519 key pair',
      data: {'eph_pub': b64(hello.ephPub)},
      explain:
          'Fresh ephemeral keys give forward secrecy: they are discarded after the session.',
    );
    _emit(
      'HANDSHAKE_SIGNED',
      'Handshake',
      'Signed ephemeral key with Ed25519 identity',
      explain:
          'Signing the ephemeral key binds this session to your long-term identity.',
    );
    _send({'type': 'hello', 'to': peerId, 'body': hello.toJson()});
    _emit(
      'HANDSHAKE_SENT',
      'Handshake',
      'Sent signed handshake to $peerId',
      data: {'eph_pub': b64(hello.ephPub), 'signature': b64(hello.sig)},
    );
    notifyListeners();
  }

  Future<void> _onHello(HandshakeMsg hello) async {
    if (hello.from != peerId) {
      _error('REJECTED handshake from "${hello.from}": not the current peer');
      return;
    }
    final rekeyHello = rekeyInProgress;
    if (secure && !rekeyHello) {
      _send({
        'type': 'reject',
        'to': hello.from,
        'text': 'session already active',
      });
      return;
    }
    if (contacts[peerId] == null || identityChangePeer == peerId) {
      _error('REJECTED handshake from "${hello.from}": no trusted key');
      return;
    }
    if (!approved && !rekeyHello) {
      // No session without explicit approval, even for a saved contact.
      handshakesRejected++;
      _error('REJECTED handshake from "$peerId": connection not approved');
      _emit(
        'HANDSHAKE_REJECTED',
        'Handshake',
        'Rejected handshake from $peerId: no approval',
        ok: false,
        explain:
            'A stored contact does not authorize a session; approval is required each time.',
      );
      return;
    }
    _emit(
      'HANDSHAKE_RECEIVED',
      'Handshake',
      'Received signed handshake from $peerId',
      data: {'eph_pub': b64(hello.ephPub)},
      explain: 'The ephemeral public key is signed with the peer identity key.',
    );
    try {
      final res = await respond(identity!, contacts, hello);
      _next = res.session;
      _emit(
        'SIGNATURE_VERIFIED',
        'Handshake',
        'Verified initiator Ed25519 signature',
        ok: true,
      );
      _emit(
        'EPHEMERAL_KEY_GENERATED',
        'Handshake',
        'Generated responder ephemeral X25519 key pair',
        data: {'eph_pub': b64(res.reply.ephPub)},
      );
      _emit(
        'SHARED_SECRET_COMPUTED',
        'Handshake',
        'Computed X25519 shared secret',
        explain:
            'X25519 lets both sides derive the same secret without sending it.',
      );
      _emit(
        'SESSION_KEYS_DERIVED',
        'Handshake',
        'Derived directional AES-256-GCM keys with HKDF-SHA256',
        explain:
            'Two separate keys (A→B and B→A) prevent nonce/key reuse across directions.',
      );
      _send({'type': 'reply', 'to': peerId, 'body': res.reply.toJson()});
      _emit('HANDSHAKE_SENT', 'Handshake', 'Sent signed handshake reply');
      _system('handshake from $peerId, waiting for their confirmation');
    } catch (err) {
      authFailures++;
      _error('REJECTED handshake from "$peerId": $err');
      _emit(
        'AUTHENTICATION_FAILED',
        'Handshake',
        'Handshake rejected from $peerId',
        ok: false,
        data: {'reason': '$err'},
      );
      _send({'type': 'reject', 'to': peerId, 'text': err.toString()});
    }
    notifyListeners();
  }

  void _activateSession(YSession s) {
    final old = _session;
    if (old != null && !identical(old, s)) {
      _terminatedSessionIds.add(old.id);
      old.destroy();
      sessionRenewals++;
      _resetRekeyState();
      _emit(
        'SESSION_REKEYED',
        'Session',
        'Session keys renewed with $peerId',
        ok: true,
        data: {'old_session_id': old.id, 'new_session_id': s.id},
        explain:
            'Old session keys were destroyed and its id retired. Fresh ephemeral X25519 keys and authenticated key confirmation protect the new session.',
      );
    } else {
      _resetRekeyState();
    }
    _session = s;
    _sessionRequestedByMe = false;
    secure = true;
    sessionEnded = false;
    sessionEndNotice = null;
    sessionStartedAt = DateTime.now();
    sessionGeneration++;
    handshakeVerifiedFingerprint = fingerprintOf(contacts[peerId]!);
    _emit(
      'SESSION_ESTABLISHED',
      'Session',
      'Secure session established with $peerId',
      ok: true,
      data: {'fingerprint': handshakeVerifiedFingerprint, 'session_id': s.id},
      explain:
          'Signed X25519 handshake, Ed25519 signature verification, HKDF key derivation, and AES-GCM key confirmation succeeded. Messages are now end-to-end encrypted. The peer key is TOFU-pinned; this does not prove identity unless the fingerprint was independently verified.',
    );
    _system(
      'secure session established with $peerId (key confirmation complete)',
    );
    notifyListeners();
  }

  static List<int> _rekeyAuthBytes(
    String ridHex,
    String sidHex,
    String from,
    String to,
  ) {
    if (sidHex.length != 32 || ridHex.length != 32) {
      throw ArgumentError('bad rekey identifier');
    }
    return concat([
      lpStr(labelRekeyReq),
      lp(hexToBytes(sidHex)),
      lp(hexToBytes(ridHex)),
      lpStr(from),
      lpStr(to),
    ]);
  }

  /// User action: renew the active session with fresh ephemeral keys.
  Future<void> requestRekey() async {
    final s = _session;
    if (s == null || !secure) throw Exception('no secure session to rekey');
    if (rekeyInProgress) {
      throw Exception('a handshake or rekey is already in progress');
    }
    if (presenceLoaded && !onlinePeers.contains(peerId)) {
      throw Exception('$peerId is not connected to the relay');
    }
    final ridHex = hex(randomBytes(16));
    final sig = await identity!.sign(
      _rekeyAuthBytes(ridHex, s.id, myId, peerId),
    );
    rekeyInProgress = true;
    _emit(
      'SESSION_REKEY_STARTED',
      'Session',
      'Requested fresh session keys with $peerId',
      ok: true,
      data: {'session_id': s.id, 'request_id': ridHex},
      explain:
          'The old session stays usable until the new ephemeral handshake is verified, then its keys are destroyed.',
    );
    _send({
      'type': 'rekey_req',
      'to': peerId,
      'body': {'session_id': s.id, 'request_id': ridHex, 'signature': b64(sig)},
    });
    await _startHandshake(rekey: true);
    notifyListeners();
  }

  /// Validates an authenticated rekey request bound to the active session.
  Future<void> handleRekeyReq(String from, Map<String, dynamic> body) async {
    final s = _session;
    final sid = body['session_id'];
    final rid = body['request_id'];
    final sigB64 = body['signature'];
    if (sid is! String || rid is! String || sigB64 is! String) return;
    if (from != peerId || s == null) return;
    if (sid.length != 32 || rid.length != 32) return;
    if (sid != s.id) {
      if (_terminatedSessionIds.contains(sid)) {
        replayRejected++;
      } else {
        authFailures++;
      }
      _emit(
        'REKEY_REJECTED',
        'Session',
        'Rejected rekey request for a different session',
        ok: false,
      );
      notifyListeners();
      return;
    }
    if (_seenRekeyIds.contains(rid)) {
      replayRejected++;
      _emit(
        'REKEY_REJECTED',
        'Session',
        'Ignored replayed rekey request',
        ok: false,
      );
      notifyListeners();
      return;
    }
    final key = contacts[from];
    if (key == null) return;
    List<int> sig;
    try {
      sig = unb64(sigB64);
    } catch (_) {
      return;
    }
    final ok = await verifyEd25519(
      key,
      _rekeyAuthBytes(rid, sid, from, myId),
      sig,
    );
    if (!ok) {
      authFailures++;
      _emit(
        'AUTHENTICATION_FAILED',
        'Session',
        'Rejected forged session rekey request from $from',
        ok: false,
      );
      _error('REJECTED forged rekey request from "$from"');
      return;
    }
    if (rekeyInProgress) {
      _emit(
        'REKEY_REJECTED',
        'Session',
        'Ignored rekey request while another handshake is active',
        ok: false,
      );
      notifyListeners();
      return;
    }
    _seenRekeyIds.add(rid);
    rekeyInProgress = true;
    _emit(
      'SESSION_REKEY_STARTED',
      'Session',
      'Accepted rekey request from $from',
      ok: true,
      data: {'session_id': sid, 'request_id': rid},
    );
    notifyListeners();
  }

  Future<void> _onReply(HandshakeMsg reply) async {
    if (_pending == null) {
      _error('REJECTED handshake reply: no handshake in progress');
      return;
    }
    if (reply.from != peerId || !approved) {
      _error('REJECTED handshake reply: unexpected peer');
      return;
    }
    try {
      final s = await _pending!.finish(contacts, reply);
      _pending = null;
      _next = null;
      _emit(
        'SIGNATURE_VERIFIED',
        'Handshake',
        'Verified responder Ed25519 signature',
        ok: true,
      );
      _emit(
        'SHARED_SECRET_COMPUTED',
        'Handshake',
        'Computed X25519 shared secret',
      );
      _emit(
        'SESSION_KEYS_DERIVED',
        'Handshake',
        'Derived directional AES-256-GCM keys with HKDF-SHA256',
      );
      final confirm = await s.encrypt(const []);
      _send({'type': 'msg', 'to': peerId, 'body': confirm.wire.toJson()});
      _emit(
        'KEY_CONFIRMATION_SENT',
        'Handshake',
        'Sent encrypted key-confirmation (empty message, seq 1)',
      );
      _activateSession(s);
    } catch (err) {
      handshakesRejected++;
      _error('REJECTED handshake reply: $err');
      _emit(
        'AUTHENTICATION_FAILED',
        'Handshake',
        'Handshake reply rejected',
        ok: false,
        data: {'reason': '$err'},
      );
      _send({'type': 'reject', 'to': peerId, 'text': err.toString()});
    }
  }

  Future<void> _onMsg(EncryptedMsg m) async {
    if (m.from != peerId) {
      _error('REJECTED message from "${m.from}": not the current peer');
      return;
    }
    if (_session == null && _next == null) {
      _error('REJECTED message: no secure session yet');
      return;
    }
    List<int>? clear;
    List<int>? aadBytes;
    List<int>? tag;
    YSession? used;
    String? nextErr;
    if (_next != null) {
      try {
        (clear, aadBytes, tag) = await _next!.decrypt(m);
        final unverified = _next!;
        _next = null;
        _emit(
          'KEY_CONFIRMATION_VERIFIED',
          'Handshake',
          'Verified peer key confirmation',
          ok: true,
          explain:
              'A message that decrypts under the new keys proves the peer holds them.',
        );
        _activateSession(unverified);
        return;
      } catch (err) {
        clear = null;
        nextErr = '$err';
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
          _emit(
            'REPLAY_REJECTED',
            'Messaging',
            'Rejected replayed message seq ${m.seq}',
            ok: false,
            explain:
                'Sequence numbers in the AAD and a last-seen check stop replays.',
          );
        } else {
          authFailures++;
          _emit(
            'AUTHENTICATION_FAILED',
            'Messaging',
            'Rejected message seq ${m.seq} (bad tag / tampered)',
            ok: false,
            data: {'reason': msg},
          );
        }
        _error('REJECTED message seq ${m.seq}: $msg');
        return;
      }
    }
    if (clear == null) {
      authFailures++;
      final reason = nextErr ?? 'decryption failed';
      _emit(
        'AUTHENTICATION_FAILED',
        'Messaging',
        'Rejected message seq ${m.seq} (bad tag / tampered)',
        ok: false,
        data: {'reason': reason},
      );
      _error('REJECTED message seq ${m.seq}: $reason');
      return;
    }
    if (clear.isEmpty) {
      notifyListeners();
      return;
    }
    messagesDecrypted++;
    _emit(
      'MESSAGE_AUTHENTICATED',
      'Messaging',
      'Authenticated message seq ${m.seq}',
      ok: true,
      data: {'seq': m.seq, 'bytes': clear.length},
    );
    _emit(
      'MESSAGE_DECRYPTED',
      'Messaging',
      'Decrypted message seq ${m.seq}',
      data: {'seq': m.seq},
    );
    final inspector = MessageInspector(
      direction: 'received',
      keyLabel: used!.recvKeyLabel,
      seq: m.seq,
      nonce: m.nonce,
      tag: tag!,
      aad: aadBytes!,
      ciphertextB64: b64(m.ciphertext),
      peerFingerprint: fingerprintOf(contacts[m.from] ?? const []),
    );
    _handleDecrypted(clear, m.from, inspector);
    notifyListeners();
  }

  /// Dispatches an authenticated plaintext payload. Ordinary text is kept
  /// plain; V2 typed inner envelopes are JSON objects with a known `kind`.
  void _handleDecrypted(
    List<int> clear,
    String from,
    MessageInspector inspector,
  ) {
    Map<String, dynamic>? inner;
    try {
      final text = utf8.decode(clear);
      if (text.startsWith('{')) {
        final d = jsonDecode(text);
        if (d is Map<String, dynamic> && d['kind'] is String) inner = d;
      }
    } catch (_) {}
    final kind = inner?['kind'];
    switch (kind) {
      case 'file_meta':
      case 'file_chunk':
        _handleFileEnvelope(inner!, from, inspector);
        return;
      case 'disappearing_text':
        _handleDisappearingText(inner!, inspector);
        return;
      case 'disappearing_reveal':
        handleRevealPayload(inner!);
        return;
      default:
        final msg = ChatMessage(
          MsgKind.theirs,
          utf8.decode(clear),
          inspector: inspector,
        );
        messages.add(msg);
        _noteUnread(from, msg);
    }
  }

  void _handleFileEnvelope(
    Map<String, dynamic> inner,
    String from,
    MessageInspector inspector,
  ) {
    final tid = inner['transfer_id'];
    if (tid is! String || tid.length != 32) {
      authFailures++;
      return;
    }
    if (inner['kind'] == 'file_meta') {
      if (_incomingFiles.containsKey(tid)) {
        authFailures++;
        _emit(
          'FILE_TRANSFER_REJECTED',
          'Files',
          'Rejected duplicate file metadata',
          ok: false,
        );
        return;
      }
      final name = inner['name'];
      final size = inner['size'];
      final sha = inner['sha256'];
      final chunks = inner['chunks'];
      if (name is! String ||
          size is! int ||
          sha is! String ||
          chunks is! int ||
          size <= 0 ||
          size > maxFileBytes ||
          chunks <= 0 ||
          !RegExp(r'^[0-9a-f]{64}$').hasMatch(sha) ||
          chunks != ((size + fileChunkSize - 1) ~/ fileChunkSize)) {
        authFailures++;
        _emit(
          'FILE_TRANSFER_REJECTED',
          'Files',
          'Rejected invalid file metadata',
          ok: false,
        );
        return;
      }
      final safe = sanitizeFileName(name);
      final ext = safe.contains('.') ? safe.split('.').last.toLowerCase() : '';
      if (!allowedFileExtensions.contains(ext)) {
        authFailures++;
        _emit(
          'FILE_TRANSFER_REJECTED',
          'Files',
          'Rejected disallowed file type',
          ok: false,
        );
        return;
      }
      final pendingBytes = _incomingFiles.values.fold<int>(
        0,
        (sum, f) => sum + f.size,
      );
      if (pendingBytes + size > maxRetainedAttachmentBytes) {
        authFailures++;
        _emit(
          'FILE_TRANSFER_REJECTED',
          'Files',
          'Rejected file transfer: memory limit exceeded',
          ok: false,
        );
        return;
      }
      _incomingFiles[tid] = _IncomingFile(tid, safe, size, sha, chunks);
      transferProgress[tid] = 0;
      transferLabels[tid] = 'Receiving $safe';
      _emit(
        'FILE_TRANSFER_STARTED',
        'Files',
        'Receiving encrypted file "$safe" ($size bytes)',
        ok: true,
        data: {'transfer_id': tid, 'bytes': size},
      );
      return;
    }
    final incoming = _incomingFiles[tid];
    if (incoming == null) {
      authFailures++;
      _emit(
        'FILE_TRANSFER_REJECTED',
        'Files',
        'Rejected file chunk without metadata',
        ok: false,
      );
      return;
    }
    final index = inner['index'];
    final total = inner['total'];
    final dataB64 = inner['data'];
    if (index is! int ||
        total is! int ||
        dataB64 is! String ||
        total != incoming.chunks ||
        index != incoming.nextIndex) {
      _incomingFiles.remove(tid);
      transferProgress.remove(tid);
      transferLabels.remove(tid);
      authFailures++;
      _emit(
        'FILE_TRANSFER_REJECTED',
        'Files',
        'Rejected out-of-order or replayed file chunk',
        ok: false,
      );
      return;
    }
    List<int> chunk;
    try {
      chunk = unb64(dataB64);
    } catch (_) {
      _incomingFiles.remove(tid);
      transferProgress.remove(tid);
      transferLabels.remove(tid);
      authFailures++;
      return;
    }
    if (chunk.isEmpty ||
        chunk.length > fileChunkSize ||
        incoming.buffer.length + chunk.length > incoming.size) {
      _incomingFiles.remove(tid);
      transferProgress.remove(tid);
      transferLabels.remove(tid);
      authFailures++;
      _emit(
        'FILE_TRANSFER_REJECTED',
        'Files',
        'Rejected oversized file chunk',
        ok: false,
      );
      return;
    }
    incoming.buffer.addAll(chunk);
    incoming.nextIndex++;
    transferProgress[tid] = incoming.nextIndex / incoming.chunks;
    if (incoming.nextIndex < incoming.chunks) {
      _emit(
        'FILE_CHUNK_RECEIVED',
        'Files',
        'Received chunk ${incoming.nextIndex}/${incoming.chunks}',
        ok: true,
        data: {'transfer_id': tid, 'index': index},
      );
      return;
    }
    final digest = crypto.sha256.convert(incoming.buffer).toString();
    if (incoming.buffer.length != incoming.size || digest != incoming.sha256) {
      _incomingFiles.remove(tid);
      transferProgress.remove(tid);
      transferLabels.remove(tid);
      authFailures++;
      _emit(
        'FILE_TRANSFER_REJECTED',
        'Files',
        'File digest or length mismatch — transfer rejected',
        ok: false,
      );
      _error('REJECTED file "${incoming.name}": digest/length mismatch');
      return;
    }
    final bytes = List<int>.of(incoming.buffer);
    _incomingFiles.remove(tid);
    transferProgress.remove(tid);
    transferLabels.remove(tid);
    _emit(
      'FILE_RECEIVED',
      'Files',
      'Verified encrypted file "${incoming.name}" (sha256 ${digest.substring(0, 12)}…)',
      ok: true,
      data: {
        'transfer_id': tid,
        'bytes': bytes.length,
        'sha256': digest,
        'name': incoming.name,
      },
      explain:
          'Chunks were AEAD-authenticated, strictly ordered, bounded, and verified against the sender SHA-256 before any save.',
    );
    final fileMsg = ChatMessage(
      MsgKind.theirs,
      incoming.name,
      inspector: inspector,
      isFile: true,
      fileName: incoming.name,
      fileSize: bytes.length,
      fileSha256: digest,
      fileBytes: bytes,
    );
    messages.add(fileMsg);
    _trimAttachmentBuffers();
    _noteUnread(from, fileMsg);
  }

  /// Processes an encrypted packet as if it arrived from the relay. Exposed so
  /// tests can replay/deliver packets (e.g. from a terminated session).
  Future<void> handleEncryptedMessage(EncryptedMsg m) => _onMsg(m);

  Future<void> sendText(String text, {bool disappearing = false}) async {
    final s = _session;
    if (s == null || !secure || text.trim().isEmpty) return;
    if (rekeyInProgress) {
      _error('cannot send: session rekey is in progress');
      return;
    }
    if (presenceLoaded && !onlinePeers.contains(peerId)) {
      _error('cannot send: $peerId is not connected to the relay');
      return;
    }
    final msgId = hex(randomBytes(12));
    final payload = disappearing
        ? utf8.encode(
            jsonEncode({
              'kind': 'disappearing_text',
              'msg_id': msgId,
              'ttl_sec': 10,
              'text': text,
            }),
          )
        : utf8.encode(text);
    final sent = await s.encrypt(payload);
    messagesEncrypted++;
    _emit(
      'MESSAGE_ENCRYPTED',
      'Messaging',
      'Encrypted message seq ${sent.wire.seq} with ${s.sendKeyLabel}',
      data: {
        'seq': sent.wire.seq,
        'plaintext_bytes': payload.length,
        'ciphertext_bytes': sent.wire.ciphertext.length,
        'nonce': b64(sent.wire.nonce),
        'disappearing': disappearing,
      },
      explain:
          'AES-256-GCM produces ciphertext plus a 16-byte tag; the seq is bound in the AAD.',
    );
    _send({'type': 'msg', 'to': peerId, 'body': sent.wire.toJson()});
    _emit(
      'PACKET_SENT',
      'Network',
      'Sent encrypted packet seq ${sent.wire.seq}',
      data: {'seq': sent.wire.seq},
    );
    messages.add(
      ChatMessage(
        MsgKind.mine,
        text,
        msgId: msgId,
        disappearing: disappearing,
        revealed: true,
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
      ),
    );
    if (disappearing) {
      _emit(
        'DISAPPEARING_SENT',
        'Messaging',
        'Sent disappearing message (concealed until recipient reveals)',
        ok: true,
        data: {'msg_id': msgId, 'ttl_sec': 10},
      );
    }
    notifyListeners();
  }

  void _handleDisappearingText(
    Map<String, dynamic> inner,
    MessageInspector inspector,
  ) {
    final msgId = inner['msg_id'];
    final ttl = inner['ttl_sec'];
    final text = inner['text'];
    if (msgId is! String ||
        msgId.isEmpty ||
        ttl != 10 ||
        text is! String ||
        text.isEmpty) {
      authFailures++;
      return;
    }
    if (messages.any((m) => m.msgId == msgId)) return;
    final msg = ChatMessage(
      MsgKind.theirs,
      text,
      msgId: msgId,
      disappearing: true,
      revealed: false,
      inspector: inspector,
    );
    messages.add(msg);
    _noteUnread(peerId, msg);
    _emit(
      'DISAPPEARING_RECEIVED',
      'Messaging',
      'Received disappearing message — concealed until revealed',
      ok: true,
      data: {'msg_id': msgId, 'ttl_sec': 10},
    );
  }

  /// User clicks "Click to Reveal". Starts the countdown once and sends an
  /// authenticated, session-bound reveal event to the peer.
  Future<void> revealMessage(String msgId) async {
    ChatMessage? msg;
    for (final m in messages) {
      if (m.msgId == msgId) {
        msg = m;
        break;
      }
    }
    if (msg == null || !msg.disappearing || msg.expired) return;
    if (msg.revealedAt != null) return; // repeated clicks never restart timer
    if (!msg.revealed) {
      msg.revealed = true;
      msg.revealedAt = DateTime.now();
      _scheduleExpiry(msg);
    }
    if (msg.kind == MsgKind.theirs) {
      final s = _session;
      if (s != null && secure) {
        final enc = utf8.encode(
          jsonEncode({
            'kind': 'disappearing_reveal',
            'msg_id': msgId,
            'session_id': s.id,
          }),
        );
        final sent = await s.encrypt(enc);
        messagesEncrypted++;
        _send({'type': 'msg', 'to': peerId, 'body': sent.wire.toJson()});
        _emit(
          'PACKET_SENT',
          'Network',
          'Sent encrypted packet seq ${sent.wire.seq}',
          data: {'seq': sent.wire.seq},
        );
      }
    }
    _emit(
      'DISAPPEARING_REVEALED',
      'Messaging',
      'Disappearing message revealed — 10 second countdown started',
      ok: true,
      data: {'msg_id': msgId},
    );
    notifyListeners();
  }

  /// Authenticated reveal notice from the peer. Locked once per message so a
  /// duplicate or replayed reveal cannot restart the countdown.
  void handleRevealPayload(Map<String, dynamic> inner) {
    final msgId = inner['msg_id'];
    final sid = inner['session_id'];
    if (msgId is! String || sid is! String) return;
    final current = _session?.id;
    if (current == null || sid != current) {
      authFailures++;
      _emit(
        'AUTHENTICATION_FAILED',
        'Messaging',
        'Rejected reveal event for a different session',
        ok: false,
      );
      notifyListeners();
      return;
    }
    ChatMessage? msg;
    for (final m in messages) {
      if (m.msgId == msgId) {
        msg = m;
        break;
      }
    }
    if (msg == null || !msg.disappearing || msg.expired) return;
    if (msg.revealedAt != null) return; // duplicate reveal ignored
    msg.revealedAt = DateTime.now();
    _scheduleExpiry(msg);
    _emit(
      'DISAPPEARING_REVEALED',
      'Messaging',
      'Peer revealed disappearing message — countdown started',
      ok: true,
      data: {'msg_id': msgId},
    );
    notifyListeners();
  }

  void _scheduleExpiry(ChatMessage msg) {
    _expiryTimers[msg.msgId]?.cancel();
    _expiryTimers[msg.msgId] = Timer(disappearingTtl, () {
      _expiryTimers.remove(msg.msgId);
      if (msg.expired) return;
      msg.expired = true;
      msg.revealed = false;
      msg.text = '';
      _emit(
        'DISAPPEARING_EXPIRED',
        'Messaging',
        'Disappearing message expired and plaintext was removed',
        ok: true,
        data: {'msg_id': msg.msgId},
      );
      notifyListeners();
    });
  }

  void _cancelExpiryTimers() {
    for (final t in _expiryTimers.values) {
      t.cancel();
    }
    _expiryTimers.clear();
  }

  /// Sends a file end-to-end encrypted in bounded authenticated chunks.
  Future<void> sendFile({
    required String name,
    required List<int> bytes,
  }) async {
    final s = _session;
    if (s == null || !secure) throw Exception('no secure session');
    if (rekeyInProgress) throw Exception('session rekey is in progress');
    if (presenceLoaded && !onlinePeers.contains(peerId)) {
      throw Exception('$peerId is not connected to the relay');
    }
    final safe = sanitizeFileName(name);
    final ext = safe.contains('.') ? safe.split('.').last.toLowerCase() : '';
    if (!allowedFileExtensions.contains(ext)) {
      throw Exception(
        'unsupported file type (allowed: ${allowedFileExtensions.join(', ')})',
      );
    }
    if (bytes.isEmpty || bytes.length > maxFileBytes) {
      throw Exception('file must be between 1 byte and 5 MB');
    }
    final tid = hex(randomBytes(16));
    final digest = crypto.sha256.convert(bytes).toString();
    final chunks = (bytes.length + fileChunkSize - 1) ~/ fileChunkSize;
    transferProgress[tid] = 0;
    transferLabels[tid] = 'Sending $safe';
    _emit(
      'FILE_TRANSFER_STARTED',
      'Files',
      'Sending encrypted file "$safe" (${bytes.length} bytes)',
      ok: true,
      data: {'transfer_id': tid, 'bytes': bytes.length, 'chunks': chunks},
    );
    notifyListeners();

    Future<void> sendInner(Map<String, dynamic> payload) async {
      final enc = utf8.encode(jsonEncode(payload));
      final sent = await s.encrypt(enc);
      messagesEncrypted++;
      _send({'type': 'msg', 'to': peerId, 'body': sent.wire.toJson()});
      _emit(
        'PACKET_SENT',
        'Network',
        'Sent encrypted packet seq ${sent.wire.seq}',
        data: {'seq': sent.wire.seq},
      );
    }

    await sendInner({
      'kind': 'file_meta',
      'transfer_id': tid,
      'name': safe,
      'size': bytes.length,
      'sha256': digest,
      'chunks': chunks,
    });
    for (var i = 0; i < chunks; i++) {
      if (!secure || _session != s || s.destroyed) {
        transferProgress.remove(tid);
        transferLabels.remove(tid);
        _emit(
          'FILE_TRANSFER_ABORTED',
          'Files',
          'File transfer aborted: session ended',
          ok: false,
        );
        notifyListeners();
        return;
      }
      final start = i * fileChunkSize;
      final end = (start + fileChunkSize < bytes.length)
          ? start + fileChunkSize
          : bytes.length;
      await sendInner({
        'kind': 'file_chunk',
        'transfer_id': tid,
        'index': i,
        'total': chunks,
        'data': b64(bytes.sublist(start, end)),
      });
      transferProgress[tid] = (i + 1) / chunks;
      notifyListeners();
      await Future.delayed(Duration.zero);
    }
    transferProgress.remove(tid);
    transferLabels.remove(tid);
    _emit(
      'FILE_SENT',
      'Files',
      'Sent encrypted file "$safe" (sha256 ${digest.substring(0, 12)}…)',
      ok: true,
      data: {
        'transfer_id': tid,
        'bytes': bytes.length,
        'sha256': digest,
        'name': safe,
      },
    );
    messages.add(
      ChatMessage(
        MsgKind.mine,
        safe,
        isFile: true,
        fileName: safe,
        fileSize: bytes.length,
        fileSha256: digest,
        fileBytes: List<int>.of(bytes),
      ),
    );
    _trimAttachmentBuffers();
    notifyListeners();
  }

  /// Explicit recipient action: writes a received, verified file to the chosen
  /// destination. Never auto-opens files.
  Future<void> saveReceivedFile(String msgId, String destination) async {
    final msg = messages.where((m) => m.msgId == msgId).firstOrNull;
    if (msg == null || !msg.isFile) {
      throw Exception('file message not found');
    }
    final bytes = msg.fileBytes;
    if (bytes == null) {
      throw Exception('file content is no longer retained in memory');
    }
    final dest = destination.trim();
    if (dest.isEmpty) throw Exception('choose a save destination');
    final file = File(dest);
    await file.writeAsBytes(bytes, flush: true);
    await _restrictMode(file, '600');
    msg.fileSaved = true;
    _emit('FILE_SAVED', 'Files', 'Saved received file as requested', ok: true);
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
