import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:yapsafe_app/crypto/ys_crypto.dart';
import 'package:yapsafe_app/relay/relay_controller.dart';

import 'test_data.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  testWidgets('sidebar contains exactly three sections', (tester) async {
    await tester.binding.setSurfaceSize(const Size(1400, 900));
    addTearDown(() => tester.binding.setSurfaceSize(null));
    final c = await populatedController();
    await tester.pumpWidget(shell(c));
    await tester.pump();

    expect(find.text('Secure Chat'), findsOneWidget);
    expect(find.text('Security Lab'), findsOneWidget);
    expect(find.text('Settings'), findsOneWidget);
    // Removed standalone screens must not exist.
    expect(find.text('Connection Explorer'), findsNothing);
    expect(find.text('Message Inspector'), findsNothing);
    expect(find.text('Network Observatory'), findsNothing);

    await tester.pumpWidget(const SizedBox());
  });

  testWidgets('messaging is unavailable before an authenticated session',
      (tester) async {
    await tester.binding.setSurfaceSize(const Size(1400, 900));
    addTearDown(() => tester.binding.setSurfaceSize(null));
    final c = RelayController();
    c.identity = await Identity.generate('alice');
    c.myId = 'alice';
    c.connected = true;
    c.loggedIn = true;
    c.events.addAll([
      CryptoEvent('RELAY_CONNECTED', 'Network', 'Connected'),
      CryptoEvent('RELAY_LOGGED_IN', 'Network', 'Logged in'),
    ]);
    await tester.pumpWidget(shell(c, reduceMotion: true));
    await tester.pump();

    expect(find.text('Type an encrypted message…'), findsNothing);
    expect(find.text('Request secure session'), findsWidgets);
    await tester.pumpWidget(const SizedBox());
    await c.disconnect();
  });

  testWidgets('handshake visualization reveals real events progressively',
      (tester) async {
    final c = RelayController();
    c.identity = await Identity.generate('alice');
    c.myId = 'alice';
    c.connected = true;
    c.loggedIn = true;
    c.events.addAll([
      CryptoEvent('RELAY_CONNECTED', 'Network', 'Connected'),
      CryptoEvent('RELAY_LOGGED_IN', 'Network', 'Logged in'),
      CryptoEvent('EPHEMERAL_KEY_GENERATED', 'Handshake', 'Eph',
          data: {'eph_pub': 'ZXBo'}),
    ]);
    await tester.pumpWidget(shell(c, reduceMotion: false));
    await tester.pump();

    // Only the first entry is visible immediately.
    expect(find.text('Connected to relay'), findsOneWidget);
    expect(find.text('Ed25519 identity authenticated with relay'), findsNothing);
    expect(find.text('Type an encrypted message…'), findsNothing);

    await tester.pump(const Duration(milliseconds: 2100));
    expect(find.text('Ed25519 identity authenticated with relay'),
        findsOneWidget);

    // Skip reveals the remainder instantly.
    await tester.tap(find.text('Skip'));
    await tester.pump();
    expect(find.text('Ephemeral X25519 key pair generated'), findsOneWidget);

    await tester.pumpWidget(const SizedBox());
    await c.disconnect();
  });

  testWidgets('finished handshake allows chat and inline message inspection',
      (tester) async {
    await tester.binding.setSurfaceSize(const Size(1400, 900));
    addTearDown(() => tester.binding.setSurfaceSize(null));
    final c = await populatedController();
    await tester.pumpWidget(shell(c));
    await tester.pump();

    expect(find.text('Type an encrypted message…'), findsOneWidget);
    await tester.tap(find.text('hello bob'));
    await tester.pumpAndSettle();
    expect(find.text('Message inspection'), findsOneWidget);
    expect(find.text('Encryption lifecycle'), findsOneWidget);
    expect(find.text('Associated data (AAD)'), findsOneWidget);

    await tester.tap(find.byTooltip('Close'));
    await tester.pumpAndSettle();
    expect(find.text('Message inspection'), findsNothing);

    await tester.pumpWidget(const SizedBox());
  });

  testWidgets('switching sections does not replay the handshake', (tester) async {
    await tester.binding.setSurfaceSize(const Size(1400, 900));
    addTearDown(() => tester.binding.setSurfaceSize(null));
    final c = await populatedController();
    await tester.pumpWidget(shell(c, reduceMotion: false));
    await tester.pump();

    // The recorded handshake is presented once.
    expect(find.text('connection.log'), findsOneWidget);
    await tester.tap(find.text('Skip'));
    await tester.pump();
    await tester.pump();
    expect(find.text('Type an encrypted message…'), findsOneWidget);

    // Leave Secure Chat and come back: no replay of the handshake.
    await tester.tap(find.text('Security Lab'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Secure Chat'));
    await tester.pumpAndSettle();
    expect(find.text('connection.log'), findsNothing);
    expect(find.text('Type an encrypted message…'), findsOneWidget);
    expect(find.text('hello bob'), findsOneWidget);

    await tester.pumpWidget(const SizedBox());
  });

  testWidgets('security lab exposes self-contained run controls',
      (tester) async {
    await tester.binding.setSurfaceSize(const Size(1400, 900));
    addTearDown(() => tester.binding.setSurfaceSize(null));
    final c = await populatedController();
    await tester.pumpWidget(shell(c));
    await tester.pump();

    await tester.tap(find.text('Security Lab'));
    await tester.pumpAndSettle();
    expect(find.text('Message tampering'), findsOneWidget);
    expect(find.text('Replay attack'), findsOneWidget);
    expect(find.text('Identity substitution / MITM'), findsOneWidget);
    expect(find.text('Run simulation'), findsNWidgets(3));
    expect(find.text('Display filter'), findsOneWidget);

    // Run the replay experiment and expect the real result.
    await tester.tap(find.text('Run simulation').at(1));
    await tester.pumpAndSettle();
    expect(find.text('ATTACK REJECTED'), findsOneWidget);
    expect(find.textContaining('Legitimate repeated plaintext accepted'),
        findsOneWidget);

    await tester.pumpWidget(const SizedBox());
  });
}
