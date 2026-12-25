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
/// `PSRPAIR1` dibuat DB Utama dan memuat `pairing_secret` 32 byte (hex) serta
/// kunci publik Ed25519 identitas instalasi `O&A` (`owner_sign_public_key`,
/// opsional untuk berkas lama). `PSRPAIR2` dibuat perangkat `C&W` dan memuat
/// kunci publik Ed25519 + HMAC SHA-256 atas body tanpa field `hmac_sha256`,
/// sehingga DB Utama bisa menolak berkas yang bukan dibuat oleh pemegang
/// `pairing_secret`. Modul ini tidak menyimpan, mencetak, atau menurunkan kunci
/// privat perangkat/`O&A`.
library;

import 'dart:convert';
import 'dart:typed_data';

import 'package:cryptography/cryptography.dart';

import '../errors.dart';
import '../utils/invoice_gen.dart';
import 'hex_codec.dart';
import 'kdf.dart';
import 'pin_service.dart';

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

/// Nilai `algo` untuk verifier PIN undangan.
const String kPairingPinAlgo = kPbkdf2HmacSha256;

/// Batas durasi sesi perangkat `C&W` (menit) yang boleh dibawa undangan.
const int kPairingMinSessionMinutes = 1;
const int kPairingMaxSessionMinutes = 720;

/// Satu staf resmi yang ikut di undangan (tanpa hash PIN DB Utama).
///
/// PIN login `C&W` dibuat ulang di perangkat dengan KDF cepat; undangan hanya
/// membawa identitas yang sudah dibuat di Kelola Staf `O&A`.
final class PairingStaffMember {
  const PairingStaffMember({
    required this.id,
    required this.name,
    required this.role,
  });

