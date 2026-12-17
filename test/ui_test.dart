import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:yapsafe_app/crypto/ys_crypto.dart';
import 'package:yapsafe_app/relay/relay_controller.dart';

import 'test_data.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  testWidgets(
    'sidebar contains exactly two sections (Chats and Security Center)',
    (tester) async {
      await tester.binding.setSurfaceSize(const Size(1400, 900));
      addTearDown(() => tester.binding.setSurfaceSize(null));
      final c = await populatedController();
      await tester.pumpWidget(shell(c));
      await tester.pump();

      expect(find.text('Chats'), findsOneWidget);
      expect(find.text('Security Center'), findsOneWidget);
      // Standalone Lab tab and legacy standalone screens must not exist in normal nav.
      expect(find.text('Security Lab'), findsNothing);
      expect(find.text('Settings'), findsNothing);
      expect(find.text('Connection Explorer'), findsNothing);
      expect(find.text('Message Inspector'), findsNothing);
      expect(find.text('Network Observatory'), findsNothing);

      await tester.pumpWidget(const SizedBox());
    },
  );

  testWidgets('messaging is unavailable before an authenticated session', (
    tester,
  ) async {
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
    expect(find.text('Codes Match'), findsNothing);
    expect(find.text('Codes Do Not Match'), findsNothing);
    expect(find.textContaining('confirm the code matches'), findsNothing);
    await tester.pumpWidget(const SizedBox());
    await c.disconnect();
  });

  testWidgets('handshake visualization reveals real events progressively', (
    tester,
  ) async {
    final c = RelayController();
    c.identity = await Identity.generate('alice');
    c.myId = 'alice';
    c.connected = true;
    c.loggedIn = true;
    c.events.addAll([
      CryptoEvent('RELAY_CONNECTED', 'Network', 'Connected'),
      CryptoEvent('RELAY_LOGGED_IN', 'Network', 'Logged in'),
      CryptoEvent(
        'EPHEMERAL_KEY_GENERATED',
        'Handshake',
        'Eph',
        data: {'eph_pub': 'ZXBo'},
      ),
    ]);
    await tester.pumpWidget(shell(c, reduceMotion: false));
    await tester.pump();

    // Only the first entry is visible immediately.
    expect(find.text('Connected to relay'), findsOneWidget);
    expect(
      find.text('Ed25519 identity authenticated with relay'),
      findsNothing,
    );
    expect(find.text('Type an encrypted message…'), findsNothing);

    await tester.pump(const Duration(milliseconds: 2100));
    expect(
      find.text('Ed25519 identity authenticated with relay'),
      findsOneWidget,
    );

    // Skip reveals the remainder instantly.
    await tester.tap(find.text('Skip'));
    await tester.pump();
    expect(find.text('Ephemeral X25519 key pair generated'), findsOneWidget);

    await tester.pumpWidget(const SizedBox());
    await c.disconnect();
  });

  testWidgets('finished handshake allows chat and inline message inspection', (
    tester,
  ) async {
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

  testWidgets('switching sections does not replay the handshake', (
    tester,
  ) async {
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

    // Leave Chats and come back: no replay of the handshake.
    await tester.tap(find.text('Security Center'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Chats'));
    await tester.pumpAndSettle();
    expect(find.text('connection.log'), findsNothing);
    expect(find.text('Type an encrypted message…'), findsOneWidget);
    expect(find.text('hello bob'), findsOneWidget);

    await tester.pumpWidget(const SizedBox());
  });

  testWidgets(
    'security center displays real telemetry and never exposes secrets',
    (tester) async {
      await tester.binding.setSurfaceSize(const Size(1400, 900));
      addTearDown(() => tester.binding.setSurfaceSize(null));
      final c = await populatedController();
      await tester.pumpWidget(shell(c));
      await tester.pump();

      await tester.tap(find.text('Security Center'));
      await tester.pumpAndSettle();
      expect(find.text('Session & Cryptographic Posture'), findsOneWidget);
      expect(find.text('Security Counters'), findsOneWidget);
      expect(find.text('Security Event Timeline'), findsOneWidget);
      expect(
        find.text('Ed25519 · X25519 · HKDF-SHA256 · AES-256-GCM'),
        findsOneWidget,
      );
      expect(find.text('Encrypted sent'), findsOneWidget);
      expect(find.text('Encrypted received'), findsOneWidget);
      expect(find.text('Authentication failures'), findsOneWidget);
      expect(find.text('Replay rejections'), findsOneWidget);
      expect(find.text('Key-change warnings'), findsOneWidget);
      expect(find.text('Session renewals'), findsOneWidget);
      // Private seed base64 must never appear anywhere in Security Center.
      expect(find.textContaining(b64(c.identity!.seed)), findsNothing);

      await tester.pumpWidget(const SizedBox());
    },
  );
  testWidgets(
    'unread badge, new-messages divider and floating button work when scrolled up',
    (tester) async {
      await tester.binding.setSurfaceSize(const Size(1200, 700));
      addTearDown(() => tester.binding.setSurfaceSize(null));
      final c = await populatedController();
      for (var i = 0; i < 25; i++) {
        c.messages.add(ChatMessage(MsgKind.theirs, 'older message $i'));
      }
      final unseen = ChatMessage(MsgKind.theirs, 'new unread message');
      c.messages.add(unseen);
      c.unreadCounts['bob'] = 1;
      // Give the contact list a badge too.
      c.messages.insert(0, ChatMessage(MsgKind.system, 'start'));
      c.firstUnreadMsgId['bob'] = c.messages[1].msgId;

      await tester.pumpWidget(shell(c));
      await tester.pump();
      expect(find.text('New Messages'), findsWidgets);

      // Scroll away from the bottom: the floating notification appears and the
      // view must not be forced back to the bottom.
      final list = find
          .ancestor(
            of: find.text('older message 0'),
            matching: find.byType(ListView),
          )
          .first;
      await tester.drag(list, const Offset(0, -400));
      await tester.pump();
      expect(find.text('1 new message'), findsOneWidget);

      await tester.tap(find.text('1 new message'));
      await tester.pump();
      expect(c.unreadCounts['bob'] ?? 0, 0);
      await tester.pumpWidget(const SizedBox());
    },
  );
}
