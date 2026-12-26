import 'package:flutter_test/flutter_test.dart';

import 'package:paper_book_reader/randomness/seeded_rng.dart';

void main() {
  group('SeededRng', () {
    test('同一 (seed, salt) 永远返回同一个值（重绘不闪烁）', () {
      const a = SeededRng(42);
      const b = SeededRng(42);
      for (var salt = 0; salt < 200; salt++) {
        expect(a.unit(salt), equals(b.unit(salt)));
      }
    });

    test('unit 落在 [0,1)', () {
      const rng = SeededRng(7);
      for (var salt = 0; salt < 5000; salt++) {
        final v = rng.unit(salt);
        expect(v, greaterThanOrEqualTo(0.0));
        expect(v, lessThan(1.0));
      }
    });

    test('jitter 不超过 ±amplitude', () {
      const rng = SeededRng(1234);
      const base = 0.16;
      const amp = 0.05;
      for (var salt = 0; salt < 2000; salt++) {
        final v = rng.jitter(base, amp, salt);
        expect(v, greaterThanOrEqualTo(base * (1 - amp)));
        expect(v, lessThanOrEqualTo(base * (1 + amp)));
      }
    });

    test('分布大致均匀（避免扰动偏向一侧）', () {
      expect(debugUniformity(99, 20000), lessThan(0.02));
    });

    test('不同 salt 给出不同值', () {
      const rng = SeededRng(1);
      final values = <double>{for (var i = 0; i < 100; i++) rng.unit(i)};
      expect(values.length, greaterThan(95));
    });

    test('mul32 在 32 位边界上正确（Web 与 VM 一致性的基础）', () {
      // (2^32-1)^2 mod 2^32 == 1
      expect(mul32(0xFFFFFFFF, 0xFFFFFFFF), 1);
      expect(mul32(0x10000, 0x10000), 0);
      expect(mul32(3, 5), 15);
      expect(mul32(0x12345678, 0x9ABCDEF0) & 0xFFFFFFFF,
          lessThanOrEqualTo(0xFFFFFFFF));
    });

    test('turnSeed 对不同页码/翻页次数给出不同种子', () {
      final a = turnSeed(bookId: 1, pageIndex: 3, turnCount: 1);
      final b = turnSeed(bookId: 1, pageIndex: 3, turnCount: 2);
      final c = turnSeed(bookId: 1, pageIndex: 4, turnCount: 1);
      expect(a, isNot(equals(b)));
      expect(a, isNot(equals(c)));
      expect(a, equals(turnSeed(bookId: 1, pageIndex: 3, turnCount: 1)));
    });
  });
}
