import 'dart:io';

import 'package:dart_craft/dart_craft.dart';
import 'package:flutter_test/flutter_test.dart';

import 'support/declared_number.dart';

const _kotlin =
    'android/src/main/kotlin/io/github/christopherlinnett/dartcraft/'
    'PreviewLimit.kt';
const _swift = 'ios/dart_craft/Sources/dart_craft/PreviewLimit.swift';

void main() {
  group('the largest preview is one number on each side', () {
    test('Kotlin and Swift hold the side Dart does', () {
      expect(
        declaredNumber(
          File(_kotlin).readAsStringSync(),
          'const val MAX_PREVIEW_SIDE',
        ),
        maxPreviewSide,
      );
      expect(
        declaredNumber(File(_swift).readAsStringSync(), 'let maxPreviewSide'),
        maxPreviewSide,
      );
    });

    test('Kotlin and Swift hold the pixels Dart does', () {
      expect(
        declaredNumber(
          File(_kotlin).readAsStringSync(),
          'const val MAX_PREVIEW_PIXELS',
        ),
        maxPreviewPixels,
      );
      expect(
        declaredNumber(File(_swift).readAsStringSync(), 'let maxPreviewPixels'),
        maxPreviewPixels,
      );
    });

    test('the limit takes the largest frame the native boundary carries, and '
        'no side an engine has more than', () {
      // 2147483631 bytes cross of a frame, four to a pixel: 2^29 is the least
      // power of two over what a frame holds.
      expect(maxPreviewPixels, 1 << 29);
      expect((2147483631 / 4).floor(), lessThan(maxPreviewPixels));
      expect((2147483631 / 4).floor() * 2, greaterThan(maxPreviewPixels));
      expect(maxPreviewSide, 30000);
      // A frame of 23170 by 23170 and one of the largest side by the most it
      // can be are taken; the same sides together are more than a frame holds.
      expect(23170 * 23170, lessThanOrEqualTo(maxPreviewPixels));
      expect(maxPreviewSide * 17895, lessThanOrEqualTo(maxPreviewPixels));
      expect(maxPreviewSide * 17896, greaterThan(maxPreviewPixels));
      expect(maxPreviewSide * maxPreviewSide, greaterThan(maxPreviewPixels));
    });
  });
}
