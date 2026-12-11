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
    {int seconds = 15}) async {
  final deadline = DateTime.now().add(Duration(seconds: seconds));
  while (!cond()) {
    if (DateTime.now().isAfter(deadline)) throw _Timeout('waiting for $what');
    await Future.delayed(const Duration(milliseconds: 100));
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
    final build = await Process.run(
        'go', ['build', '-o', bin, './cmd/server'],
        workingDirectory: relayDir);
    expect(build.exitCode, 0, reason: 'relay build failed: ${build.stderr}');
    relay = await Process.start(
        bin, ['-addr', ':$port', '-users', '${tmp.path}/users.json'],
        workingDirectory: relayDir);
    // wait until the relay accepts TCP connections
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

  Future<(RelayController, RelayController, String, String)> makePair() async {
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

  test('verify -> approve -> handshake -> bidirectional chat', () async {
    final (alice, bob, aId, bId) = await makePair();
    await alice.connect(server: server, peer: bId);
    await bob.connect(server: server, peer: aId);

    await waitFor(() => alice.needsVerification, 'alice verify');
    await waitFor(() => bob.needsVerification, 'bob verify');
    await alice.verifyPeer();
    await bob.verifyPeer();

    // No session exists before approval.
    expect(alice.secure, false);
    expect(bob.secure, false);

    await waitFor(() => bob.incomingRequest != null, 'bob approval popup');
    expect(bob.incomingRequest!.signatureValid, true);
    bob.acceptRequest();

    await waitFor(() => alice.secure && bob.secure, 'secure sessions');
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

    await alice.disconnect();
    await bob.disconnect();
  });

  test('rejected approval never establishes a session', () async {
    final (alice, bob, aId, bId) = await makePair();
    await alice.connect(server: server, peer: bId);
    await bob.connect(server: server, peer: aId);
    await waitFor(() => alice.needsVerification && bob.needsVerification,
        'both verify');
    await alice.verifyPeer();
    await bob.verifyPeer();
    await waitFor(() => bob.incomingRequest != null, 'popup');
    bob.rejectRequest();
    await waitFor(() => alice.awaitingApproval == false, 'reject delivered',
        seconds: 8);
    await Future.delayed(const Duration(milliseconds: 500));
    expect(alice.secure, false);
    expect(bob.secure, false);
    await alice.disconnect();
    await bob.disconnect();
  });

  test('tampered / replayed messages are rejected', () async {
    final (alice, bob, aId, bId) = await makePair();
    await alice.connect(server: server, peer: bId);
    await bob.connect(server: server, peer: aId);
    await waitFor(() => alice.needsVerification && bob.needsVerification,
        'both verify');
    await alice.verifyPeer();
    await bob.verifyPeer();
    await waitFor(() => bob.incomingRequest != null, 'popup');
    bob.acceptRequest();
    await waitFor(() => alice.secure && bob.secure, 'secure');

    alice.setAttack('tamper');
    await Future.delayed(const Duration(milliseconds: 300));
    await alice.sendText('this should be tampered');
    await waitFor(() => bob.authFailures > 0, 'tamper rejected');

    alice.setAttack('replay');
    await Future.delayed(const Duration(milliseconds: 300));
    await alice.sendText('this will be replayed');
    await waitFor(() => bob.replayRejected > 0, 'replay rejected');

    alice.setAttack('');
    await alice.disconnect();
    await bob.disconnect();
  });
}
