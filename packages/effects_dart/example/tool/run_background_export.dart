// Runs the proof of `background_export.dart` on an Android device or emulator, by one command, from
// the example's folder:
//
//   dart run tool/run_background_export.dart -d <device> [finish] [cancel] [closed] [restart] [killed]
//
// With none named it proves all five. It drives `flutter run --machine` as `run_hot_restart.dart`
// does, and the device through `adb`, which it finds in `ANDROID_HOME`: it sends the app to the
// background, reads from the device's own `dumpsys` that the foreground service and the partial wake
// lock are held while the export runs and, before the app is stopped, that they are let go of when
// it ends, and, for `cancel`, reads the notification from the device's screen with `uiautomator` and
// taps its Cancel. It ends 0 only when every proof held.

// The lines are this program's output.
// ignore_for_file: avoid_print

import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:xml/xml.dart';

import 'background_export_lines.dart';
import 'machine_run.dart';

/// How long one run may take, its build included, before it counts as failed.
const Duration runLimit = Duration(minutes: 40);

/// The package of the example, which `dumpsys` names the service and the wake lock by.
const String appPackage =
    'io.github.christopherlinnett.effectsdart.effects_dart_example';

/// The name the example has on the device, which the manifest holds the same of and Android asks for
/// its permissions by.
const String appLabel = 'effects_dart_example';

/// The title of the example's notification, which `strings.xml` holds the same of.
const String notificationTitle = 'Exporting';

/// The text of the notification's Cancel, which `strings.xml` holds the same of.
const String cancelText = 'Cancel';

/// The tag the example's wake lock is taken under.
const String wakeLockTag = 'effects_dart_example:export';

Future<void> main(List<String> arguments) async {
  final int deviceFlag = arguments.indexOf('-d');
  if (deviceFlag < 0 || deviceFlag + 1 >= arguments.length) {
    stderr.writeln(
      'usage: dart run tool/run_background_export.dart -d <device> '
      '[${proofs.join('] [')}]',
    );
    exit(64);
  }
  final String device = arguments[deviceFlag + 1];
  final List<String> named = <String>[...arguments]
    ..removeRange(deviceFlag, deviceFlag + 2);
  final List<String> unknown = named
      .where((String proof) => !proofs.contains(proof))
      .toList();
  if (unknown.isNotEmpty) {
    stderr.writeln('no such proof: ${unknown.join(', ')}');
    exit(64);
  }
  final Device phone = Device(device);
  bool held = true;
  for (final String proof in named.isEmpty ? proofs : named) {
    held = await _prove(phone, proof) && held;
  }
  print('$proofWord ${held ? 'all held' : 'FAILED'}');
  exit(held ? 0 : 1);
}

/// A device `adb` names.
final class Device {
  /// The device whose serial or address is [serial].
  Device(this.serial);

  /// What `adb -s` and `flutter run -d` name the device by.
  final String serial;

  static String get _adb {
    final String? home = Platform.environment['ANDROID_HOME'];
    return home == null ? 'adb' : '$home/platform-tools/adb';
  }

  /// What `adb shell <command>` printed. A command that failed, as every one does on a device that
  /// has gone, throws: what it would have said is not known, so nothing is read from its silence.
  Future<String> shell(List<String> command) async {
    final List<String> arguments = <String>['-s', serial, 'shell', ...command];
    final ProcessResult result = await Process.run(_adb, arguments);
    if (result.exitCode != 0) {
      throw ProcessException(
        _adb,
        arguments,
        '${result.stdout}${result.stderr}',
        result.exitCode,
      );
    }
    return '${result.stdout}';
  }

  /// Taps the screen at [point].
  Future<void> tap((int, int) point) =>
      shell(<String>['input', 'tap', '${point.$1}', '${point.$2}']);

  /// The screen's view hierarchy, as `uiautomator` writes it to the terminal.
  Future<String> screen() async {
    final ProcessResult result = await Process.run(_adb, <String>[
      '-s',
      serial,
      'exec-out',
      'uiautomator',
      'dump',
      '/dev/tty',
    ]);
    final String text = '${result.stdout}';
    final int end = text.indexOf('</hierarchy>');
    return end < 0
        ? ''
        : text.substring(text.indexOf('<?xml'), end + '</hierarchy>'.length);
  }

  /// Whether the example's foreground service is running in the foreground.
  Future<bool> serviceIsForeground() async =>
      (await shell(<String>['dumpsys', 'activity', 'services', appPackage]))
          .contains('isForeground=true');

