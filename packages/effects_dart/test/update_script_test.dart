// The repository's update script is the one text every Craft Dart repository runs, so a move of the pin is
// the shared command and nothing this repository wrote for itself.

import 'dart:io';

import 'package:craft_gate/craft_gate.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  test(
    'tool/update.sh is the shared script, which only calls the one command',
    () {
      expect(updateScriptProblem(Directory.current), isNull);
    },
  );
}
