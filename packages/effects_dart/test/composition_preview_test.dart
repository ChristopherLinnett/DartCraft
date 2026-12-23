// The typed preview of a composition: the source it is made from, what a play of it asks, the exact frame
// every time it sends lands on, and the refusal of a transport that cannot be previewed. What the texture
// holds is the integration test's, on a device.

import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';
import 'dart:ui' show Size;

import 'package:analyzer/dart/analysis/utilities.dart';
import 'package:analyzer/dart/ast/ast.dart';
import 'package:analyzer/dart/ast/visitor.dart';
import 'package:effects_dart/effects_dart.dart';
import 'package:effects_dart/src/composition_preview.dart'
    show compositionPlay, refusePlay;
import 'package:flutter_test/flutter_test.dart';
import 'package:path/path.dart' as p;

import 'support/document_harness.dart';
import 'support/recording_transport.dart';
import 'support/workbench.dart';

/// A composition of [frameRate] frames a second and [duration] seconds.
CompositionState compositionOf(double frameRate, double duration) =>
    CompositionState(
      width: 1920,
      height: 1080,
      frameRate: frameRate,
      duration: duration,
      background: const RgbColor(0, 0, 0),
      resolution: 'full',
    );

Object? sourceOf(PreviewSource source) =>
    jsonDecode(utf8.decode(source.params));

/// The engine's ticks in [seconds], as the engine rounds a time to its own, in exact integers: the
/// double is its own mantissa and power of two, and nothing here is a floating-point product.
BigInt ticksOf(double seconds) {
  final ByteData bits = ByteData(8)..setFloat64(0, seconds);
  final int raw = bits.getUint64(0);
  final int exponentBits = (raw >> 52) & 0x7ff;
  final BigInt mantissa =
      BigInt.from(raw & 0xfffffffffffff) |
      (exponentBits == 0 ? BigInt.zero : BigInt.one << 52);
  final int exponent = (exponentBits == 0 ? 1 : exponentBits) - 1075;
  final BigInt scaled = mantissa * BigInt.from(EngineTicks.perSecond);
  if (exponent >= 0) {
    return scaled << exponent;
  }
  // Round half up.
  return (scaled + (BigInt.one << (-exponent - 1))) >> -exponent;
}

/// The frame of a composition of `numerator / denominator` frames a second that a time of [seconds] lands on: the
/// whole frames before the engine's tick, by integers alone.
BigInt frameLandedOn(double seconds, int numerator, int denominator) =>
    ticksOf(seconds) *
    BigInt.from(numerator) ~/
    (BigInt.from(EngineTicks.perSecond) * BigInt.from(denominator));

