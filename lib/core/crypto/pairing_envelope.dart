/// Pertukaran kunci perangkat `PSRPAIR1`/`PSRPAIR2` (ADR 0006 §2).
///
/// Format berkas (sama untuk kedua arah):
/// ```text
/// magic (8 byte: "PSRPAIR1" atau "PSRPAIR2")
/// format_version (1 byte)
/// body_length (4 byte, big-endian)
/// body_json (UTF-8)
/// ```
///
/// `PSRPAIR1` dibuat DB Utama dan memuat `pairing_secret` 32 byte (hex).
/// `PSRPAIR2` dibuat perangkat `C&W` dan memuat kunci publik Ed25519 + HMAC
/// SHA-256 atas body tanpa field `hmac_sha256`, sehingga DB Utama bisa menolak
/// berkas yang bukan dibuat oleh pemegang `pairing_secret`. Modul ini tidak
/// menyimpan, mencetak, atau menurunkan kunci privat perangkat.
library;

import 'dart:convert';
import 'dart:typed_data';

import 'package:cryptography/cryptography.dart';

import '../errors.dart';
import 'hex_codec.dart';

/// Penanda berkas undangan pasangan perangkat (`O&A` -> `C&W`).
const String kPairingInvitationMagic = 'PSRPAIR1';

/// Penanda berkas balasan pasangan perangkat (`C&W` -> `O&A`).
const String kPairingResponseMagic = 'PSRPAIR2';

/// Versi format berkas pairing.
const int kPairingFormatVersion = 1;

/// Nilai `format` di body undangan.
const String kPairingInvitationFormat = 'posarus.pairing.invitation';

/// Nilai `format` di body balasan.
const String kPairingResponseFormat = 'posarus.pairing.response';

/// Batas atas ukuran berkas pairing (undangan/balasan).
const int kPairingMaxFileBytes = 256 * 1024;

/// Panjang `pairing_secret` dalam byte.
const int kPairingSecretLengthBytes = 32;

/// Peran perangkat yang boleh dipasangkan.
const Set<String> kPairingAllowedRoles = <String>{'cashier', 'warehouse'};

/// Kesalahan bentuk berkas pairing atau field wajib yang salah.
class PairingFormatException extends CoreException {
  const PairingFormatException(super.message);
}

/// HMAC balasan tidak cocok dengan `pairing_secret` di DB Utama.
class PairingAuthenticationException extends CoreException {
  const PairingAuthenticationException()
    : super('Berkas balasan perangkat tidak cocok dengan kode pasangan.');
}

/// Undangan pasangan perangkat yang dibuat aplikasi `O&A`.
final class DevicePairingInvitation {
  DevicePairingInvitation({
    required this.deviceId,
    required this.deviceCode,
    required this.allowedRole,
    required this.warehouseId,
    required this.deviceLabel,
    required List<int> pairingSecret,
    required this.createdAt,
  }) : pairingSecret = Uint8List.fromList(pairingSecret);

  /// UUIDv7 baris `paired_devices`.
  final String deviceId;

  /// Prefix nomor invoice (4 karakter alfanumerik).
  final String deviceCode;

  /// `cashier` atau `warehouse`.
  final String allowedRole;

  /// Gudang milik perangkat (FK `warehouses.id`).
  final String warehouseId;

  /// Nama perangkat untuk UI (`null` bila tidak diberi).
  final String? deviceLabel;

  /// Kunci amplop 32 byte; wajib dikosongkan pemanggil setelah selesai.
  final Uint8List pairingSecret;

  /// Waktu undangan dibuat (ISO-8601 UTC).
  final String createdAt;

  /// `pairing_secret` sebagai hex 64 karakter.
  String get pairingSecretHex => bytesToHex(pairingSecret);
}

/// Balasan pasangan perangkat yang sudah lolos HMAC.
final class DevicePairingConfirmation {
  const DevicePairingConfirmation({
    required this.deviceId,
    required this.deviceCode,
    required this.allowedRole,
    required this.signPublicKeyHex,
    required this.respondedAt,
    required this.appVersion,
  });

