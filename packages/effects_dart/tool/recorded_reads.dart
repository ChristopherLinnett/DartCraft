// The generator `recorded-reads`, which the gate hands the folder to write as its last argument:
// the part of the recordings a device can be given (`example/integration_test/generated/`). What it
// writes comes from asking the state layer's own parsers, and those stand on Flutter through
// `dart_craft`, so the writing is a `flutter test` of its own, as nothing that imports the package
// runs on the plain Dart VM.

import 'dart:io';

/// The environment variable the writer is told the folder to write in.
const String recordedReadsPlace = 'RECORDED_READS_PLACE';

/// The program the writer is.
const String recordedReadsWriter = 'test/support/write_recorded_reads.dart';

Future<void> main(List<String> arguments) async {
  if (arguments.length != 1) {
    stderr.writeln(
      'usage: dart run tool/recorded_reads.dart <folder to write>',
    );
    exit(64);
  }
  final Directory package = Directory(
    Platform.script.resolve('../').toFilePath(),
  );
  final Process writer = await Process.start(
    'flutter',
    <String>['test', recordedReadsWriter],
    environment: <String, String>{
      recordedReadsPlace: Directory(arguments.single).absolute.path,
    },
    workingDirectory: package.path,
    mode: ProcessStartMode.inheritStdio,
  );
  exit(await writer.exitCode);
}