  /// Whether the app may show notifications, which Android asks the user for from API 33.
  Future<bool> mayNotify() async =>
      int.parse(
            (await shell(<String>['getprop', 'ro.build.version.sdk'])).trim(),
          ) <
          33 ||
      (await shell(<String>['dumpsys', 'package', appPackage]))
          .contains('android.permission.POST_NOTIFICATIONS: granted=true');

  /// Whether the example's notification shows that the export has written a frame.
  Future<bool> progressIsShown() async =>
      (shownProgressIn(
            await shell(<String>['dumpsys', 'notification', '--noredact']),
          ) ??
          0) >
      0;

  /// The names of the export's files the app has written, read as the app, whose folder no other may
  /// read.
  Future<List<String>> exportFiles() async => const LineSplitter()
      .convert(
        await shell(<String>['run-as', appPackage, 'ls', 'files/$outputPath']),
      )
      .where((String name) => name.startsWith(outputBase))
      .toList();

  /// Whether the example holds its wake lock: the power service lists a lock that is held with its
  /// kind and tag, and every lock it ever saw by the tag alone, in its history.
  Future<bool> wakeLockIsHeld() async =>
      RegExp("PARTIAL_WAKE_LOCK\\s+'$wakeLockTag'")
          .hasMatch(await shell(<String>['dumpsys', 'power']));
}

/// The centre of [node]'s bounds, as the point to tap, or `null` when it has none.
(int, int)? centreOf(XmlElement node) {
  final RegExpMatch? bounds = RegExp(r'\[(\d+),(\d+)\]\[(\d+),(\d+)\]')
      .firstMatch(node.getAttribute('bounds') ?? '');
  if (bounds == null) {
    return null;
  }
  int at(int group) => int.parse(bounds.group(group)!);
  return ((at(1) + at(3)) ~/ 2, (at(2) + at(4)) ~/ 2);
}

/// The nodes of [screen], which `uiautomator` wrote.
Iterable<XmlElement> nodesOf(String screen) => screen.isEmpty
    ? const <XmlElement>[]
    : XmlDocument.parse(screen).findAllElements('node');

/// How far the bar of the example's notification is, in [dump], which `dumpsys notification` wrote of
/// every notification on the device, or `null` when there is none of the example's or it has no bar.
int? shownProgressIn(String dump) {
  final Iterable<String> ours = dump
      .split('NotificationRecord(')
      .where((String record) => record.contains('pkg=$appPackage '));
  final RegExpMatch? shown = RegExp(r'android\.progress=Integer \((\d+)\)')
      .firstMatch(ours.join());
  return shown == null ? null : int.parse(shown.group(1)!);
}

/// Where the button that allows the example to show notifications is on [screen], when Android asks
/// that there: the question names the app it is asked for, and another app's is the user's to answer.
(int, int)? allowButtonOn(String screen) {
  XmlElement? called(String name) => nodesOf(screen)
      .where(
        (XmlElement node) =>
            node.getAttribute('resource-id') ==
            'com.android.permissioncontroller:id/$name',
      )
      .firstOrNull;
  final String question =
      called('permission_message')?.getAttribute('text') ?? '';
  final XmlElement? allow = called('permission_allow_button');
  return allow != null && question.contains(appLabel) ? centreOf(allow) : null;
}

/// Where the title of the example's notification is on [screen].
(int, int)? titleOn(String screen) =>
    nodesOf(screen).where(_isTitle).map(centreOf).firstOrNull;

bool _isTitle(XmlElement node) =>
    node.getAttribute('text') == notificationTitle;

/// Where a button of the example's notification is on [screen]: the one [wanted] picks of the row
/// whose title is the notification's, since another app's notification may have one as it.
(int, int)? _inRow(String screen, bool Function(XmlElement node) wanted) {
  for (final XmlElement title in nodesOf(screen).where(_isTitle)) {
    final XmlElement? row = title.ancestorElements
        .where(
          (XmlElement ancestor) =>
              ancestor.getAttribute('resource-id') ==
              'com.android.systemui:id/expandableNotificationRow',
        )
        .firstOrNull;
    final XmlElement? found = row
        ?.findAllElements('node')
        .where(wanted)
        .firstOrNull;
    if (found != null) {
      return centreOf(found);
    }
  }
  return null;
}

/// Where the Cancel of the example's notification is on [screen]: the action of a notification that
/// is expanded, which carries the word as its text.
(int, int)? cancelButtonOn(String screen) => _inRow(
  screen,
  (XmlElement node) =>
      node.getAttribute('text') == cancelText &&
      node.getAttribute('resource-id') == 'android:id/action0',
);

