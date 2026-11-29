import 'package:dart_craft/dart_craft.dart';
import 'package:dart_craft/testing.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  test('an export is asked for by the file it writes', () async {
    final binding = TestWidgetsFlutterBinding.ensureInitialized();
    final host = StandInHost()
      ..install(binding.defaultBinaryMessenger.setMockMessageHandler)
      ..onStart((start) => 7)
      ..onRequest((request) => '{"frames":240}');
    final engine = await CraftEngine.start('myapp');
    expect(await engine.request('export', {'out': 'a.mp4'}), {'frames': 240});
    expect(host.requests.single.params, '{"out":"a.mp4"}');
  });
}
