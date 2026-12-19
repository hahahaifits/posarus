/// Kontainer paket backup `.enc`.
///
/// Format biner:
/// ```
/// magic "PSRBAK01" (8 byte)
/// format_version (1 byte)
/// header_length (4 byte, big-endian)
/// header_json (UTF-8)
/// body = nonce(12) || ciphertext || tag(16)
/// ```
/// Header JSON memuat `auth_meta` (hanya pembungkus DEK, tanpa password/DEK
/// mentah) dan versi format. Body dienkripsi AES-256-GCM dengan kunci turunan
/// HKDF-SHA256 dari DEK dan AAD yang mengikat header.
library;

import 'dart:convert';
import 'dart:typed_data';

import '../../core/crypto/aead.dart';
import '../../core/crypto/auth_meta.dart';
import '../../core/crypto/hkdf.dart';
import '../../core/errors.dart';
import 'backup_errors.dart';
import 'backup_io.dart';
import 'backup_manifest.dart';

/// Penanda awal paket backup.
const String kBackupPackageMagic = 'PSRBAK01';

/// Versi format kontainer paket.
const int kBackupPackageFormatVersion = 1;

/// Label HKDF untuk menurunkan kunci enkripsi paket dari DEK.
const String kBackupKeyInfoLabel = 'posarus/backup/package/v1';

/// Penanda format header JSON.
const String kBackupPackageHeaderFormat = 'posarus.backup.package';

/// Batas atas panjang header JSON agar file corrupt tidak memicu alokasi besar.
const int kBackupMaxHeaderBytes = 1024 * 1024;

/// Batas atas panjang manifest JSON di dalam payload terenkripsi.
const int kBackupMaxManifestBytes = 1024 * 1024;

/// Header paket yang sudah divalidasi.
final class BackupPackageHeader {
  const BackupPackageHeader({
    required this.formatVersion,
    required this.authMeta,
    required this.rawBytes,
  });

  /// Versi format kontainer.
  final int formatVersion;

  /// Metadata kunci yang ikut dibungkus di header.
  final AuthMeta authMeta;

  /// Byte header lengkap (magic + versi + panjang + JSON) untuk AAD.
  final Uint8List rawBytes;
}

/// Isi paket yang sudah didekripsi dan divalidasi strukturnya.
final class BackupPackageContents {
  const BackupPackageContents({
    required this.header,
    required this.manifest,
    required this.snapshotBytes,
    required this.dek,
  });

  /// Header paket.
  final BackupPackageHeader header;

  /// Manifest backup.
  final BackupManifest manifest;

  /// Byte snapshot SQLite.
  final Uint8List snapshotBytes;

  /// DEK yang dipakai paket. Pemanggil wajib mengosongkannya.
  final Uint8List dek;
}

/// Encoder/decoder paket `.enc`.
class BackupPackageCodec {
  const BackupPackageCodec({this.aead = const Aead()});

  /// Implementasi AES-256-GCM.
  final Aead aead;

  /// Membungkus snapshot + manifest + auth_meta menjadi paket `.enc`.
  Future<Uint8List> encode({
    required List<int> dek,
    required AuthMeta authMeta,
    required BackupManifest manifest,
    required List<int> snapshotBytes,
  }) async {
    if (dek.length != kAeadKeyLengthBytes) {
      throw const BackupFormatException('DEK paket harus 32 byte.');
    }
    if (snapshotBytes.isEmpty) {
      throw const BackupFormatException('Snapshot backup kosong.');
    }

    final headerJson = jsonEncode(<String, Object?>{
      'format': kBackupPackageHeaderFormat,
      'format_version': kBackupPackageFormatVersion,
      'key_derivation': 'hkdf-sha256',
      'key_info': kBackupKeyInfoLabel,
      'auth_meta': authMeta.toJson(),
    });
    final headerJsonBytes = utf8.encode(headerJson);
    final headerBytes = _composeHeader(headerJsonBytes);

    final manifestBytes = utf8.encode(manifest.toJsonString());
    final payload = Uint8List(
      _uint32Length + manifestBytes.length + snapshotBytes.length,
    );
    _writeUint32(payload, 0, manifestBytes.length);
    payload.setAll(_uint32Length, manifestBytes);
    payload.setAll(_uint32Length + manifestBytes.length, snapshotBytes);

    final key = await hkdfSha256(
      ikm: dek,
      info: utf8.encode(kBackupKeyInfoLabel),
    );
    try {
      final sealed = await aead.encrypt(
        key: key,
        plaintext: payload,
        aad: _aadFor(headerBytes),
      );
      final sealedBytes = sealed.toBytes();
      final package = Uint8List(headerBytes.length + sealedBytes.length);
      package.setAll(0, headerBytes);
      package.setAll(headerBytes.length, sealedBytes);
      return package;
    } finally {
      key.fillRange(0, key.length, 0);
      payload.fillRange(0, payload.length, 0);
    }
  }

