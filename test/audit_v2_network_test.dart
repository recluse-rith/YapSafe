import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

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

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  late Process relay;
  late Directory tmp;
  late int relayPort;

  setUpAll(() async {
    tmp = await Directory.systemTemp.createTemp('yapsafe_v2_net_');
    final bin = '${tmp.path}/relay_server';
    final build = await Process.run('go', [
      'build',
      '-o',
      bin,
      './cmd/server',
    ], workingDirectory: '${Directory.current.path}/relay_go');
    expect(build.exitCode, 0, reason: 'relay build failed: ${build.stderr}');
    final probe = await ServerSocket.bind(InternetAddress.loopbackIPv4, 0);
    relayPort = probe.port;
    await probe.close();
    relay = await Process.start(bin, [
      '-addr',
      '127.0.0.1:$relayPort',
      '-users',
      '${tmp.path}/users.json',
    ]);
    relay.stdout.drain<void>();
    relay.stderr.drain<void>();
    var ok = false;
    for (var i = 0; i < 100 && !ok; i++) {
      try {
        final s = await Socket.connect(
          '127.0.0.1',
          relayPort,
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

  Future<(RelayController, RelayController, RecordingProxy)>
  connectPair() async {
    final dir = await Directory.systemTemp.createTemp('yapsafe_v2_ids_');
    PathProviderPlatform.instance = FakePathProvider(dir.path);
    final ts = DateTime.now().microsecondsSinceEpoch;
    final aId = 'na$ts';
    final bId = 'nb$ts';
    final proxy = RecordingProxy(relayPort);
    await proxy.start();
    final alice = RelayController()
      ..identity = await Identity.generate(aId)
      ..myId = aId;
    final bob = RelayController()
      ..identity = await Identity.generate(bId)
      ..myId = bId;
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
    bob.acceptRequest();
    await waitFor(() => alice.secure && bob.secure, 'secure session');
    return (alice, bob, proxy);
  }

  test(
    'V2 wire: automatic rekey, file metadata and disappearing text stay protected',
    () async {
      final (alice, bob, proxy) = await connectPair();
      final aId = alice.myId;
      final sid1 = alice.sessionId!;
      expect(sid1, bob.sessionId);

      // Normal message used later to prove old-session packets are rejected.
      await alice.sendText('OLD-SESSION-CANARY');
      await waitFor(
        () => bob.messages.any((m) => m.text == 'OLD-SESSION-CANARY'),
        'old session message delivered',
      );

      // Encrypted file: filename and content must never appear on the wire.
      const fileName = 'SECRET-FILENAME-7d21.txt';
      const fileCanary = 'FILE-CONTENT-CANARY-91bd';
      final fileBytes = utf8.encode(fileCanary * 10);
      await alice.sendFile(name: fileName, bytes: fileBytes);
      await waitFor(() => bob.messages.any((m) => m.isFile), 'file received');
      expect(
        bob.messages.firstWhere((m) => m.isFile).fileBytes,
        equals(fileBytes),
      );

      // Disappearing message concealed until reveal; plaintext never on the wire.
      const disappearingCanary = 'DISAPPEARING-CANARY-44ac';
      await alice.sendText(disappearingCanary, disappearing: true);
      await waitFor(
        () => bob.messages.any((m) => m.disappearing),
        'disappearing message received',
      );
      final dm = bob.messages.firstWhere((m) => m.disappearing);
      expect(dm.revealed, false);
      await bob.revealMessage(dm.msgId);
      await waitFor(
        () => alice.messages.any((m) => m.disappearing && m.revealedAt != null),
        'reveal propagated',
      );

      // Manual rekey with fresh ephemeral handshake and automatic key confirmation.
      await alice.requestRekey();
      await waitFor(
        () => alice.secure && bob.secure && alice.sessionId != sid1,
        'rekeyed session',
      );
      expect(bob.sessionId, alice.sessionId);

      // Capture the old-session encrypted packet from the wire and replay it.
      final wire = utf8.decode(proxy.captured, allowMalformed: true);
      Map<String, dynamic>? oldMsgBody;
      for (final line in const LineSplitter().convert(wire)) {
        try {
          final env = jsonDecode(line);
          if (env is! Map<String, dynamic>) continue;
          if (env['type'] == 'msg' &&
              env['from'] == aId &&
              env['body'] is Map<String, dynamic>) {
            final body = env['body'] as Map<String, dynamic>;
            final plain = utf8.decode(
              base64.decode(body['ciphertext'] as String),
              allowMalformed: true,
            );
            if (plain.isNotEmpty) oldMsgBody ??= body;
          }
        } catch (_) {}
      }
      expect(
        oldMsgBody,
        isNotNull,
        reason: 'expected a captured encrypted packet',
      );
      final beforeAuth = bob.authFailures + bob.replayRejected;
      final newSid = alice.sessionId!;
      final msgCount = bob.messages
          .where((m) => m.kind == MsgKind.theirs)
          .length;
      await bob.handleEncryptedMessage(EncryptedMsg.fromJson(oldMsgBody!));
      expect(bob.authFailures + bob.replayRejected, greaterThan(beforeAuth));
      expect(bob.sessionId, newSid);
      expect(bob.secure, true);
      expect(
        bob.messages.where((m) => m.kind == MsgKind.theirs).length,
        msgCount,
        reason: 'old-session packet must not be accepted after rekey',
      );

      // Positive wire observations.
      expect(wire.contains('"type":"sas_confirm"'), isFalse);
      expect(wire.contains('"type":"sas_reject"'), isFalse);
      expect(wire.contains('"type":"rekey_req"'), isTrue);
      // Negative wire observations.
      for (final secret in [
        fileName,
        fileCanary,
        disappearingCanary,
        'SECRET-FILENAME-7d21',
        disappearingCanary.split('-').first,
        base64.encode(alice.identity!.seed),
      ]) {
        expect(
          wire.contains(secret),
          isFalse,
          reason: 'sensitive value leaked on the wire: $secret',
        );
      }

      await alice.disconnect();
      await bob.disconnect();
      await proxy.close();
    },
  );
}
