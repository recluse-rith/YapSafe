import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:flutter_test/flutter_test.dart';
import 'package:path_provider_platform_interface/path_provider_platform_interface.dart';
import 'package:yapsafe_app/crypto/ys_crypto.dart';
import 'package:yapsafe_app/relay/relay_controller.dart';

// Independent audit tests (added during the YapSafe security audit).
//
// SEC-10: a recording TCP proxy sits between both clients and the real Go relay.
// We then search everything that crossed the wire for a known plaintext canary
// and for private/session key material.
//
// SEC-09: the shipped Go CLI reference client is run against the real relay to
// document whether a Flutter<->Go authenticated session can actually form.

class FakePathProvider extends PathProviderPlatform {
  FakePathProvider(this.root);
  final String root;
  @override
  Future<String?> getApplicationSupportPath() async => root;
}

class RecordingProxy {
  RecordingProxy(this.targetPort);
  final int targetPort;
  late ServerSocket _server;
  int port = 0;
  final BytesBuilder _captured = BytesBuilder(copy: false);
  final List<Socket> _sockets = [];
  bool _closed = false;

  List<int> get captured => _captured.toBytes();

  void _pipe(Socket from, Socket to) {
    from.listen(
      (d) {
        if (_closed) return;
        _captured.add(d);
        try {
          to.add(d);
        } catch (_) {}
      },
      onDone: () {
        try {
          to.close();
        } catch (_) {}
      },
      onError: (_) {
        try {
          to.close();
        } catch (_) {}
      },
    );
  }

  Future<void> start() async {
    _server = await ServerSocket.bind(InternetAddress.loopbackIPv4, 0);
    port = _server.port;
    _server.listen((client) async {
      final up = await Socket.connect(InternetAddress.loopbackIPv4, targetPort);
      _sockets
        ..add(client)
        ..add(up);
      _pipe(client, up);
      _pipe(up, client);
    });
  }

  Future<void> close() async {
    _closed = true;
    for (final s in _sockets) {
      try {
        await s.close();
      } catch (_) {}
    }
    await _server.close();
  }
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
    await Future.delayed(const Duration(milliseconds: 50));
  }
}

