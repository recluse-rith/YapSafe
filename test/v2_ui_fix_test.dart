import 'dart:io';

import 'package:crypto/crypto.dart' as crypto;
import 'package:file_selector/file_selector.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:yapsafe_app/crypto/ys_crypto.dart';
import 'package:yapsafe_app/main.dart';
import 'package:yapsafe_app/relay/relay_controller.dart';

import 'test_data.dart';

class _RecordingController extends RelayController {
  String? sentName;
  List<int>? sentBytes;

  @override
  Future<void> sendFile({
    required String name,
    required List<int> bytes,
  }) async {
    sentName = name;
    sentBytes = List<int>.of(bytes);
    final digest = crypto.sha256.convert(bytes).toString();
    messages.add(
      ChatMessage(
        MsgKind.mine,
        name,
        isFile: true,
        fileName: name,
        fileSize: bytes.length,
        fileSha256: digest,
        fileBytes: List<int>.of(bytes),
      ),
    );
    notifyListeners();
  }
}

Future<_RecordingController> _readyController() async {
  final c = _RecordingController();
  c.identity = await Identity.generate('alice');
  c.myId = 'alice';
  c.peerId = 'bob';
  c.storedIdentities = {
    'alice': c.identity!.seed,
    'bob': List<int>.filled(32, 9),
  };
  c.contacts = {'bob': List<int>.filled(32, 7)};
  c.verifiedPeers.add('bob');
  c.connected = true;
  c.loggedIn = true;
  c.approved = true;
  c.secure = true;
  c.sessionGeneration = 1;
  c.sessionStartedAt = DateTime.now();
  c.handshakeVerifiedFingerprint = fingerprintOf(c.contacts['bob']!);
  return c;
}

Finder _selectableText(String text) =>
    find.byWidgetPredicate((w) => w is SelectableText && w.data == text);

