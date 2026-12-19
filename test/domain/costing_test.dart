import 'package:flutter_test/flutter_test.dart';
import 'package:kasir_app/domain/services/costing.dart';
import 'package:kasir_app/domain/services/domain_errors.dart';

void main() {
  group('divRoundHalfUp', () {
    test('pembulatan setengah ke atas', () {
      expect(divRoundHalfUp(0, 3), 0);
      expect(divRoundHalfUp(1, 2), 1);
      expect(divRoundHalfUp(3, 2), 2);
      expect(divRoundHalfUp(5, 2), 3);
      expect(divRoundHalfUp(1, 3), 0);
      expect(divRoundHalfUp(2, 3), 1);
      expect(divRoundHalfUp(100, 7), 14);
      expect(divRoundHalfUp(1, 1), 1);
      expect(divRoundHalfUp(99, 100), 1);
    });

    test('a negatif atau b <= 0 melempar ArgumentError', () {
      expect(() => divRoundHalfUp(-1, 2), throwsArgumentError);
      expect(() => divRoundHalfUp(0, 0), throwsArgumentError);
      expect(() => divRoundHalfUp(1, -2), throwsArgumentError);
    });

    test('a + b ~/ 2 overflow terdeteksi', () {
      expect(
        () => divRoundHalfUp(maxInt64, 2),
        throwsA(isA<IntegerOverflowException>()),
      );
      expect(divRoundHalfUp(maxInt64 - 1, 2), (maxInt64 - 1) ~/ 2);
    });
  });

  group('helper overflow 64-bit', () {
    test('addInt64', () {
      expect(addInt64(2, 3), 5);
      expect(
        () => addInt64(maxInt64, 1),
        throwsA(isA<IntegerOverflowException>()),
      );
      expect(
        () => addInt64(minInt64, -1),
        throwsA(isA<IntegerOverflowException>()),
      );
      expect(addInt64(minInt64, 1), minInt64 + 1);
    });

    test('subtractInt64', () {
      expect(subtractInt64(5, 3), 2);
      expect(
        () => subtractInt64(minInt64, 1),
        throwsA(isA<IntegerOverflowException>()),
      );
      expect(
        () => subtractInt64(maxInt64, -1),
        throwsA(isA<IntegerOverflowException>()),
      );
      expect(
        () => subtractInt64(0, minInt64),
        throwsA(isA<IntegerOverflowException>()),
      );
    });

    test('multiplyInt64', () {
      expect(multiplyInt64(7, 6), 42);
      expect(multiplyInt64(-7, 6), -42);
      expect(multiplyInt64(0, maxInt64), 0);
      expect(
        () => multiplyInt64(maxInt64, 2),
        throwsA(isA<IntegerOverflowException>()),
      );
      expect(
        () => multiplyInt64(minInt64, -1),
        throwsA(isA<IntegerOverflowException>()),
      );
      expect(
        () => multiplyInt64(-1, minInt64),
        throwsA(isA<IntegerOverflowException>()),
      );
      expect(
        () => negateInt64(minInt64),
        throwsA(isA<IntegerOverflowException>()),
      );
    });
  });

  group('applyPurchaseCost', () {
    test('stok awal >= 0 menambah total bayar tanpa pembagian', () {
      final result = applyPurchaseCost(
        qtyStok: 10,
        stockValue: 1000,
        qtyBeli: 5,
        totalBayar: 600,
        lastCost: 100,
        costKnown: 1,
      );
      expect(result.qty, 15);
      expect(result.stockValue, 1600);
      expect(result.lastCost, 120);
      expect(result.costKnown, 1);
    });

    test('stok awal < 0 dan stok akhir <= 0 menambah nilai 0', () {
      final result = applyPurchaseCost(
        qtyStok: -5,
        stockValue: 0,
        qtyBeli: 3,
        totalBayar: 300,
        lastCost: 0,
        costKnown: 0,
      );
      expect(result.qty, -2);
      expect(result.stockValue, 0);
      expect(result.lastCost, 100);
      expect(result.costKnown, 1);
    });

    test('stok awal < 0 dan stok akhir > 0 memakai prorata', () {
      final result = applyPurchaseCost(
        qtyStok: -5,
        stockValue: 0,
        qtyBeli: 10,
        totalBayar: 1000,
        lastCost: 0,
        costKnown: 0,
      );
      expect(result.qty, 5);
      expect(result.stockValue, 500);
      expect(result.lastCost, 100);
    });

    test('stok awal tepat 0 menambah seluruh total bayar', () {
      final result = applyPurchaseCost(
        qtyStok: 0,
        stockValue: 0,
        qtyBeli: 4,
        totalBayar: 401,
        lastCost: 0,
        costKnown: 0,
      );
      expect(result.qty, 4);
      expect(result.stockValue, 401);
      expect(result.lastCost, 100);
    });

    test('input melanggar invarian/validasi ditolak', () {
      expect(
        () => applyPurchaseCost(
          qtyStok: 0,
          stockValue: 1,
          qtyBeli: 1,
          totalBayar: 1,
          lastCost: 0,
          costKnown: 0,
        ),
        throwsA(isA<DomainValidationException>()),
      );
      expect(
        () => applyPurchaseCost(
          qtyStok: 1,
          stockValue: 1,
          qtyBeli: 0,
          totalBayar: 1,
          lastCost: 0,
          costKnown: 0,
        ),
        throwsA(isA<DomainValidationException>()),
      );
      expect(
        () => applyPurchaseCost(
          qtyStok: 1,
          stockValue: 1,
          qtyBeli: 1,
          totalBayar: -1,
          lastCost: 0,
          costKnown: 0,
        ),
        throwsA(isA<DomainValidationException>()),
      );
    });

    test('overflow penjumlahan dan perkalian terdeteksi', () {
      expect(
        () => applyPurchaseCost(
          qtyStok: maxInt64,
          stockValue: 0,
          qtyBeli: 1,
          totalBayar: 1,
          lastCost: 0,
          costKnown: 0,
        ),
        throwsA(isA<IntegerOverflowException>()),
      );
      expect(
        () => applyPurchaseCost(
          qtyStok: -1,
          stockValue: 0,
          qtyBeli: maxInt64,
          totalBayar: maxInt64,
          lastCost: 0,
          costKnown: 0,
        ),
        throwsA(isA<IntegerOverflowException>()),
      );
    });
  });

  group('applySaleCost', () {
    test('jual normal memakai prorata nilai persediaan', () {
      final result = applySaleCost(
        qtyStok: 10,
        stockValue: 1000,
        qtyJual: 3,
        lastCost: 100,
        costKnown: 1,
      );
      expect(result.qty, 7);
      expect(result.stockValue, 700);
      expect(result.valueApplied, 300);
      expect(result.unitCost, 100);
    });

    test('pembulatan modal jual .5 dan sisa', () {
      final half = applySaleCost(
        qtyStok: 3,
        stockValue: 101,
        qtyJual: 1,
        lastCost: 0,
        costKnown: 1,
      );
      expect(half.valueApplied, 34);
      expect(half.stockValue, 67);

      final two = applySaleCost(
        qtyStok: 3,
        stockValue: 100,
        qtyJual: 1,
        lastCost: 0,
        costKnown: 1,
      );
      expect(two.valueApplied, 33);
      expect(two.stockValue, 67);

      final exact = applySaleCost(
        qtyStok: 2,
        stockValue: 100,
        qtyJual: 1,
        lastCost: 0,
        costKnown: 1,
      );
      expect(exact.valueApplied, 50);
      expect(exact.stockValue, 50);
    });

    test('jual habis memotong seluruh nilai', () {
      final result = applySaleCost(
        qtyStok: 10,
        stockValue: 1000,
        qtyJual: 10,
        lastCost: 100,
        costKnown: 1,
      );
      expect(result.qty, 0);
      expect(result.stockValue, 0);
      expect(result.valueApplied, 1000);
    });

    test('jual nyebrang nol memotong seluruh nilai', () {
      final result = applySaleCost(
        qtyStok: 4,
        stockValue: 700,
        qtyJual: 9,
        lastCost: 0,
        costKnown: 1,
      );
      expect(result.qty, -5);
      expect(result.stockValue, 0);
      expect(result.valueApplied, 700);
    });

    test('jual saat qty awal <= 0 tidak memotong nilai', () {
      final result = applySaleCost(
        qtyStok: -3,
        stockValue: 0,
        qtyJual: 2,
        lastCost: 250,
        costKnown: 1,
      );
      expect(result.qty, -5);
      expect(result.stockValue, 0);
      expect(result.valueApplied, 0);
      expect(result.unitCost, 250);

      final unknown = applySaleCost(
        qtyStok: 0,
        stockValue: 0,
        qtyJual: 1,
        lastCost: 250,
        costKnown: 0,
      );
      expect(unknown.unitCost, 0);
    });

    test('unknown cost dengan nilai 0 tidak mengubah nilai', () {
      final result = applySaleCost(
        qtyStok: 0,
        stockValue: 0,
        qtyJual: 2,
        lastCost: 500,
        costKnown: 0,
      );
      expect(result.qty, -2);
      expect(result.stockValue, 0);
      expect(result.valueApplied, 0);
      expect(result.unitCost, 0);
    });

    test('cost_known 0 dengan stock_value != 0 ditolak', () {
      expect(
        () => applySaleCost(
          qtyStok: 1,
          stockValue: 1,
          qtyJual: 1,
          lastCost: 0,
          costKnown: 0,
        ),
        throwsA(isA<DomainValidationException>()),
      );
      expect(
        () => applyPurchaseCost(
          qtyStok: 1,
          stockValue: 1,
          qtyBeli: 1,
          totalBayar: 1,
          lastCost: 0,
          costKnown: 0,
        ),
        throwsA(isA<DomainValidationException>()),
      );
    });

    test('input melanggar invarian/validasi ditolak', () {
      expect(
        () => applySaleCost(
          qtyStok: 1,
          stockValue: 5,
          qtyJual: 0,
          lastCost: 0,
          costKnown: 0,
        ),
        throwsA(isA<DomainValidationException>()),
      );
      expect(
        () => applySaleCost(
          qtyStok: 1,
          stockValue: 5,
          qtyJual: 1,
          lastCost: -1,
          costKnown: 0,
        ),
        throwsA(isA<DomainValidationException>()),
      );
    });

    test('overflow perkalian nilai jual terdeteksi', () {
      expect(
        () => applySaleCost(
          qtyStok: maxInt64,
          stockValue: maxInt64,
          qtyJual: maxInt64 - 1,
          lastCost: 0,
          costKnown: 1,
        ),
        throwsA(isA<IntegerOverflowException>()),
      );
    });

    test('invarian hasil selalu terjaga pada berbagai skenario', () {
      for (var qtyStok = -3; qtyStok <= 8; qtyStok++) {
        for (var qtyJual = 1; qtyJual <= 10; qtyJual++) {
          final stockValue = qtyStok > 0 ? qtyStok * 137 : 0;
          final result = applySaleCost(
            qtyStok: qtyStok,
            stockValue: stockValue,
            qtyJual: qtyJual,
            lastCost: 0,
            costKnown: 1,
          );
          expect(result.stockValue >= 0, isTrue);
          if (result.qty <= 0) expect(result.stockValue, 0);
          expect(result.valueApplied >= 0, isTrue);
        }
      }
    });
  });
}