  /// Membaca paket, memverifikasi AEAD, lalu mengembalikan isinya.
  ///
  /// Minimal satu dari [packagePassword] atau [packageDekHex] wajib diisi.
  /// Password di-unwrap dari slot `admin` pada `auth_meta` di header paket.
  Future<BackupPackageContents> open({
    required List<int> packageBytes,
    String? packagePassword,
    String? packageDekHex,
    AuthMetaService authMetaService = const AuthMetaService(),
  }) async {
    if (packagePassword == null && packageDekHex == null) {
      throw const BackupKeyRequiredException();
    }

    final parsed = _parseHeader(packageBytes);
    final header = parsed.header;
    final bodyOffset = parsed.bodyOffset;

    Uint8List? dek;
    try {
      dek = await _resolveDek(
        authMeta: header.authMeta,
        packagePassword: packagePassword,
        packageDekHex: packageDekHex,
        authMetaService: authMetaService,
      );

      final key = await hkdfSha256(
        ikm: dek,
        info: utf8.encode(kBackupKeyInfoLabel),
      );
      final Uint8List clear;
      try {
        final sealed = AeadCiphertext.fromBytes(
          packageBytes.sublist(bodyOffset),
        );
        clear = await aead.decrypt(
          key: key,
          sealed: sealed,
          aad: _aadFor(header.rawBytes),
        );
      } on AeadAuthenticationException {
        throw const RestoreAuthenticationException();
      } on AeadFormatException {
        throw const RestoreFormatException('Body paket backup tidak lengkap.');
      } finally {
        key.fillRange(0, key.length, 0);
      }

      try {
        final manifestLength = _readUint32(clear, 0);
        if (manifestLength < 2 ||
            manifestLength > kBackupMaxManifestBytes ||
            _uint32Length + manifestLength >= clear.length) {
          throw const RestoreFormatException('Manifest paket tidak lengkap.');
        }
        final manifestBytes = clear.sublist(
          _uint32Length,
          _uint32Length + manifestLength,
        );
        final snapshot = Uint8List.fromList(
          clear.sublist(_uint32Length + manifestLength),
        );
        final BackupManifest manifest;
        try {
          manifest = BackupManifest.fromJsonString(utf8.decode(manifestBytes));
        } on BackupFormatException catch (error) {
          throw RestoreFormatException(error.message);
        } on FormatException {
          throw const RestoreFormatException(
            'Manifest paket bukan UTF-8 valid.',
          );
        }
        if (snapshot.isEmpty) {
          throw const RestoreFormatException('Snapshot di paket kosong.');
        }
        return BackupPackageContents(
          header: header,
          manifest: manifest,
          snapshotBytes: snapshot,
          dek: dek,
        );
      } finally {
        clear.fillRange(0, clear.length, 0);
      }
    } on RestoreException {
      zeroBytes(dek);
      rethrow;
    } on Object {
      zeroBytes(dek);
      throw const RestoreFormatException('Paket backup tidak dapat dibaca.');
    }
  }

  Future<Uint8List> _resolveDek({
    required AuthMeta authMeta,
    required String? packagePassword,
    required String? packageDekHex,
    required AuthMetaService authMetaService,
  }) async {
    Uint8List? provided;
    if (packageDekHex != null) {
      try {
        provided = hexToBytes(packageDekHex);
      } on FormatException {
        throw const RestoreFormatException('Kunci DEK paket tidak valid.');
      }
      if (provided.length != kAeadKeyLengthBytes) {
        zeroBytes(provided);
        throw const RestoreFormatException('Kunci DEK paket harus 32 byte.');
      }
    }

    if (packagePassword == null) {
      return provided!;
    }

    final Uint8List unwrapped;
    try {
      unwrapped = await authMetaService.unwrapDek(
        meta: authMeta,
        slot: kSlotAdmin,
        secret: packagePassword,
      );
    } on AuthenticationFailedException {
      zeroBytes(provided);
      throw const RestoreAuthenticationException();
    } on CoreException {
      zeroBytes(provided);
      throw const RestoreFormatException(
        'Slot admin pada auth_meta paket tidak valid.',
      );
    }

    if (provided != null) {
      final matches = constantTimeEqualsBytes(unwrapped, provided);
      zeroBytes(provided);
      if (!matches) {
        zeroBytes(unwrapped);
        throw const RestoreAuthenticationException();
      }
    }
    return unwrapped;
  }
}

