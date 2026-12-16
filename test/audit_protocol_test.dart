import 'dart:convert';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:path_provider_platform_interface/path_provider_platform_interface.dart';
import 'package:yapsafe_app/crypto/ys_crypto.dart';
import 'package:yapsafe_app/relay/relay_controller.dart';

// Independent audit tests (added during the YapSafe security audit) that drive
// the REAL RelayController receiving endpoint against a controlled fake relay.
// They verify that invalid, expired, duplicated and forged approvals cannot
// establish a session (SEC-07), without modifying application source.

class FakeRelay {
  late ServerSocket _server;
  Socket? _client;
  int port = 0;
  final List<Map<String, dynamic>> received = [];

  Future<void> start() async {
    _server = await ServerSocket.bind(InternetAddress.loopbackIPv4, 0);
    port = _server.port;
    _server.listen((s) {
      _client = s;
      s.write(
          '${jsonEncode({'type': 'challenge', 'body': base64.encode(List<int>.generate(32, (i) => i))})}\n');
      s
          .cast<List<int>>()
          .transform(utf8.decoder)
          .transform(const LineSplitter())
          .listen((line) {
        try {
          received.add(jsonDecode(line) as Map<String, dynamic>);
        } catch (_) {}
      });
    });
  }

  void send(Map<String, dynamic> env) => _client?.write('${jsonEncode(env)}\n');

  void sendRaw(String line) => _client?.write('$line\n');

  Future<void> close() async {
    try {
      await _client?.close();
    } catch (_) {}
    await _server.close();
  }
}

class FakePathProvider extends PathProviderPlatform {
  FakePathProvider(this.root);
  final String root;
  @override
  Future<String?> getApplicationSupportPath() async => root;
}

Future<void> waitFor(bool Function() cond, String what,
    {int seconds = 8}) async {
  final deadline = DateTime.now().add(Duration(seconds: seconds));
  while (!cond()) {
    if (DateTime.now().isAfter(deadline)) {
      throw StateError('timeout waiting for $what');
    }
    await Future.delayed(const Duration(milliseconds: 40));
  }
}

Future<Map<String, dynamic>> connReqBody(Identity peer, String from, String to,
    String ridHex, int ts) async {
  final msg = concat([
    lpStr(labelConnReq),
    lp(hexToBytes(ridHex)),
    lpStr(from),
    lpStr(to),
    tsBe8(ts),
  ]);
  final sig = await peer.sign(msg);
  return {'request_id': ridHex, 'ts': ts, 'signature': base64.encode(sig)};
}