  final String deviceId;
  final String deviceCode;
  final String allowedRole;

  /// Kunci publik Ed25519 32 byte sebagai hex 64 karakter.
  final String signPublicKeyHex;

  final String respondedAt;
  final String appVersion;
}

/// Menyegel undangan `PSRPAIR1`.
Uint8List encodePairingInvitation(DevicePairingInvitation invitation) {
  _validateInvitationFields(
    deviceId: invitation.deviceId,
    deviceCode: invitation.deviceCode,
    allowedRole: invitation.allowedRole,
    warehouseId: invitation.warehouseId,
    createdAt: invitation.createdAt,
  );
  if (invitation.pairingSecret.length != kPairingSecretLengthBytes) {
    throw const PairingFormatException('pairing_secret harus 32 byte.');
  }
  final body = <String, Object?>{
    'format': kPairingInvitationFormat,
    'format_version': kPairingFormatVersion,
    'device_id': invitation.deviceId,
    'device_code': invitation.deviceCode,
    'allowed_role': invitation.allowedRole,
    'warehouse_id': invitation.warehouseId,
    'device_label': invitation.deviceLabel,
    'pairing_secret': invitation.pairingSecretHex,
    'created_at': invitation.createdAt,
  };
  return _seal(kPairingInvitationMagic, body);
}

/// Membaca undangan `PSRPAIR1` (isi berkas dipercaya karena dibuat `O&A`).
DevicePairingInvitation decodePairingInvitation(List<int> fileBytes) {
  final body = _open(kPairingInvitationMagic, fileBytes);
  if (body['format'] != kPairingInvitationFormat) {
    throw const PairingFormatException('Format undangan tidak dikenal.');
  }
  final deviceId = _requireText(body, 'device_id');
  final deviceCode = _requireText(body, 'device_code');
  final allowedRole = _requireText(body, 'allowed_role');
  final warehouseId = _requireText(body, 'warehouse_id');
  final createdAt = _requireText(body, 'created_at');
  _validateInvitationFields(
    deviceId: deviceId,
    deviceCode: deviceCode,
    allowedRole: allowedRole,
    warehouseId: warehouseId,
    createdAt: createdAt,
  );
  final secret = _requireHex(
    body,
    'pairing_secret',
    kPairingSecretLengthBytes,
  );
  final label = body['device_label'];
  if (label != null && label is! String) {
    throw const PairingFormatException('device_label harus teks.');
  }
  return DevicePairingInvitation(
    deviceId: deviceId,
    deviceCode: deviceCode,
    allowedRole: allowedRole,
    warehouseId: warehouseId,
    deviceLabel: label as String?,
    pairingSecret: secret,
    createdAt: createdAt,
  );
}

/// Menyegel balasan `PSRPAIR2` dengan HMAC atas body tanpa field HMAC.
Future<Uint8List> encodePairingResponse({
  required DevicePairingInvitation invitation,
  required String signPublicKeyHex,
  required String respondedAt,
  required String appVersion,
}) async {
  if (!_publicKeyPattern.hasMatch(signPublicKeyHex)) {
    throw const PairingFormatException('Kunci publik harus hex 64 karakter.');
  }
  final unsigned = <String, Object?>{
    'format': kPairingResponseFormat,
    'format_version': kPairingFormatVersion,
    'device_id': invitation.deviceId,
    'device_code': invitation.deviceCode,
    'allowed_role': invitation.allowedRole,
    'sign_algo': 'ed25519',
    'sign_public_key': signPublicKeyHex,
    'responded_at': respondedAt,
    'app_version': appVersion,
  };
  final hmac = await _hmacHex(
    key: invitation.pairingSecret,
    message: utf8.encode(_canonicalJson(unsigned)),
  );
  return _seal(kPairingResponseMagic, {...unsigned, 'hmac_sha256': hmac});
}

