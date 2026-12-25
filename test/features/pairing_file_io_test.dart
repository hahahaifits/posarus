import 'dart:io';

import 'package:file_selector/file_selector.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter_file_dialog/flutter_file_dialog.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:kasir_app/features/pairing/pairing_file_io.dart';

void main() {
  late Directory dir;

  setUp(() {
    dir = Directory.systemTemp.createTempSync('posarus_pairing_file_io_test_');
  });

  tearDown(() {
    if (dir.existsSync()) {
      dir.deleteSync(recursive: true);
    }
  });

  test('simpan Android menulis langsung dan mengganti berkas lama', () async {
    final io = PlatformPairingFileIo(
      platform: TargetPlatform.android,
      androidDirectSave: (fileName, bytes) async {
        final file = File('${dir.path}${Platform.pathSeparator}$fileName');
        await file.writeAsBytes(bytes, flush: true);
        return '$kAndroidPairingExportLabel/$fileName';
      },
      androidSaveFile: (params) async => throw StateError('dialog tak dipakai'),
    );

    expect(
      await io.savePairingFile(
        suggestedName: 'ASR1-balasan-Posarus.pair',
        bytes: Uint8List.fromList(<int>[1, 2, 3]),
      ),
      'Download/posarus/ASR1-balasan-Posarus.pair',
    );
    expect(
      await io.savePairingFile(
        suggestedName: 'ASR1-balasan-Posarus.pair',
        bytes: Uint8List.fromList(<int>[9, 9, 9, 9]),
      ),
      'Download/posarus/ASR1-balasan-Posarus.pair',
    );

    final saved = File('${dir.path}${Platform.pathSeparator}'
        'ASR1-balasan-Posarus.pair');
    expect(await saved.readAsBytes(), <int>[9, 9, 9, 9]);
    expect(
      dir.listSync().map((entry) => entry.path.split(RegExp(r'[\\/]')).last),
      <String>['ASR1-balasan-Posarus.pair'],
    );
  });

  test('simpan Android jatuh ke dialog SAF bila folder ekspor ditolak', () async {
    SaveFileDialogParams? seen;
    final io = PlatformPairingFileIo(
      platform: TargetPlatform.android,
      androidDirectSave: (fileName, bytes) async => null,
      androidSaveFile: (params) async {
        seen = params;
        return '/document/primary:Download/ASR1-balasan-Posarus.pair';
      },
    );

    final path = await io.savePairingFile(
      suggestedName: 'ASR1-balasan-Posarus.pair',
      bytes: Uint8List.fromList(<int>[1, 2, 3]),
    );

    expect(path, 'Download/ASR1-balasan-Posarus.pair');
    expect(seen?.sourceFilePath, isNull);
    expect(seen?.fileName, 'ASR1-balasan-Posarus.pair');
    expect(seen?.data, <int>[1, 2, 3]);
  });

  test('simpan Android yang dibatalkan mengembalikan null', () async {
    final io = PlatformPairingFileIo(
      platform: TargetPlatform.android,
      androidDirectSave: (fileName, bytes) async => null,
      androidSaveFile: (params) async => null,
    );

    expect(
      await io.savePairingFile(
        suggestedName: 'ASR1-balasan-Posarus.pair',
        bytes: Uint8List(0),
      ),
      isNull,
    );
  });

  test('simpan Android yang gagal melempar pesan ramah', () async {
    final io = PlatformPairingFileIo(
      platform: TargetPlatform.android,
      androidDirectSave: (fileName, bytes) async => null,
      androidSaveFile: (params) async => throw StateError('boom'),
    );

    await expectLater(
      io.savePairingFile(
        suggestedName: 'ASR1-balasan-Posarus.pair',
        bytes: Uint8List(0),
      ),
      throwsA(
        isA<PairingFileIoException>().having(
          (error) => error.message,
          'message',
          kPairingFileWriteFailedMessage,
        ),
      ),
    );
  });

  test('simpan desktop menimpa berkas bernama sama', () async {
    final target = File('${dir.path}${Platform.pathSeparator}'
        'ASR1-undangan-Posarus.pair');
    final io = PlatformPairingFileIo(
      platform: TargetPlatform.windows,
      saveLocation: ({
        suggestedName,
        confirmButtonText,
        acceptedTypeGroups,
        initialDirectory,
      }) async => FileSaveLocation(target.path),
    );

    await io.savePairingFile(
      suggestedName: 'ASR1-undangan-Posarus.pair',
      bytes: Uint8List.fromList(<int>[1, 2, 3]),
    );
    await io.savePairingFile(
      suggestedName: 'ASR1-undangan-Posarus.pair',
      bytes: Uint8List.fromList(<int>[4, 5]),
    );

    expect(await target.readAsBytes(), <int>[4, 5]);
    expect(
      dir.listSync().map((entry) => entry.path.split(RegExp(r'[\\/]')).last),
      <String>['ASR1-undangan-Posarus.pair'],
    );
  });

  test('lokasi hasil simpan Android dirapikan untuk ditampilkan', () {
    expect(
      pairingSavedLocation(
        '/document/primary:Download/ASR1-undangan-Posarus.pair?x=1',
        fallback: 'cadangan.pair',
      ),
      'Download/ASR1-undangan-Posarus.pair',
    );
    expect(
      pairingSavedLocation('content://msf/1234', fallback: 'cadangan.pair'),
      'cadangan.pair',
    );
  });
}