/// Where the button that expands the example's notification is on [screen], which is collapsed until
/// it is asked to open.
(int, int)? expandButtonOn(String screen) => _inRow(
  screen,
  (XmlElement node) =>
      node.getAttribute('resource-id') == 'android:id/expand_button' &&
      node.getAttribute('content-desc') == 'Expand',
);

/// Proves [proof]: the flavor of the app it is, or the two a killed export is.
Future<bool> _prove(Device device, String proof) async {
  if (proof == killedProof) {
    return await _run(device, killFlavor) && await _run(device, recoverFlavor);
  }
  return _run(device, proof);
}

/// Waits until [holds] answers `true`, within [within].
Future<bool> _eventually(
  Future<bool> Function() holds, {
  Duration within = const Duration(seconds: 20),
}) async {
  final Stopwatch waited = Stopwatch()..start();
  while (waited.elapsed < within) {
    if (await holds()) {
      return true;
    }
    await Future<void>.delayed(const Duration(milliseconds: 500));
  }
  return false;
}

/// How long the app of a killed export is given to be gone once it has said it ends its process.
const Duration _killLimit = Duration(seconds: 20);

/// The app of one run, as the driver hears it.
final class _App {
  final List<String> _lines = <String>[];
  final StreamController<String> _heard = StreamController<String>.broadcast(
    sync: true,
  );
  final Completer<void> _gone = Completer<void>();

  /// Hears [log], which is printed when it is a line of the proof.
  void hear(String log) {
    if (log.contains(proofWord)) {
      final String line = log.substring(log.indexOf(proofWord));
      print(line);
      _lines.add(line);
      _heard.add(line);
    }
  }

  /// The app's line that holds [words], said before or yet to be, [within] a time. Throws when the app
  /// says it failed, when the time has passed, and when the run is over without it.
  Future<String> says(String words, {Duration within = runLimit}) async {
    bool wanted(String line) =>
        line.contains(words) || line.contains(proofFailed);
    final String line =
        _lines.where(wanted).firstOrNull ??
        await _heard.stream
            .firstWhere(
              wanted,
              orElse: () => throw StateError('the app never said $words'),
            )
            .timeout(
              within,
              onTimeout: () =>
                  throw StateError('the app did not say $words in $within'),
            );
    return line.contains(proofFailed)
        ? throw StateError('the app said it failed')
        : line;
  }

  /// Completes when Flutter says the app stopped.
  Future<void> get gone => _gone.future;

  /// The app stopped.
  void stopped() {
    if (!_gone.isCompleted) {
      _gone.complete();
    }
  }

  /// The run is over, and nothing more is heard.
  void over() => unawaited(_heard.close());
}

/// One run of the app of [flavor] on [device], and whether it held.
Future<bool> _run(Device device, String flavor) async {
  // A run that failed may have left Android's question on the screen, which the app would wait behind.
  final (int, int)? left = allowButtonOn(await device.screen());
  if (left != null) {
    await device.tap(left);
  }
  final _App app = _App();
  Future<void>? driving;
  final bool held = await proveOnDevice(
    device: device.serial,
    target: 'tool/background_export.dart',
    defines: <String, String>{flavorDefine: flavor},
    label: flavor,
    failedLine: proofFailed,
    limit: runLimit,
    onLog: (String log, MachineRun run) {
      driving ??= _drive(device, flavor, app, run).then(
        run.end,
        onError: (Object failure) {
          print('$proofFailed $flavor: $failure');
          run.end(false);
        },
      );
      app.hear(log);
    },
    onAppStop: (MachineRun run, Object? reason) {
      app.stopped();
      // The app of these two goes away by itself, and the driver weighs what it leaves.
      if (flavor != killFlavor && flavor != closedFlavor) {
        print('$proofFailed the app stopped: $reason');
        run.end(false);
      }
    },
  );
  app.over();
  // Whatever the driver was at is let end, so nothing of it reaches the device during the next run.
  await driving;
  return held;
}