/// Membaca balasan `PSRPAIR2` dan memverifikasi HMAC dengan [pairingSecret].
Future<DevicePairingConfirmation> decodePairingResponse({
  required List<int> fileBytes,
  required List<int> pairingSecret,
}) async {
  if (pairingSecret.length != kPairingSecretLengthBytes) {
    throw const PairingFormatException('pairing_secret harus 32 byte.');
  }
  final body = _open(kPairingResponseMagic, fileBytes);
  if (body['format'] != kPairingResponseFormat) {
    throw const PairingFormatException('Format balasan tidak dikenal.');
  }
  final deviceId = _requireText(body, 'device_id');
  final deviceCode = _requireText(body, 'device_code');
  final allowedRole = _requireText(body, 'allowed_role');
  final publicKeyHex = _requireText(body, 'sign_public_key');
  final respondedAt = _requireText(body, 'responded_at');
  final appVersion = _requireText(body, 'app_version');
  if (body['sign_algo'] != 'ed25519') {
    throw const PairingFormatException('sign_algo tidak dikenal.');
  }
  if (!kPairingAllowedRoles.contains(allowedRole)) {
    throw const PairingFormatException('allowed_role tidak dikenal.');
  }
  if (!_publicKeyPattern.hasMatch(publicKeyHex)) {
    throw const PairingFormatException('Kunci publik harus hex 64 karakter.');
  }
  final hmac = _requireText(body, 'hmac_sha256');
  final unsigned = Map<String, Object?>.from(body)..remove('hmac_sha256');
  final expected = await _hmacHex(
    key: pairingSecret,
    message: utf8.encode(_canonicalJson(unsigned)),
  );
  if (expected != hmac) {
    throw const PairingAuthenticationException();
  }
  return DevicePairingConfirmation(
    deviceId: deviceId,
    deviceCode: deviceCode,
    allowedRole: allowedRole,
    signPublicKeyHex: publicKeyHex,
    respondedAt: respondedAt,
    appVersion: appVersion,
  );
}

/// Membaca body berkas pairing **tanpa** memverifikasi HMAC/tanda tangan.
///
/// Dipakai DB Utama untuk menemukan baris `paired_devices` pemilik berkas
/// sebelum `pairing_secret` dibuka; keputusan menerima berkas tetap menunggu
/// [decodePairingResponse].
Map<String, Object?> readPairingFileBody(List<int> fileBytes) {
  _requireFileSize(fileBytes);
  final bytes = Uint8List.fromList(fileBytes);
  final magic = _readMagic(bytes);
  if (magic != kPairingInvitationMagic && magic != kPairingResponseMagic) {
    throw const PairingFormatException('Berkas bukan berkas pasangan.');
  }
  return Map<String, Object?>.unmodifiable(_parseBody(bytes));
}

final RegExp _deviceCodePattern = RegExp(r'^[0-9A-Za-z]{4}$');
final RegExp _publicKeyPattern = RegExp(r'^[0-9a-f]{64}$');
final RegExp _isoUtcPattern = RegExp(
  r'^\d{4}-\d{2}-\d{2}T\d{2}:\d{2}:\d{2}\.\d{3}Z$',
);

void _validateInvitationFields({
  required String deviceId,
  required String deviceCode,
  required String allowedRole,
  required String warehouseId,
  required String createdAt,
}) {
  if (deviceId.isEmpty) {
    throw const PairingFormatException('device_id wajib diisi.');
  }
  if (!_deviceCodePattern.hasMatch(deviceCode)) {
    throw const PairingFormatException(
      'device_code harus 4 karakter alfanumerik.',
    );
  }
  if (!kPairingAllowedRoles.contains(allowedRole)) {
    throw const PairingFormatException('allowed_role tidak dikenal.');
  }
  if (warehouseId.isEmpty) {
    throw const PairingFormatException('warehouse_id wajib diisi.');
  }
  if (!_isoUtcPattern.hasMatch(createdAt)) {
    throw const PairingFormatException('created_at harus ISO-8601 UTC.');
  }
}

Map<String, Object?> _open(String magic, List<int> fileBytes) {
  _requireFileSize(fileBytes);
  final bytes = Uint8List.fromList(fileBytes);
  if (_readMagic(bytes) != magic) {
    throw PairingFormatException('Berkas bukan $magic.');
  }
  return _parseBody(bytes);
}

