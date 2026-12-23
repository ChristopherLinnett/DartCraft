import 'package:dart_craft/dart_craft.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';

/// One report as the native side hands it over — its kind word, the core's sentence and its
/// details — with the type it must become and the parts that type must carry.
final class ReportRow {
  const ReportRow(this.kind, this.message, this.details, this.type, this.parts);

  final String kind;
  final String message;
  final Object? details;
  final Type type;
  final String parts;
}

/// What the core answers a preview call that asked not to wait behind a running export with, in its own
/// words, which are both its sentence and its detail.
const String _busyExporting =
    'the engine is running `export`, and this call asked not to wait behind it';

/// One report of each kind, each sentence in the shape the core's own gives that kind.
const List<ReportRow> rows = <ReportRow>[
  ReportRow(
    'invalidParams',
    'a.command: no parameter is called widht',
    <String, Object?>{'detail': 'a.command: no parameter is called widht'},
    InvalidParamsException,
    'invalidParams | a.command: no parameter is called widht',
  ),
  ReportRow(
    'commandFailed',
    'a.command: no such thing "Bloom" (step 3)',
    <String, Object?>{
      'detail': 'no such thing "Bloom"',
      'command': 'a.command',
      'step': 3,
    },
    CommandFailedException,
    'commandFailed | a.command | no such thing "Bloom" | 3',
  ),
  ReportRow(
    'commandFailed',
    'a.command: no such thing "Bloom"',
    <String, Object?>{
      'detail': 'no such thing "Bloom"',
      'command': 'a.command',
    },
    CommandFailedException,
    'commandFailed | a.command | no such thing "Bloom" | null',
  ),
  ReportRow(
    'commandFailed',
    'another.command: no such property (step 0)',
    <String, Object?>{
      'detail': 'no such property',
      'command': 'another.command',
      'step': 0,
    },
    CommandFailedException,
    'commandFailed | another.command | no such property | 0',
  ),
  // The largest step the parent's unsigned 32-bit count holds, which the codec writes as a
  // 64-bit integer where the smaller steps above are 32-bit.
  ReportRow(
    'commandFailed',
    'a.command: no such thing (step 4294967295)',
    <String, Object?>{
      'detail': 'no such thing',
      'command': 'a.command',
      'step': 4294967295,
    },
    CommandFailedException,
    'commandFailed | a.command | no such thing | 4294967295',
  ),
  ReportRow(
    'notFound',
    'no item "#9" in the open project',
    <String, Object?>{'detail': 'no item "#9" in the open project'},
    NotFoundException,
    'notFound | no item "#9" in the open project',
  ),
  ReportRow(
    'unsupported',
    'the helper the call needs is not available on this platform',
    <String, Object?>{
      'detail': 'the helper the call needs is not available on this platform',
    },
    UnsupportedException,
    'unsupported | the helper the call needs is not available on this platform',
  ),
  ReportRow('cancelled', 'cancelled', null, CancelledException, 'cancelled'),
  ReportRow(
    'io',
    'cannot write /home/app/output.txt: No space left on device (os error 28)',
    <String, Object?>{
      'detail':
          'cannot write /home/app/output.txt: No space left on device (os error 28)',
    },
    IoException,
    'io | cannot write /home/app/output.txt: No space left on device (os error 28)',
  ),
  ReportRow(
    'gpu',
    'no device was found',
    <String, Object?>{'detail': 'no device was found'},
    GpuException,
    'gpu | no device was found | null',
  ),
  ReportRow(
    'gpu',
    'no surface',
    <String, Object?>{'detail': 'no surface', 'reason': 'noSurface'},
    GpuException,
    'gpu | no surface | GpuRefusal(noSurface)',
  ),
  // A reason a later parent adds is handed on by its name.
  ReportRow(
    'gpu',
    'the surface sleeps',
    <String, Object?>{
      'detail': 'the surface sleeps',
      'reason': 'surfaceAsleep',
    },
    GpuException,
    'gpu | the surface sleeps | GpuRefusal(surfaceAsleep)',
  ),
  ReportRow(
    'internal',
    'the engine has shut down',
    <String, Object?>{'detail': 'the engine has shut down'},
    InternalErrorException,
    'internal | the engine has shut down',
  ),
  ReportRow(
    'busy',
    _busyExporting,
    <String, Object?>{'detail': _busyExporting},
    BusyException,
    'busy | $_busyExporting',
  ),
  ReportRow(
    'reply-too-large',
    'the reply is 21 bytes, over the 20 bytes the bridge carries',
    <String, Object?>{'size': 21, 'limit': 20},
    ReplyTooLargeException,
    'reply-too-large | 21 | 20',
  ),
];

