import 'dart:io';

import 'package:flutter_test/flutter_test.dart';

import '../../tool/run_background_export.dart';

String shade(String name) =>
    File('test/tool/fixtures/$name.xml').readAsStringSync();

void main() {
  // Both files are what `uiautomator` wrote of an emulator's notification shade while the
  // example's export notification was in it, beside two notifications of the system's.
  final String collapsed = shade('notification_shade_collapsed');
  final String expanded = shade('notification_shade_expanded');

  test('Cancel is found only on a notification that is expanded, at the '
      'centre of its action', () {
    expect(cancelButtonOn(collapsed), isNull);
    expect(cancelButtonOn(expanded), isNotNull);
    expect(cancelButtonOn(''), isNull);
  });

  test('Cancel and the button that expands are those of the example\'s own '
      'notification, and not of another\'s that has the same', () {
    String ofAnother(String screen) =>
        screen.replaceAll('text="$notificationTitle"', 'text="Downloading"');
    expect(expandButtonOn(ofAnother(collapsed)), isNull);
    expect(cancelButtonOn(ofAnother(expanded)), isNull);
  });

  test('the button that expands the export notification is the one of its '
      'own row, and none is found once it is open', () {
    final (int, int)? button = expandButtonOn(collapsed);
    expect(button, isNotNull);
    // The system's two notifications each have a button of their own, above and below it.
    final (int, int)? title = titleOn(collapsed);
    expect(title, isNotNull);
    expect((button!.$2 - title!.$2).abs(), lessThan(100));
    expect(expandButtonOn(expanded), isNull);
    expect(expandButtonOn(''), isNull);
  });

  test('the question for the permission is answered only when it is asked for '
      'the example', () {
    final String question = shade('permission_question');
    expect(allowButtonOn(question), (540, 1304));
    expect(
      allowButtonOn(
        question.replaceAll('Allow $appLabel to', 'Allow Another to'),
      ),
      isNull,
    );
    for (final String screen in <String>[collapsed, expanded, '']) {
      expect(allowButtonOn(screen), isNull);
    }
  });

  test('the progress is the one the example\'s own notification shows', () {
    // As the device writes them, with another app's bar ahead of the example's.
    String record(String package, String extras) =>
        '    NotificationRecord(0x0adfe335: pkg=$package user=UserHandle{0} id=1\n'
        '$extras';
    const String another =
        '                android.progress=Integer (9)\n'
        '                android.progressMax=Integer (100)\n';
    const String ours =
        '                android.progressMax=Integer (18000)\n'
        '                android.progress=Integer (735)\n';
    expect(
      shownProgressIn(record('com.other', another) + record(appPackage, ours)),
      735,
    );
    expect(
      shownProgressIn(record(appPackage, '') + record('com.other', another)),
      isNull,
    );
    expect(shownProgressIn(record('$appPackage.two', another)), isNull);
    expect(shownProgressIn(''), isNull);
  });
}
