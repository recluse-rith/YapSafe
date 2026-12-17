import 'package:flutter_test/flutter_test.dart';
import 'package:yapsafe_app/crypto/lab.dart';
import 'package:yapsafe_app/crypto/ys_crypto.dart';
import 'package:yapsafe_app/relay/relay_controller.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  test('AAD length prefix counts UTF-8 bytes (matches Go len())', () {
    expect(YSession.aad('é', 'b', 1).sublist(0, 4), [0, 2, 0xc3, 0xa9]);
  });

  test(
    'tampering experiment uses real GCM and rejects the modified packet',
    () async {
      final r = await Laboratory.tamper();
      expect(r.attackRejected, true);
      expect(
        r.steps.any((s) => s.title.contains('Authentic decryption succeeds')),
        true,
      );
      expect(r.steps.any((s) => s.status == LabStatus.fail), true);
      expect(
        r.steps.any((s) => s.title.contains('Authenticated decryption')),
        true,
      );
    },
  );

  test(
    'replay experiment accepts repeated plaintext but rejects a reused packet',
    () async {
      final r = await Laboratory.replay();
      expect(r.attackRejected, true);
      expect(
        r.steps.any(
          (s) =>
              s.status == LabStatus.ok &&
              s.title.contains('Legitimate repeated plaintext accepted'),
        ),
        true,
      );
      expect(
        r.steps.any(
          (s) =>
              s.title.contains('Replayed packet') && s.status == LabStatus.fail,
        ),
        true,
      );
      expect(r.verdict, contains('reusing an encrypted packet'));
    },
  );

  test('identity substitution experiment rejects both substitutions', () async {
    final r = await Laboratory.identitySubstitution();
    expect(r.attackRejected, true);
    expect(
      r.steps.any(
        (s) =>
            s.title.contains('signature no longer matches') &&
            s.status == LabStatus.ok,
      ),
      true,
    );
    expect(
      r.steps.any(
        (s) =>
            s.title.contains('does not match the pinned fingerprint') &&
            s.status == LabStatus.ok,
      ),
      true,
    );
  });

  test('lab sessions are isolated from the live controller', () async {
    final c = RelayController();
    c.identity = await Identity.generate('lab-live');
    c.myId = 'lab-live';
    c.secure = true;
    c.sessionStartedAt = DateTime.now();
    c.messages.add(ChatMessage(MsgKind.mine, 'live message'));
    final eventsBefore = c.events.length;
    final messagesBefore = c.messages.length;

    await Laboratory.tamper();
    await Laboratory.replay();
    await Laboratory.identitySubstitution();

    expect(c.secure, true);
    expect(c.messages.length, messagesBefore);
    expect(c.events.length, eventsBefore);
    expect(c.connected, false);
    expect(c.sessionId, isNull);
  });
}