void main() {
  group('the source of a preview of a composition', () {
    test('names the composition by the reference the engine reads', () {
      expect(sourceOf(compositionSource(const ItemReference.number(3))), {
        'comp': 3,
      });
      expect(sourceOf(compositionSource(const ItemReference.name('Main'))), {
        'comp': 'Main',
      });
      expect(sourceOf(compositionSource(ItemReference.place(2))), {
        'comp': '#2',
      });
    });

    test('names no composition for the active one, and nothing else', () {
      expect(sourceOf(compositionSource()), <String, Object?>{});
    });

    test('is the same bytes for the same composition, whatever the time', () {
      expect(
        compositionSource(const ItemReference.number(3)).params,
        compositionSource(const ItemReference.number(3)).params,
      );
    });
  });

  group('a play of a composition asks', () {
    test('its frame rate for the frames a second', () {
      for (final double rate in <double>[23.976, 24, 29.97, 30, 60]) {
        expect(
          compositionPlay(
            compositionOf(rate, 5),
            until: null,
            rate: 1,
            loop: false,
          ).framesPerSecond,
          rate,
        );
      }
    });

    test('its duration for the end of a loop that names none, forwards at '
        'any speed', () {
      for (final double speed in <double>[1, 2, 0.5]) {
        expect(
          compositionPlay(
            compositionOf(30, 5),
            until: null,
            rate: speed,
            loop: true,
          ).until,
          5,
        );
      }
    });

    test('0 for the end of a loop that names none and plays backwards', () {
      expect(
        compositionPlay(
          compositionOf(30, 5),
          until: null,
          rate: -1,
          loop: true,
        ).until,
        0,
      );
    });

    test('the end it is given for a loop that names one, and for a play '
        'that is no loop', () {
      expect(
        compositionPlay(
          compositionOf(30, 5),
          until: 2.5,
          rate: 1,
          loop: true,
        ).until,
        2.5,
      );
      expect(
        compositionPlay(
          compositionOf(30, 5),
          until: 2.5,
          rate: 1,
          loop: false,
        ).until,
        2.5,
      );
      expect(
        compositionPlay(
          compositionOf(30, 5),
          until: null,
          rate: 1,
          loop: false,
        ).until,
        isNull,
      );
      // A play that is no loop fills nothing backwards either: it stands at 0.
      expect(
        compositionPlay(
          compositionOf(30, 5),
          until: null,
          rate: -1,
          loop: false,
        ).until,
        isNull,
      );
    });

    test('and is refused, before anything is asked of a preview, for what '
        'its own numbers refuse', () {
      for (final double from in <double>[0, -1]) {
        expect(
          () => refusePlay(from: from, rate: -1, until: null, loop: true),
          throwsA(
            isA<InvalidParamsException>().having(
              (InvalidParamsException e) => e.message,
              'message',
              'from is $from: a backwards loop that names no until wraps '
                  'at 0, which a start at or below 0 leaves nothing to wrap '
                  'back from',
            ),
          ),
        );
      }
      // A backwards loop that names its end, or begins after 0, is asked; a
      // forwards loop never fills 0, so these stand.
      refusePlay(from: 0, rate: -1, until: 3, loop: true);
      refusePlay(from: 3, rate: -1, until: null, loop: true);
      refusePlay(from: 0, rate: 1, until: null, loop: true);
      // The times and the rate are the core's refusal, in its words.
      expect(
        () => refusePlay(from: double.nan, rate: 1, until: null, loop: false),
        throwsA(
          isA<InvalidParamsException>().having(
            (InvalidParamsException e) => e.message,
            'message',
            'from is NaN: it must be a finite number',
          ),
        ),
      );
    });
  });

  group('the time sent for every frame lands on that frame', () {
    /// The number of a frame's first microsecond, as a whole number of them, and one more: a moment into the frame
    /// that no rounding of a clock reading can move out of it.
    int intoFrame(int n, int numerator, int denominator) =>
        (BigInt.from(n) *
                BigInt.from(1000000 * denominator) ~/
                BigInt.from(numerator))
            .toInt() +
        1;

    // The frame rates a composition has, as the engine answers them, and the whole numbers that say each exactly: the
    // engine's 23.976 and 29.97 are 24000 / 1001 and 30000 / 1001, whose frames start on a whole tick.
    final List<(double, int, int)> rates = <(double, int, int)>[
      (24000 / 1001, 24000, 1001),
      (24, 24, 1),
      (30000 / 1001, 30000, 1001),
      (30, 30, 1),
      (60, 60, 1),
    ];

    for (final (double rate, int numerator, int denominator) in rates) {
      test(
        'at $numerator / $denominator frames a second, for an hour of frames',
        () {
          final PreviewPlayback playback = PreviewPlayback(
            source: compositionSource(),
            startMicros: 0,
            from: 0,
            framesPerSecond: rate,
          );
          final int frames = 3600 * numerator ~/ denominator;
          for (int n = 0; n < frames; n++) {
            expect(
              frameLandedOn(
                playback.timeAt(intoFrame(n, numerator, denominator)),
                numerator,
                denominator,
              ),
              BigInt.from(n),
              reason: 'frame $n at $rate frames a second',
            );
          }
        },
      );

      test('at $numerator / $denominator frames a second, for a play that '
          'starts at each of an hour of frames', () {
        final int frames = 3600 * numerator ~/ denominator;
        for (int n = 0; n < frames; n++) {
          final PreviewPlayback playback = PreviewPlayback(
            source: compositionSource(),
            startMicros: 0,
            from: n / rate,
            framesPerSecond: rate,
          );
          expect(
            frameLandedOn(playback.timeAt(0), numerator, denominator),
            BigInt.from(n),
            reason: 'frame $n at $rate frames a second',
          );
        }
      });

      test('at $numerator / $denominator frames a second, at twice and at half '
          'the speed, over a loop and to an end it stays at', () {
        // A loop of 100 frames from frame 7, whose frames are 7 to 106, watched for five times round.
        const int first = 7;
        const int span = 100;
        for (final (double speed, int over, int under) in <(double, int, int)>[
          (2, 2, 1),
          (0.5, 1, 2),
        ]) {
          PreviewPlayback playing({required bool loop}) => PreviewPlayback(
            source: compositionSource(),
            startMicros: 0,
            from: first / rate,
            until: (first + span) / rate,
            framesPerSecond: rate,
            rate: speed,
            loop: loop,
          );
          for (int n = 0; n < 5 * span; n++) {
            // The n-th frame of the play, whose frames last `under / over` of the composition's.
            final int moment = intoFrame(
              n,
              numerator * over,
              denominator * under,
            );
            expect(
              frameLandedOn(
                playing(loop: true).timeAt(moment),
                numerator,
                denominator,
              ),
              BigInt.from(first + n % span),
              reason: 'frame $n of the loop at $rate x $speed',
            );
            expect(
              frameLandedOn(
                playing(loop: false).timeAt(moment),
                numerator,
                denominator,
              ),
              BigInt.from(first + (n < span ? n : span)),
              reason: 'frame $n of the play at $rate x $speed',
            );
          }
        }
      });
    }

    test('and the check reads a time that is a microsecond early as the frame '
        'before, so it fails where a frame is missed', () {
      // Frame 1 at 23.976023976...: its start is a fraction of a microsecond after 41708 microseconds.
      const double early = 41708 / 1000000;
      expect(frameLandedOn(early, 24000, 1001), BigInt.zero);
      expect(frameLandedOn(1001 / 24000, 24000, 1001), BigInt.one);
    });
  });

  group('a preview', () {
    test('is refused by name for an engine whose transport carries requests '
        'only', () async {
      final EffectsEngine engine = EffectsEngine(RecordingTransport());
      await expectLater(
        engine.startPreview(pixelSize: const Size(10, 10)),
        throwsA(
          isA<UnsupportedException>().having(
            (UnsupportedException refused) => refused.message,
            'message',
            'the transport of this engine carries requests only and cannot be previewed',
          ),
        ),
      );
    });

    test(
      'is refused by name for a document over such a transport, and leaves the '
      'document unread',
      () async {
        final RecordingTransport transport = RecordingTransport();
        final EffectsDocument document = EffectsDocument(transport);
        await expectLater(
          document.engine.startPreview(pixelSize: const Size(10, 10)),
          throwsA(
            isA<UnsupportedException>().having(
              (UnsupportedException refused) => refused.message,
              'message',
              'the transport of this engine carries requests only and cannot be previewed',
            ),
          ),
        );
        await settle();
        expect(transport.order, isEmpty);
      },
    );

    test('is asked of a transport that can be previewed, by an engine and by a '
        'document of it, with the size the app asked, and leaves the document '
        'unread', () async {
      final PreviewableTransport transport = PreviewableTransport();
      final EffectsDocument document = EffectsDocument(transport);
      for (final EffectsEngine engine in <EffectsEngine>[
        EffectsEngine(transport),
        document.engine,
      ]) {
        await expectLater(
          engine.startPreview(pixelSize: const Size(12, 34)),
          throwsA(same(PreviewableTransport.refusal)),
        );
      }
      await settle();
      expect(transport.asked, const <Size>[Size(12, 34), Size(12, 34)]);
      expect(transport.order, isEmpty);
    });

    test('has every composition time as a double and no Duration, and a source '
        'the core\'s one writer wrote', () {
      final String source = File(
        p.join(repositoryRoot.path, 'lib/src/composition_preview.dart'),
      ).readAsStringSync();
      final _Names written = _Names();
      parseString(content: source).unit.accept(written);
      expect(written.types, isNot(contains('Duration')));
      expect(written.types, contains('double'));
      expect(written.calls, contains('encodeJson'));
      expect(
        written.calls,
        isNot(anyElement(anyOf('jsonEncode', 'JsonEncoder', 'encode'))),
      );
    });
  });
}

/// A transport whose engine can be previewed, which keeps the sizes it was asked and answers none: what a preview draws
/// into is the native side's.
final class PreviewableTransport extends RecordingTransport
    implements PreviewingTransport {
  /// What every preview is refused with.
  static const GpuException refusal = GpuException('d', message: 'm');

  /// The size of each preview that was asked for, in order.
  final List<Size> asked = <Size>[];

  @override
  Future<PreviewController> startPreview({required Size pixelSize}) async {
    asked.add(pixelSize);
    throw refusal;
  }
}

/// The names of the types a source writes, and of what it calls.
final class _Names extends RecursiveAstVisitor<void> {
  final Set<String> types = <String>{};
  final Set<String> calls = <String>{};

  @override
  void visitNamedType(NamedType node) {
    types.add(node.name.lexeme);
    super.visitNamedType(node);
  }

  @override
  void visitMethodInvocation(MethodInvocation node) {
    calls.add(node.methodName.name);
    super.visitMethodInvocation(node);
  }
}
