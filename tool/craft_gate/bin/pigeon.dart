import 'dart:io';

import 'package:craft_gate/craft_gate.dart';

/// Has Pigeon write one language's side of a definition, with the notice the
/// gate requires; see [runPigeon].
Future<void> main(List<String> arguments) async {
  exitCode = await runPigeon(
    arguments,
    root: Directory.current,
    shell: const SystemShell(),
    say: stderr.writeln,
  );
}
