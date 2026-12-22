/// Log lokal terbatasi + ekspor diagnostik tersanitasi.
///
/// Hanya field yang masuk allowlist yang pernah ditulis. Tidak ada pesan
/// exception mentah, nama toko/pelanggan, produk, transaksi, password, PIN,
/// recovery key, DEK, maupun path sensitif di file log/ekspor.
library;

import 'dart:convert';
import 'dart:io';

import '../../core/utils/clock.dart';
// Impor sirkular dengan `app_bootstrap.dart` (yang juga memakai layanan ini)
// hanya untuk konstanta versi; Dart mengizinkannya dan tidak ada nilai global
// yang bergantung pada urutan inisialisasi.
import 'app_bootstrap.dart' show kAppVersion;

/// Ukuran maksimum satu berkas log (256 KiB).
const int kDiagnosticLogMaxBytes = 256 * 1024;

/// Nama berkas log aktif.
const String kDiagnosticLogFileName = 'diagnostic_log.ndjson';

/// Nama berkas log hasil rotasi.
const String kDiagnosticRotatedFileName = 'diagnostic_log.1.ndjson';

/// Kode peristiwa yang boleh masuk log.
const Set<String> kDiagnosticEventCodes = <String>{
  'backup_ok',
  'backup_fail',
  'restore_ok',
  'restore_fail',
  'kdf_pwd_timing',
  'kdf_pin_timing',
  'vault_unlock_timing',
  'settings_updated',
  'pin_unlocked',
  'retention_ok',
  'retention_fail',
  'diagnostic_export',
};

/// Folder ekspor diagnostik di penyimpanan bersama Android.
///
/// Bila folder ini tidak dapat dibuat/ditulis (scoped storage atau izin),
/// ekspor otomatis jatuh ke folder diagnostik aplikasi.
const String kAndroidDiagnosticExportPath =
    '/storage/emulated/0/Download/posarus';

/// Kode kesalahan singkat yang boleh dicatat.
enum DiagnosticErrorCode {
  auditFailed('audit_failed'),
  ioFailed('io_failed'),
  authFailed('auth_failed'),
  formatInvalid('format_invalid'),
  versionNewer('version_newer'),
  cancelled('cancelled'),
  unknown('unknown');

  const DiagnosticErrorCode(this.code);

  /// Nilai yang ditulis ke log.
  final String code;
}

/// Satu entri log yang sudah tersanitasi.
final class DiagnosticLogEntry {
  const DiagnosticLogEntry({
    required this.timestamp,
    required this.eventCode,
    required this.schemaVersion,
    required this.os,
    this.durationMs,
    this.errorCode,
  });

  /// Timestamp UTC ISO-8601.
  final String timestamp;

  /// Kode peristiwa allowlist.
  final String eventCode;

  /// Versi skema DB saat peristiwa terjadi.
  final int schemaVersion;

  /// Platform (`Platform.operatingSystem`).
  final String os;

  /// Durasi operasi dalam milidetik, bila relevan.
  final int? durationMs;

  /// Kode kesalahan singkat, bila ada.
  final String? errorCode;

  /// Map dengan urutan field tetap.
  Map<String, Object?> toJson() => <String, Object?>{
    'timestamp': timestamp,
    'event_code': eventCode,
    'schema_version': schemaVersion,
    'os': os,
    if (durationMs != null) 'duration_ms': durationMs,
    if (errorCode != null) 'error_code': errorCode,
  };
}

/// Hasil pembacaan log tersanitasi.
final class DiagnosticLogSnapshot {
  const DiagnosticLogSnapshot({required this.entries, required this.total});

  /// Entri terbaru (maksimal sesuai permintaan).
  final List<DiagnosticLogEntry> entries;

  /// Jumlah seluruh entri valid yang terbaca.
  final int total;
}

/// Hasil ekspor diagnostik.
final class DiagnosticExportResult {
  const DiagnosticExportResult({
    required this.path,
    required this.bytes,
    required this.entryCount,
  });

  /// Path berkas ekspor.
  final String path;

  /// Ukuran berkas ekspor.
  final int bytes;

  /// Jumlah entri log yang ikut.
  final int entryCount;
}

/// Penulis log lokal dengan allowlist + rotasi otomatis.
class DiagnosticLogService {
  DiagnosticLogService({
    required this.directory,
    this.maxBytes = kDiagnosticLogMaxBytes,
    this.exportDirectory,
    Clock? clock,
    String? platform,
  }) : clock = clock ?? Clock(),
       platform = _safePlatform(platform ?? Platform.operatingSystem) {
    if (maxBytes < 1024) {
      throw ArgumentError('Batas log minimal 1024 byte.');
    }
  }

