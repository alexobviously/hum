import 'package:hum/hum.dart';
import 'package:test/test.dart';

void main() {
  group('nextPow2', () {
    test('returns 1 for non-positive inputs and 1', () {
      expect(nextPow2(-10), equals(1));
      expect(nextPow2(0), equals(1));
      expect(nextPow2(1), equals(1));
    });

    test('returns exact powers of two unchanged', () {
      expect(nextPow2(2), equals(2));
      expect(nextPow2(4), equals(4));
      expect(nextPow2(64), equals(64));
      expect(nextPow2(1024), equals(1024));
    });

    test('rounds up non-powers of two', () {
      expect(nextPow2(3), equals(4));
      expect(nextPow2(5), equals(8));
      expect(nextPow2(17), equals(32));
      expect(nextPow2(48008), equals(65536));
    });
  });
}
