import 'package:flutter_test/flutter_test.dart';
import 'package:kasir_app/core/crypto/pin_service.dart';

import '_helpers.dart';

void main() {
  const service = PinService();

  group('format PIN', () {
    test('menerima 4-6 digit angka', () {
      expect(service.isValidPinFormat('1234'), isTrue);
      expect(service.isValidPinFormat('12345'), isTrue);
      expect(service.isValidPinFormat('123456'), isTrue);
    });

    test('menolak panjang di luar 4-6 digit atau non-angka', () {
      expect(service.isValidPinFormat(''), isFalse);
      expect(service.isValidPinFormat('123'), isFalse);
      expect(service.isValidPinFormat('1234567'), isFalse);
      expect(service.isValidPinFormat('12a4'), isFalse);
      expect(service.isValidPinFormat('12 34'), isFalse);
      expect(service.isValidPinFormat('١٢٣٤'), isFalse);
    });

    test('requireValidPinFormat melempar untuk PIN invalid', () {
      expect(
        () => service.requireValidPinFormat('12a4'),
        throwsA(isA<PinFormatException>()),
      );
    });
  });

  group('hash dan verifikasi PIN', () {
    test('createPin menghasilkan salt 16 byte dan hash 32 byte', () async {
      final record = await service.createPin('1234');
      expect(record.salt.length, kPinSaltLengthBytes);
      expect(record.hash.length, kPinHashLengthBytes);
      expect(record.failedAttempts, 0);
      expect(record.lockedUntil, isNull);
    });

    test('salt berbeda untuk setiap user', () async {
      final first = await service.createPin('1234');
      final second = await service.createPin('1234');
      expect(toHex(first.salt), isNot(toHex(second.salt)));
      expect(toHex(first.hash), isNot(toHex(second.hash)));
    });

    test('verifikasi PIN yang benar berhasil', () async {
      final record = await service.createPin('1234');
      expect(await service.verifyPin(pin: '1234', record: record), isTrue);
    });

    test('verifikasi PIN yang salah gagal', () async {
      final record = await service.createPin('1234');
      expect(await service.verifyPin(pin: '4321', record: record), isFalse);
    });

    test('PIN dengan format salah langsung mengembalikan false', () async {
      final record = PinRecord(
        salt: filled(kPinSaltLengthBytes, 0),
        hash: filled(kPinHashLengthBytes, 0),
      );
      expect(await service.verifyPin(pin: '12a4', record: record), isFalse);
      expect(await service.verifyPin(pin: '1234567', record: record), isFalse);
    });

    test('akun yang terkunci mengembalikan false', () async {
      final now = DateTime.utc(2026, 1, 1, 12);
      final record = PinRecord(
        salt: filled(kPinSaltLengthBytes, 0),
        hash: filled(kPinHashLengthBytes, 0),
        failedAttempts: kPinLockThreshold,
        lockedUntil: now.add(const Duration(minutes: 5)),
      );
      expect(
        await service.verifyPin(pin: '1234', record: record, now: now),
        isFalse,
      );
    });
  });

  group('backoff', () {
    final now = DateTime.utc(2026, 1, 1, 12);

    test('kegagalan ke-1 sampai ke-4 belum mengunci', () {
      var state = const PinBackoffState();
      for (var attempt = 1; attempt <= 4; attempt++) {
        state = service.nextStateOnFailure(state, now: now);
        expect(state.failedAttempts, attempt);
        expect(state.lockedUntil, isNull);
      }
    });

    test('kegagalan ke-5 mengunci 5 menit', () {
      var state = const PinBackoffState(failedAttempts: 4);
      state = service.nextStateOnFailure(state, now: now);
      expect(state.failedAttempts, 5);
      expect(state.lockedUntil, now.add(const Duration(minutes: 5)));
    });

    test('kegagalan ke-6 mengunci 10 menit', () {
      var state = const PinBackoffState(failedAttempts: 5);
      state = service.nextStateOnFailure(state, now: now);
      expect(state.failedAttempts, 6);
      expect(state.lockedUntil, now.add(const Duration(minutes: 10)));
    });

    test('kegagalan ke-7 mengunci 20 menit', () {
      var state = const PinBackoffState(failedAttempts: 6);
      state = service.nextStateOnFailure(state, now: now);
      expect(state.failedAttempts, 7);
      expect(state.lockedUntil, now.add(const Duration(minutes: 20)));
    });

    test('kegagalan ke-9 dibatasi maksimum 60 menit', () {
      var state = const PinBackoffState(failedAttempts: 8);
      state = service.nextStateOnFailure(state, now: now);
      expect(state.failedAttempts, 9);
      expect(state.lockedUntil, now.add(const Duration(minutes: 60)));
    });

    test('isLocked menghormati batas waktu', () {
      final state = PinBackoffState(
        failedAttempts: 5,
        lockedUntil: now.add(const Duration(minutes: 5)),
      );
      expect(service.isLocked(state, now: now), isTrue);
      expect(
        service.isLocked(state, now: now.add(const Duration(minutes: 5))),
        isFalse,
      );
      expect(service.isLocked(const PinBackoffState(), now: now), isFalse);
    });

    test('verifikasi berhasil mereset state backoff', () {
      final state = service.nextStateOnSuccess();
      expect(state.failedAttempts, 0);
      expect(state.lockedUntil, isNull);
    });
  });

  group('perbandingan constant-time', () {
    test('mengembalikan true untuk byte sama', () {
      expect(
        service.constantTimeEquals(
          filled(kPinHashLengthBytes, 0x7f),
          filled(kPinHashLengthBytes, 0x7f),
        ),
        isTrue,
      );
    });

    test('mengembalikan false untuk byte atau panjang berbeda', () {
      expect(
        service.constantTimeEquals(
          filled(kPinHashLengthBytes, 0x7f),
          filled(kPinHashLengthBytes, 0x7e),
        ),
        isFalse,
      );
      expect(
        service.constantTimeEquals(
          filled(kPinHashLengthBytes, 0x7f),
          filled(kPinHashLengthBytes - 1, 0x7f),
        ),
        isFalse,
      );
    });
  });
}