  /// Folder data aplikasi (berkas log ditulis langsung di sini).
  final Directory directory;

  /// Folder ekspor pilihan; null berarti mengikuti platform.
  ///
  /// Tes mengisi ini agar tidak menulis ke folder unduhan/Documents pengguna.
  final Directory? exportDirectory;

  /// Batas ukuran satu berkas log.
  final int maxBytes;

  /// Jam yang dapat diinjeksi untuk tes.
  final Clock clock;

  /// Nama platform tersanitasi.
  final String platform;

  /// Berkas log aktif.
  File get logFile =>
      File('${directory.path}${Platform.pathSeparator}$kDiagnosticLogFileName');

  /// Berkas log hasil rotasi.
  File get rotatedFile => File(
    '${directory.path}${Platform.pathSeparator}$kDiagnosticRotatedFileName',
  );

  /// Menulis satu peristiwa allowlist.
  Future<void> record({
    required String eventCode,
    required int schemaVersion,
    int? durationMs,
    DiagnosticErrorCode? errorCode,
  }) async {
    if (!kDiagnosticEventCodes.contains(eventCode)) {
      throw ArgumentError('Kode peristiwa log tidak dikenal.');
    }
    if (schemaVersion < 0) {
      throw ArgumentError('Versi skema log tidak valid.');
    }
    if (durationMs != null && durationMs < 0) {
      throw ArgumentError('Durasi log tidak valid.');
    }
    final entry = DiagnosticLogEntry(
      timestamp: clock.nowIso8601(),
      eventCode: eventCode,
      schemaVersion: schemaVersion,
      os: platform,
      durationMs: durationMs,
      errorCode: errorCode?.code,
    );
    final line = '${jsonEncode(entry.toJson())}\n';
    final lineBytes = utf8.encode(line).length;
    await directory.create(recursive: true);
    await _rotateIfNeeded(lineBytes);
    await logFile.writeAsString(line, mode: FileMode.append, flush: true);
  }

  /// Membaca entri valid terbaru, hanya field allowlist.
  Future<DiagnosticLogSnapshot> read({int? limit}) async {
    final raw = <String>[];
    for (final file in <File>[rotatedFile, logFile]) {
      if (!await file.exists()) {
        continue;
      }
      final text = await file.readAsString();
      for (final line in const LineSplitter().convert(text)) {
        if (line.trim().isNotEmpty) {
          raw.add(line);
        }
      }
    }
    final entries = <DiagnosticLogEntry>[];
    for (final line in raw) {
      final entry = _parseEntry(line);
      if (entry != null) {
        entries.add(entry);
      }
    }
    final selected = limit != null && entries.length > limit
        ? entries.sublist(entries.length - limit)
        : entries;
    return DiagnosticLogSnapshot(entries: selected, total: entries.length);
  }

  /// Folder ekspor diagnostik bawaan untuk platform ini.
  ///
  /// * Android: [kAndroidDiagnosticExportPath].
  /// * Windows: `%USERPROFILE%\Documents\posarus\diagnostics`.
  /// * Platform lain atau `USERPROFILE` kosong: [fallback].
  Directory defaultExportDirectory({required Directory fallback}) {
    final configured = exportDirectory;
    if (configured != null) {
      return configured;
    }
    if (platform == 'android') {
      return Directory(kAndroidDiagnosticExportPath);
    }
    if (platform == 'windows') {
      final profile = Platform.environment['USERPROFILE']?.trim();
      if (profile != null && profile.isNotEmpty) {
        return Directory(
          '$profile${Platform.pathSeparator}Documents'
          '${Platform.pathSeparator}posarus'
          '${Platform.pathSeparator}diagnostics',
        );
      }
    }
    return fallback;
  }

