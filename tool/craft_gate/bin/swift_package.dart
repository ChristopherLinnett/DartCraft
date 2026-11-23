import 'dart:io';

import 'package:craft_gate/craft_gate.dart';

/// Writes a plugin's `ios/<package>/Package.swift` from the repository's
/// `parent.yaml`; see [runSwiftPackage].
Future<void> main(List<String> arguments) async {
  exitCode = await runSwiftPackage(
    arguments,
    root: Directory.current,
    say: stderr.writeln,
  );
}
