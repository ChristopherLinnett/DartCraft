// The editor under a restart of its process, which no test can make. From the example's folder:
//
//   dart run tool/run_editor_restart.dart -d <device>
//
// It is the editor as `editor_main.dart` starts it, in the folders the system gives the app, with a
// person's part played by this program. A start that finds no project makes one, imports video, an
// image and audio into it and saves it; one that finds it opens it. Each then writes what it did and
// what the media pane and the engine say, for the driver, and waits to be ended: nothing is left and
// no engine is shut down, as when the system ends an app. Nothing here asks which platform it runs
// on.

import 'dart:convert';
import 'dart:io';

import 'package:effects_dart_example/editor/common/app_folders.dart';
import 'package:effects_dart_example/editor/common/project_store.dart';
import 'package:effects_dart_example/editor_main.dart' as editor;
import 'package:flutter/widgets.dart';
import 'package:flutter_test/flutter_test.dart';

import '../integration_test/editor_samples.dart';
import '../integration_test/editor_steps.dart';
import 'editor_restart_lines.dart';

Future<void> main() async {
  editor.main();
  final AppFolders app = await AppFolders.ask();
  final ProjectStore store = ProjectStore(Directory(app.projects));
  final Map<String, Object?> report = <String, Object?>{pidKey: pid};
  try {
    final bool making = (await store.list()).projects.isEmpty;
    report[stepKey] = making ? madeStep : reopenedStep;
    final LiveWidgetController person = LiveWidgetController(
      WidgetsBinding.instance,
    );
    if (making) {
      await makeProject(person, projectName);
      for (final String sample in samples.keys) {
        await importSample(person, sample);
      }
      await save(person);
    } else {
      await openProject(person, projectName);
    }
    report[folderKey] = (await store.list()).projects.single.directory.path;
    report[mediaKey] = <String, String>{
      for (final String sample in samples.keys)
        sample: mediaDetail(person, sample),
    };
    report[missingKey] = await missingMedia();
    if (canSave(person)) {
      throw StateError('the project has changes that are not saved');
    }
  } on Object catch (failure, trace) {
    report[failureKey] = '$failure\n$trace';
  }
  await File('${app.kept}/$reportName').writeAsString(
    '${jsonEncode(report)}\n',
    mode: FileMode.append,
    flush: true,
  );
}
