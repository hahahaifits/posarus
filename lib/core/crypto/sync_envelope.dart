/// Amplop sinkronisasi `PSREV01` antarperangkat (ADR 0006 §3).
///
/// Format biner:
/// ```text
/// magic "PSREV01" (7 byte)
/// format_version (1 byte)
/// header_length (4 byte, big-endian)
/// header_json (UTF-8)
/// body = nonce(12) || ciphertext || tag(16)
/// signature (64 byte)
/// ```
///
/// Header JSON diikat sebagai AAD AES-256-GCM, dan tanda tangan Ed25519
/// menghitung seluruh byte sebelum signature. Kunci amplop diturunkan dengan
/// HKDF-SHA256 dari `pairing_secret`. Semua uang/qty di payload tetap
/// `INTEGER`; modul ini tidak pernah membaca isi JSON peristiwa.
library;

import 'dart:convert';
import 'dart:typed_data';

import 'package:cryptography/cryptography.dart';

import '../errors.dart';
import 'aead.dart';
import 'device_signing.dart';
import 'hex_codec.dart';
import 'hkdf.dart';

/// Penanda awal amplop sinkronisasi.
const String kSyncEnvelopeMagic = 'PSREV01';

/// Versi format amplop.
const int kSyncEnvelopeFormatVersion = 1;

/// Nilai `format` di header JSON.
const String kSyncEnvelopeHeaderFormat = 'posarus.sync.envelope';

/// Label HKDF untuk kunci amplop.
const String kSyncEnvelopeKeyInfoLabel = 'posarus.sync.envelope.v1';

/// Batas atas panjang header JSON.
const int kSyncMaxHeaderBytes = 1024 * 1024;

/// Batas atas ukuran berkas amplop.
const int kSyncMaxEnvelopeBytes = 64 * 1024 * 1024;

/// Kesalahan bentuk amplop/header.
class SyncEnvelopeFormatException extends CoreException {
  const SyncEnvelopeFormatException(super.message);
}

/// Tanda tangan Ed25519 tidak cocok dengan kunci publik perangkat.
class SyncSignatureException extends CoreException {
  const SyncSignatureException() : super('Tanda tangan perangkat tidak cocok.');
}

/// Tag AES-256-GCM gagal: kunci amplop salah atau data diubah.
class SyncAuthenticationException extends CoreException {
  const SyncAuthenticationException() : super('Autentikasi amplop sinkronisasi gagal.');
}

/// Amplop yang sudah divalidasi dan didekripsi.
final class SyncEnvelopeContents {
  const SyncEnvelopeContents({
    required this.header,
    required this.payload,
    required this.payloadSha256,
  });

  /// Header JSON yang sudah lolos validasi bentuk.
  final Map<String, Object?> header;

  /// Payload mentah (daftar peristiwa kanonik).
  final Uint8List payload;

  /// Hash payload yang tercatat di header dan sudah dicocokkan.
  final String payloadSha256;
}

/// Encoder/decoder amplop `PSREV01`.
class SyncEnvelopeCodec {
  const SyncEnvelopeCodec({this.aead = const Aead()});

  /// Implementasi AES-256-GCM.
  final Aead aead;

  /// Membungkus [payload] dengan [deviceKey] dan [pairingSecret].
  ///
  /// [header] wajib memuat seluruh kunci yang diperiksa
  /// [validateSyncEnvelopeHeader], termasuk `payload_sha256` yang nilainya
  /// harus sama dengan hash [payload].
  Future<Uint8List> seal({
    required List<int> pairingSecret,
    required Map<String, Object?> header,
    required List<int> payload,
    required DeviceSigningKey deviceKey,
  }) async {
    if (pairingSecret.length != kAeadKeyLengthBytes) {
      throw const SyncEnvelopeFormatException('pairing_secret harus 32 byte.');
    }
    validateSyncEnvelopeHeader(header);
    final payloadCopy = Uint8List.fromList(payload);
    final actualHash = await syncPayloadSha256(payloadCopy);
    if (header['payload_sha256'] != actualHash) {
      throw const SyncEnvelopeFormatException(
        'payload_sha256 di header tidak cocok dengan payload.',
      );
    }

    final headerJsonBytes = utf8.encode(jsonEncode(header));
    final prefix = _composePrefix(headerJsonBytes);

    final key = await hkdfSha256(ikm: pairingSecret, info: utf8.encode(kSyncEnvelopeKeyInfoLabel));
    try {
      final sealed = await aead.encrypt(key: key, plaintext: payloadCopy, aad: prefix);
      final body = sealed.toBytes();
      final message = Uint8List(prefix.length + body.length);
      message.setAll(0, prefix);
      message.setAll(prefix.length, body);
      final signature = await deviceKey.sign(message);
      final envelope = Uint8List(message.length + signature.length);
      envelope.setAll(0, message);
      envelope.setAll(message.length, signature);
      message.fillRange(0, message.length, 0);
      return envelope;
    } finally {
      key.fillRange(0, key.length, 0);
      payloadCopy.fillRange(0, payloadCopy.length, 0);
    }
  }