const int _uint32Length = 4;
const int _magicLength = 8;
const int _fixedHeaderLength = _magicLength + 1 + _uint32Length;

final class _ParsedHeader {
  const _ParsedHeader({required this.header, required this.bodyOffset});

  final BackupPackageHeader header;
  final int bodyOffset;
}

_ParsedHeader _parseHeader(List<int> packageBytes) {
  if (packageBytes.length < _fixedHeaderLength + kAeadNonceLengthBytes) {
    throw const RestoreFormatException('Paket backup terlalu pendek.');
  }
  final magic = ascii.decode(packageBytes.sublist(0, _magicLength));
  if (magic != kBackupPackageMagic) {
    throw const RestoreFormatException('Penanda paket backup tidak dikenal.');
  }
  final formatVersion = packageBytes[_magicLength];
  if (formatVersion != kBackupPackageFormatVersion) {
    throw const RestoreFormatException('Versi format paket tidak didukung.');
  }
  final headerLength = _readUint32(packageBytes, _magicLength + 1);
  final headerEnd = _fixedHeaderLength + headerLength;
  if (headerLength < 2 ||
      headerLength > kBackupMaxHeaderBytes ||
      headerEnd > packageBytes.length ||
      headerEnd + kAeadNonceLengthBytes + kAeadTagLengthBytes >
          packageBytes.length) {
    throw const RestoreFormatException('Header paket backup tidak lengkap.');
  }

  final headerJsonBytes = packageBytes.sublist(_fixedHeaderLength, headerEnd);
  final Object? decoded;
  try {
    decoded = jsonDecode(utf8.decode(headerJsonBytes));
  } on FormatException {
    throw const RestoreFormatException('Header paket bukan JSON valid.');
  }
  if (decoded is! Map) {
    throw const RestoreFormatException('Header paket harus objek JSON.');
  }
  final json = Map<String, Object?>.from(decoded);
  if (json['format'] != kBackupPackageHeaderFormat) {
    throw const RestoreFormatException('Format header paket tidak dikenal.');
  }
  if (json['format_version'] is! int ||
      json['format_version'] != kBackupPackageFormatVersion) {
    throw const RestoreFormatException('Versi header paket tidak didukung.');
  }
  if (json['key_info'] != kBackupKeyInfoLabel) {
    throw const RestoreFormatException('Label kunci paket tidak didukung.');
  }
  final authMetaRaw = json['auth_meta'];
  if (authMetaRaw is! Map) {
    throw const RestoreFormatException('auth_meta di paket tidak lengkap.');
  }

  final AuthMeta authMeta;
  try {
    authMeta = AuthMeta.fromJson(Map<String, Object?>.from(authMetaRaw));
  } on CoreException {
    throw const RestoreFormatException('auth_meta di paket tidak valid.');
  }

  return _ParsedHeader(
    header: BackupPackageHeader(
      formatVersion: formatVersion,
      authMeta: authMeta,
      rawBytes: Uint8List.fromList(packageBytes.sublist(0, headerEnd)),
    ),
    bodyOffset: headerEnd,
  );
}

Uint8List _composeHeader(List<int> headerJsonBytes) {
  final header = Uint8List(_fixedHeaderLength + headerJsonBytes.length);
  header.setAll(0, ascii.encode(kBackupPackageMagic));
  header[_magicLength] = kBackupPackageFormatVersion;
  _writeUint32(header, _magicLength + 1, headerJsonBytes.length);
  header.setAll(_fixedHeaderLength, headerJsonBytes);
  return header;
}

Uint8List _aadFor(Uint8List headerBytes) {
  final prefix = utf8.encode('$kBackupKeyInfoLabel\u0000');
  final aad = Uint8List(prefix.length + headerBytes.length);
  aad.setAll(0, prefix);
  aad.setAll(prefix.length, headerBytes);
  return aad;
}

void _writeUint32(Uint8List target, int offset, int value) {
  target[offset] = (value >> 24) & 0xFF;
  target[offset + 1] = (value >> 16) & 0xFF;
  target[offset + 2] = (value >> 8) & 0xFF;
  target[offset + 3] = value & 0xFF;
}

int _readUint32(List<int> source, int offset) {
  if (offset + _uint32Length > source.length) {
    throw const RestoreFormatException('Data paket backup terpotong.');
  }
  return (source[offset] << 24) |
      (source[offset + 1] << 16) |
      (source[offset + 2] << 8) |
      source[offset + 3];
}