  /// Menulis ringkasan diagnostik tersanitasi ke folder ekspor.
  ///
  /// [exportDirectory] diisi pada tes agar tidak menyentuh folder pengguna.
  /// Bila folder pilihan gagal dibuat/ditulis (mis. scoped storage Android),
  /// ekspor dicoba sekali lagi di `<backupDirectory>/diagnostics`.
  Future<DiagnosticExportResult> export({
    required Directory backupDirectory,
    required int schemaVersion,
    required String deviceId,
    String appVersion = kAppVersion,
    int maxEntries = 100,
    Directory? exportDirectory,
  }) async {
    if (schemaVersion < 0) {
      throw ArgumentError('Versi skema ekspor tidak valid.');
    }
    if (!RegExp(
      r'^[0-9a-f]{8}-[0-9a-f]{4}-7[0-9a-f]{3}-[89ab][0-9a-f]{3}-[0-9a-f]{12}$',
    ).hasMatch(deviceId)) {
      throw ArgumentError('device_id ekspor tidak valid.');
    }
    final snapshot = await read(limit: maxEntries);
    final fallback = Directory(
      '${backupDirectory.path}${Platform.pathSeparator}diagnostics',
    );
    final preferred =
        exportDirectory ?? defaultExportDirectory(fallback: fallback);
    final summary = <String, Object?>{
      'format': 'posarus.diagnostic.export',
      'format_version': 1,
      'generated_at': clock.nowIso8601(),
      'app_version': appVersion,
      'schema_version': schemaVersion,
      'device_id': deviceId,
      'os': platform,
      'log_file_max_bytes': maxBytes,
      'log_entry_count': snapshot.total,
      'entries': [for (final entry in snapshot.entries) entry.toJson()],
    };
    final content = const JsonEncoder.withIndent('  ').convert(summary);
    final file = await _writeExport(
      directories: <Directory>[preferred, fallback],
      content: '$content\n',
    );
    return DiagnosticExportResult(
      path: file.path,
      bytes: await file.length(),
      entryCount: snapshot.entries.length,
    );
  }

  Future<File> _writeExport({
    required List<Directory> directories,
    required String content,
  }) async {
    final seen = <String>{};
    for (final directory in directories) {
      if (!seen.add(directory.path)) {
        continue;
      }
      try {
        await directory.create(recursive: true);
        final file = await _uniqueExportFile(directory);
        await file.writeAsString(content, flush: true);
        return file;
      } on IOException {
        // Coba folder cadangan berikutnya; path tidak ikut dipesan ke UI.
      }
    }
    throw const FileSystemException(
      'Folder ekspor diagnostik tidak dapat ditulis.',
    );
  }

  Future<void> _rotateIfNeeded(int incomingBytes) async {
    if (!await logFile.exists()) {
      return;
    }
    final currentBytes = await logFile.length();
    if (currentBytes + incomingBytes <= maxBytes) {
      return;
    }
    if (await rotatedFile.exists()) {
      await rotatedFile.delete();
    }
    await logFile.rename(rotatedFile.path);
  }

  Future<File> _uniqueExportFile(Directory directory) async {
    final stamp = clock
        .nowIso8601()
        .replaceAll(RegExp(r'[^0-9]'), '')
        .padRight(17, '0')
        .substring(0, 17);
    var candidate = File(
      '${directory.path}${Platform.pathSeparator}diagnostics_$stamp.json',
    );
    var counter = 1;
    while (await candidate.exists()) {
      candidate = File(
        '${directory.path}${Platform.pathSeparator}'
        'diagnostics_$stamp-${counter++}.json',
      );
    }
    return candidate;
  }

  DiagnosticLogEntry? _parseEntry(String line) {
    final Object? decoded;
    try {
      decoded = jsonDecode(line);
    } on FormatException {
      return null;
    }
    if (decoded is! Map) {
      return null;
    }
    final json = Map<String, Object?>.from(decoded);
    final timestamp = json['timestamp'];
    final eventCode = json['event_code'];
    final schemaVersion = json['schema_version'];
    final os = json['os'];
    final durationMs = json['duration_ms'];
    final errorCode = json['error_code'];
    if (timestamp is! String ||
        DateTime.tryParse(timestamp) == null ||
        eventCode is! String ||
        !kDiagnosticEventCodes.contains(eventCode) ||
        schemaVersion is! int ||
        schemaVersion < 0 ||
        os is! String) {
      return null;
    }
    if (durationMs != null && (durationMs is! int || durationMs < 0)) {
      return null;
    }
    if (errorCode != null &&
        (errorCode is! String ||
            !DiagnosticErrorCode.values.any(
              (item) => item.code == errorCode,
            ))) {
      return null;
    }
    return DiagnosticLogEntry(
      timestamp: timestamp,
      eventCode: eventCode,
      schemaVersion: schemaVersion,
      os: _safePlatform(os),
      durationMs: durationMs as int?,
      errorCode: errorCode as String?,
    );
  }
}

String _safePlatform(String value) {
  final trimmed = value.trim().toLowerCase();
  if (!RegExp(r'^[a-z0-9._-]{1,32}$').hasMatch(trimmed)) {
    return 'unknown';
  }
  return trimmed;
}