void _requireFileSize(List<int> fileBytes) {
  if (fileBytes.isEmpty) {
    throw const PairingFormatException('Berkas pasangan kosong.');
  }
  if (fileBytes.length > kPairingMaxFileBytes) {
    throw const PairingFormatException('Berkas pasangan terlalu besar.');
  }
}

String _readMagic(Uint8List bytes) {
  if (bytes.length < 13) {
    throw const PairingFormatException('Berkas pasangan tidak lengkap.');
  }
  final magicLength = kPairingInvitationMagic.length;
  final magic = utf8.decode(bytes.sublist(0, magicLength));
  if (bytes[magicLength] != kPairingFormatVersion) {
    throw const PairingFormatException('Versi berkas pasangan tidak didukung.');
  }
  return magic;
}

Map<String, Object?> _parseBody(Uint8List bytes) {
  final magicLength = kPairingInvitationMagic.length;
  final length = _readUint32(bytes, magicLength + 1);
  final start = magicLength + 5;
  final end = start + length;
  if (length == 0 || end > bytes.length || end < bytes.length) {
    throw const PairingFormatException('Panjang body berkas pasangan salah.');
  }
  final decoded = jsonDecode(utf8.decode(bytes.sublist(start, end)));
  if (decoded is! Map) {
    throw const PairingFormatException('Body berkas pasangan bukan objek.');
  }
  final body = <String, Object?>{};
  for (final entry in decoded.entries) {
    body[entry.key.toString()] = entry.value;
  }
  if (body['format_version'] != kPairingFormatVersion) {
    throw const PairingFormatException('Versi body tidak didukung.');
  }
  return body;
}

int _readUint32(Uint8List bytes, int offset) {
  if (bytes.length < offset + 4) {
    throw const PairingFormatException('Berkas pasangan tidak lengkap.');
  }
  return (bytes[offset] << 24) |
      (bytes[offset + 1] << 16) |
      (bytes[offset + 2] << 8) |
      bytes[offset + 3];
}

Uint8List _seal(String magic, Map<String, Object?> body) {
  final bodyBytes = utf8.encode(jsonEncode(body));
  final magicBytes = utf8.encode(magic);
  final file = Uint8List(magicBytes.length + 1 + 4 + bodyBytes.length);
  file.setAll(0, magicBytes);
  file[magicBytes.length] = kPairingFormatVersion;
  final length = bodyBytes.length;
  file[magicBytes.length + 1] = (length >> 24) & 0xFF;
  file[magicBytes.length + 2] = (length >> 16) & 0xFF;
  file[magicBytes.length + 3] = (length >> 8) & 0xFF;
  file[magicBytes.length + 4] = length & 0xFF;
  file.setAll(magicBytes.length + 5, bodyBytes);
  return file;
}

String _requireText(Map<String, Object?> body, String field) {
  final value = body[field];
  if (value is! String || value.trim().isEmpty) {
    throw PairingFormatException('$field wajib diisi.');
  }
  return value;
}

List<int> _requireHex(Map<String, Object?> body, String field, int lengthBytes) {
  final text = _requireText(body, field);
  if (text.length != lengthBytes * 2 || !_hexPattern.hasMatch(text)) {
    throw PairingFormatException(
      '$field harus hex ${lengthBytes * 2} karakter.',
    );
  }
  return hexToBytes(text);
}

final RegExp _hexPattern = RegExp(r'^[0-9a-f]+$');

Future<String> _hmacHex({
  required List<int> key,
  required List<int> message,
}) async {
  final mac = await Hmac.sha256().calculateMac(
    message,
    secretKey: SecretKey(key),
  );
  return bytesToHex(mac.bytes);
}

String _canonicalJson(Object? value) => jsonEncode(_canonicalJsonValue(value));

Object? _canonicalJsonValue(Object? value) {
  if (value is Map) {
    final keys = value.keys.map((key) => key.toString()).toList()..sort();
    return {for (final key in keys) key: _canonicalJsonValue(value[key])};
  }
  if (value is List) {
    return [for (final item in value) _canonicalJsonValue(item)];
  }
  return value;
}
