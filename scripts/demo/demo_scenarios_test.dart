import 'dart:convert';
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

Future<void> waitFor(
  bool Function() cond,
  String what, {
  int seconds = 20,
}) async {
  final deadline = DateTime.now().add(Duration(seconds: seconds));
  while (!cond()) {
    if (DateTime.now().isAfter(deadline)) {
      throw StateError('timeout waiting for $what');
    }
    await Future<void>.delayed(const Duration(milliseconds: 40));
  }
}

Future<Directory> tempDir(String prefix) =>
    Directory.systemTemp.createTemp(prefix);

void writeResult(Map<String, Object> values) {
  final path = Platform.environment['YAPSAFE_DEMO_RESULT_FILE'];
  final lines = values.entries.map((e) => '${e.key}=${e.value}').join('\n');
  if (path != null && path.trim().isNotEmpty) {
    File(path.trim()).writeAsStringSync('$lines\n');
  }
  for (final e in values.entries) {
    // ignore: avoid_print
    print('DEMO|${e.key}|${e.value}');
  }
}

Future<RelayController> freshController(
  String id,
  Directory dataDir, {
  String? server,
}) async {
  PathProviderPlatform.instance = FakePathProvider(
    '${dataDir.path}/${id}_${DateTime.now().microsecondsSinceEpoch}',
  );
  final c = RelayController()
    ..identity = await Identity.generate(id)
    ..myId = id;
  if (server != null) await c.connect(server: server);
  return c;
}

Future<void> establish(
  RelayController alice,
  RelayController bob,
  String bobId,
) async {
  await alice.requestSession(bobId);
  await waitFor(
    () => alice.needsVerification || alice.awaitingApproval,
    'alice fingerprint check',
  );
  await alice.verifyPeer();
  await waitFor(() => bob.incomingRequest != null, 'bob incoming request');
  expect(bob.incomingRequest!.signatureValid, true);
  bob.acceptRequest();
  await waitFor(
    () => alice.secure && bob.secure,
    'automatic secure session after cryptographic checks',
    seconds: 25,
  );
}

Future<(Process, int, Directory)> startLocalRelay() async {
  final bin = File('${Directory.current.path}/build/yapsafe-relay');
  if (!bin.existsSync()) {
    throw StateError(
      'missing build/yapsafe-relay; run scripts/demo/prepare_demo.sh',
    );
  }
  final tmp = await tempDir('yapsafe_demo_relay_');
  final probe = await ServerSocket.bind(InternetAddress.loopbackIPv4, 0);
  final port = probe.port;
  await probe.close();
  final proc = await Process.start(bin.path, [
    '-addr',
    '127.0.0.1:$port',
    '-users',
    '${tmp.path}/users.json',
  ]);
  proc.stdout.drain<void>();
  proc.stderr.drain<void>();
  var ready = false;
  for (var i = 0; i < 100 && !ready; i++) {
    try {
      final s = await Socket.connect(
        InternetAddress.loopbackIPv4,
        port,
        timeout: const Duration(milliseconds: 200),
      );
      await s.close();
      ready = true;
    } catch (_) {
      await Future<void>.delayed(const Duration(milliseconds: 50));
    }
  }
  if (!ready) {
    proc.kill(ProcessSignal.sigkill);
    await tmp.delete(recursive: true);
    throw StateError('local demo relay did not start');
  }
  return (proc, port, tmp);
}

class TamperProxy {
  TamperProxy(this.targetPort);
  final int targetPort;
  late ServerSocket _server;
  int port = 0;
  final List<Socket> _sockets = [];
  bool tamperNextMessage = false;
  int tamperedCount = 0;
  String? tamperedCiphertextPrefix;