  final String id;
  final String name;
  final String role;
}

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
    required List<PairingStaffMember> staff,
    required this.sessionTimeoutMinutes,
    required List<int> pairingPinSalt,
    required List<int> pairingPinHash,
    this.pairingPinIterations = kCwPinPbkdf2Iterations,
    this.ownerSignPublicKeyHex,
    this.storeTimezone,
  }) : pairingSecret = Uint8List.fromList(pairingSecret),
       staff = List<PairingStaffMember>.unmodifiable(staff),
       pairingPinSalt = Uint8List.fromList(pairingPinSalt),
       pairingPinHash = Uint8List.fromList(pairingPinHash);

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

  /// Staf resmi Kelola Staf `O&A` yang boleh memakai perangkat ini.
  ///
  /// Undangan hanya membawa identitas; hash PIN DB Utama tidak pernah ikut.
  final List<PairingStaffMember> staff;

  /// Durasi sesi `C&W` yang ditetapkan Admin/Pemilik (menit).
  final int sessionTimeoutMinutes;

  /// Salt verifier "PIN pairing" 16 byte.
  final Uint8List pairingPinSalt;

  /// Hash verifier "PIN pairing" 32 byte (PBKDF2 cepat).
  final Uint8List pairingPinHash;

  /// Jumlah iterasi verifier PIN pairing (dikunci 25.000).
  final int pairingPinIterations;

  /// Salt verifier sebagai hex 32 karakter.
  String get pairingPinSaltHex => bytesToHex(pairingPinSalt);

  /// Hash verifier sebagai hex 64 karakter.
  String get pairingPinHashHex => bytesToHex(pairingPinHash);

  /// Kunci publik Ed25519 instalasi `O&A` sebagai hex 64 karakter.
  ///
  /// Kunci privatnya hanya hidup di penyimpanan aman `O&A`; undangan membawa
  /// kunci publik supaya perangkat `C&W` bisa memverifikasi paket katalog balik
  /// yang ditandatangani identitas instalasi `O&A` (ADR `0006` §7).
  /// `null` pada undangan lama/tes yang belum menyiapkan kunci.
  final String? ownerSignPublicKeyHex;

  /// Zona waktu toko `O&A` (`settings.store_timezone`) saat undangan dibuat.
  ///
  /// `C&W` memakainya untuk menghitung tanggal kerja lokal sebelum paket
  /// katalog pertama tiba. `null` pada undangan versi lama.
  final String? storeTimezone;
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
    staff: invitation.staff,
    sessionTimeoutMinutes: invitation.sessionTimeoutMinutes,
    pairingPinSalt: invitation.pairingPinSalt,
    pairingPinHash: invitation.pairingPinHash,
    pairingPinIterations: invitation.pairingPinIterations,
  );
  if (invitation.pairingSecret.length != kPairingSecretLengthBytes) {
    throw const PairingFormatException('pairing_secret harus 32 byte.');
  }
  final ownerKey = invitation.ownerSignPublicKeyHex;
  if (ownerKey != null && !_publicKeyPattern.hasMatch(ownerKey)) {
    throw const PairingFormatException(
      'owner_sign_public_key harus hex 64 karakter.',
    );
  }
  final storeTimezone = invitation.storeTimezone;
  if (storeTimezone != null) {
    _requireValidTimezone(storeTimezone);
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
    'session_timeout_minutes': invitation.sessionTimeoutMinutes,
    'owner_sign_public_key': ?ownerKey,
    'store_timezone': ?storeTimezone,
    'staff': [
      for (final member in invitation.staff)
        {'id': member.id, 'name': member.name, 'role': member.role},
    ],
    'pairing_pin': {
      'algo': kPairingPinAlgo,
      'iterations': invitation.pairingPinIterations,
      'salt': invitation.pairingPinSaltHex,
      'hash': invitation.pairingPinHashHex,
    },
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
  final staff = _readStaff(body, allowedRole);
  final sessionTimeout = _readSessionTimeout(body);
  final pin = _readPairingPin(body);
  _validateInvitationFields(
    deviceId: deviceId,
    deviceCode: deviceCode,
    allowedRole: allowedRole,
    warehouseId: warehouseId,
    createdAt: createdAt,
    staff: staff,
    sessionTimeoutMinutes: sessionTimeout,
    pairingPinSalt: pin.salt,
    pairingPinHash: pin.hash,
    pairingPinIterations: pin.iterations,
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
  final ownerKey = body['owner_sign_public_key'];
  if (ownerKey != null &&
      (ownerKey is! String || !_publicKeyPattern.hasMatch(ownerKey))) {
    throw const PairingFormatException(
      'owner_sign_public_key harus hex 64 karakter.',
    );
  }
  final storeTimezone = body['store_timezone'];
  if (storeTimezone != null) {
    if (storeTimezone is! String) {
      throw const PairingFormatException('store_timezone harus teks.');
    }
    _requireValidTimezone(storeTimezone);
  }
  return DevicePairingInvitation(
    deviceId: deviceId,
    deviceCode: deviceCode,
    allowedRole: allowedRole,
    warehouseId: warehouseId,
    deviceLabel: label as String?,
    pairingSecret: secret,
    createdAt: createdAt,
    staff: staff,
    sessionTimeoutMinutes: sessionTimeout,
    pairingPinSalt: pin.salt,
    pairingPinHash: pin.hash,
    pairingPinIterations: pin.iterations,
    ownerSignPublicKeyHex: ownerKey as String?,
    storeTimezone: storeTimezone as String?,
  );
}

/// Menyegel balasan `PSRPAIR2` dengan HMAC atas body tanpa field HMAC.
Future<Uint8List> encodePairingResponse({
  required DevicePairingInvitation invitation,
  required String signPublicKeyHex,
  required String respondedAt,
  required String appVersion,
}) => encodePairingResponseForIdentity(
  deviceId: invitation.deviceId,
  deviceCode: invitation.deviceCode,
  allowedRole: invitation.allowedRole,
  pairingSecret: invitation.pairingSecret,
  signPublicKeyHex: signPublicKeyHex,
  respondedAt: respondedAt,
  appVersion: appVersion,
);

/// Menyegel balasan `PSRPAIR2` dari identitas perangkat tersimpan di `C&W`.
///
/// Dipakai saat perangkat mengekspor ulang balasan tanpa membuka undangan
/// `PSRPAIR1` lagi (mis. berkas balasan hilang sebelum diimpor `O&A`).
Future<Uint8List> encodePairingResponseForIdentity({
  required String deviceId,
  required String deviceCode,
  required String allowedRole,
  required List<int> pairingSecret,
  required String signPublicKeyHex,
  required String respondedAt,
  required String appVersion,
}) async {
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
  if (pairingSecret.length != kPairingSecretLengthBytes) {
    throw const PairingFormatException('pairing_secret harus 32 byte.');
  }
  if (!_publicKeyPattern.hasMatch(signPublicKeyHex)) {
    throw const PairingFormatException('Kunci publik harus hex 64 karakter.');
  }
  if (!_isoUtcPattern.hasMatch(respondedAt)) {
    throw const PairingFormatException('responded_at harus ISO-8601 UTC.');
  }
  final unsigned = <String, Object?>{
    'format': kPairingResponseFormat,
    'format_version': kPairingFormatVersion,
    'device_id': deviceId,
    'device_code': deviceCode,
    'allowed_role': allowedRole,
    'sign_algo': 'ed25519',
    'sign_public_key': signPublicKeyHex,
    'responded_at': respondedAt,
    'app_version': appVersion,
  };
  final hmac = await _hmacHex(
    key: pairingSecret,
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

/// Menolak `store_timezone` yang tidak bisa dipakai menghitung tanggal kerja.
void _requireValidTimezone(String value) {
  if (value.trim().isEmpty) {
    throw const PairingFormatException('store_timezone wajib diisi.');
  }
  try {
    StoreOffset.parse(value);
  } on ArgumentError {
    throw const PairingFormatException('store_timezone tidak dikenal.');
  }
}

void _validateInvitationFields({
  required String deviceId,
  required String deviceCode,
  required String allowedRole,
  required String warehouseId,
  required String createdAt,
  required List<PairingStaffMember> staff,
  required int sessionTimeoutMinutes,
  required List<int> pairingPinSalt,
  required List<int> pairingPinHash,
  required int pairingPinIterations,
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
  _validateStaff(staff, allowedRole);
  if (sessionTimeoutMinutes < kPairingMinSessionMinutes ||
      sessionTimeoutMinutes > kPairingMaxSessionMinutes) {
    throw const PairingFormatException(
      'session_timeout_minutes harus 1-720 menit.',
    );
  }
  if (pairingPinIterations != kCwPinPbkdf2Iterations) {
    throw const PairingFormatException(
      'Iterasi PIN undangan harus $kCwPinPbkdf2Iterations.',
    );
  }
  if (pairingPinSalt.length != kPinSaltLengthBytes) {
    throw const PairingFormatException('Salt PIN undangan harus 16 byte.');
  }
  if (pairingPinHash.length != kPinHashLengthBytes) {
    throw const PairingFormatException('Hash PIN undangan harus 32 byte.');
  }
}

void _validateStaff(List<PairingStaffMember> staff, String allowedRole) {
  if (staff.isEmpty) {
    throw const PairingFormatException(
      'Undangan wajib memuat minimal satu staf resmi.',
    );
  }
  final ids = <String>{};
  final names = <String>{};
  for (final member in staff) {
    final id = member.id.trim();
    final name = member.name.trim();
    if (id.isEmpty || name.isEmpty) {
      throw const PairingFormatException('id/nama staf wajib diisi.');
    }
    if (member.role != allowedRole) {
      throw const PairingFormatException(
        'Peran staf undangan harus sama dengan allowed_role.',
      );
    }
    if (!ids.add(id)) {
      throw const PairingFormatException('id staf undangan ganda.');
    }
    if (!names.add(name)) {
      throw const PairingFormatException('nama staf undangan ganda.');
    }
  }
}

List<PairingStaffMember> _readStaff(
  Map<String, Object?> body,
  String allowedRole,
) {
  final raw = body['staff'];
  if (raw is! List || raw.isEmpty) {
    throw const PairingFormatException(
      'Undangan versi lama tanpa daftar staf. Buat undangan baru.',
    );
  }
  final out = <PairingStaffMember>[];
  for (final item in raw) {
    if (item is! Map) {
      throw const PairingFormatException('staff harus daftar objek.');
    }
    final id = item['id'];
    final name = item['name'];
    final role = item['role'];
    if (id is! String || name is! String || role is! String) {
      throw const PairingFormatException(
        'Setiap staf wajib punya id, name, dan role teks.',
      );
    }
    if (role != allowedRole) {
      throw const PairingFormatException(
        'Peran staf undangan harus sama dengan allowed_role.',
      );
    }
    out.add(PairingStaffMember(id: id, name: name, role: role));
  }
  return out;
}

int _readSessionTimeout(Map<String, Object?> body) {
  final raw = body['session_timeout_minutes'];
  if (raw is! int) {
    throw const PairingFormatException(
      'session_timeout_minutes wajib berupa bilangan bulat.',
    );
  }
  return raw;
}

final class _PairingPinData {
  const _PairingPinData({
    required this.salt,
    required this.hash,
    required this.iterations,
  });

  final List<int> salt;
  final List<int> hash;
  final int iterations;
}

_PairingPinData _readPairingPin(Map<String, Object?> body) {
  final raw = body['pairing_pin'];
  if (raw is! Map) {
    throw const PairingFormatException(
      'Undangan versi lama tanpa PIN pairing. Buat undangan baru.',
    );
  }
  if (raw['algo'] != kPairingPinAlgo) {
    throw const PairingFormatException('algo PIN undangan tidak dikenal.');
  }
  final iterations = raw['iterations'];
  if (iterations is! int) {
    throw const PairingFormatException(
      'iterations PIN undangan wajib bilangan bulat.',
    );
  }
  final saltText = raw['salt'];
  final hashText = raw['hash'];
  if (saltText is! String || hashText is! String) {
    throw const PairingFormatException('salt/hash PIN undangan wajib teks.');
  }
  final salt = _parseHexField(saltText, 'salt PIN undangan', kPinSaltLengthBytes);
  final hash = _parseHexField(hashText, 'hash PIN undangan', kPinHashLengthBytes);
  return _PairingPinData(salt: salt, hash: hash, iterations: iterations);
}

List<int> _parseHexField(String text, String field, int lengthBytes) {
  if (text.length != lengthBytes * 2 || !_hexPattern.hasMatch(text)) {
    throw PairingFormatException(
      '$field harus hex ${lengthBytes * 2} karakter.',
    );
  }
  return hexToBytes(text);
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
