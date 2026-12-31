// The example's native export service as the tests stand in for it: what it asks of Dart, sent over the
// channel the way the platform sends it.

import 'package:effects_dart_example/editor/export/background_export.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';

/// What the notification's Cancel is to Dart, and on iOS the system's taking its task back: a call from
/// the service, naming the export it stands under when it names [token].
Future<void> serviceCalls(String method, {int? token}) =>
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .handlePlatformMessage(
          exportServiceChannel.name,
          exportServiceChannel.codec.encodeMethodCall(
            MethodCall(
              method,
              token == null ? null : <String, int>{'token': token},
            ),
          ),
          (ByteData? _) {},
        );