  Future<void> start() async {
    _server = await ServerSocket.bind(InternetAddress.loopbackIPv4, 0);
    port = _server.port;
    _server.listen((client) async {
      Socket upstream;
      try {
        upstream = await Socket.connect(
          InternetAddress.loopbackIPv4,
          targetPort,
        );
      } catch (_) {
        try {
          await client.close();
        } catch (_) {}
        return;
      }
      _sockets
        ..add(client)
        ..add(upstream);

      // Responses from the relay pass through unmodified.
      upstream.listen(
        (data) {
          try {
            client.add(data);
          } catch (_) {}
        },
        onDone: () {
          try {
            client.close();
          } catch (_) {}
        },
        onError: (_) {
          try {
            client.close();
          } catch (_) {}
        },
      );

      // Client -> relay traffic is parsed by newline so one controlled
      // ciphertext byte can be flipped exactly once when armed.
      final buffer = StringBuffer();
      client
          .cast<List<int>>()
          .transform(utf8.decoder)
          .listen(
            (chunk) {
              buffer.write(chunk);
              var text = buffer.toString();
              while (text.contains('\n')) {
                final idx = text.indexOf('\n');
                var line = text.substring(0, idx);
                text = text.substring(idx + 1);
                if (line.trim().isEmpty) continue;
                if (tamperNextMessage && line.contains('"type":"msg"')) {
                  try {
                    final env = jsonDecode(line) as Map<String, dynamic>;
                    final body = env['body'];
                    if (body is Map<String, dynamic> &&
                        body['ciphertext'] is String) {
                      final bytes = base64.decode(body['ciphertext'] as String);
                      if (bytes.isNotEmpty) {
                        bytes[0] ^= 0x01;
                        final replaced = base64.encode(bytes);
                        body['ciphertext'] = replaced;
                        tamperedCiphertextPrefix = replaced.substring(0, 24);
                        tamperedCount++;
                        tamperNextMessage = false;
                        line = jsonEncode(env);
                      }
                    }
                  } catch (_) {}
                }
                try {
                  upstream.add(utf8.encode('$line\n'));
                } catch (_) {}
              }
              buffer
                ..clear()
                ..write(text);
            },
            onDone: () {
              try {
                upstream.close();
              } catch (_) {}
            },
            onError: (_) {
              try {
                upstream.close();
              } catch (_) {}
            },
          );
    });
  }

  Future<void> close() async {
    for (final s in _sockets) {
      try {
        await s.close();
      } catch (_) {}
    }
    await _server.close();
  }
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  test('Scenario 1: packet interception and confidentiality', () async {
    final server = Platform.environment['YAPSAFE_DEMO_RELAY']?.trim();
    final marker = Platform.environment['YAPSAFE_DEMO_MARKER']?.trim();
    if (server == null || server.isEmpty) {
      throw StateError('YAPSAFE_DEMO_RELAY is required');
    }
    if (marker == null || marker.isEmpty) {
      throw StateError('YAPSAFE_DEMO_MARKER is required');
    }
    final dir = await tempDir('yapsafe_demo_s1_');
    final ts = DateTime.now().microsecondsSinceEpoch;
    final aId = 'demo-alice-$ts';
    final bId = 'demo-bob-$ts';
    RelayController? alice;
    RelayController? bob;
    try {
      bob = await freshController(bId, dir, server: server);
      await waitFor(() => bob!.loggedIn && bob.presenceLoaded, 'bob login');
      alice = await freshController(aId, dir, server: server);
      await waitFor(
        () => alice!.loggedIn && alice.presenceLoaded,
        'alice login',
      );
      await waitFor(
        () => alice!.onlinePeers.contains(bId),
        'alice sees bob online',
      );
      await establish(alice, bob, bId);
      final before = bob.messages.length;
      await alice.sendText(marker);
      await waitFor(
        () => bob!.messages.any(
          (m) => m.kind == MsgKind.theirs && m.text == marker,
        ),
        'bob receives exact plaintext marker',
        seconds: 20,
      );
      final received = bob.messages
          .sublist(before)
          .any((m) => m.kind == MsgKind.theirs && m.text == marker);
      expect(received, true);
      writeResult({
        'result': 'PASS',
        'scenario': '1',
        'alice_id': aId,
        'bob_id': bId,
        'marker_received': received,
        'alice_secure': alice.secure,
        'bob_secure': bob.secure,
        'session_established': true,
      });
    } finally {
      try {
        await alice?.disconnect();
      } catch (_) {}
      try {
        await bob?.disconnect();
      } catch (_) {}
      try {
        await dir.delete(recursive: true);
      } catch (_) {}
    }
  });