/// Drives the run of [flavor], whose [app] says how far it is, and answers whether it held.
Future<bool> _drive(
  Device device,
  String flavor,
  _App app,
  MachineRun run,
) async {
  if (flavor == recoverFlavor) {
    return (await app.says(proofDone)).contains(proofHeld(flavor));
  }
  if (flavor == finishFlavor) {
    await app.says(endedEarly);
    await _allowNotifications(device);
    if (!await _letGo(device, within: beforeExport ~/ 2)) {
      return false;
    }
    await app.says(serviceUp);
    // Both before the export starts: its first report takes the lock again.
    if (!await _kept(device, 'before the export', within: beforeExport ~/ 4)) {
      return false;
    }
  }
  await app.says(underWay);
  await _allowNotifications(device);
  await device.shell(<String>['input', 'keyevent', 'KEYCODE_HOME']);
  if (!await _kept(device, 'with the app away')) {
    return false;
  }
  final bool shown = await _eventually(device.progressIsShown);
  print('$proofWord the notification shows the progress: $shown');
  if (!shown) {
    return false;
  }
  switch (flavor) {
    case cancelFlavor:
      await _tapCancel(device);
      // An export nobody cancelled goes on for minutes more.
      await app.says(proofDone, within: const Duration(minutes: 1));
    case restartFlavor:
      run.restart();
      await app.says(restarted, within: const Duration(minutes: 2));
      return _letGo(device);
    case closedFlavor:
      return await _letGo(device, within: beforeGoing * 2) &&
          await _noFiles(device);
    case killFlavor:
      await app.says(ending, within: beforeGoing * 2);
      await app.gone.timeout(
        _killLimit,
        onTimeout: () => throw StateError(
          'the app still runs $_killLimit after it said it ends its process',
        ),
      );
      // Android may start a service again whose process has ended, and this one has no export then: it
      // is given the time it would take.
      await Future<void>.delayed(const Duration(seconds: 5));
      return _letGo(device);
  }
  // The app says how its export ended, and the service and the lock are read before it is stopped,
  // which would let go of both whatever the app does.
  final bool ended = (await app.says(proofDone)).contains(proofHeld(flavor));
  return await _letGo(device) && ended;
}

/// Answers Android's question whether the app may show notifications with Allow. The app asks it the
/// moment its export starts, on an install that has not been answered, and it stays on the screen,
/// ahead of the app and of whatever starts the app next, until it is.
Future<void> _allowNotifications(Device device) async {
  final bool allowed = await _eventually(() async {
    if (await device.mayNotify()) {
      return true;
    }
    final (int, int)? allow = allowButtonOn(await device.screen());
    if (allow != null) {
      print('$proofWord allowing notifications at ${allow.$1},${allow.$2}');
      await device.tap(allow);
    }
    return false;
  }, within: const Duration(seconds: 60));
  if (!allowed) {
    throw StateError('the app may not show notifications');
  }
}

/// Answers whether the service is in the foreground and the wake lock held, at the moment [when] names,
/// each [within] a time.
Future<bool> _kept(
  Device device,
  String when, {
  Duration within = const Duration(seconds: 20),
}) async {
  final bool service = await _eventually(
    device.serviceIsForeground,
    within: within,
  );
  final bool lock = await _eventually(device.wakeLockIsHeld, within: within);
  print(
    '$proofWord $when the foreground service runs: $service, the wake lock is held: $lock',
  );
  return service && lock;
}

/// Answers whether the service and the wake lock are let go of, [within] a time.
Future<bool> _letGo(
  Device device, {
  Duration within = const Duration(seconds: 20),
}) async {
  final bool let = await _eventually(
    () async =>
        !await device.serviceIsForeground() && !await device.wakeLockIsHeld(),
    within: within,
  );
  print(
    '$proofWord after the end the service is gone and the wake lock let go: $let',
  );
  return let;
}

/// Answers whether the export's folder comes to hold none of its files.
Future<bool> _noFiles(Device device) async {
  final bool none = await _eventually(
    () async => (await device.exportFiles()).isEmpty,
  );
  print('$proofWord after the end the export left no file: $none');
  return none;
}

/// Opens the notification shade, taps Cancel in the example's notification, and closes the shade, which
/// an app that is started next would wait behind.
Future<void> _tapCancel(Device device) async {
  (int, int)? cancel;
  try {
    await _eventually(() async {
      final String screen = await device.screen();
      cancel = cancelButtonOn(screen);
      if (cancel != null) {
        return true;
      }
      // A notification shows its actions only once it is expanded.
      final (int, int)? expand = expandButtonOn(screen);
      if (expand != null) {
        await device.tap(expand);
      } else if (titleOn(screen) == null) {
        await device.shell(<String>[
          'cmd',
          'statusbar',
          'expand-notifications',
        ]);
      }
      return false;
    }, within: const Duration(seconds: 60));
    final (int, int) found =
        cancel ?? (throw StateError('the notification showed no Cancel'));
    print('$proofWord tapping Cancel at ${found.$1},${found.$2}');
    await device.tap(found);
  } finally {
    await device.shell(<String>['cmd', 'statusbar', 'collapse']);
  }
}
