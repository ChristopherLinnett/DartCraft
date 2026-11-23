import 'dart:io';

import 'package:craft_gate/craft_gate.dart';

/// Writes a plugin's `android/generated/craftbridge.properties` from the
/// repository's `parent.yaml`; see [runCraftbridgeProperties].
Future<void> main(List<String> arguments) async {
  exitCode = await runCraftbridgeProperties(
    arguments,
    root: Directory.current,
    say: stderr.writeln,
  );
}
