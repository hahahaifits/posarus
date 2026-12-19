/// Model, serialisasi, dan alur simpan `auth_meta.json`.
///
/// File ini hanya berisi parameter KDF, salt, nonce, ciphertext pembungkus DEK,
/// dan tag. Tidak ada password, PIN, recovery key, atau DEK mentah. Ciphertext
/// slot diikat ke nama slot dan versi skema melalui AAD AES-GCM.
library;

import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import '../errors.dart';
import 'aead.dart';
import 'hkdf.dart';
import 'kdf.dart';

/// Versi format `auth_meta.json`.
const int kAuthMetaSchemaVersion = 1;

/// Nama slot password admin.
const String kSlotAdmin = 'admin';

/// Nama slot recovery key.
const String kSlotRecovery = 'recovery';

/// Kesalahan format/isi `auth_meta.json`.
class AuthMetaException extends CoreException {
  const AuthMetaException(super.message);
}

/// Kesalahan autentikasi slot.
///
/// Pesan generik agar password/recovery key yang salah tidak bisa dibedakan
/// dari data yang rusak.
class AuthenticationFailedException extends CoreException {
  const AuthenticationFailedException()
    : super('Autentikasi gagal: password atau recovery key salah.');
}

/// Satu slot pembungkus DEK.
class KeySlot {
  KeySlot({
    required this.slot,
    required List<int> nonce,
    required List<int> ciphertext,
    required List<int> tag,
  }) : nonce = Uint8List.fromList(nonce),
       ciphertext = Uint8List.fromList(ciphertext),
       tag = Uint8List.fromList(tag) {
    if (slot != kSlotAdmin && slot != kSlotRecovery) {
      throw const AuthMetaException('Nama key slot tidak dikenal.');
    }
    if (this.nonce.length != kAeadNonceLengthBytes) {
      throw const AuthMetaException('Nonce key slot harus 12 byte.');
    }
    if (this.tag.length != kAeadTagLengthBytes) {
      throw const AuthMetaException('Tag key slot harus 16 byte.');
    }
    if (this.ciphertext.length != kDerivedKeyLengthBytes) {
      throw const AuthMetaException('Ciphertext DEK harus 32 byte.');
    }
  }

  /// Nama slot: [kSlotAdmin] atau [kSlotRecovery].
  final String slot;

  /// Nonce AES-GCM untuk slot ini.
  final Uint8List nonce;

  /// DEK terenkripsi.
  final Uint8List ciphertext;

  /// Tag autentikasi AES-GCM.
  final Uint8List tag;

  /// Membaca slot dari map JSON.
  factory KeySlot.fromJson(String slot, Map<String, Object?> json) {
    final nonce = json['nonce'];
    final ciphertext = json['ciphertext'];
    final tag = json['tag'];
    if (nonce is! String || ciphertext is! String || tag is! String) {
      throw const AuthMetaException('Format key slot tidak valid.');
    }
    try {
      return KeySlot(
        slot: slot,
        nonce: base64Decode(nonce),
        ciphertext: base64Decode(ciphertext),
        tag: base64Decode(tag),
      );
    } on FormatException {
      throw const AuthMetaException('Key slot memuat base64 yang tidak valid.');
    }
  }

  /// Mengubah slot menjadi map JSON.
  Map<String, Object?> toJson() => <String, Object?>{
    'nonce': base64Encode(nonce),
    'ciphertext': base64Encode(ciphertext),
    'tag': base64Encode(tag),
  };
}

/// Isi lengkap `auth_meta.json`.
class AuthMeta {
  AuthMeta({
    required this.kdfParams,
    required Map<String, KeySlot> keySlots,
    this.schemaVersion = kAuthMetaSchemaVersion,
  }) : keySlots = Map<String, KeySlot>.unmodifiable(keySlots) {
    if (schemaVersion != kAuthMetaSchemaVersion) {
      throw const AuthMetaException('Versi schema auth_meta tidak didukung.');
    }
    if (!this.keySlots.containsKey(kSlotAdmin) ||
        !this.keySlots.containsKey(kSlotRecovery)) {
      throw const AuthMetaException(
        'auth_meta wajib memiliki slot admin dan recovery.',
      );
    }
    for (final entry in this.keySlots.entries) {
      if (entry.key != entry.value.slot) {
        throw const AuthMetaException('Nama key slot tidak konsisten.');
      }
    }
  }

  /// Versi format file.
  final int schemaVersion;

  /// Parameter KDF yang dipakai kedua slot.
  final KdfParams kdfParams;

  /// Slot `admin` dan `recovery`.
  final Map<String, KeySlot> keySlots;