  /// Membaca amplop, memverifikasi tanda tangan Ed25519 lalu tag GCM.
  ///
  /// Berhenti pada kegagalan pertama: ukuran berkas -> magic/versi -> header
  /// -> tanda tangan -> tag GCM -> `payload_sha256`.
  Future<SyncEnvelopeContents> open({
    required List<int> envelopeBytes,
    required List<int> pairingSecret,
    required List<int> signPublicKey,
  }) async {
    if (pairingSecret.length != kAeadKeyLengthBytes) {
      throw const SyncEnvelopeFormatException('pairing_secret harus 32 byte.');
    }
    if (signPublicKey.length != kDevicePublicKeyLengthBytes) {
      throw const SyncEnvelopeFormatException('Kunci publik harus 32 byte.');
    }
    if (envelopeBytes.length > kSyncMaxEnvelopeBytes) {
      throw const SyncEnvelopeFormatException('Berkas amplop melebihi 64 MiB.');
    }

    final parsed = _parse(envelopeBytes);
    validateSyncEnvelopeHeader(parsed.header);

    final verified = await verifyDeviceSignature(
      message: parsed.signedBytes,
      signature: parsed.signature,
      publicKey: signPublicKey,
    );
    if (!verified) {
      throw const SyncSignatureException();
    }

    final key = await hkdfSha256(ikm: pairingSecret, info: utf8.encode(kSyncEnvelopeKeyInfoLabel));
    final Uint8List clear;
    try {
      clear = await aead.decrypt(
        key: key,
        sealed: AeadCiphertext.fromBytes(parsed.bodyBytes),
        aad: parsed.prefixBytes,
      );
    } on AeadAuthenticationException {
      throw const SyncAuthenticationException();
    } on AeadFormatException {
      throw const SyncEnvelopeFormatException('Body amplop tidak lengkap.');
    } finally {
      key.fillRange(0, key.length, 0);
    }

    final actualHash = await syncPayloadSha256(clear);
    if (actualHash != parsed.header['payload_sha256']) {
      clear.fillRange(0, clear.length, 0);
      throw const SyncEnvelopeFormatException('payload_sha256 tidak cocok dengan payload.');
    }
    return SyncEnvelopeContents(header: parsed.header, payload: clear, payloadSha256: actualHash);
  }
}

/// Membaca header JSON amplop **tanpa** memverifikasi tanda tangan atau tag.
///
/// Dipakai lapisan impor untuk mencari perangkat (`device_code`/`device_id`)
/// sebelum kunci publiknya diketahui; keputusan menerima paket tetap menunggu
/// [SyncEnvelopeCodec.open] yang memeriksa tanda tangan dan tag GCM.
Map<String, Object?> readSyncEnvelopeHeader(List<int> envelopeBytes) {
  if (envelopeBytes.length > kSyncMaxEnvelopeBytes) {
    throw const SyncEnvelopeFormatException('Berkas amplop melebihi 64 MiB.');
  }
  return Map<String, Object?>.unmodifiable(_parse(envelopeBytes).header);
}

/// Hash SHA-256 payload sebagai hex huruf kecil.
Future<String> syncPayloadSha256(List<int> payload) async {
  final hash = await Sha256().hash(payload);
  return bytesToHex(hash.bytes);
}

/// Memvalidasi bentuk header amplop.
///
/// Melempar [SyncEnvelopeFormatException] untuk kunci hilang atau tipe salah.
/// Izin peran atas jenis peristiwa diperiksa lapisan replay, bukan di sini.
void validateSyncEnvelopeHeader(Map<String, Object?> header) {
  if (header['format'] != kSyncEnvelopeHeaderFormat) {
    throw const SyncEnvelopeFormatException('Format header tidak dikenal.');
  }
  if (header['format_version'] != kSyncEnvelopeFormatVersion) {
    throw const SyncEnvelopeFormatException('Versi header tidak didukung.');
  }
  _requireText(header, 'device_id');
  final deviceCode = _requireText(header, 'device_code');
  if (!RegExp(r'^[0-9A-Za-z]{4}$').hasMatch(deviceCode)) {
    throw const SyncEnvelopeFormatException('device_code harus tepat 4 karakter alfanumerik.');
  }
  final role = _requireText(header, 'allowed_role');
  if (role != 'cashier' && role != 'warehouse') {
    throw const SyncEnvelopeFormatException('allowed_role tidak dikenal.');
  }
  _requireText(header, 'warehouse_id');
  final businessDate = _requireText(header, 'business_date');
  if (!RegExp(r'^[0-9]{4}-[0-9]{2}-[0-9]{2}$').hasMatch(businessDate)) {
    throw const SyncEnvelopeFormatException('business_date harus berformat YYYY-MM-DD.');
  }
  final createdAt = _requireText(header, 'created_at');
  final parsedCreatedAt = DateTime.tryParse(createdAt);
  if (parsedCreatedAt == null || !createdAt.endsWith('Z')) {
    throw const SyncEnvelopeFormatException('created_at harus ISO-8601 UTC berakhiran Z.');
  }
  final eventCount = header['event_count'];
  if (eventCount is! int || eventCount < 0) {
    throw const SyncEnvelopeFormatException('event_count harus integer >= 0.');
  }
  final schemaVersion = header['schema_version'];
  if (schemaVersion is! int || schemaVersion < 1) {
    throw const SyncEnvelopeFormatException('schema_version harus integer >= 1.');
  }
  _requireText(header, 'app_version');
  _requireText(header, 'cipher_version');
  final payloadSha256 = _requireText(header, 'payload_sha256');
  if (payloadSha256.length != 64 || !isLowerHex(payloadSha256)) {
    throw const SyncEnvelopeFormatException('payload_sha256 harus hex huruf kecil 64 karakter.');
  }
}