Future<RelayController> connectedAlice(FakeRelay relay,
    {Map<String, List<int>> contacts = const {}}) async {
  final c = RelayController();
  c.identity = await Identity.generate('alice');
  c.myId = 'alice';
  c.contacts.addAll(contacts);
  await c.connect(server: '127.0.0.1:${relay.port}');
  await waitFor(() => c.loggedIn, 'relay login');
  return c;
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  test('SEC-07: a forged connection request is rejected (no incoming session)', () async {
    final relay = FakeRelay();
    await relay.start();
    final bob = await Identity.generate('bob');
    final c = await connectedAlice(relay, contacts: {'bob': bob.publicKey});
    final rid = hex(randomBytes(16));

    relay.send({
      'type': 'connreq',
      'from': 'bob',
      'body': {
        'request_id': rid,
        'ts': DateTime.now().millisecondsSinceEpoch,
        'signature': base64.encode(List<int>.filled(64, 0x07)),
      }
    });

    await waitFor(() => c.events.any((e) => e.type == 'SIGNATURE_REJECTED'),
        'forged connreq rejected');
    expect(c.incomingRequest, isNull);
    expect(c.secure, false);
    expect(c.authFailures, greaterThanOrEqualTo(1));
    expect(
        relay.received.any((e) =>
            e['type'] == 'connreject' &&
            '${e['text']}'.contains('invalid request')),
        isTrue);

    await c.disconnect();
    await relay.close();
  });

  test('SEC-07: an expired (correctly signed) request is rejected', () async {
    final relay = FakeRelay();
    await relay.start();
    final peer = await Identity.generate('bob');
    final c = await connectedAlice(relay, contacts: {'bob': peer.publicKey});
    final oldTs = DateTime.now().millisecondsSinceEpoch - 10 * 60 * 1000;
    final rid = hex(randomBytes(16));

    relay.send({
      'type': 'connreq',
      'from': 'bob',
      'body': await connReqBody(peer, 'bob', 'alice', rid, oldTs),
    });

    await waitFor(() => c.events.any((e) => e.type == 'CONNECTION_EXPIRED'),
        'expired connreq rejected');
    expect(c.incomingRequest, isNull);
    expect(c.secure, false);
    expect(
        relay.received.any((e) =>
            e['type'] == 'connreject' && '${e['text']}'.contains('expired')),
        isTrue);

    await c.disconnect();
    await relay.close();
  });

  test('SEC-07: a duplicated request id cannot open a second request', () async {
    final relay = FakeRelay();
    await relay.start();
    final peer = await Identity.generate('bob');
    final c = await connectedAlice(relay, contacts: {'bob': peer.publicKey});
    final rid = hex(randomBytes(16));
    final env = {
      'type': 'connreq',
      'from': 'bob',
      'body': await connReqBody(
          peer, 'bob', 'alice', rid, DateTime.now().millisecondsSinceEpoch),
    };

    relay.send(env);
    await waitFor(() => c.incomingRequest != null, 'valid request shown');
    expect(c.incomingRequest!.signatureValid, true);

    await c.acceptRequest(); // consumes the request id and records it
    await waitFor(
        () => relay.received.any((e) => e['type'] == 'connaccept'),
        'connaccept sent');

    relay.send(env); // replay the exact same request
    await waitFor(
        () => relay.received.any((e) =>
            e['type'] == 'connreject' && '${e['text']}'.contains('duplicate')),
        'duplicate rejected');
    expect(c.incomingRequest, isNull);
    expect(c.secure, false);

    await c.disconnect();
    await relay.close();
  });

  test('SEC-07: a forged connaccept cannot approve an outgoing request', () async {
    final relay = FakeRelay();
    await relay.start();
    final bob = await Identity.generate('bob');
    final c = await connectedAlice(relay, contacts: {'bob': bob.publicKey});

    await c.requestSession('bob');
    await waitFor(
        () => relay.received.any((e) => e['type'] == 'connreq'), 'connreq sent');
    final req = relay.received.firstWhere((e) => e['type'] == 'connreq');
    final rid = (req['body'] as Map<String, dynamic>)['request_id'] as String;

    relay.send({
      'type': 'connaccept',
      'from': 'bob',
      'body': {'request_id': rid, 'signature': base64.encode(List.filled(64, 9))}
    });

    await waitFor(() => c.events.any((e) => e.type == 'SIGNATURE_REJECTED'),
        'forged approval rejected');
    expect(c.approved, false);
    expect(c.secure, false);
    expect(c.authFailures, greaterThanOrEqualTo(1));

    await c.disconnect();
    await relay.close();
  });

  test('robustness: malformed input does not stop later messages', () async {
    final relay = FakeRelay();
    await relay.start();
    final bob = await Identity.generate('bob');
    final c = await connectedAlice(relay, contacts: {'bob': bob.publicKey});

    relay.sendRaw('this is not json');
    relay.sendRaw('{"type":123}');
    relay.send({
      'type': 'connreq',
      'from': 'bob',
      'body': {
        'request_id': hex(randomBytes(16)),
        'ts': DateTime.now().millisecondsSinceEpoch,
        'signature': base64.encode(List<int>.filled(64, 0x07)),
      }
    });
    await waitFor(() => c.events.any((e) => e.type == 'SIGNATURE_REJECTED'),
        'processing continues after malformed lines');
    expect(c.connected, true);
    await c.disconnect();
    await relay.close();
  });

  test('SEC-06 storage: Flutter seed file and directory are owner-only', () async {
    final root = await Directory.systemTemp.createTemp('ys_store_');
    PathProviderPlatform.instance = FakePathProvider(root.path);
    final id = await Identity.generate('alice');
    await saveIdentityToStore(id);
    final dir = Directory('${root.path}/yapsafe');
    final f = File('${dir.path}/identities.json');
    expect(await f.exists(), isTrue);
    final mode = (await f.stat()).mode & 0x1ff;
    final dirMode = (await dir.stat()).mode & 0x1ff;
    // F-01: no group/other bits on the seed file, owner-only directory.
    expect(mode & 0x03F, 0, reason: 'seed file mode is ${mode.toRadixString(8)}');
    expect(dirMode & 0x03F, 0,
        reason: 'store directory mode is ${dirMode.toRadixString(8)}');
    // ignore: avoid_print
    print('SEC-06 STORAGE EVIDENCE: identities.json mode = 0${mode.toRadixString(8)}, '
        'dir mode = 0${dirMode.toRadixString(8)}');
    await root.delete(recursive: true);
  });

  test('SEC-07: no handshake is accepted before explicit approval', () async {
    final relay = FakeRelay();
    await relay.start();
    final peer = await Identity.generate('bob');
    final c = await connectedAlice(relay, contacts: {'bob': peer.publicKey});

    await c.requestSession('bob'); // sends connreq but is NOT approved yet
    final (_, hello) = await Initiator.start(peer, 'alice');
    relay.send({'type': 'hello', 'from': 'bob', 'body': hello.toJson()});

    await waitFor(
        () => c.events.any((e) => e.type == 'HANDSHAKE_REJECTED'),
        'unapproved handshake rejected');
    expect(c.secure, false);
    expect(c.sessionId, isNull);

    await c.disconnect();
    await relay.close();
  });
}