  /// Nama algoritma KDF.
  String get kdfAlgo => kdfParams.algo;

  /// Jumlah iterasi KDF.
  int get kdfIterations => kdfParams.iterations;

  /// Salt KDF.
  Uint8List get kdfSalt => kdfParams.salt;

  /// True bila slot admin tersedia.
  bool get hasAdmin => keySlots.containsKey(kSlotAdmin);

  /// True bila slot recovery tersedia.
  bool get hasRecovery => keySlots.containsKey(kSlotRecovery);

  /// Mengambil slot berdasarkan nama.
  KeySlot slot(String name) {
    final value = keySlots[name];
    if (value == null) {
      throw const AuthMetaException('Key slot yang diminta tidak ditemukan.');
    }
    return value;
  }

  /// Membaca `auth_meta.json` dari map JSON.
  factory AuthMeta.fromJson(Map<String, Object?> json) {
    final schemaVersion = json['schema_version'];
    final slotsRaw = json['key_slots'];
    if (schemaVersion is! int || slotsRaw is! Map) {
      throw const AuthMetaException('Format auth_meta tidak valid.');
    }
    final params = KdfParams.fromJson(json);
    final slots = <String, KeySlot>{};
    for (final entry in slotsRaw.entries) {
      final name = entry.key;
      final value = entry.value;
      if (name is! String || value is! Map) {
        throw const AuthMetaException('Format key slot tidak valid.');
      }
      slots[name] = KeySlot.fromJson(name, Map<String, Object?>.from(value));
    }
    return AuthMeta(
      schemaVersion: schemaVersion,
      kdfParams: params,
      keySlots: slots,
    );
  }

  /// Membaca `auth_meta.json` dari string.
  factory AuthMeta.fromJsonString(String source) {
    final Object? decoded;
    try {
      decoded = jsonDecode(source);
    } on FormatException {
      throw const AuthMetaException('auth_meta.json bukan JSON yang valid.');
    }
    if (decoded is! Map) {
      throw const AuthMetaException('auth_meta.json harus berupa objek JSON.');
    }
    return AuthMeta.fromJson(Map<String, Object?>.from(decoded));
  }

  /// Mengubah auth_meta menjadi map JSON.
  Map<String, Object?> toJson() => <String, Object?>{
    'schema_version': schemaVersion,
    ...kdfParams.toJson(),
    'key_slots': <String, Object?>{
      for (final entry in keySlots.entries) entry.key: entry.value.toJson(),
    },
  };

  /// Mengubah auth_meta menjadi string JSON yang mudah dibaca.
  String toJsonString() => const JsonEncoder.withIndent('  ').convert(toJson());
}

/// AAD mengikat ciphertext ke versi format dan nama slot tanpa mengubah JSON.
Uint8List _slotAad(int schemaVersion, String slot) => Uint8List.fromList(
  utf8.encode('posarus/auth_meta/slot/v1\u0000$schemaVersion\u0000$slot'),
);

bool _constantTimeEquals(List<int> a, List<int> b) {
  var difference = a.length ^ b.length;
  final maxLength = a.length > b.length ? a.length : b.length;
  for (var i = 0; i < maxLength; i++) {
    final left = i < a.length ? a[i] : 0;
    final right = i < b.length ? b[i] : 0;
    difference |= left ^ right;
  }
  return difference == 0;
}

/// Layanan pembungkusan/penurunan DEK dari slot.
class AuthMetaService {
  const AuthMetaService({this.aead = const Aead()});

  /// Implementasi AES-GCM yang dipakai.
  final Aead aead;

  Future<HkdfKeys> _deriveKeys(KdfParams params, String secret) async {
    final masterKey = await deriveKeyFromPasswordInBackground(
      password: secret,
      salt: params.salt,
      iterations: params.iterations,
    );
    try {
      return await deriveKekAndAuthKey(masterKey: masterKey, salt: params.salt);
    } finally {
      masterKey.fillRange(0, masterKey.length, 0);
    }
  }

  Future<KeySlot> _wrapSlot({
    required KdfParams params,
    required int schemaVersion,
    required String slot,
    required String secret,
    required List<int> dek,
  }) async {
    final keys = await _deriveKeys(params, secret);
    try {
      final sealed = await aead.encrypt(
        key: keys.kek,
        plaintext: dek,
        aad: _slotAad(schemaVersion, slot),
      );
      return KeySlot(
        slot: slot,
        nonce: sealed.nonce,
        ciphertext: sealed.ciphertext,
        tag: sealed.tag,
      );
    } finally {
      keys.kek.fillRange(0, keys.kek.length, 0);
      keys.authKey.fillRange(0, keys.authKey.length, 0);
    }
  }

