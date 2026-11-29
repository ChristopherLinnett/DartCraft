import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:xml/xml.dart';

import '../../tool/run_background_export.dart'
    show appLabel, cancelText, notificationTitle;

XmlDocument read(String path) =>
    XmlDocument.parse(File(path).readAsStringSync());

void main() {
  const String main = 'android/app/src/main';

  test('the manifest declares the permissions of both service types and of the '
      'wake lock and the notification, and the service with both types', () {
    final XmlElement manifest = read('$main/AndroidManifest.xml').rootElement;
    final Set<String> permissions = <String>{
      for (final XmlElement use in manifest.findElements('uses-permission'))
        use.getAttribute('android:name')!,
    };
    expect(permissions, <String>{
      'android.permission.FOREGROUND_SERVICE',
      'android.permission.FOREGROUND_SERVICE_DATA_SYNC',
      'android.permission.FOREGROUND_SERVICE_MEDIA_PROCESSING',
      'android.permission.WAKE_LOCK',
      'android.permission.POST_NOTIFICATIONS',
    });
    expect(
      manifest.findElements('application').single.getAttribute('android:label'),
      appLabel,
    );
    final XmlElement service = manifest.findAllElements('service').single;
    expect(service.getAttribute('android:name'), '.ExportService');
    expect(service.getAttribute('android:exported'), 'false');
    expect(
      service.getAttribute('android:foregroundServiceType'),
      'mediaProcessing|dataSync',
    );
  });

  test('the notification says what the proof of a cancel looks for', () {
    final Map<String, String> strings = <String, String>{
      for (final XmlElement string in read(
        '$main/res/values/export_strings.xml',
      ).findAllElements('string'))
        string.getAttribute('name')!: string.innerText,
    };
    expect(strings['exporting_title'], notificationTitle);
    expect(strings['cancel_export'], cancelText);
  });
}
