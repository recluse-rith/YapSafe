import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:path_provider_platform_interface/path_provider_platform_interface.dart';
import 'package:yapsafe_app/crypto/ys_crypto.dart';
import 'package:yapsafe_app/main.dart' as app;
import 'package:yapsafe_app/relay/relay_controller.dart';

class FakePathProvider extends PathProviderPlatform {
  FakePathProvider(this.root);
  final String root;
  @override
  Future<String?> getApplicationSupportPath() async => root;
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  test('fresh demo profile prefills its name; normal default stays alice', () {
    expect(app.initialIdentityId(profile: 'demo_alice'), 'demo_alice');
    expect(app.initialIdentityId(profile: '  demo_bob  '), 'demo_bob');
    expect(app.initialIdentityId(profile: ''), 'alice');
    expect(app.initialIdentityId(profile: '   '), 'alice');
  });

  test('demo relay override applies; normal default stays localhost:7001', () {
    expect(
      initialRelayAddress(relay: '10.211.55.4:17001'),
      '10.211.55.4:17001',
    );
    expect(initialRelayAddress(relay: ''), 'localhost:7001');
    expect(initialRelayAddress(relay: '   '), 'localhost:7001');
    expect(RelayController().serverAddr, 'localhost:7001');
  });

  test('existing stored demo profile remains selectable', () async {
    final root = await Directory.systemTemp.createTemp('yapsafe_profiles_');
    PathProviderPlatform.instance = FakePathProvider(root.path);
    final id = await Identity.generate('demo_alice');
    await saveIdentityToStore(id);

    final c = RelayController();
    await c.init();
    expect(c.storedIdentities.containsKey('demo_alice'), true);
    await c.selectIdentity('demo_alice');
    expect(c.myId, 'demo_alice');
    expect(c.identity, isNotNull);

    await c.disconnect();
    await root.delete(recursive: true);
  });

  test(
    'demo launchers set isolated data and relay; normal launcher unchanged',
    () {
      for (final entry in {
        'scripts/demo/run_gui_alice.sh': 'demo_alice',
        'scripts/demo/run_gui_bob.sh': 'demo_bob',
      }.entries) {
        final script = File(entry.key).readAsStringSync();
        expect(script, contains('YAPSAFE_DATA_SUBDIR'));
        expect(script, contains('YAPSAFE_RELAY'));
        expect(script, contains('10.211.55.4:17001'));
        expect(script, contains(entry.value));
      }
      final normal = File('scripts/run-alice.sh').readAsStringSync();
      expect(normal, contains('/_launch.sh" alice'));
      expect(normal, isNot(contains('YAPSAFE_RELAY')));
      expect(normal, isNot(contains('YAPSAFE_DATA_SUBDIR')));
    },
  );
}