  Future<Uint8List> _unwrapSlot({
    required AuthMeta meta,
    required String slot,
    required String secret,
  }) async {
    final keys = await _deriveKeys(meta.kdfParams, secret);
    try {
      final keySlot = meta.slot(slot);
      final clear = await aead.decrypt(
        key: keys.kek,
        sealed: AeadCiphertext(
          nonce: keySlot.nonce,
          ciphertext: keySlot.ciphertext,
          tag: keySlot.tag,
        ),
        aad: _slotAad(meta.schemaVersion, slot),
      );
      if (clear.length != kDerivedKeyLengthBytes) {
        clear.fillRange(0, clear.length, 0);
        throw const AuthenticationFailedException();
      }
      return clear;
    } on AeadAuthenticationException {
      // AES-GCM memverifikasi tag secara constant-time di dalam paket kripto.
      throw const AuthenticationFailedException();
    } finally {
      keys.kek.fillRange(0, keys.kek.length, 0);
      keys.authKey.fillRange(0, keys.authKey.length, 0);
    }
  }

  /// Membuat `auth_meta` baru untuk [dek] dengan dua slot.
  Future<AuthMeta> create({
    required String adminPassword,
    required String recoveryKey,
    required List<int> dek,
    int iterations = kPbkdf2DefaultIterations,
  }) async {
    if (adminPassword.isEmpty) {
      throw ArgumentError('Password admin tidak boleh kosong.');
    }
    if (recoveryKey.isEmpty) {
      throw ArgumentError('Recovery key tidak boleh kosong.');
    }
    if (dek.length != kDerivedKeyLengthBytes) {
      throw ArgumentError('DEK harus 32 byte.');
    }
    if (iterations < 1) {
      throw ArgumentError('Jumlah iterasi KDF harus >= 1.');
    }
    final params = KdfParams(
      algo: kPbkdf2HmacSha256,
      iterations: iterations,
      salt: generateKdfSalt(),
    );
    final slots = await Future.wait(<Future<KeySlot>>[
      _wrapSlot(
        params: params,
        schemaVersion: kAuthMetaSchemaVersion,
        slot: kSlotAdmin,
        secret: adminPassword,
        dek: dek,
      ),
      _wrapSlot(
        params: params,
        schemaVersion: kAuthMetaSchemaVersion,
        slot: kSlotRecovery,
        secret: recoveryKey,
        dek: dek,
      ),
    ]);
    return AuthMeta(
      kdfParams: params,
      keySlots: <String, KeySlot>{
        kSlotAdmin: slots[0],
        kSlotRecovery: slots[1],
      },
    );
  }

  /// Membuka slot [slot] dengan [secret] dan mengembalikan DEK.
  ///
  /// Password/recovery key yang salah wajib menjadi
  /// [AuthenticationFailedException] tanpa membocorkan input.
  Future<Uint8List> unwrapDek({
    required AuthMeta meta,
    required String slot,
    required String secret,
  }) async {
    if (slot != kSlotAdmin && slot != kSlotRecovery) {
      throw ArgumentError('Nama key slot tidak dikenal.');
    }
    if (!meta.keySlots.containsKey(slot)) {
      throw const AuthMetaException('Key slot yang diminta tidak ditemukan.');
    }
    if (secret.isEmpty) {
      throw ArgumentError('Secret tidak boleh kosong.');
    }
    return _unwrapSlot(meta: meta, slot: slot, secret: secret);
  }

  /// Mengganti password admin tanpa mengganti DEK atau slot recovery.
  Future<AuthMeta> changePassword({
    required AuthMeta meta,
    required String oldPassword,
    required String newPassword,
  }) async {
    if (oldPassword.isEmpty || newPassword.isEmpty) {
      throw ArgumentError('Password lama dan baru tidak boleh kosong.');
    }
    final dek = await unwrapDek(
      meta: meta,
      slot: kSlotAdmin,
      secret: oldPassword,
    );
    try {
      final adminSlot = await _wrapSlot(
        params: meta.kdfParams,
        schemaVersion: meta.schemaVersion,
        slot: kSlotAdmin,
        secret: newPassword,
        dek: dek,
      );
      return AuthMeta(
        schemaVersion: meta.schemaVersion,
        kdfParams: meta.kdfParams,
        keySlots: <String, KeySlot>{
          kSlotAdmin: adminSlot,
          kSlotRecovery: meta.slot(kSlotRecovery),
        },
      );
    } finally {
      dek.fillRange(0, dek.length, 0);
    }
  }