String _requireText(Map<String, Object?> header, String key) {
  final value = header[key];
  if (value is! String || value.trim().isEmpty) {
    throw SyncEnvelopeFormatException('Header wajib memuat "$key" berupa teks.');
  }
  return value;
}

const int _magicLength = 7;
const int _uint32Length = 4;
const int _fixedHeaderLength = _magicLength + 1 + _uint32Length;
const int _signatureLength = kDeviceSignatureLengthBytes;

final class _ParsedEnvelope {
  const _ParsedEnvelope({
    required this.header,
    required this.prefixBytes,
    required this.signedBytes,
    required this.bodyBytes,
    required this.signature,
  });

  final Map<String, Object?> header;
  final Uint8List prefixBytes;
  final Uint8List signedBytes;
  final Uint8List bodyBytes;
  final Uint8List signature;
}

_ParsedEnvelope _parse(List<int> envelopeBytes) {
  if (envelopeBytes.length <
      _fixedHeaderLength + kAeadNonceLengthBytes + kAeadTagLengthBytes + _signatureLength) {
    throw const SyncEnvelopeFormatException('Berkas amplop terlalu pendek.');
  }
  final magic = ascii.decode(envelopeBytes.sublist(0, _magicLength));
  if (magic != kSyncEnvelopeMagic) {
    throw const SyncEnvelopeFormatException('Penanda amplop tidak dikenal.');
  }
  if (envelopeBytes[_magicLength] != kSyncEnvelopeFormatVersion) {
    throw const SyncEnvelopeFormatException('Versi amplop tidak didukung.');
  }
  final headerLength = _readUint32(envelopeBytes, _magicLength + 1);
  final headerEnd = _fixedHeaderLength + headerLength;
  final signatureStart = envelopeBytes.length - _signatureLength;
  if (headerLength < 2 || headerLength > kSyncMaxHeaderBytes || headerEnd > signatureStart) {
    throw const SyncEnvelopeFormatException('Header amplop tidak lengkap.');
  }
  if (signatureStart - headerEnd < kAeadNonceLengthBytes + kAeadTagLengthBytes) {
    throw const SyncEnvelopeFormatException('Body amplop terlalu pendek.');
  }

  final Object? decoded;
  try {
    decoded = jsonDecode(utf8.decode(envelopeBytes.sublist(_fixedHeaderLength, headerEnd)));
  } on FormatException {
    throw const SyncEnvelopeFormatException('Header amplop bukan JSON valid.');
  }
  if (decoded is! Map) {
    throw const SyncEnvelopeFormatException('Header amplop harus objek JSON.');
  }

  return _ParsedEnvelope(
    header: Map<String, Object?>.from(decoded),
    prefixBytes: Uint8List.fromList(envelopeBytes.sublist(0, headerEnd)),
    signedBytes: Uint8List.fromList(envelopeBytes.sublist(0, signatureStart)),
    bodyBytes: Uint8List.fromList(envelopeBytes.sublist(headerEnd, signatureStart)),
    signature: Uint8List.fromList(envelopeBytes.sublist(signatureStart)),
  );
}

Uint8List _composePrefix(List<int> headerJsonBytes) {
  if (headerJsonBytes.length > kSyncMaxHeaderBytes) {
    throw const SyncEnvelopeFormatException('Header amplop melebihi 1 MiB.');
  }
  final prefix = Uint8List(_fixedHeaderLength + headerJsonBytes.length);
  prefix.setAll(0, ascii.encode(kSyncEnvelopeMagic));
  prefix[_magicLength] = kSyncEnvelopeFormatVersion;
  _writeUint32(prefix, _magicLength + 1, headerJsonBytes.length);
  prefix.setAll(_fixedHeaderLength, headerJsonBytes);
  return prefix;
}

void _writeUint32(Uint8List target, int offset, int value) {
  target[offset] = (value >> 24) & 0xFF;
  target[offset + 1] = (value >> 16) & 0xFF;
  target[offset + 2] = (value >> 8) & 0xFF;
  target[offset + 3] = value & 0xFF;
}

int _readUint32(List<int> source, int offset) {
  if (offset + _uint32Length > source.length) {
    throw const SyncEnvelopeFormatException('Amplop terpotong.');
  }
  return (source[offset] << 24) |
      (source[offset + 1] << 16) |
      (source[offset + 2] << 8) |
      source[offset + 3];
}