  test('Scenario 2: ciphertext tampering and authentication', () async {
    final relay = await startLocalRelay();
    final relayProc = relay.$1;
    final relayPort = relay.$2;
    final relayTmp = relay.$3;
    final dir = await tempDir('yapsafe_demo_s2_');
    final ts = DateTime.now().microsecondsSinceEpoch;
    final aId = 'demo-alice-$ts';
    final bId = 'demo-bob-$ts';
    final proxy = TamperProxy(relayPort);
    RelayController? alice;
    RelayController? bob;
    try {
      await proxy.start();
      bob = await freshController(bId, dir, server: '127.0.0.1:$relayPort');
      await waitFor(() => bob!.loggedIn && bob.presenceLoaded, 'bob login');
      alice = await freshController(
        aId,
        dir,
        server: '127.0.0.1:${proxy.port}',
      );
      await waitFor(
        () => alice!.loggedIn && alice.presenceLoaded,
        'alice login',
      );
      await waitFor(
        () => alice!.onlinePeers.contains(bId),
        'alice sees bob online',
      );
      await establish(alice, bob, bId);

      const legit1 = 'Legitimate encrypted message one';
      await alice.sendText(legit1);
      await waitFor(
        () => bob!.messages.any((m) => m.text == legit1),
        'first legitimate message delivered',
      );
      final acceptedBefore = bob.messages.where((m) => m.text == legit1).length;
      expect(acceptedBefore, 1);

      final authBefore = bob.authFailures;
      final warningsBefore = bob.events
          .where((e) => e.type == 'AUTHENTICATION_FAILED')
          .length;
      proxy.tamperNextMessage = true;
      const tamperedText = 'Controlled tampered test message';
      await alice.sendText(tamperedText);
      await waitFor(
        () => bob!.authFailures > authBefore,
        'receiver records authentication failure',
        seconds: 20,
      );
      await Future<void>.delayed(const Duration(milliseconds: 250));
      expect(proxy.tamperedCount, 1);
      expect(bob.messages.any((m) => m.text == tamperedText), false);
      final warningEvents = bob.events
          .where((e) => e.type == 'AUTHENTICATION_FAILED')
          .toList();
      expect(warningEvents.length, greaterThan(warningsBefore));
      final warning = warningEvents.last;
      expect(warning.summary.toLowerCase(), contains('rejected'));
      expect(warning.phase, 'Messaging');

      const legit2 = 'Legitimate message after rejection';
      await alice.sendText(legit2);
      await waitFor(
        () => bob!.messages.any((m) => m.text == legit2),
        'subsequent legitimate message delivered',
      );
      final acceptedAfter = bob.messages.where((m) => m.text == legit2).length;
      expect(acceptedAfter, 1);
      writeResult({
        'result': 'PASS',
        'scenario': '2',
        'legit1_received': true,
        'tampered_delivered_as_plaintext': false,
        'auth_failures_before': authBefore,
        'auth_failures_after': bob.authFailures,
        'warning_event': warning.type,
        'warning_summary': warning.summary,
        'warning_phase': warning.phase,
        'tampered_ciphertext_prefix': proxy.tamperedCiphertextPrefix ?? '',
        'legit2_received_after_warning': true,
      });
    } finally {
      try {
        await proxy.close();
      } catch (_) {}
      try {
        await alice?.disconnect();
      } catch (_) {}
      try {
        await bob?.disconnect();
      } catch (_) {}
      relayProc.kill(ProcessSignal.sigkill);
      try {
        await relayTmp.delete(recursive: true);
      } catch (_) {}
      try {
        await dir.delete(recursive: true);
      } catch (_) {}
    }
  });