  /// Memverifikasi kedua kredensial lalu membungkus [newDek] di kedua slot.
  Future<AuthMeta> rotateDek({
    required AuthMeta meta,
    required String adminPassword,
    required String recoveryKey,
    required List<int> newDek,
  }) async {
    if (adminPassword.isEmpty || recoveryKey.isEmpty) {
      throw ArgumentError('Password admin dan recovery key wajib diisi.');
    }
    if (newDek.length != kDerivedKeyLengthBytes) {
      throw ArgumentError('DEK baru harus 32 byte.');
    }
    Uint8List? adminDek;
    Uint8List? recoveryDek;
    try {
      adminDek = await unwrapDek(
        meta: meta,
        slot: kSlotAdmin,
        secret: adminPassword,
      );
      recoveryDek = await unwrapDek(
        meta: meta,
        slot: kSlotRecovery,
        secret: recoveryKey,
      );
      if (!_constantTimeEquals(adminDek, recoveryDek)) {
        throw const AuthenticationFailedException();
      }
      if (_constantTimeEquals(adminDek, newDek)) {
        throw ArgumentError('DEK baru harus berbeda dari DEK lama.');
      }
      final slots = await Future.wait(<Future<KeySlot>>[
        _wrapSlot(
          params: meta.kdfParams,
          schemaVersion: meta.schemaVersion,
          slot: kSlotAdmin,
          secret: adminPassword,
          dek: newDek,
        ),
        _wrapSlot(
          params: meta.kdfParams,
          schemaVersion: meta.schemaVersion,
          slot: kSlotRecovery,
          secret: recoveryKey,
          dek: newDek,
        ),
      ]);
      return AuthMeta(
        schemaVersion: meta.schemaVersion,
        kdfParams: meta.kdfParams,
        keySlots: <String, KeySlot>{
          kSlotAdmin: slots[0],
          kSlotRecovery: slots[1],
        },
      );
    } finally {
      adminDek?.fillRange(0, adminDek.length, 0);
      recoveryDek?.fillRange(0, recoveryDek.length, 0);
    }
  }
}

/// Menyimpan [meta] secara atomik: tulis dan flush file temp lalu rename.
///
/// File temp dibersihkan pada setiap kegagalan. Target lama tidak dihapus atau
/// dipindahkan sebelum `rename` berhasil, sehingga kegagalan membuat file lama
/// tetap utuh.
Future<void> saveAuthMetaAtomically(String path, AuthMeta meta) async {
  final target = File(path);
  final parent = target.parent;
  if (!await parent.exists()) {
    await parent.create(recursive: true);
  }
  final temp = File('$path.tmp');
  try {
    await temp.writeAsString(meta.toJsonString(), flush: true);
    await temp.rename(path);
  } finally {
    if (await temp.exists()) {
      await temp.delete();
    }
  }
}

/// Membaca `auth_meta.json` dari [path].
Future<AuthMeta> loadAuthMeta(String path) async {
  final file = File(path);
  if (!await file.exists()) {
    throw const AuthMetaException('File auth_meta.json tidak ditemukan.');
  }
  return AuthMeta.fromJsonString(await file.readAsString());
}

/// Hasil evaluasi kekuatan password.
class PasswordStrength {
  const PasswordStrength({required this.score, required this.issues});

  /// Skor 0-4.
  final int score;

  /// Daftar masalah yang perlu diperbaiki.
  final List<String> issues;

  /// True bila skor minimal 3 dan tidak ada masalah.
  bool get isAcceptable => score >= 3 && issues.isEmpty;
}

/// Evaluasi kekuatan password secara heuristik.
PasswordStrength evaluatePasswordStrength(String password) {
  final issues = <String>[];
  var score = 0;

  if (password.length >= 8) {
    score++;
  } else {
    issues.add('Minimal 8 karakter.');
  }
  if (password.length >= 12) {
    score++;
  }

  final hasLower = RegExp(r'[a-z]').hasMatch(password);
  final hasUpper = RegExp(r'[A-Z]').hasMatch(password);
  if (hasLower && hasUpper) {
    score++;
  } else {
    issues.add('Gabungkan huruf besar dan kecil.');
  }

  final hasLetter = hasLower || hasUpper;
  final hasDigit = RegExp(r'[0-9]').hasMatch(password);
  if (hasLetter && hasDigit) {
    score++;
  } else {
    issues.add('Tambahkan angka.');
  }

  final hasSymbol = RegExp(r'[^A-Za-z0-9]').hasMatch(password);
  if (hasSymbol) {
    score++;
  } else {
    issues.add('Tambahkan simbol.');
  }

  if (score > 4) {
    score = 4;
  }
  return PasswordStrength(score: score, issues: issues);
}