Future<void> _tapAsync(WidgetTester tester, Finder finder) async {
  await tester.runAsync(() async {
    await tester.tap(finder);
    await Future<void>.delayed(const Duration(milliseconds: 50));
  });
  await tester.pumpAndSettle();
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  testWidgets(
    'attachment native picker handles cancel/reopen, shows metadata, and sends',
    (tester) async {
      await tester.binding.setSurfaceSize(const Size(800, 600));
      addTearDown(() => tester.binding.setSurfaceSize(null));
      final originalOpen = openFilePicker;
      addTearDown(() => openFilePicker = originalOpen);

      final c = await _readyController();
      final dir = Directory.systemTemp.createTempSync('yapsafe_attach_ui_');
      addTearDown(() => dir.deleteSync(recursive: true));
      final bytes = [1, 2, 3, 4];
      final file = File('${dir.path}/sample.pdf')..writeAsBytesSync(bytes);
      final hash = crypto.sha256.convert(bytes).toString();
      final picks = <XFile?>[
        null,
        XFile(file.path, name: 'sample.pdf'),
        XFile(file.path, name: 'sample.pdf'),
      ];
      var pickCalls = 0;
      openFilePicker = () async {
        pickCalls++;
        return picks.removeAt(0);
      };

      await tester.pumpWidget(shell(c));
      await tester.pump();

      // First open: user cancels native picker.
      await _tapAsync(
        tester,
        find.byTooltip('Attach encrypted file (PDF, PNG, JPG, TXT · max 5 MB)'),
      );
      expect(pickCalls, 1);
      expect(find.text('Attach encrypted file'), findsNothing);
      expect(tester.takeException(), isNull);

      // Reopen, select a file, then cancel the preview dialog.
      await _tapAsync(
        tester,
        find.byTooltip('Attach encrypted file (PDF, PNG, JPG, TXT · max 5 MB)'),
      );
      expect(pickCalls, 2);
      expect(find.text('Attach encrypted file'), findsOneWidget);
      expect(find.text('Filename: sample.pdf'), findsOneWidget);
      expect(find.text('File type: PDF document'), findsOneWidget);
      expect(find.text('Size: 4 bytes'), findsOneWidget);
      expect(_selectableText('SHA-256: $hash'), findsOneWidget);
      expect(tester.takeException(), isNull);
      await _tapAsync(tester, find.text('Cancel'));
      expect(find.text('Attach encrypted file'), findsNothing);
      expect(c.sentName, isNull);

      // Reopen again, select, and send through the encrypted-file controller API.
      await _tapAsync(
        tester,
        find.byTooltip('Attach encrypted file (PDF, PNG, JPG, TXT · max 5 MB)'),
      );
      expect(pickCalls, 3);
      final sendButton = find.widgetWithText(FilledButton, 'Send encrypted');
      await tester.ensureVisible(sendButton);
      await tester.pumpAndSettle();
      await _tapAsync(tester, sendButton);
      expect(c.sentName, 'sample.pdf');
      expect(c.sentBytes, equals(bytes));
      expect(find.text('sample.pdf'), findsOneWidget);
      expect(find.text('PDF document'), findsOneWidget);
      expect(find.text('4 bytes'), findsOneWidget);
      expect(_selectableText('SHA-256: $hash'), findsOneWidget);
      expect(tester.takeException(), isNull);

      await tester.pumpWidget(const SizedBox());
    },
  );

  testWidgets(
    'file transfer progress and native save dialog cancellation/reopen',
    (tester) async {
      await tester.binding.setSurfaceSize(const Size(1000, 700));
      addTearDown(() => tester.binding.setSurfaceSize(null));
      final originalSave = saveFileLocationPicker;
      addTearDown(() => saveFileLocationPicker = originalSave);

      final c = await _readyController();
      final bytes = [5, 6, 7, 8, 9];
      final hash = crypto.sha256.convert(bytes).toString();
      final message = ChatMessage(
        MsgKind.theirs,
        'report.pdf',
        isFile: true,
        fileName: 'report.pdf',
        fileSize: bytes.length,
        fileSha256: hash,
        fileBytes: List<int>.of(bytes),
      );
      c.messages.add(message);

      final dir = Directory.systemTemp.createTempSync('yapsafe_save_ui_');
      addTearDown(() => dir.deleteSync(recursive: true));
      final destination = '${dir.path}/saved.pdf';
      final suggestedNames = <String>[];
      final destinations = <String?>[null, destination];
      saveFileLocationPicker = (suggestedName) async {
        suggestedNames.add(suggestedName);
        return destinations.removeAt(0);
      };

      await tester.pumpWidget(shell(c));
      await tester.pump();
      expect(_selectableText('SHA-256: $hash'), findsOneWidget);
      expect(find.text('PDF document'), findsOneWidget);
      expect(find.text('5 bytes'), findsOneWidget);

      c.transferProgress['t1'] = 0.42;
      c.transferLabels['t1'] = 'Receiving report.pdf';
      c.notifyListeners();
      await tester.pump();
      await tester.pump();
      expect(find.text('Receiving report.pdf'), findsOneWidget);
      expect(find.text('42%'), findsOneWidget);
      expect(
        tester
            .widgetList<LinearProgressIndicator>(
              find.byType(LinearProgressIndicator),
            )
            .any((p) => p.value == 0.42),
        true,
      );

      c.transferProgress['t1'] = 0.75;
      c.transferLabels['t1'] = 'Sending report.pdf';
      c.notifyListeners();
      await tester.pump();
      await tester.pump();
      expect(find.text('Sending report.pdf'), findsOneWidget);
      expect(find.text('75%'), findsOneWidget);
      expect(tester.takeException(), isNull);

      c.transferProgress.clear();
      c.transferLabels.clear();
      c.notifyListeners();
      await tester.pump();
      await tester.pump();
      expect(find.byType(LinearProgressIndicator), findsNothing);

      // Cancel native save dialog first.
      await _tapAsync(tester, find.text('Save As…'));
      expect(suggestedNames, ['report.pdf']);
      expect(message.fileSaved, false);
      expect(find.text('Save As…'), findsOneWidget);

      // Reopen and save to chosen destination.
      await _tapAsync(tester, find.text('Save As…'));
      expect(suggestedNames, ['report.pdf', 'report.pdf']);
      expect(message.fileSaved, true);
      expect(File(destination).readAsBytesSync(), equals(bytes));
      expect(find.text('Saved to chosen destination'), findsOneWidget);
      expect(tester.takeException(), isNull);

      await tester.pumpWidget(const SizedBox());
    },
  );

  testWidgets(
    'security timeline shows only meaningful outcomes and suspicious events',
    (tester) async {
      await tester.binding.setSurfaceSize(const Size(1400, 900));
      addTearDown(() => tester.binding.setSurfaceSize(null));
      final c = await populatedController();
      c.events.addAll([
        CryptoEvent(
          'CONNECTION_REJECTED',
          'Approval',
          'peer rejected request',
          ok: false,
          data: {'request_id': 'raw-request-id'},
        ),
        CryptoEvent(
          'IDENTITY_KEY_CHANGED',
          'Identity',
          'Relay supplied changed key',
          ok: false,
          data: {'pinned_fingerprint': 'raw-pinned-key'},
        ),
        CryptoEvent(
          'IDENTITY_CHANGE_ACCEPTED',
          'Identity',
          'Explicitly trusted the new key',
          data: {'fingerprint': 'raw-new-key'},
        ),
        CryptoEvent(
          'SIGNATURE_REJECTED',
          'Approval',
          'Bad signature',
          ok: false,
          data: {'signature': 'raw-signature-b64'},
        ),
        CryptoEvent(
          'AUTHENTICATION_FAILED',
          'Messaging',
          'Rejected message seq 9 (bad tag / tampered)',
          ok: false,
        ),
        CryptoEvent(
          'REPLAY_REJECTED',
          'Messaging',
          'Rejected replayed message',
          ok: false,
        ),
        CryptoEvent('SESSION_TERMINATED', 'Session', 'Session ended', ok: true),
        CryptoEvent(
          'SESSION_REKEYED',
          'Session',
          'Session keys renewed',
          ok: true,
        ),
        CryptoEvent(
          'FILE_TRANSFER_REJECTED',
          'Files',
          'Rejected invalid file',
          ok: false,
        ),
      ]);

      await tester.pumpWidget(shell(c));
      await tester.pump();
      await tester.tap(find.text('Security Center'));
      await tester.pumpAndSettle();

      expect(find.text('Security Event Timeline'), findsOneWidget);
      expect(find.text('11 events'), findsOneWidget);
      for (final title in const [
        'Encrypted session established',
        'Peer identity independently verified',
        'Connection rejected',
        'Identity key changed — verification required',
        'Identity key change accepted',
        'Invalid signature detected',
        'Message tampering detected',
        'Replay attack blocked',
        'Session terminated',
        'Session successfully rekeyed',
        'Suspicious file transfer rejected',
      ]) {
        expect(
          find.text(title),
          findsWidgets,
          reason: 'timeline should show $title',
        );
      }

      // Routine internal events and their raw metadata must not appear.
      expect(find.textContaining('EPHEMERAL_KEY_GENERATED'), findsNothing);
      expect(find.textContaining('SHARED_SECRET_COMPUTED'), findsNothing);
      expect(find.textContaining('SESSION_KEYS_DERIVED'), findsNothing);
      expect(find.textContaining('CONNECTION_REQUEST_SENT'), findsNothing);
      expect(find.textContaining('KEY_CONFIRMATION'), findsNothing);
      expect(find.textContaining('raw-request-id'), findsNothing);
      expect(find.textContaining('raw-pinned-key'), findsNothing);
      expect(find.textContaining('raw-new-key'), findsNothing);
      expect(find.textContaining('raw-signature-b64'), findsNothing);
      expect(find.textContaining('public_key'), findsNothing);
      expect(find.textContaining('eph_pub'), findsNothing);

      // Underlying event log is untouched; filtering is presentation-only.
      expect(c.events.length, 20);
      expect(c.events.any((e) => e.type == 'EPHEMERAL_KEY_GENERATED'), true);

      await tester.pumpWidget(const SizedBox());
    },
  );
}