  test('Scenario 3: trusted identity impersonation', () async {
    final relay = await startLocalRelay();
    final relayProc = relay.$1;
    final relayPort = relay.$2;
    final relayTmp = relay.$3;
    final dir = await tempDir('yapsafe_demo_s3_');
    final ts = DateTime.now().microsecondsSinceEpoch;
    final aId = 'demo-alice-$ts';
    final bId = 'demo-bob-$ts';
    RelayController? alice;
    RelayController? bob;
    try {
      bob = await freshController(bId, dir, server: '127.0.0.1:$relayPort');
      await waitFor(() => bob!.loggedIn && bob.presenceLoaded, 'bob login');
      alice = await freshController(aId, dir, server: '127.0.0.1:$relayPort');
      await waitFor(
        () => alice!.loggedIn && alice.presenceLoaded,
        'alice login',
      );
      await waitFor(
        () => alice!.onlinePeers.contains(bId),
        'alice sees bob online',
      );
      await establish(alice, bob, bId);

      final expected = fingerprintOf(alice.contacts[bId]!);
      final originalKey = List<int>.of(alice.contacts[bId]!);

      // Controlled test injection: the relay presents a different identity
      // key under the previously trusted peer ID.
      final replacement = await Identity.generate(bId);
      expect(replacement.publicKey, isNot(equals(originalKey)));
      final presented = fingerprintOf(replacement.publicKey);
      await alice.handleKeyMessage(bId, b64(replacement.publicKey));
      await waitFor(
        () => alice!.identityChangePeer == bId,
        'identity change detected',
      );
      final detected = alice.identityChangePeer == bId;
      final warning = alice.events
          .where((e) => e.type == 'IDENTITY_KEY_CHANGED')
          .last;
      final pinnedPreserved = _listEquals(alice.contacts[bId], originalKey);
      expect(detected, true);
      expect(pinnedPreserved, true);
      expect(warning.data['pinned_fingerprint'], expected);
      expect(warning.data['presented_fingerprint'], presented);
      expect(alice.trustState(bId), 'changed');

      // End the existing authenticated session, then attempt a new one. The
      // changed identity must block authorization until explicit trust.
      await alice.endSession();
      await waitFor(() => bob!.sessionEnded, 'existing session ended');
      String blockedReason = '';
      var blocked = false;
      try {
        await alice.requestSession(bId);
      } catch (e) {
        blocked = true;
        blockedReason = e.toString();
      }
      final incomingAfterBlock = bob.incomingRequest;
      expect(blocked, true);
      expect(blockedReason, contains('identity key'));
      expect(alice.secure, false);
      expect(alice.sessionId, isNull);
      expect(incomingAfterBlock, isNull);
      expect(alice.contacts[bId], equals(originalKey));
      writeResult({
        'result': 'PASS',
        'scenario': '3',
        'expected_fingerprint': expected,
        'presented_fingerprint': presented,
        'identity_change_detected': detected,
        'pinned_key_preserved': pinnedPreserved,
        'connection_authorized': false,
        'blocked': blocked,
        'blocked_reason': blockedReason,
        'trust_state': alice.trustState(bId),
        'warning_event': warning.type,
        'warning_summary': warning.summary,
      });
    } finally {
      try {
        await alice?.disconnect();
      } catch (_) {}
      try {
        await bob?.disconnect();
      } catch (_) {}
      relayProc.kill(ProcessSignal.sigkill);
      try {
        await relayTmp.delete(recursive: true);
      } catch (_) {}
      try {
        await dir.delete(recursive: true);
      } catch (_) {}
    }
  });
}

bool _listEquals(List<int>? a, List<int> b) {
  if (a == null || a.length != b.length) return false;
  for (var i = 0; i < a.length; i++) {
    if (a[i] != b[i]) return false;
  }
  return true;
}
