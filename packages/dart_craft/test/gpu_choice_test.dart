import 'package:dart_craft/dart_craft.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  test('the GPU choice is asking for a device or asking for none', () {
    expect(GpuChoice.values, <GpuChoice>[
      GpuChoice.preferred,
      GpuChoice.cpuOnly,
    ]);
  });
}
