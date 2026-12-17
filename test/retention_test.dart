import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:yapsafe_app/crypto/ys_crypto.dart';
import 'package:yapsafe_app/relay/relay_controller.dart';

import 'test_data.dart';

class _EndTrackingController extends RelayController {
  bool? endedWithKeep;
  int endCalls = 0;

  @override
  Future<void> endSession({bool keepHistory = true}) async {
    endCalls++;
    endedWithKeep = keepHistory;
    notifyListeners();
  }
}

Future<_EndTrackingController> _readyTrackingController() async {
  final c = _EndTrackingController();
  c.identity = await Identity.generate('alice');
  c.myId = 'alice';
  c.peerId = 'bob';
  c.connected = true;
  c.loggedIn = true;
  c.secure = true;
  c.sessionGeneration = 1;
  c.events.add(
    CryptoEvent('SESSION_ESTABLISHED', 'Session', 'Established', ok: true),
  );
  return c;
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  test('conversation history is isolated per peer', () {
    final c = RelayController()..peerId = 'bob';
    c.messages.add(ChatMessage(MsgKind.mine, 'hello bob'));
    c.peerId = 'carol';
    c.messages.add(ChatMessage(MsgKind.mine, 'hello carol'));

    c.peerId = 'bob';
    expect(c.messages.map((m) => m.text), ['hello bob']);
    c.peerId = 'carol';
    expect(c.messages.map((m) => m.text), ['hello carol']);
  });

  test('deleting history releases attachment buffers and unread state', () {
    final c = RelayController()..peerId = 'bob';
    final file = ChatMessage(
      MsgKind.mine,
      'note.txt',
      isFile: true,
      fileName: 'note.txt',
      fileSize: 3,
      fileBytes: [1, 2, 3],
    );
    final disappearing = ChatMessage(
      MsgKind.theirs,
      'secret',
      disappearing: true,
    );
    c.messages.addAll([file, disappearing, ChatMessage(MsgKind.mine, 'keep')]);
    c.unreadCounts['bob'] = 1;
    c.firstUnreadMsgId['bob'] = disappearing.msgId;

    c.deleteHistory();

    expect(c.messages, isEmpty);
    expect(file.fileBytes, isNull);
    expect(c.retainedAttachmentBytes, 0);
    expect(c.unreadCounts['bob'], isNull);
    expect(c.firstUnreadMsgId['bob'], isNull);
  });

  testWidgets('retained history stays visible while sending is disabled', (
    tester,
  ) async {
    await tester.binding.setSurfaceSize(const Size(1400, 900));
    addTearDown(() => tester.binding.setSurfaceSize(null));
    final c = await populatedController();
    c.secure = false;
    c.sessionEnded = true;
    c.sessionEndNotice = 'Bob ended the session.';
    c.historyDecisionPending = true;

    await tester.pumpWidget(shell(c, reduceMotion: true));
    await tester.pump();

    expect(find.text('hello bob'), findsOneWidget);
    expect(find.text('Type an encrypted message…'), findsNothing);
    expect(find.text('Keep history'), findsOneWidget);
    expect(find.text('Delete history'), findsOneWidget);

    await tester.pumpWidget(const SizedBox());
  });

  testWidgets('End session dialog supports cancel, keep and delete choices', (
    tester,
  ) async {
    await tester.binding.setSurfaceSize(const Size(1400, 900));
    addTearDown(() => tester.binding.setSurfaceSize(null));
    final c = await _readyTrackingController();
    await tester.pumpWidget(shell(c, reduceMotion: true));
    await tester.pump();

    Future<void> openDialog() async {
      await tester.tap(find.text('End session').first);
      await tester.pumpAndSettle();
      expect(find.text('End & Keep History'), findsOneWidget);
      expect(find.text('End & Delete History'), findsOneWidget);
      expect(find.text('Cancel'), findsOneWidget);
    }

    await openDialog();
    await tester.tap(find.text('Cancel'));
    await tester.pumpAndSettle();
    expect(c.endCalls, 0);

    await openDialog();
    await tester.tap(find.text('End & Keep History'));
    await tester.pumpAndSettle();
    expect(c.endCalls, 1);
    expect(c.endedWithKeep, true);

    await openDialog();
    await tester.tap(find.text('End & Delete History'));
    await tester.pumpAndSettle();
    expect(c.endCalls, 2);
    expect(c.endedWithKeep, false);

    await tester.pumpWidget(const SizedBox());
  });
}