/// The parts [failure] carries for an app to act on. The switch names every type and has no
/// default, so it compiles only while it is exhaustive, as an app's own switch over the sealed
/// type does.
String partsOf(CraftException failure) => switch (failure) {
  InvalidParamsException(:final String detail) => 'invalidParams | $detail',
  CommandFailedException(
    :final String command,
    :final String detail,
    :final int? step,
  ) =>
    'commandFailed | $command | $detail | $step',
  NotFoundException(:final String detail) => 'notFound | $detail',
  UnsupportedException(:final String detail) => 'unsupported | $detail',
  CancelledException() => 'cancelled',
  IoException(:final String detail) => 'io | $detail',
  GpuException(:final String detail, :final GpuRefusal? reason) =>
    'gpu | $detail | $reason',
  ReplyTooLargeException(:final int size, :final int limit) =>
    'reply-too-large | $size | $limit',
  InternalErrorException(:final String detail) => 'internal | $detail',
  BusyException(:final String detail) => 'busy | $detail',
};

/// [row]'s report as it comes out of a platform channel: its three parts written and read back
/// by the standard message codec, which Pigeon's own codec extends.
List<Object?> acrossTheChannel(ReportRow row) {
  const StandardMessageCodec codec = StandardMessageCodec();
  return codec.decodeMessage(
        codec.encodeMessage(<Object?>[row.kind, row.message, row.details]),
      )!
      as List<Object?>;
}

