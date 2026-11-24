import 'package:dart_craft/dart_craft.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  group('one progress report', () {
    test('names done, total, and the seconds left when the engine can say', () {
      const Progress report = Progress(done: 40, total: 120, secondsLeft: 8.5);
      expect(report.done, 40);
      expect(report.total, 120);
      expect(report.secondsLeft, 8.5);
    });

    test('has no estimate while the engine cannot say', () {
      expect(const Progress(done: 1, total: 2).secondsLeft, isNull);
    });

    test('the same report is the same value', () {
      expect(
        const Progress(done: 40, total: 120, secondsLeft: 8.5),
        const Progress(done: 40, total: 120, secondsLeft: 8.5),
      );
      expect(
        const Progress(done: 40, total: 120, secondsLeft: 8.5).hashCode,
        const Progress(done: 40, total: 120, secondsLeft: 8.5).hashCode,
      );
      expect(
        const Progress(done: 40, total: 120),
        isNot(const Progress(done: 40, total: 120, secondsLeft: 8.5)),
      );
      expect(
        const Progress(done: 41, total: 120),
        isNot(const Progress(done: 40, total: 120)),
      );
      expect(
        const Progress(done: 40, total: 120),
        isNot(const Progress(done: 40, total: 121)),
      );
      expect(
        const Progress(done: 1, total: 2).hashCode,
        isNot(const Progress(done: 1, total: 3).hashCode),
      );
    });
  });
}
