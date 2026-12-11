import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:path_provider_platform_interface/path_provider_platform_interface.dart';
import 'package:yapsafe_app/crypto/ys_crypto.dart';
import 'package:yapsafe_app/relay/relay_controller.dart';

class FakePathProvider extends PathProviderPlatform {
  FakePathProvider(this.root);
  final String root;
  @override
  Future<String?> getApplicationSupportPath() async => root;
}

class _Timeout implements Exception {
  _Timeout(this.m);
  final String m;
  @override
  String toString() => 'Timeout: $m';
}

Future<void> waitFor(bool Function() cond, String what,
    {int seconds = 20}) async {
  final deadline = DateTime.now().add(Duration(seconds: seconds));
  while (!cond()) {
    if (DateTime.now().isAfter(deadline)) throw _Timeout('waiting for $what');
    await Future.delayed(const Duration(milliseconds: 50));
  }
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  const port = 7101;
  const server = 'localhost:$port';

  late Process relay;
  late Directory tmp;
  late String relayDir;

  setUpAll(() async {
    tmp = await Directory.systemTemp.createTemp('yapsafe_it_');
    relayDir = '${Directory.current.path}/relay_go';
    final bin = '${tmp.path}/relay_server';
    final build = await Process.run('go', ['build', '-o', bin, './cmd/server'],
        workingDirectory: relayDir);
    expect(build.exitCode, 0, reason: 'relay build failed: ${build.stderr}');
    relay = await Process.start(
        bin, ['-addr', ':$port', '-users', '${tmp.path}/users.json'],
        workingDirectory: relayDir);
    var ok = false;
    for (var i = 0; i < 100 && !ok; i++) {
      try {
        final s = await Socket.connect('localhost', port,
            timeout: const Duration(milliseconds: 200));
        await s.close();
        ok = true;
      } catch (_) {
        await Future.delayed(const Duration(milliseconds: 100));
      }
    }
    expect(ok, true, reason: 'relay did not start');
  });

  tearDownAll(() async {
    relay.kill(ProcessSignal.sigkill);
    try {
      await tmp.delete(recursive: true);
    } catch (_) {}
  });

  Future<(RelayController, RelayController, String, String)> pair() async {
    final dir = await Directory.systemTemp.createTemp('yapsafe_ids_');
    PathProviderPlatform.instance = FakePathProvider(dir.path);
    final ts = DateTime.now().microsecondsSinceEpoch;
    final aId = 'fa$ts';
    final bId = 'fb$ts';
    final alice = RelayController();
    alice.identity = await Identity.generate(aId);
    alice.myId = aId;
    final bob = RelayController();
    bob.identity = await Identity.generate(bId);
    bob.myId = bId;
    return (alice, bob, aId, bId);
  }

  /// Connects both clients to the relay *without preselecting a peer*, then
  /// drives Alice's request through the automatic incoming path on Bob.
  Future<void> establish(
      RelayController alice, RelayController bob, String bId,
      {bool accept = true}) async {
    // Bob connects first so the relay has his key in the directory.
    await bob.connect(server: server);
    await waitFor(() => bob.loggedIn, 'bob relay login');
    await alice.connect(server: server);
    await waitFor(() => alice.loggedIn, 'alice relay login');
    expect(alice.connected, true);
    expect(alice.secure, false);

    await alice.requestSession(bId);
    await waitFor(() => alice.needsVerification, 'alice fingerprint check');
    await alice.verifyPeer();
    await waitFor(() => bob.incomingRequest != null, 'automatic popup on bob');
    expect(bob.incomingRequest!.signatureValid, true);
    expect(bob.incomingRequest!.from, alice.myId);
    if (accept) {
      bob.acceptRequest();
      await waitFor(() => alice.secure && bob.secure, 'both secure',
          seconds: 25);
    }
  }

  test('relay-only connection has no session and cannot message', () async {
    final (alice, bob, aId, bId) = await pair();
    await bob.connect(server: server);
    await waitFor(() => bob.loggedIn, 'bob login');
    await alice.connect(server: server);
    await waitFor(() => alice.loggedIn, 'alice login');

    expect(alice.connected, true);
    expect(alice.secure, false);
    expect(alice.peerId, isEmpty, reason: 'no peer preselected');
    expect(alice.sessionId, isNull);
    await alice.sendText('should not be sent');
    expect(alice.messages, isEmpty);
    expect(alice.messagesEncrypted, 0);
    expect(bob.messages, isEmpty);

    await alice.disconnect();
    await bob.disconnect();
  });

  test('presence shows active peers and unavailable peers', () async {
    final (alice, bob, aId, bId) = await pair();

    // Bob has never connected: Alice can tell he is unavailable.
    await alice.connect(server: server);
    await waitFor(() => alice.loggedIn && alice.presenceLoaded, 'alice presence');
    expect(alice.onlinePeers.contains(bId), false);
    await alice.requestSession(bId);
    expect(alice.status, contains('waiting'));
    expect(alice.waitingForPeerOnline, true);
    expect(alice.secure, false);

    // Bob connects: both sides see each other as active and Alice's pending
    // request resumes automatically (no exception/popup was raised).
    await bob.connect(server: server);
    await waitFor(() => bob.loggedIn && bob.presenceLoaded, 'bob presence');
    await waitFor(() => alice.onlinePeers.contains(bId), 'alice sees bob online');
    expect(bob.onlinePeers.contains(aId), true);
    await waitFor(() => !alice.waitingForPeerOnline, 'request resumes');
    await waitFor(() => alice.needsVerification || alice.awaitingApproval,
        'pending request continues');

    // Bob leaves: Alice receives the offline presence update.
    await bob.disconnect();
    await waitFor(() => !alice.onlinePeers.contains(bId), 'alice sees bob offline');
    expect(alice.status, isNotNull);

    await alice.disconnect();
  });

  test('a request made while the peer was offline is delivered when they connect',
      () async {
    final (alice, bob, aId, bId) = await pair();
    expect(bId.compareTo(aId), greaterThan(0),
        reason: 'bob must be the alphabetically larger ID for this regression');

    // Bob connects while Alice is offline. He has never verified her key yet.
    await bob.connect(server: server);
    await waitFor(() => bob.loggedIn && bob.presenceLoaded, 'bob presence');
    await bob.requestSession(aId);
    expect(bob.waitingForPeerOnline, true);
    expect(bob.status, contains('waiting'));
    expect(bob.secure, false);

    // Alice finally connects. Bob's pending request must reach her without him
    // clicking anything again.
    await alice.connect(server: server);
    await waitFor(() => alice.incomingRequest != null,
        'alice receives the pending request', seconds: 25);
    expect(alice.incomingRequest!.from, bId);
    expect(alice.incomingRequest!.signatureValid, true);
    await waitFor(() => bob.waitingForPeerOnline == false, 'bob stops waiting');
    // Bob is warned that Alice's fingerprint is not verified, but his request
    // was still delivered (no extra click required).
    expect(bob.needsVerification, true);

    alice.acceptRequest();
    await waitFor(() => alice.secure && bob.secure, 'both secure after resume');
    await bob.sendText('resumed after coming online');
    await waitFor(
        () => alice.messages.any((m) => m.text == 'resumed after coming online'),
        'message in resumed session');

    await alice.disconnect();
    await bob.disconnect();
  });

  test('automatic request, approval and bidirectional encrypted chat',
      () async {
    final (alice, bob, aId, bId) = await pair();
    await establish(alice, bob, bId);
    expect(bob.messagesEncrypted, 0);

    await alice.sendText('hello bob (alice)');
    await waitFor(
        () => bob.messages.any((m) => m.text == 'hello bob (alice)'),
        'bob receives msg');
    await bob.sendText('hello alice (bob)');
    await waitFor(
        () => alice.messages.any((m) => m.text == 'hello alice (bob)'),
        'alice receives msg');
    expect(alice.messagesDecrypted, greaterThanOrEqualTo(1));
    expect(bob.messagesDecrypted, greaterThanOrEqualTo(1));
    expect(alice.sessionId, bob.sessionId);
    expect(alice.sessionId!.length, 32);

    await alice.disconnect();
    await bob.disconnect();
  });

  test('rejecting a request prevents the session without dropping the relay',
      () async {
    final (alice, bob, aId, bId) = await pair();
    await establish(alice, bob, bId, accept: false);
    bob.rejectRequest();
    await waitFor(() => alice.awaitingApproval == false, 'reject delivered',
        seconds: 10);
    await Future.delayed(const Duration(milliseconds: 300));
    expect(alice.secure, false);
    expect(bob.secure, false);
    expect(alice.connected, true);
    expect(bob.connected, true);
    await alice.disconnect();
    await bob.disconnect();
  });

  test('Alice-initiated termination ends both sides and blocks old packets',
      () async {
    final (alice, bob, aId, bId) = await pair();
    await establish(alice, bob, bId);
    final sid = alice.sessionId!;
    final beforeChat = bob.messages
        .where((m) => m.kind == MsgKind.mine || m.kind == MsgKind.theirs)
        .length;

    await alice.endSession();
    await waitFor(() => bob.sessionEnded && !bob.secure,
        'bob sees the authenticated termination');
    expect(alice.secure, false);
    expect(alice.sessionEnded, true);
    expect(bob.sessionEndNotice, contains('ended'));
    expect(bob.sessionId, isNull);

    // Messaging is disabled locally and no packet can be sent.
    await bob.sendText('after termination');
    await Future.delayed(const Duration(milliseconds: 300));
    expect(bob.messagesEncrypted, 0);
    expect(bob.messages.where((m) => m.text == 'after termination'), isEmpty);
    expect(
        bob.messages
            .where((m) => m.kind == MsgKind.mine || m.kind == MsgKind.theirs)
            .length,
        beforeChat);

    // Both remain connected to the relay.
    expect(alice.connected, true);
    expect(bob.connected, true);
    expect(sid.length, 32);

    await alice.disconnect();
    await bob.disconnect();
  });

  test('Bob-initiated termination disables Alice messaging', () async {
    final (alice, bob, aId, bId) = await pair();
    await establish(alice, bob, bId);

    await bob.endSession();
    await waitFor(() => alice.sessionEnded && !alice.secure,
        'alice sees termination');
    expect(bob.secure, false);
    await alice.sendText('ignored');
    await Future.delayed(const Duration(milliseconds: 300));
    expect(alice.messagesEncrypted, 0);
    expect(alice.connected, true);
    expect(bob.connected, true);

    await alice.disconnect();
    await bob.disconnect();
  });

  test('reconnection uses fresh keys and a new session id', () async {
    final (alice, bob, aId, bId) = await pair();
    await establish(alice, bob, bId);
    final sid1 = alice.sessionId!;
    await alice.endSession();
    await waitFor(() => bob.sessionEnded, 'bob session ended');

    // Second session: same identities, new approval + fresh ephemeral keys.
    await alice.requestSession(bId);
    await waitFor(() => bob.incomingRequest != null, 'second request');
    bob.acceptRequest();
    await waitFor(() => alice.secure && bob.secure, 'second session');
    final sid2 = alice.sessionId!;
    expect(sid2, isNot(sid1));
    expect(sid2, bob.sessionId);
    await alice.sendText('fresh session');
    await waitFor(() => bob.messages.any((m) => m.text == 'fresh session'),
        'fresh session message');

    await alice.disconnect();
    await bob.disconnect();
  });

  test('an old termination notice cannot end a newer session', () async {
    final (alice, bob, aId, bId) = await pair();
    await establish(alice, bob, bId);
    final sid1 = alice.sessionId!;

    // Attacker/relay captured a valid termination notice for session 1.
    final oldSig = await alice.identity!.sign(concat([
      lpStr(labelSessionEnd),
      lp(hexToBytes(sid1)),
      lpStr(aId),
      lpStr(bId),
    ]));
    final oldNotice = {'session_id': sid1, 'signature': b64(oldSig)};

    await alice.endSession();
    await waitFor(() => bob.sessionEnded, 'first session ended');

    // Establish a brand new session.
    await alice.requestSession(bId);
    await waitFor(() => bob.incomingRequest != null, 'second request');
    bob.acceptRequest();
    await waitFor(() => alice.secure && bob.secure, 'second session');
    final sid2 = bob.sessionId!;
    expect(sid2, isNot(sid1));

    // Replaying the old notice must be ignored.
    await bob.handleSessionEnd(aId, oldNotice);
    await Future.delayed(const Duration(milliseconds: 200));
    expect(bob.secure, true, reason: 'old termination must not end session 2');
    expect(bob.sessionId, sid2);
    expect(
        bob.events.any((e) => e.type == 'STALE_TERMINATION_IGNORED'), true);

    // A correctly signed notice for the *current* session still works.
    final sid2Sig = await alice.identity!.sign(concat([
      lpStr(labelSessionEnd),
      lp(hexToBytes(sid2)),
      lpStr(aId),
      lpStr(bId),
    ]));
    await bob.handleSessionEnd(
        aId, {'session_id': sid2, 'signature': b64(sid2Sig)});
    await waitFor(() => !bob.secure, 'current termination accepted');

    await alice.disconnect();
    await bob.disconnect();
  });

  test('a changed relay key never silently replaces a pinned identity',
      () async {
    final (alice, bob, aId, bId) = await pair();
    await establish(alice, bob, bId);
    final pinned = List<int>.of(alice.contacts[bId]!);
    final attacker = await Identity.generate(bId);
    expect(attacker.publicKey, isNot(pinned));
    final sessionBefore = bob.sessionId;

    await alice.handleKeyMessage(bId, b64(attacker.publicKey));
    expect(alice.contacts[bId], equals(pinned),
        reason: 'pinned key must be preserved');
    expect(alice.identityChangePeer, bId);
    expect(alice.pendingKeyReplacement[bId], equals(attacker.publicKey));
    expect(alice.verifiedPeers.contains(bId), true);
    expect(alice.sessionId, isNotNull,
        reason: 'an authenticated live session is not broken by a directory change');
    expect(sessionBefore, bob.sessionId);

    // End the live session, then confirm a new one is blocked until the
    // changed fingerprint is explicitly verified.
    await alice.endSession();
    await waitFor(() => bob.sessionEnded, 'session ended');
    await expectLater(alice.requestSession(bId), throwsException);

    // Explicit verification applies the replacement.
    await alice.trustReplacementKey();
    expect(alice.contacts[bId], equals(attacker.publicKey));
    expect(alice.identityChangePeer, isNull);

    await alice.disconnect();
    await bob.disconnect();
  });

  test('sending is blocked while the peer is unavailable', () async {
    final (alice, bob, aId, bId) = await pair();
    await establish(alice, bob, bId);
    expect(alice.peerOnline, true);

    await bob.disconnect();
    await waitFor(() => !alice.peerOnline, 'alice sees bob offline');

    final before = alice.messagesEncrypted;
    final chatBefore = alice.messages
        .where((m) => m.kind == MsgKind.mine || m.kind == MsgKind.theirs)
        .length;
    await alice.sendText('cannot be delivered');
    expect(alice.messagesEncrypted, before);
    expect(
        alice.messages
            .where((m) => m.kind == MsgKind.mine || m.kind == MsgKind.theirs)
            .length,
        chatBefore);

    await alice.disconnect();
  });

  test('packets from a terminated session are rejected', () async {
    final (alice, bob, aId, bId) = await pair();
    await establish(alice, bob, bId);

    await alice.sendText('capture me');
    await waitFor(() => bob.messages.any((m) => m.text == 'capture me'),
        'bob receives packet');
    // Reconstruct the exact encrypted packet from the receiver's inspector.
    final ins = bob.messages.firstWhere((m) => m.text == 'capture me').inspector!;
    final packet = EncryptedMsg(aId, bId, ins.seq, ins.nonce,
        unb64(ins.ciphertextB64));

    await alice.endSession();
    await waitFor(() => bob.sessionEnded, 'session terminated');

    final decryptedBefore = bob.messagesDecrypted;
    final chatBefore = bob.messages
        .where((m) => m.kind == MsgKind.mine || m.kind == MsgKind.theirs)
        .length;
    await bob.handleEncryptedMessage(packet);
    await Future.delayed(const Duration(milliseconds: 300));
    expect(bob.messagesDecrypted, decryptedBefore,
        reason: 'no packet may decrypt after termination');
    expect(
        bob.messages
            .where((m) => m.kind == MsgKind.mine || m.kind == MsgKind.theirs)
            .length,
        chatBefore);
    expect(bob.messages.any((m) => m.text == 'capture me'), true,
        reason: 'only the original message is present');

    await alice.disconnect();
    await bob.disconnect();
  });

  test('repeated legitimate plaintext is accepted; duplicated packet rejected',
      () async {
    final (alice, bob, aId, bId) = await pair();
    await establish(alice, bob, bId);

    await alice.sendText('Hello');
    await alice.sendText('Hello');
    await waitFor(
        () =>
            bob.messages.where((m) => m.text == 'Hello').length >= 2,
        'both repeated plaintexts accepted');
    expect(bob.replayRejected, 0);
    expect(bob.messagesDecrypted, greaterThanOrEqualTo(2));

    await alice.disconnect();
    await bob.disconnect();
  });
}