void main() {
  group('a refused reply whose report cannot be read', () {
    for (final (String name, Object? details) in <(String, Object?)>[
      ('no details', null),
      ('no size', <String, Object?>{'limit': 20}),
      ('no limit', <String, Object?>{'size': 21}),
      ('a size that is text', <String, Object?>{'size': '21', 'limit': 20}),
      ('a size at the limit', <String, Object?>{'size': 20, 'limit': 20}),
      ('a limit below zero', <String, Object?>{'size': 21, 'limit': -1}),
    ]) {
      test('is an internal failure naming the kind: $name', () {
        final CraftException failure = CraftException.fromReport(
          kind: 'reply-too-large',
          message: 'the words',
          details: details,
        );
        expect(failure, isA<InternalErrorException>());
        expect(
          failure.message,
          'the bridge reported a failure this version cannot read: a report '
          'of kind reply-too-large with no size over its limit',
        );
      });
    }
  });

  group('the bridge report becomes the exception of its kind', () {
    test('every kind the parent can refuse a call with', () {
      for (final ReportRow row in rows) {
        final CraftException failure = CraftException.fromReport(
          kind: row.kind,
          message: row.message,
          details: row.details,
        );
        expect(failure.runtimeType, row.type, reason: row.parts);
        expect(partsOf(failure), row.parts);
        expect(failure.message, row.message);
        expect(failure.toString(), row.message);
      }
    });

    test('every kind arrives whole through a platform channel', () {
      for (final ReportRow row in rows) {
        final List<Object?> parts = acrossTheChannel(row);
        if (row.details != null) {
          expect(parts[2], isNot(isA<Map<String, Object?>>()));
        }
        final CraftException failure = CraftException.fromReport(
          kind: parts[0]! as String,
          message: parts[1] as String?,
          details: parts[2],
        );
        expect(failure.runtimeType, row.type, reason: row.parts);
        expect(partsOf(failure), row.parts);
        expect(failure.toString(), row.message);
      }
    });

    test('the sentence is the core\'s as it came, never one made here', () {
      final CraftException failure = CraftException.fromReport(
        kind: 'commandFailed',
        message: 'the core says it this way',
        details: <String, Object?>{
          'detail': 'it blew up',
          'command': 'a.command',
          'step': 2,
        },
      );
      expect(failure.toString(), 'the core says it this way');
      expect(
        CraftException.fromReport(
          kind: 'cancelled',
          message: 'stopped',
        ).toString(),
        'stopped',
      );
    });

    test('a cancelled call needs no details, and ignores any', () {
      final CraftException failure = CraftException.fromReport(
        kind: 'cancelled',
        message: 'cancelled',
        details: 'whatever',
      );
      expect(failure, isA<CancelledException>());
      expect(failure.toString(), 'cancelled');
    });

    test('every kind reaches an app as a CraftException in its own words', () {
      for (final CraftException failure in <CraftException>[
        const InvalidParamsException('a detail', message: 'its words'),
        const CommandFailedException(
          'a.command',
          'a detail',
          message: 'its words',
        ),
        const NotFoundException('a detail', message: 'its words'),
        const UnsupportedException('a detail', message: 'its words'),
        const CancelledException(message: 'its words'),
        const IoException('a detail', message: 'its words'),
        const GpuException('a detail', message: 'its words'),
        const InternalErrorException('a detail', message: 'its words'),
        const BusyException('a detail', message: 'its words'),
        const ReplyTooLargeException(size: 21, limit: 20, message: 'its words'),
      ]) {
        expect(
          () => throw failure,
          throwsA(isA<CraftException>()),
          reason: partsOf(failure),
        );
        expect(failure.toString(), 'its words');
      }
    });

    test('an app catches one kind alone', () {
      String caught = 'nothing caught';
      try {
        throw CraftException.fromReport(
          kind: 'commandFailed',
          message: 'a.command: no such thing "Bloom" (step 3)',
          details: <String, Object?>{
            'detail': 'no such thing "Bloom"',
            'command': 'a.command',
            'step': 3,
          },
        );
      } on CommandFailedException catch (failed) {
        caught = '${failed.command} ${failed.step}';
      }
      expect(caught, 'a.command 3');
    });
  });

  group('a kind this version does not know', () {
    test('becomes the internal kind, keeping the kind word and the message', () {
      final CraftException failure = CraftException.fromReport(
        kind: 'memoryRefused',
        message: 'the render needs more memory than this device has',
        details: <String, Object?>{'detail': 'a shape this version never saw'},
      );
      expect(failure, isA<InternalErrorException>());
      expect(
        failure.toString(),
        'memoryRefused: the render needs more memory than this device has',
      );
      expect(
        partsOf(failure),
        'internal | memoryRefused: the render needs more memory than this device has',
      );
    });

    test('a native failure reported by its type name keeps both', () {
      final CraftException failure = CraftException.fromReport(
        kind: 'IllegalStateException',
        message: 'java.lang.IllegalStateException: no engine',
        details: 'Cause: null, Stacktrace: at a.place(Place.kt:1)',
      );
      expect(failure, isA<InternalErrorException>());
      expect(
        failure.toString(),
        'IllegalStateException: java.lang.IllegalStateException: no engine',
      );
    });
  });

  group('a malformed report is a typed error too', () {
    const String cannotRead =
        'the bridge reported a failure this version cannot read:';

    void expectMalformed(
      String kind,
      String? message,
      Object? details,
      String reason,
    ) {
      final CraftException failure = CraftException.fromReport(
        kind: kind,
        message: message,
        details: details,
      );
      expect(
        failure,
        isA<InternalErrorException>().having(
          (InternalErrorException broken) => broken.detail,
          'detail',
          '$cannotRead $reason',
        ),
      );
      expect(failure.toString(), '$cannotRead $reason');
    }

    test('a report with no message, whatever its kind', () {
      expectMalformed('notFound', null, <String, Object?>{
        'detail': 'no item',
      }, 'a report of kind notFound with no message');
      expectMalformed(
        'cancelled',
        null,
        null,
        'a report of kind cancelled with no message',
      );
      expectMalformed(
        'memoryRefused',
        null,
        null,
        'a report of kind memoryRefused with no message',
      );
    });

    test('a kind that needs a detail and has no detail text', () {
      for (final Object? details in <Object?>[
        null,
        'a whole sentence',
        <Object?>['detail', 'no item'],
        <String, Object?>{},
        <String, Object?>{'detail': 7},
      ]) {
        expectMalformed(
          'io',
          'a sentence',
          details,
          'a report of kind io with no detail text',
        );
      }
      expectMalformed('commandFailed', 'a sentence', <String, Object?>{
        'command': 'a.command',
      }, 'a report of kind commandFailed with no detail text');
    });

    test('a failed command that names no command', () {
      expectMalformed('commandFailed', 'a sentence', <String, Object?>{
        'detail': 'it blew up',
      }, 'a report of kind commandFailed with no command text');
      expectMalformed('commandFailed', 'a sentence', <String, Object?>{
        'detail': 'it blew up',
        'command': 9,
      }, 'a report of kind commandFailed with no command text');
    });

    test('a reason that is no text', () {
      expectMalformed('gpu', 'a sentence', <String, Object?>{
        'detail': 'no surface',
        'reason': 3,
      }, 'a report of kind gpu whose reason is no text');
    });

    test('a step that is no count', () {
      for (final Object step in <Object>[1.5, -1, '3']) {
        expectMalformed('commandFailed', 'a sentence', <String, Object?>{
          'detail': 'it blew up',
          'command': 'another.command',
          'step': step,
        }, 'a report of kind commandFailed whose step is no count');
      }
    });
  });
}