int _ts() => DateTime.now().microsecondsSinceEpoch;

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  late Process relay;
  late Directory tmp;
  late String cliBin;
  late int relayPort;
  final relayLog = StringBuffer();

  setUpAll(() async {
    tmp = await Directory.systemTemp.createTemp('yapsafe_audit_');
    PathProviderPlatform.instance = FakePathProvider('${tmp.path}/ids');

    final relayBin = '${tmp.path}/relay_server';
    cliBin = '${tmp.path}/yapsafe_client';
    final rb = await Process.run('go', [
      'build',
      '-o',
      relayBin,
      './cmd/server',
    ], workingDirectory: '${Directory.current.path}/relay_go');
    expect(rb.exitCode, 0, reason: 'relay build failed: ${rb.stderr}');
    final cb = await Process.run('go', [
      'build',
      '-o',
      cliBin,
      './cmd/client',
    ], workingDirectory: '${Directory.current.path}/relay_go');
    expect(cb.exitCode, 0, reason: 'client build failed: ${cb.stderr}');

    final probe = await ServerSocket.bind(InternetAddress.loopbackIPv4, 0);
    relayPort = probe.port;
    await probe.close();

    relay = await Process.start(relayBin, [
      '-addr',
      '127.0.0.1:$relayPort',
      '-users',
      '${tmp.path}/users.json',
    ]);
    relay.stdout.transform(utf8.decoder).listen(relayLog.write);
    relay.stderr.transform(utf8.decoder).listen(relayLog.write);
    var up = false;
    for (var i = 0; i < 100 && !up; i++) {
      try {
        final s = await Socket.connect(
          '127.0.0.1',
          relayPort,
          timeout: const Duration(milliseconds: 200),
        );
        await s.close();
        up = true;
      } catch (_) {
        await Future.delayed(const Duration(milliseconds: 100));
      }
    }
    expect(up, true, reason: 'relay did not start: $relayLog');
  });

  tearDownAll(() async {
    relay.kill(ProcessSignal.sigkill);
    try {
      await tmp.delete(recursive: true);
    } catch (_) {}
  });

  test(
    'SEC-10: no plaintext or key material is observable on the wire',
    () async {
      final proxy = RecordingProxy(relayPort);
      await proxy.start();
      final ts = _ts();
      final aId = 'pa$ts';
      final bId = 'pb$ts';
      final alice = RelayController();
      final bob = RelayController();
      alice.identity = await Identity.generate(aId);
      alice.myId = aId;
      bob.identity = await Identity.generate(bId);
      bob.myId = bId;

      await bob.connect(server: '127.0.0.1:${proxy.port}');
      await waitFor(() => bob.loggedIn, 'bob login');
      await alice.connect(server: '127.0.0.1:${proxy.port}');
      await waitFor(() => alice.loggedIn, 'alice login');

      await alice.requestSession(bId);
      await waitFor(
        () => alice.needsVerification || alice.awaitingApproval,
        'alice request',
      );
      await alice.verifyPeer();
      await waitFor(() => bob.incomingRequest != null, 'bob popup');
      await bob.acceptRequest();
      await waitFor(() => alice.secure && bob.secure, 'secure session');

      const canary = 'CANARY-PLAINTEXT-9f3a1c-MUST-NOT-APPEAR';
      await alice.sendText(canary);
      await waitFor(
        () => bob.messages.any((m) => m.text == canary),
        'bob decrypts canary',
      );
      await Future.delayed(const Duration(milliseconds: 400)); // flush proxy

      final wire = utf8.decode(proxy.captured, allowMalformed: true);
      final seedB64 = base64.encode(alice.identity!.seed);

      // Positive controls: encryption really happened and handshake data exists.
      expect(
        wire.contains('"ciphertext"'),
        isTrue,
        reason: 'no ciphertext observed',
      );
      expect(
        wire.contains('"eph_pub"'),
        isTrue,
        reason: 'no handshake observed',
      );

      // Negative: no plaintext and no private/session key material.
      expect(
        wire.contains(canary),
        isFalse,
        reason: 'plaintext canary on the wire',
      );
      expect(wire.contains(base64.encode(utf8.encode(canary))), isFalse);
      expect(
        wire.contains(seedB64),
        isFalse,
        reason: 'identity seed on the wire',
      );
      expect(wire.contains('"seed"'), isFalse);
      expect(wire.contains('"shared_secret"'), isFalse);
      expect(wire.contains('"keyAB"'), isFalse);
      expect(wire.contains('"keyBA"'), isFalse);

      // The relay's own log must also never contain the plaintext.
      expect(
        relayLog.toString().contains(canary),
        isFalse,
        reason: 'relay logged plaintext',
      );

      // ignore: avoid_print
      print(
        'SEC-10 EVIDENCE: ${proxy.captured.length} bytes observed; '
        'canary_present=false ciphertext_present=true eph_pub_present=true '
        'seed_present=false',
      );

      await alice.disconnect();
      await bob.disconnect();
      await proxy.close();
    },
  );

  test(
    'SEC-09: shipped Go CLI cannot complete the Flutter approval handshake',
    () async {
      final ts = _ts();
      final bobId = 'gb$ts';
      final aliceId = 'ga$ts';
      final aliceIdn = await Identity.generate(aliceId);
      final bobDir = Directory('${tmp.path}/gob$ts')
        ..createSync(recursive: true);

      final init = await Process.run(cliBin, [
        'init',
        bobId,
      ], workingDirectory: bobDir.path);
      expect(init.exitCode, 0, reason: 'client init failed: ${init.stderr}');
      final add = await Process.run(cliBin, [
        'add',
        '-id',
        bobId,
        aliceId,
        base64.encode(aliceIdn.publicKey),
      ], workingDirectory: bobDir.path);
      expect(add.exitCode, 0, reason: 'client add failed: ${add.stderr}');

      final goBob = await Process.start(cliBin, [
        'chat',
        '-id',
        bobId,
        '-peer',
        aliceId,
        '-server',
        '127.0.0.1:$relayPort',
      ], workingDirectory: bobDir.path);
      final goLog = StringBuffer();
      goBob.stdout.transform(utf8.decoder).listen(goLog.write);
      goBob.stderr.transform(utf8.decoder).listen(goLog.write);
      var goExited = false;
      unawaited(goBob.exitCode.then((_) => goExited = true));

      final alice = RelayController();
      alice.identity = aliceIdn;
      alice.myId = aliceId;
      await alice.connect(server: '127.0.0.1:$relayPort');
      await waitFor(
        () => alice.loggedIn && alice.presenceLoaded,
        'alice presence',
        seconds: 12,
      );
      await waitFor(
        () => alice.onlinePeers.contains(bobId) || goExited,
        'go bob online',
        seconds: 12,
      );
      expect(goExited, false, reason: 'Go CLI exited early: $goLog');

      await alice.requestSession(bobId);
      await waitFor(
        () => alice.awaitingApproval,
        'alice sent connreq',
        seconds: 10,
      );
      // Give the Go CLI ample time to answer the signed connection request.
      await Future.delayed(const Duration(seconds: 5));

      // Documented limitation: the CLI has no connreq/connaccept support, so no
      // authenticated session can form with the Flutter client.
      expect(
        alice.secure,
        false,
        reason: 'a Flutter<->Go session formed; update SEC-09 status',
      );
      expect(alice.sessionId, isNull);

      // ignore: avoid_print
      print(
        'SEC-09 EVIDENCE: Go CLI never approved the Flutter request. '
        'Flutter awaitingApproval=${alice.awaitingApproval} secure=${alice.secure}',
      );
      // ignore: avoid_print
      print('GO CLI LOG:\n${goLog.toString().trim()}');

      goBob.kill(ProcessSignal.sigkill);
      await alice.disconnect();
    },
  );
}
