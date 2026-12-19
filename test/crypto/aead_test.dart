import 'dart:convert';

import 'package:flutter_test/flutter_test.dart';
import 'package:kasir_app/core/crypto/aead.dart';

import '_helpers.dart';

List<int> _flipFirstByte(List<int> bytes) {
  final copy = List<int>.from(bytes);
  if (copy.isNotEmpty) {
    copy[0] = copy[0] ^ 0x01;
  }
  return copy;
}

void main() {
  const aead = Aead();
  final key = aead.generateKey();
  final otherKey = aead.generateKey();
  final plaintext = utf8.encode('rahasia posarus');

  group('AES-256-GCM', () {
    test('round-trip enkripsi dan dekripsi berhasil', () async {
      final sealed = await aead.encrypt(key: key, plaintext: plaintext);
      final clear = await aead.decrypt(key: key, sealed: sealed);
      expect(clear, plaintext);
    });

    test('dua enkripsi plaintext sama menghasilkan nonce berbeda', () async {
      final first = await aead.encrypt(key: key, plaintext: plaintext);
      final second = await aead.encrypt(key: key, plaintext: plaintext);
      expect(toHex(first.nonce), isNot(toHex(second.nonce)));
    });

    test(
      'dua enkripsi plaintext sama menghasilkan ciphertext berbeda',
      () async {
        final first = await aead.encrypt(key: key, plaintext: plaintext);
        final second = await aead.encrypt(key: key, plaintext: plaintext);
        expect(toHex(first.ciphertext), isNot(toHex(second.ciphertext)));
      },
    );

    test('nonce selalu 12 byte dan tag 16 byte', () async {
      final sealed = await aead.encrypt(key: key, plaintext: plaintext);
      expect(sealed.nonce.length, kAeadNonceLengthBytes);
      expect(sealed.tag.length, kAeadTagLengthBytes);
    });

    test('ubah satu bit ciphertext wajib gagal', () async {
      final sealed = await aead.encrypt(key: key, plaintext: plaintext);
      final tampered = AeadCiphertext(
        nonce: sealed.nonce,
        ciphertext: _flipFirstByte(sealed.ciphertext),
        tag: sealed.tag,
      );
      await expectLater(
        aead.decrypt(key: key, sealed: tampered),
        throwsA(isA<AeadAuthenticationException>()),
      );
    });

    test('ubah satu bit nonce wajib gagal', () async {
      final sealed = await aead.encrypt(key: key, plaintext: plaintext);
      final tampered = AeadCiphertext(
        nonce: _flipFirstByte(sealed.nonce),
        ciphertext: sealed.ciphertext,
        tag: sealed.tag,
      );
      await expectLater(
        aead.decrypt(key: key, sealed: tampered),
        throwsA(isA<AeadAuthenticationException>()),
      );
    });

    test('ubah satu bit tag wajib gagal', () async {
      final sealed = await aead.encrypt(key: key, plaintext: plaintext);
      final tampered = AeadCiphertext(
        nonce: sealed.nonce,
        ciphertext: sealed.ciphertext,
        tag: _flipFirstByte(sealed.tag),
      );
      await expectLater(
        aead.decrypt(key: key, sealed: tampered),
        throwsA(isA<AeadAuthenticationException>()),
      );
    });

    test('AAD berbeda wajib gagal', () async {
      final sealed = await aead.encrypt(
        key: key,
        plaintext: plaintext,
        aad: utf8.encode('konteks-a'),
      );
      await expectLater(
        aead.decrypt(key: key, sealed: sealed, aad: utf8.encode('konteks-b')),
        throwsA(isA<AeadAuthenticationException>()),
      );
    });

    test('kunci salah wajib gagal', () async {
      final sealed = await aead.encrypt(key: key, plaintext: plaintext);
      await expectLater(
        aead.decrypt(key: otherKey, sealed: sealed),
        throwsA(isA<AeadAuthenticationException>()),
      );
    });

    test('pesan error tidak membocorkan kunci atau plaintext', () async {
      final secret = utf8.encode('jangan-bocor');
      final sealed = await aead.encrypt(key: key, plaintext: secret);
      await expectLater(
        aead.decrypt(key: otherKey, sealed: sealed),
        throwsA(
          isA<AeadAuthenticationException>()
              .having(
                (error) => error.toString(),
                'message',
                isNot(contains('jangan-bocor')),
              )
              .having(
                (error) => error.toString(),
                'message',
                isNot(contains(toHex(key))),
              ),
        ),
      );
    });

    test('generateKey dan generateNonce menghasilkan panjang benar', () {
      expect(aead.generateKey().length, kAeadKeyLengthBytes);
      expect(aead.generateNonce().length, kAeadNonceLengthBytes);
    });

    test('serialisasi nonce + ciphertext + tag bolak-balik', () {
      final sealed = AeadCiphertext(
        nonce: filled(kAeadNonceLengthBytes, 0x11),
        ciphertext: filled(5, 0x22),
        tag: filled(kAeadTagLengthBytes, 0x33),
      );
      final parsed = AeadCiphertext.fromBytes(sealed.toBytes());
      expect(toHex(parsed.nonce), toHex(sealed.nonce));
      expect(toHex(parsed.ciphertext), toHex(sealed.ciphertext));
      expect(toHex(parsed.tag), toHex(sealed.tag));
    });

    test('fromBytes menolak buffer terlalu pendek', () {
      expect(
        () => AeadCiphertext.fromBytes(filled(27, 0)),
        throwsA(isA<AeadFormatException>()),
      );
    });

    test('konstruktor menolak nonce atau tag dengan panjang salah', () {
      expect(
        () => AeadCiphertext(
          nonce: filled(11, 0),
          ciphertext: const [],
          tag: filled(16, 0),
        ),
        throwsA(isA<AeadFormatException>()),
      );
      expect(
        () => AeadCiphertext(
          nonce: filled(12, 0),
          ciphertext: const [],
          tag: filled(15, 0),
        ),
        throwsA(isA<AeadFormatException>()),
      );
    });
  });
}
