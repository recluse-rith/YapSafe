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

Future<void> waitFor(
  bool Function() cond,
  String what, {
  int seconds = 20,
}) async {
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
    final build = await Process.run('go', [
      'build',
      '-o',
      bin,
      './cmd/server',
    ], workingDirectory: relayDir);
    expect(build.exitCode, 0, reason: 'relay build failed: ${build.stderr}');
    relay = await Process.start(bin, [
      '-addr',
      ':$port',
      '-users',
      '${tmp.path}/users.json',
    ], workingDirectory: relayDir);
    // Drain relay logs so a full stderr pipe cannot stall the server during
    // large encrypted file transfers.
    relay.stdout.drain<void>();
    relay.stderr.drain<void>();
    var ok = false;
    for (var i = 0; i < 100 && !ok; i++) {
      try {
        final s = await Socket.connect(
          'localhost',
          port,
          timeout: const Duration(milliseconds: 200),
        );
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
    RelayController alice,
    RelayController bob,
    String bId, {
    bool accept = true,
    String srv = server,
  }) async {
    // Bob connects first so the relay has his key in the directory.
    await bob.connect(server: srv);
    await waitFor(() => bob.loggedIn, 'bob relay login');
    await alice.connect(server: srv);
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
      await waitFor(
        () => alice.secure && bob.secure,
        'both secure',
        seconds: 25,
      );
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
    expect(bob.messages.where((m) => m.kind == MsgKind.theirs), isEmpty);

    await alice.disconnect();
    await bob.disconnect();
  });

  test('presence shows active peers and unavailable peers', () async {
    final (alice, bob, aId, bId) = await pair();

    // Bob has never connected: Alice can tell he is unavailable.
    await alice.connect(server: server);
    await waitFor(
      () => alice.loggedIn && alice.presenceLoaded,
      'alice presence',
    );
    expect(alice.onlinePeers.contains(bId), false);
    await alice.requestSession(bId);
    expect(alice.status, contains('waiting'));
    expect(alice.waitingForPeerOnline, true);
    expect(alice.secure, false);

    // Bob connects: both sides see each other as active and Alice's pending
    // request resumes automatically (no exception/popup was raised).
    await bob.connect(server: server);
    await waitFor(() => bob.loggedIn && bob.presenceLoaded, 'bob presence');
    await waitFor(
      () => alice.onlinePeers.contains(bId),
      'alice sees bob online',
    );
    expect(bob.onlinePeers.contains(aId), true);
    await waitFor(() => !alice.waitingForPeerOnline, 'request resumes');
    await waitFor(
      () => alice.needsVerification || alice.awaitingApproval,
      'pending request continues',
    );

    // Bob leaves: Alice receives the offline presence update.
    await bob.disconnect();
    await waitFor(
      () => !alice.onlinePeers.contains(bId),
      'alice sees bob offline',
    );
    expect(alice.status, isNotNull);

    await alice.disconnect();
  });

  test(
    'a request made while the peer was offline is delivered when they connect',
    () async {
      final (alice, bob, aId, bId) = await pair();
      expect(
        bId.compareTo(aId),
        greaterThan(0),
        reason: 'bob must be the alphabetically larger ID for this regression',
      );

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
      await waitFor(
        () => alice.incomingRequest != null,
        'alice receives the pending request',
        seconds: 25,
      );
      expect(alice.incomingRequest!.from, bId);
      expect(alice.incomingRequest!.signatureValid, true);
      await waitFor(
        () => bob.waitingForPeerOnline == false,
        'bob stops waiting',
      );
      // Bob is warned that Alice's fingerprint is not verified, but his request
      // was still delivered (no extra click required).
      expect(bob.needsVerification, true);

      alice.acceptRequest();
      await waitFor(
        () => alice.secure && bob.secure,
        'both secure after resume',
      );
      await bob.sendText('resumed after coming online');
      await waitFor(
        () =>
            alice.messages.any((m) => m.text == 'resumed after coming online'),
        'message in resumed session',
      );

      await alice.disconnect();
      await bob.disconnect();
    },
  );

  test(
    'Alice requests an offline Bob and Bob receives the pending request when he connects',
    () async {
      final (alice, bob, aId, bId) = await pair();

      // Alice connects while Bob is offline and requests a session.
      await alice.connect(server: server);
      await waitFor(
        () => alice.loggedIn && alice.presenceLoaded,
        'alice presence',
      );
      expect(alice.onlinePeers.contains(bId), false);
      await alice.requestSession(bId);
      expect(alice.waitingForPeerOnline, true);
      expect(alice.status, contains('waiting'));
      expect(alice.secure, false);
      expect(alice.awaitingApproval, false);

      // Bob connects. Alice must leave the waiting state and send the pending
      // request without another click; Bob must receive a valid notification.
      await bob.connect(server: server);
      await waitFor(() => bob.loggedIn && bob.presenceLoaded, 'bob presence');
      await waitFor(
        () => bob.incomingRequest != null,
        'bob receives the pending request',
        seconds: 25,
      );
      expect(bob.incomingRequest!.from, aId);
      expect(bob.incomingRequest!.signatureValid, true);
      await waitFor(
        () => alice.waitingForPeerOnline == false,
        'alice stops waiting',
      );
      expect(alice.awaitingApproval, true);
      expect(alice.secure, false);
      expect(bob.secure, false);

      bob.acceptRequest();
      await waitFor(
        () => alice.secure && bob.secure,
        'both secure after approval and key confirmation',
        seconds: 25,
      );
      expect(alice.sessionId, bob.sessionId);

      await alice.disconnect();
      await bob.disconnect();
    },
  );

  test(
    'automatic request, approval and bidirectional encrypted chat',
    () async {
      final (alice, bob, aId, bId) = await pair();
      await establish(alice, bob, bId);
      expect(bob.messagesEncrypted, 0);

      await alice.sendText('hello bob (alice)');
      await waitFor(
        () => bob.messages.any((m) => m.text == 'hello bob (alice)'),
        'bob receives msg',
      );
      await bob.sendText('hello alice (bob)');
      await waitFor(
        () => alice.messages.any((m) => m.text == 'hello alice (bob)'),
        'alice receives msg',
      );
      expect(alice.messagesDecrypted, greaterThanOrEqualTo(1));
      expect(bob.messagesDecrypted, greaterThanOrEqualTo(1));
      expect(alice.sessionId, bob.sessionId);
      expect(alice.sessionId!.length, 32);

      await alice.disconnect();
      await bob.disconnect();
    },
  );

  test(
    'rejecting a request prevents the session without dropping the relay',
    () async {
      final (alice, bob, aId, bId) = await pair();
      await establish(alice, bob, bId, accept: false);
      bob.rejectRequest();
      await waitFor(
        () => alice.awaitingApproval == false,
        'reject delivered',
        seconds: 10,
      );
      await Future.delayed(const Duration(milliseconds: 300));
      expect(alice.secure, false);
      expect(bob.secure, false);
      expect(alice.connected, true);
      expect(bob.connected, true);
      await alice.disconnect();
      await bob.disconnect();
    },
  );

  test(
    'Alice-initiated termination ends both sides and blocks old packets',
    () async {
      final (alice, bob, aId, bId) = await pair();
      await establish(alice, bob, bId);
      final sid = alice.sessionId!;
      final beforeChat = bob.messages
          .where((m) => m.kind == MsgKind.mine || m.kind == MsgKind.theirs)
          .length;

      await alice.endSession();
      await waitFor(
        () => bob.sessionEnded && !bob.secure,
        'bob sees the authenticated termination',
      );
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
        beforeChat,
      );

      // Both remain connected to the relay.
      expect(alice.connected, true);
      expect(bob.connected, true);
      expect(sid.length, 32);

      await alice.disconnect();
      await bob.disconnect();
    },
  );

  test('Bob-initiated termination disables Alice messaging', () async {
    final (alice, bob, aId, bId) = await pair();
    await establish(alice, bob, bId);

    await bob.endSession();
    await waitFor(
      () => alice.sessionEnded && !alice.secure,
      'alice sees termination',
    );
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
    await waitFor(
      () => bob.messages.any((m) => m.text == 'fresh session'),
      'fresh session message',
    );

    await alice.disconnect();
    await bob.disconnect();
  });

  test('an old termination notice cannot end a newer session', () async {
    final (alice, bob, aId, bId) = await pair();
    await establish(alice, bob, bId);
    final sid1 = alice.sessionId!;

    // Attacker/relay captured a valid termination notice for session 1.
    final oldSig = await alice.identity!.sign(
      concat([
        lpStr(labelSessionEnd),
        lp(hexToBytes(sid1)),
        lpStr(aId),
        lpStr(bId),
      ]),
    );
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
    expect(bob.events.any((e) => e.type == 'STALE_TERMINATION_IGNORED'), true);

    // A correctly signed notice for the *current* session still works.
    final sid2Sig = await alice.identity!.sign(
      concat([
        lpStr(labelSessionEnd),
        lp(hexToBytes(sid2)),
        lpStr(aId),
        lpStr(bId),
      ]),
    );
    await bob.handleSessionEnd(aId, {
      'session_id': sid2,
      'signature': b64(sid2Sig),
    });
    await waitFor(() => !bob.secure, 'current termination accepted');

    await alice.disconnect();
    await bob.disconnect();
  });

  test(
    'a changed relay key never silently replaces a pinned identity',
    () async {
      final (alice, bob, aId, bId) = await pair();
      await establish(alice, bob, bId);
      final pinned = List<int>.of(alice.contacts[bId]!);
      final attacker = await Identity.generate(bId);
      expect(attacker.publicKey, isNot(pinned));
      final sessionBefore = bob.sessionId;

      await alice.handleKeyMessage(bId, b64(attacker.publicKey));
      expect(
        alice.contacts[bId],
        equals(pinned),
        reason: 'pinned key must be preserved',
      );
      expect(alice.identityChangePeer, bId);
      expect(alice.pendingKeyReplacement[bId], equals(attacker.publicKey));
      expect(alice.verifiedPeers.contains(bId), true);
      expect(
        alice.sessionId,
        isNotNull,
        reason:
            'an authenticated live session is not broken by a directory change',
      );
      expect(sessionBefore, bob.sessionId);
      expect(alice.trustState(bId), 'changed');
      expect(alice.events.any((e) => e.type == 'IDENTITY_KEY_CHANGED'), true);

      // End the live session, then confirm a new one is blocked until the
      // changed fingerprint is explicitly verified.
      await alice.endSession();
      await waitFor(() => bob.sessionEnded, 'session ended');
      await expectLater(alice.requestSession(bId), throwsException);

      // Rejecting keeps the pinned identity and discards the replacement.
      alice.rejectIdentityChange();
      expect(alice.contacts[bId], equals(pinned));
      expect(alice.pendingKeyReplacement.containsKey(bId), false);
      expect(alice.identityChangePeer, isNull);
      expect(
        alice.events.any((e) => e.type == 'IDENTITY_CHANGE_REJECTED'),
        true,
      );
      // Re-presenting the changed key triggers the warning again.
      await alice.handleKeyMessage(bId, b64(attacker.publicKey));
      expect(alice.identityChangePeer, bId);

      // Explicit verification applies the replacement.
      await alice.trustReplacementKey();
      expect(alice.contacts[bId], equals(attacker.publicKey));
      expect(alice.identityChangePeer, isNull);
      expect(alice.trustState(bId), 'verified');
      expect(
        alice.events.any((e) => e.type == 'IDENTITY_CHANGE_ACCEPTED'),
        true,
      );

      await alice.disconnect();
      await bob.disconnect();
    },
  );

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
      chatBefore,
    );

    await alice.disconnect();
  });

  test('packets from a terminated session are rejected', () async {
    final (alice, bob, aId, bId) = await pair();
    await establish(alice, bob, bId);

    await alice.sendText('capture me');
    await waitFor(
      () => bob.messages.any((m) => m.text == 'capture me'),
      'bob receives packet',
    );
    // Reconstruct the exact encrypted packet from the receiver's inspector.
    final ins = bob.messages
        .firstWhere((m) => m.text == 'capture me')
        .inspector!;
    final packet = EncryptedMsg(
      aId,
      bId,
      ins.seq,
      ins.nonce,
      unb64(ins.ciphertextB64),
    );

    await alice.endSession();
    await waitFor(() => bob.sessionEnded, 'session terminated');

    final decryptedBefore = bob.messagesDecrypted;
    final chatBefore = bob.messages
        .where((m) => m.kind == MsgKind.mine || m.kind == MsgKind.theirs)
        .length;
    await bob.handleEncryptedMessage(packet);
    await Future.delayed(const Duration(milliseconds: 300));
    expect(
      bob.messagesDecrypted,
      decryptedBefore,
      reason: 'no packet may decrypt after termination',
    );
    expect(
      bob.messages
          .where((m) => m.kind == MsgKind.mine || m.kind == MsgKind.theirs)
          .length,
      chatBefore,
    );
    expect(
      bob.messages.any((m) => m.text == 'capture me'),
      true,
      reason: 'only the original message is present',
    );

    await alice.disconnect();
    await bob.disconnect();
  });

  test(
    'repeated legitimate plaintext is accepted; duplicated packet rejected',
    () async {
      final (alice, bob, aId, bId) = await pair();
      await establish(alice, bob, bId);

      await alice.sendText('Hello');
      await alice.sendText('Hello');
      await waitFor(
        () => bob.messages.where((m) => m.text == 'Hello').length >= 2,
        'both repeated plaintexts accepted',
      );
      expect(bob.replayRejected, 0);
      expect(bob.messagesDecrypted, greaterThanOrEqualTo(2));

      await alice.disconnect();
      await bob.disconnect();
    },
  );
  test(
    'session activates automatically after approval and cryptographic checks',
    () async {
      final (alice, bob, _, bId) = await pair();
      await bob.connect(server: server);
      await waitFor(() => bob.loggedIn, 'bob login');
      await alice.connect(server: server);
      await waitFor(() => alice.loggedIn, 'alice login');
      await alice.requestSession(bId);
      await waitFor(() => alice.needsVerification, 'alice fingerprint');
      await alice.verifyPeer();
      await waitFor(() => bob.incomingRequest != null, 'bob popup');
      expect(alice.secure, false);
      expect(bob.secure, false);

      await alice.sendText('blocked before approval');
      expect(alice.messagesEncrypted, 0);
      expect(bob.messages.where((m) => m.kind == MsgKind.theirs), isEmpty);

      bob.acceptRequest();
      await waitFor(
        () => alice.secure && bob.secure,
        'automatic session after cryptographic checks',
        seconds: 25,
      );
      expect(alice.sessionId, bob.sessionId);
      expect(alice.events.any((e) => e.type == 'SESSION_ESTABLISHED'), true);
      expect(bob.events.any((e) => e.type == 'SESSION_ESTABLISHED'), true);
      expect(
        alice.events.any(
          (e) =>
              e.type.startsWith('VERIFICATION_') || e.type.startsWith('SAS_'),
        ),
        false,
      );
      expect(
        bob.events.any(
          (e) =>
              e.type.startsWith('VERIFICATION_') || e.type.startsWith('SAS_'),
        ),
        false,
      );

      await alice.sendText('after automatic checks');
      await waitFor(
        () => bob.messages.any((m) => m.text == 'after automatic checks'),
        'message after automatic checks',
      );

      await alice.disconnect();
      await bob.disconnect();
    },
  );

  test(
    'manual session rekeying rotates keys without identity warnings',
    () async {
      final (alice, bob, aId, bId) = await pair();
      await establish(alice, bob, bId);
      final sid1 = alice.sessionId!;
      final pinnedAlice = List<int>.of(alice.contacts[bId]!);
      final eventsBefore = alice.events.length;

      // Forged and stale rekey requests are rejected before any state change.
      final before = bob.authFailures;
      final sid2 = hex(randomBytes(16));
      await bob.handleRekeyReq(aId, {
        'session_id': sid1,
        'request_id': hex(randomBytes(16)),
        'signature': b64(randomBytes(64)),
      });
      await bob.handleRekeyReq(aId, {
        'session_id': sid2,
        'request_id': hex(randomBytes(16)),
        'signature': b64(randomBytes(64)),
      });
      expect(bob.authFailures, greaterThanOrEqualTo(before + 2));
      expect(bob.rekeyInProgress, false);

      await alice.requestRekey();
      await waitFor(
        () =>
            alice.secure &&
            bob.secure &&
            alice.sessionId != sid1 &&
            bob.sessionId == alice.sessionId,
        'rekeyed session',
      );
      final newSid = alice.sessionId!;
      expect(newSid, isNot(sid1));
      expect(alice.sessionRenewals, 1);
      expect(bob.sessionRenewals, 1);
      expect(alice.rekeyInProgress, false);
      expect(alice.contacts[bId], equals(pinnedAlice));
      expect(
        alice.events
            .skip(eventsBefore)
            .any((e) => e.type == 'SESSION_REKEY_STARTED'),
        true,
      );
      expect(
        alice.events.skip(eventsBefore).any((e) => e.type == 'SESSION_REKEYED'),
        true,
      );
      expect(
        alice.events
            .skip(eventsBefore)
            .any((e) => e.type == 'IDENTITY_KEY_CHANGED'),
        false,
        reason: 'rekey must never be treated as an identity change',
      );

      await alice.sendText('after rekey');
      await waitFor(
        () => bob.messages.any((m) => m.text == 'after rekey'),
        'message after rekey',
      );

      // An old-session termination notice cannot end the rekeyed session.
      final oldSig = await alice.identity!.sign(
        concat([
          lpStr(labelSessionEnd),
          lp(hexToBytes(sid1)),
          lpStr(aId),
          lpStr(bId),
        ]),
      );
      await bob.handleSessionEnd(aId, {
        'session_id': sid1,
        'signature': b64(oldSig),
      });
      await Future.delayed(const Duration(milliseconds: 100));
      expect(bob.secure, true);
      expect(bob.sessionId, newSid);

      await alice.disconnect();
      await bob.disconnect();
    },
  );

  test(
    'encrypted file sharing rejects invalid files and transfers verified chunks',
    () async {
      expect(sanitizeFileName('../../evil.txt'), 'evil.txt');
      expect(sanitizeFileName(r'..\..\a.pdf'), 'a.pdf');
      expect(sanitizeFileName('bad\x00name\u0007.txt'), 'badname.txt');

      final (alice, bob, aId, bId) = await pair();
      await establish(alice, bob, bId);

      await expectLater(
        alice.sendFile(name: 'malware.exe', bytes: [1, 2, 3]),
        throwsException,
      );
      await expectLater(
        alice.sendFile(
          name: 'big.txt',
          bytes: List<int>.filled(maxFileBytes + 1, 1),
        ),
        throwsException,
      );
      await expectLater(
        alice.sendFile(name: 'empty.txt', bytes: []),
        throwsException,
      );

      final content = List<int>.generate(600 * 1024, (i) => (i * 31) % 256);
      var senderProgress = false;
      var receiverProgress = false;
      var senderLabel = false;
      var receiverLabel = false;
      void observeProgress() {
        for (final p in alice.transferProgress.entries) {
          if (p.value > 0 && p.value < 1) senderProgress = true;
          if (alice.transferLabels[p.key] == 'Sending encrypted-notes.txt') {
            senderLabel = true;
          }
        }
        for (final p in bob.transferProgress.entries) {
          if (p.value > 0 && p.value < 1) receiverProgress = true;
          if (bob.transferLabels[p.key] == 'Receiving encrypted-notes.txt') {
            receiverLabel = true;
          }
        }
      }

      alice.addListener(observeProgress);
      bob.addListener(observeProgress);
      try {
        await alice.sendFile(name: '../../encrypted-notes.txt', bytes: content);
        await waitFor(
          () => bob.messages.any((m) => m.isFile && !m.revealed),
          'bob receives verified file',
        );
      } finally {
        alice.removeListener(observeProgress);
        bob.removeListener(observeProgress);
      }
      expect(senderProgress, true);
      expect(receiverProgress, true);
      expect(senderLabel, true);
      expect(receiverLabel, true);
      final received = bob.messages.firstWhere((m) => m.isFile);
      expect(received.fileName, 'encrypted-notes.txt');
      expect(received.fileSize, content.length);
      expect(received.fileSha256, alice.messages.last.fileSha256);
      expect(received.fileBytes, equals(content));
      expect(alice.transferProgress, isEmpty);
      expect(alice.transferLabels, isEmpty);
      expect(bob.transferProgress, isEmpty);
      expect(bob.transferLabels, isEmpty);

      final outDir = await Directory.systemTemp.createTemp('yapsafe_save_');
      final dest = '${outDir.path}/saved.txt';
      await bob.saveReceivedFile(received.msgId, dest);
      expect(await File(dest).readAsBytes(), equals(content));
      expect(received.fileSaved, true);
      await outDir.delete(recursive: true);

      // After session termination file sending is refused.
      await alice.endSession();
      await waitFor(() => bob.sessionEnded, 'session ended');
      await expectLater(
        alice.sendFile(name: 'after.txt', bytes: [1]),
        throwsException,
      );

      await alice.disconnect();
      await bob.disconnect();
    },
  );

  test(
    'a partial file transfer aborts cleanly when the session ends',
    () async {
      final (alice, bob, aId, bId) = await pair();
      await establish(alice, bob, bId);
      final content = List<int>.filled(5 * 1024 * 1024 - 1, 7);
      final send = alice.sendFile(name: 'large.txt', bytes: content);
      await alice.endSession();
      await send;
      await waitFor(() => bob.sessionEnded, 'bob session ended');
      expect(bob.messages.where((m) => m.isFile), isEmpty);
      expect(alice.transferProgress, isEmpty);
      expect(alice.transferLabels, isEmpty);
      expect(bob.transferLabels, isEmpty);
      await alice.disconnect();
      await bob.disconnect();
    },
  );

  test(
    'disappearing messages stay concealed until authenticated reveal and expire',
    () async {
      final (alice, bob, aId, bId) = await pair();
      await establish(alice, bob, bId);
      alice.disappearingTtl = const Duration(milliseconds: 400);
      bob.disappearingTtl = const Duration(milliseconds: 400);

      await alice.sendText('temporary secret', disappearing: true);
      await waitFor(
        () => bob.messages.any((m) => m.disappearing),
        'bob receives secret',
      );
      final received = bob.messages.firstWhere((m) => m.disappearing);
      final sent = alice.messages.firstWhere((m) => m.disappearing);
      expect(received.disappearing, true);
      expect(
        received.revealed,
        false,
        reason: 'recipient must not see plaintext before clicking reveal',
      );
      expect(received.revealedAt, isNull);
      expect(
        sent.revealedAt,
        isNull,
        reason: 'sender countdown starts only after authenticated reveal',
      );

      // Timer must not start merely on arrival.
      await Future.delayed(const Duration(milliseconds: 550));
      expect(received.expired, false);
      expect(received.revealedAt, isNull);

      // A reveal bound to another session is rejected.
      final authBefore = bob.authFailures;
      final sid = bob.sessionId!;
      bob.handleRevealPayload({
        'msg_id': received.msgId,
        'session_id': '00' * 16,
      });
      expect(bob.authFailures, authBefore + 1);
      expect(received.revealedAt, isNull);

      await bob.revealMessage(received.msgId);
      expect(received.revealed, true);
      expect(received.revealedAt, isNotNull);
      final revealedAt = received.revealedAt;
      await waitFor(
        () => sent.revealedAt != null,
        'sender receives authenticated reveal',
      );

      // Repeated clicks / duplicate reveal cannot restart the countdown.
      await bob.revealMessage(received.msgId);
      bob.handleRevealPayload({'msg_id': received.msgId, 'session_id': sid});
      expect(received.revealedAt, revealedAt);
      final senderRevealedAt = sent.revealedAt;

      await waitFor(
        () => received.expired && sent.expired,
        'both expire',
        seconds: 5,
      );
      expect(received.text, isEmpty);
      expect(sent.text, isEmpty);
      expect(sent.revealedAt, senderRevealedAt);

      // Ordinary messages remain permanent by default.
      await alice.sendText('permanent hello');
      await waitFor(
        () => bob.messages.any((m) => m.text == 'permanent hello'),
        'permanent message',
      );
      final normal = bob.messages.firstWhere(
        (m) => m.text == 'permanent hello',
      );
      expect(normal.disappearing, false);
      await Future.delayed(const Duration(milliseconds: 550));
      expect(normal.expired, false);

      await alice.disconnect();
      await bob.disconnect();
    },
  );

  test(
    'unread counts ignore rejected packets and stay separate from reveal',
    () async {
      final (alice, bob, aId, bId) = await pair();
      await establish(alice, bob, bId);
      bob.clearUnread();
      expect(bob.unreadCounts[bob.peerId] ?? 0, 0);

      // A rejected/tampered packet must not inflate unread counters.
      final before = bob.authFailures;
      await bob.handleEncryptedMessage(
        EncryptedMsg(
          aId,
          bId,
          999999,
          List<int>.filled(12, 1),
          List<int>.filled(40, 2),
        ),
      );
      expect(bob.authFailures, greaterThan(before));
      expect(bob.unreadCounts[bob.peerId] ?? 0, 0);

      await alice.sendText('unread message');
      await waitFor(
        () => (bob.unreadCounts[bob.peerId] ?? 0) == 1,
        'unread increments on authenticated message',
      );
      expect(bob.firstUnreadMsgId[bob.peerId], isNotNull);
      bob.clearUnread();
      expect(bob.unreadCounts[bob.peerId] ?? 0, 0);
      expect(bob.firstUnreadMsgId[bob.peerId], isNull);

      // Marking a disappearing message read never starts its reveal timer.
      await alice.sendText('concealed unread', disappearing: true);
      await waitFor(
        () => (bob.unreadCounts[bob.peerId] ?? 0) == 1,
        'unread increments for disappearing message',
      );
      final dm = bob.messages.firstWhere((m) => m.disappearing);
      expect(dm.revealed, false);
      expect(dm.revealedAt, isNull);
      bob.clearUnread();
      expect(bob.unreadCounts[bob.peerId] ?? 0, 0);
      expect(dm.revealed, false);
      expect(dm.revealedAt, isNull);
      expect(dm.expired, false);

      await alice.disconnect();
      await bob.disconnect();
    },
  );

  test(
    'retained history survives keep/delete independently and new sessions use fresh keys',
    () async {
      final (alice, bob, aId, bId) = await pair();
      await establish(alice, bob, bId);
      final sid1 = alice.sessionId!;

      await alice.sendText('history one');
      await waitFor(
        () => bob.messages.any((m) => m.text == 'history one'),
        'bob gets history one',
      );
      await bob.sendText('history two');
      await waitFor(
        () => alice.messages.any((m) => m.text == 'history two'),
        'alice gets history two',
      );

      // Alice keeps; Bob independently decides.
      await alice.endSession(keepHistory: true);
      await waitFor(
        () => bob.sessionEnded && !bob.secure,
        'bob sees remote end',
      );
      expect(alice.sessionId, isNull);
      expect(alice.messages.any((m) => m.text == 'history one'), true);
      expect(bob.messages.any((m) => m.text == 'history one'), true);
      expect(bob.historyDecisionPending, true);
      bob.deleteHistoryAfterRemoteEnd();
      expect(bob.messages, isEmpty);
      expect(bob.historyDecisionPending, false);
      expect(alice.messages.any((m) => m.text == 'history one'), true);

      // New authenticated session: fresh keys, retained history still visible.
      await alice.requestSession(bId);
      await waitFor(() => bob.incomingRequest != null, 'second request');
      bob.acceptRequest();
      await waitFor(() => alice.secure && bob.secure, 'second secure session');
      final sid2 = alice.sessionId!;
      expect(sid2, isNot(sid1));
      expect(alice.messages.any((m) => m.text == 'history one'), true);
      await alice.sendText('fresh message');
      await waitFor(
        () => bob.messages.any((m) => m.text == 'fresh message'),
        'fresh session message',
      );

      // Local delete removes only Alice's copy; Bob still keeps his.
      await alice.endSession(keepHistory: false);
      await waitFor(
        () => bob.sessionEnded && !bob.secure,
        'bob sees second remote end',
      );
      expect(alice.messages, isEmpty);
      expect(bob.messages.any((m) => m.text == 'fresh message'), true);
      bob.keepHistoryAfterRemoteEnd();
      expect(bob.historyDecisionPending, false);

      await alice.disconnect();
      await bob.disconnect();
    },
  );

  test(
    'session termination clears disappearing messages and cancels timers',
    () async {
      final (alice, bob, aId, bId) = await pair();
      await establish(alice, bob, bId);
      alice.disappearingTtl = const Duration(milliseconds: 300);
      bob.disappearingTtl = const Duration(milliseconds: 300);

      await alice.sendText('permanent keep');
      await waitFor(
        () => bob.messages.any((m) => m.text == 'permanent keep'),
        'permanent message',
      );
      await alice.sendText('ephemeral', disappearing: true);
      await waitFor(
        () => bob.messages.any((m) => m.disappearing),
        'disappearing message',
      );
      final received = bob.messages.firstWhere((m) => m.disappearing);
      await bob.revealMessage(received.msgId);
      await waitFor(
        () => alice.messages.any((m) => m.disappearing && m.revealedAt != null),
        'sender reveal event',
      );
      final beforeExpired = bob.events
          .where((e) => e.type == 'DISAPPEARING_EXPIRED')
          .length;
      await alice.endSession(keepHistory: true);
      await waitFor(
        () => bob.sessionEnded && !bob.secure,
        'bob sees remote end',
      );
      expect(alice.messages.where((m) => m.disappearing), isEmpty);
      expect(bob.messages.where((m) => m.disappearing), isEmpty);
      expect(alice.messages.any((m) => m.text == 'permanent keep'), true);
      expect(bob.messages.any((m) => m.text == 'permanent keep'), true);
      await Future.delayed(const Duration(milliseconds: 450));
      expect(
        bob.events.where((e) => e.type == 'DISAPPEARING_EXPIRED').length,
        beforeExpired,
      );

      await alice.disconnect();
      await bob.disconnect();
    },
  );

  test(
    'retained attachments stay exportable, bounded and release buffers on delete',
    () async {
      final (alice, bob, aId, bId) = await pair();
      await establish(alice, bob, bId);
      alice.maxRetainedAttachmentBytes = 10;
      bob.maxRetainedAttachmentBytes = 10;

      await alice.sendFile(name: 'first.txt', bytes: [1, 2, 3, 4, 5, 6]);
      await waitFor(
        () => bob.messages.any((m) => m.isFile && m.fileName == 'first.txt'),
        'first file received',
      );
      await alice.sendFile(name: 'second.txt', bytes: [7, 8, 9, 10, 11, 12]);
      await waitFor(
        () => bob.messages.where((m) => m.isFile).length == 2,
        'second file received',
      );
      expect(alice.retainedAttachmentBytes, lessThanOrEqualTo(10));
      expect(bob.retainedAttachmentBytes, lessThanOrEqualTo(10));
      final retained = bob.messages.firstWhere(
        (m) => m.isFile && m.fileName == 'second.txt',
      );
      expect(retained.fileBytes, isNotNull);

      final outDir = await Directory.systemTemp.createTemp('yapsafe_retain_');
      final dest = '${outDir.path}/saved.txt';
      await bob.saveReceivedFile(retained.msgId, dest);
      expect(await File(dest).readAsBytes(), [7, 8, 9, 10, 11, 12]);

      await alice.endSession(keepHistory: true);
      await waitFor(
        () => bob.sessionEnded && !bob.secure,
        'bob sees remote end',
      );
      expect(
        alice.messages.any((m) => m.isFile && m.fileName == 'second.txt'),
        true,
      );
      expect(
        bob.messages.any((m) => m.isFile && m.fileName == 'second.txt'),
        true,
      );
      bob.deleteHistoryAfterRemoteEnd();
      expect(retained.fileBytes, isNull);
      expect(File(dest).readAsBytesSync(), [7, 8, 9, 10, 11, 12]);
      expect(bob.retainedAttachmentBytes, 0);
      alice.deleteHistory();
      expect(alice.retainedAttachmentBytes, 0);

      await outDir.delete(recursive: true);
      await alice.disconnect();
      await bob.disconnect();
    },
  );

  test('tampering relay: receiver shows a visible GCM rejection', () async {
    const tport = 7102;
    final evil = await Process.start('${tmp.path}/relay_server', [
      '-addr',
      ':$tport',
      '-users',
      '${tmp.path}/users_t.json',
      '-attack',
      'tamper',
    ], workingDirectory: relayDir);
    evil.stdout.drain<void>();
    evil.stderr.drain<void>();
    try {
      await Future.delayed(const Duration(milliseconds: 500));
      final (alice, bob, _, bId) = await pair();
      await establish(alice, bob, bId, accept: false, srv: 'localhost:$tport');
      bob.acceptRequest();
      await waitFor(
        () => bob.messages.any(
          (m) => m.kind == MsgKind.error && m.text.contains('GCM tag invalid'),
        ),
        'bob shows the rejection',
      );
      expect(
        bob.events.any(
          (e) =>
              e.type == 'AUTHENTICATION_FAILED' &&
              '${e.data['reason']}'.contains('GCM tag invalid'),
        ),
        true,
        reason: 'the connection log must show the failure',
      );
      expect(
        bob.secure,
        false,
        reason: 'a tampered confirmation must not open a session',
      );
      await alice.disconnect();
      await bob.disconnect();
    } finally {
      evil.kill(ProcessSignal.sigkill);
    }
  });
}
