import 'package:flutter/foundation.dart';
import 'package:flutter_file_dialog/flutter_file_dialog.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:kasir_app/features/pairing/pairing_file_io.dart';

void main() {
  test('simpan Android memakai dialog SAF dengan data + nama berkas', () async {
    SaveFileDialogParams? seen;
    final io = PlatformPairingFileIo(
      platform: TargetPlatform.android,
      androidSaveFile: (params) async {
        seen = params;
        return '/document/primary:Download/posarus-balasan-TEST.pair';
      },
    );

    final path = await io.savePairingFile(
      suggestedName: 'posarus-balasan-TEST.pair',
      bytes: Uint8List.fromList(<int>[1, 2, 3]),
    );

    expect(path, 'Download/posarus-balasan-TEST.pair');
    expect(seen?.sourceFilePath, isNull);
    expect(seen?.fileName, 'posarus-balasan-TEST.pair');
    expect(seen?.data, <int>[1, 2, 3]);
  });

  test('simpan Android yang dibatalkan mengembalikan null', () async {
    final io = PlatformPairingFileIo(
      platform: TargetPlatform.android,
      androidSaveFile: (params) async => null,
    );

    expect(
      await io.savePairingFile(
        suggestedName: 'posarus-balasan-TEST.pair',
        bytes: Uint8List(0),
      ),
      isNull,
    );
  });

  test('simpan Android yang gagal melempar pesan ramah', () async {
    final io = PlatformPairingFileIo(
      platform: TargetPlatform.android,
      androidSaveFile: (params) async => throw StateError('boom'),
    );

    await expectLater(
      io.savePairingFile(
        suggestedName: 'posarus-balasan-TEST.pair',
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

  test('lokasi hasil simpan Android dirapikan untuk ditampilkan', () {
    expect(
      pairingSavedLocation(
        '/document/primary:Download/posarus%20undangan.pair?x=1',
        fallback: 'cadangan.pair',
      ),
      'Download/posarus undangan.pair',
    );
    expect(
      pairingSavedLocation('content://msf/1234', fallback: 'cadangan.pair'),
      'cadangan.pair',
    );
  });
}
