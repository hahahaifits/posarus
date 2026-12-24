import 'package:flutter/services.dart';
import 'package:flutter_secure_storage/flutter_secure_storage.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:kasir_app/core/crypto/device_key_vault.dart';
import 'package:kasir_app/domain/services/flutter_secure_storage_device_key_vault.dart';

/// Secure storage palsu: tidak pernah menyentuh channel platform.
class _FakeSecureStorage extends FlutterSecureStorage {
  _FakeSecureStorage();

  final Map<String, String> values = <String, String>{};
  Object? readError;
  Object? writeError;
  Object? containsError;
  Object? deleteError;

  Map<String, String>? lastReadOptions;
  Map<String, String>? lastWriteOptions;
  Map<String, String>? lastContainsOptions;
  final Map<String, Map<String, String>?> deleteOptionsByKey =
      <String, Map<String, String>?>{};
  final Map<String, Map<String, String>?> writeOptionsByKey =
      <String, Map<String, String>?>{};
  final List<String> writeKeys = <String>[];
  int readCalls = 0;
  int writeCalls = 0;
  int containsCalls = 0;
  int deleteCalls = 0;

  @override
  Future<String?> read({
    required String key,
    AppleOptions? iOptions,
    AndroidOptions? aOptions,
    LinuxOptions? lOptions,
    WebOptions? webOptions,
    AppleOptions? mOptions,
    WindowsOptions? wOptions,
  }) async {
    readCalls++;
    lastReadOptions = aOptions?.toMap();
    final failure = readError;
    if (failure != null) {
      throw failure;
    }
    return values[key];
  }

  @override
  Future<void> write({
    required String key,
    required String? value,
    AppleOptions? iOptions,
    AndroidOptions? aOptions,
    LinuxOptions? lOptions,
    WebOptions? webOptions,
    AppleOptions? mOptions,
    WindowsOptions? wOptions,
  }) async {
    writeCalls++;
    writeKeys.add(key);
    lastWriteOptions = aOptions?.toMap();
    writeOptionsByKey[key] = aOptions?.toMap();
    final failure = writeError;
    if (failure != null) {
      throw failure;
    }
    if (value == null) {
      values.remove(key);
    } else {
      values[key] = value;
    }
  }

  @override
  Future<bool> containsKey({
    required String key,
    AppleOptions? iOptions,
    AndroidOptions? aOptions,
    LinuxOptions? lOptions,
    WebOptions? webOptions,
    AppleOptions? mOptions,
    WindowsOptions? wOptions,
  }) async {
    containsCalls++;
    lastContainsOptions = aOptions?.toMap();
    final failure = containsError;
    if (failure != null) {
      throw failure;
    }
    return values.containsKey(key);
  }

  @override
  Future<void> delete({
    required String key,
    AppleOptions? iOptions,
    AndroidOptions? aOptions,
    LinuxOptions? lOptions,
    WebOptions? webOptions,
    AppleOptions? mOptions,
    WindowsOptions? wOptions,
  }) async {
    deleteCalls++;
    deleteOptionsByKey[key] = aOptions?.toMap();
    final failure = deleteError;
    if (failure != null) {
      throw failure;
    }
    values.remove(key);
  }
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  final binding = 'b' * 64;
  final dek = List<int>.generate(32, (index) => index + 1);

  /// Channel plugin yang sama dengan adapter; dipakai untuk memalsukan
  /// jawaban `isBiometricAvailable`/`isDeviceSecure`.
  const pluginChannel = MethodChannel(
    'plugins.it_nomads.com/flutter_secure_storage',
  );

  void mockPlugin(Future<Object?> Function(MethodCall call) handler) {
    final messenger =
        TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;
    messenger.setMockMethodCallHandler(pluginChannel, handler);
    addTearDown(() => messenger.setMockMethodCallHandler(pluginChannel, null));
  }

  test('platform tanpa dukungan tidak menyentuh secure storage', () async {
    final storage = _FakeSecureStorage();
    final vault = FlutterSecureStorageDeviceKeyVault(
      storage: storage,
      metadataStorage: storage,
      supported: false,
    );

    expect(await vault.isSupported(), isFalse);
    expect(await vault.isOptedIn(), isFalse);
    expect(await vault.hasEntry(), isFalse);
    expect(await vault.read(), isNull);
    await vault.setOptedIn(true);
    await vault.clear();
    expect(storage.values, isEmpty);
    expect(
      () => vault.store(binding: binding, dek: dek),
      throwsA(isA<DeviceVaultException>()),
    );
  });

  test('opsi Android memakai biometrik Keystore asli + namespace terpisah', () {
    final options = kDeviceVaultAndroidOptions.toMap();
    expect(options['enforceBiometrics'], 'true');
    expect(options['requireBiometricsPerOperation'], 'true');
    expect(options['keyCipherAlgorithm'], 'AES_GCM_NoPadding');
    expect(options['storageCipherAlgorithm'], 'AES_GCM_NoPadding');
    expect(options['biometricType'], 'biometricOrDeviceCredential');
    expect(options['storageNamespace'], isNotEmpty);
    expect(options['biometricPromptTitle'], isNotEmpty);
    expect(options['biometricPromptSubtitle'], isNotEmpty);
    expect(options['biometricPromptNegativeButton'], isNotEmpty);

    final metadata = kDeviceVaultMetadataAndroidOptions.toMap();
    expect(metadata['enforceBiometrics'], 'false');
    expect(metadata['storageNamespace'], isNot(options['storageNamespace']));
  });

  test('simpan lalu baca DEK yang sama + status opt-in', () async {
    final storage = _FakeSecureStorage();
    final vault = FlutterSecureStorageDeviceKeyVault(
      storage: storage,
      metadataStorage: storage,
      supported: true,
    );

    expect(await vault.isOptedIn(), isFalse);
    await vault.setOptedIn(true);
    expect(await vault.isOptedIn(), isTrue);
    expect(await vault.hasEntry(), isFalse);

    await vault.store(binding: binding, dek: dek);
    expect(await vault.hasEntry(), isTrue);

    final record = await vault.read();
    expect(record, isNotNull);
    expect(record!.binding, binding);
    expect(record.dek, dek);
    record.dispose();

    // Operasi entri memakai opsi biometrik; status opt-in memakai namespace
    // metadata non-biometrik agar tidak memicu prompt.
    expect(storage.lastWriteOptions?['enforceBiometrics'], 'true');
    expect(storage.lastWriteOptions?['requireBiometricsPerOperation'], 'true');
    expect(storage.lastReadOptions?['enforceBiometrics'], 'true');
    expect(storage.lastContainsOptions?['enforceBiometrics'], 'true');
    expect(await vault.isOptedIn(), isTrue);
    expect(storage.lastReadOptions?['enforceBiometrics'], 'false');

    // Nilai yang dikirim ke plugin adalah JSON entri; plugin yang membungkusnya
    // dengan Keystore di Android (fake ini hanya melihat lapisan Dart).
    expect(storage.values[kDeviceVaultEntryKey], contains(binding));

    await vault.clear();
    // Hapus entri memakai opsi **penuh** yang identik dengan operasi normal;
    // plugin menyimpan konfigurasi namespace dari operasi pertama, jadi opsi
    // non-enforcing di sini akan melemahkan store/read berikutnya.
    expect(
      storage.deleteOptionsByKey[kDeviceVaultEntryKey]?['enforceBiometrics'],
      'true',
    );
    expect(
      storage
          .deleteOptionsByKey[kDeviceVaultEntryKey]?['requireBiometricsPerOperation'],
      'true',
    );
    expect(
      storage.deleteOptionsByKey[kDeviceVaultEntryKey]?['storageNamespace'],
      storage.writeOptionsByKey[kDeviceVaultEntryKey]?['storageNamespace'],
    );
    expect(storage.lastContainsOptions?['enforceBiometrics'], 'true');
    expect(storage.values.containsKey(kDeviceVaultEntryKey), isFalse);
    expect(storage.values.containsKey(kDeviceVaultPresenceKey), isFalse);
    expect(await vault.hasEntry(), isFalse);
    expect(await vault.isOptedIn(), isTrue);
  });

  test(
    'pembatalan prompt biometrik bukan error dan tidak menghapus entri',
    () async {
      for (final code in <int>[5, 10, 13]) {
        final storage = _FakeSecureStorage()
          ..values[kDeviceVaultEntryKey] = '{}'
          ..readError = PlatformException(
            code: 'Exception encountered',
            message:
                'Biometric authentication error [$code]: '
                'pengguna membatalkan',
          );
        final vault = FlutterSecureStorageDeviceKeyVault(
          storage: storage,
          metadataStorage: storage,
          supported: true,
        );

        await expectLater(
          vault.read(),
          throwsA(isA<DeviceVaultCancelledException>()),
        );
        expect(storage.values.containsKey(kDeviceVaultEntryKey), isTrue);
      }
    },
  );

  test('PlatformException error lain dibungkus tanpa pesan mentah', () async {
    final storage = _FakeSecureStorage()
      ..readError = PlatformException(
        code: 'Exception encountered',
        message: 'Biometric authentication error [7]: detail rahasia perangkat',
      );
    final vault = FlutterSecureStorageDeviceKeyVault(
      storage: storage,
      metadataStorage: storage,
      supported: true,
    );

    await expectLater(
      vault.read(),
      throwsA(
        isA<DeviceVaultException>()
            .having(
              (e) => e is DeviceVaultCancelledException,
              'cancel',
              isFalse,
            )
            .having(
              (error) => error.message,
              'message',
              isNot(contains('detail rahasia')),
            ),
      ),
    );

    storage.readError = PlatformException(
      code: 'InvalidKeyException',
      message: 'kunci tidak valid rahasia',
    );
    await expectLater(
      vault.read(),
      throwsA(
        isA<DeviceVaultException>().having(
          (error) => error.message,
          'message',
          isNot(contains('rahasia')),
        ),
      ),
    );
  });

  test('entri rusak menjadi DeviceVaultException', () async {
    final storage = _FakeSecureStorage()
      ..values[kDeviceVaultEntryKey] = 'bukan-json';
    final vault = FlutterSecureStorageDeviceKeyVault(
      storage: storage,
      metadataStorage: storage,
      supported: true,
    );

    await expectLater(vault.read(), throwsA(isA<DeviceVaultException>()));
  });

  test('kegagalan hapus diabaikan agar alur password tetap jalan', () async {
    final storage = _FakeSecureStorage();
    final vault = FlutterSecureStorageDeviceKeyVault(
      storage: storage,
      metadataStorage: storage,
      supported: true,
    );
    await vault.store(binding: binding, dek: dek);
    storage.deleteError = PlatformException(code: 'delete_failed');

    await vault.clear();
  });

  test('store menulis penanda presence + fingerprint dulu, lalu entri', () async {
    final storage = _FakeSecureStorage();
    final vault = FlutterSecureStorageDeviceKeyVault(
      storage: storage,
      metadataStorage: storage,
      supported: true,
    );

    await vault.store(binding: binding, dek: dek);

    // Penanda non-rahasia lebih dulu supaya sisa kegagalan tetap bisa
    // dibersihkan, lalu entri DEK dengan biometrik penuh.
    expect(storage.writeKeys, <String>[
      kDeviceVaultPresenceKey,
      kDeviceVaultBindingKey,
      kDeviceVaultEntryKey,
    ]);
    expect(storage.values[kDeviceVaultBindingKey], binding);
    expect(
      storage.writeOptionsByKey[kDeviceVaultPresenceKey]?['storageNamespace'],
      kDeviceVaultMetadataNamespace,
    );
    expect(
      storage.writeOptionsByKey[kDeviceVaultPresenceKey]?['enforceBiometrics'],
      'false',
    );
    expect(
      storage.writeOptionsByKey[kDeviceVaultEntryKey]?['enforceBiometrics'],
      'true',
    );
    expect(
      storage
          .writeOptionsByKey[kDeviceVaultEntryKey]?['requireBiometricsPerOperation'],
      'true',
    );
    expect(await vault.storedBinding(), binding);
  });

  test('clear memakai opsi biometrik penuh yang sama dengan store/read', () {
    final clearOptions = kDeviceVaultClearAndroidOptions.toMap();
    final entryOptions = kDeviceVaultAndroidOptions.toMap();

    expect(clearOptions['enforceBiometrics'], 'true');
    expect(clearOptions['requireBiometricsPerOperation'], 'true');
    expect(clearOptions['storageNamespace'], entryOptions['storageNamespace']);
    expect(
      clearOptions['keyCipherAlgorithm'],
      entryOptions['keyCipherAlgorithm'],
    );
    expect(
      clearOptions['storageCipherAlgorithm'],
      entryOptions['storageCipherAlgorithm'],
    );
    expect(clearOptions['biometricType'], entryOptions['biometricType']);
  });

  test('clear lalu store/read tetap berbiometrik penuh', () async {
    final storage = _FakeSecureStorage();
    final vault = FlutterSecureStorageDeviceKeyVault(
      storage: storage,
      metadataStorage: storage,
      supported: true,
    );

    // Urutan yang dulu memicu bug: clear lebih dulu (tanpa entri), lalu
    // store/read. Semua operasi entri harus memakai opsi penuh.
    await vault.clear();
    await vault.store(binding: binding, dek: dek);
    expect(storage.lastWriteOptions?['enforceBiometrics'], 'true');
    expect(storage.lastWriteOptions?['requireBiometricsPerOperation'], 'true');

    final record = await vault.read();
    expect(record!.dek, dek);
    record.dispose();
    expect(storage.lastReadOptions?['enforceBiometrics'], 'true');
    expect(storage.lastReadOptions?['requireBiometricsPerOperation'], 'true');

    await vault.clear();
    expect(
      storage.deleteOptionsByKey[kDeviceVaultEntryKey]?['enforceBiometrics'],
      'true',
    );
  });

  test(
    'clear tanpa penanda tidak menyentuh namespace biometrik (tanpa prompt)',
    () async {
      final storage = _FakeSecureStorage();
      final vault = FlutterSecureStorageDeviceKeyVault(
        storage: storage,
        metadataStorage: storage,
        supported: true,
      );

      await vault.clear();

      expect(storage.containsCalls, 1);
      expect(
        storage.lastContainsOptions?['storageNamespace'],
        kDeviceVaultMetadataNamespace,
      );
      expect(storage.readCalls, 0);
      expect(storage.writeCalls, 0);
      expect(storage.deleteCalls, 0);
    },
  );

  test(
    'clear dengan entri hanya containsKey + delete, tanpa read/write',
    () async {
      final storage = _FakeSecureStorage();
      final vault = FlutterSecureStorageDeviceKeyVault(
        storage: storage,
        metadataStorage: storage,
        supported: true,
      );
      await vault.store(binding: binding, dek: dek);
      storage
        ..readCalls = 0
        ..writeCalls = 0
        ..containsCalls = 0
        ..deleteCalls = 0;
      storage.writeKeys.clear();

      await vault.clear();

      // Satu `containsKey` penanda + satu `containsKey` entri; satu hapus
      // entri + dua hapus metadata (presence dan fingerprint).
      expect(storage.containsCalls, 2);
      expect(storage.deleteCalls, 3);
      expect(storage.readCalls, 0);
      expect(storage.writeCalls, 0);
      expect(storage.values.containsKey(kDeviceVaultEntryKey), isFalse);
      expect(storage.values.containsKey(kDeviceVaultPresenceKey), isFalse);
      expect(storage.values.containsKey(kDeviceVaultBindingKey), isFalse);
    },
  );

  test(
    'probe memakai opsi metadata non-enforcing, bukan opsi biometrik',
    () async {
      final calls = <MethodCall>[];
      mockPlugin((call) async {
        calls.add(call);
        return true;
      });
      final vault = FlutterSecureStorageDeviceKeyVault(androidPlatform: true);

      final probe = await vault.probe();

      expect(probe.available, isTrue);
      expect(probe.unavailableCode, isNull);
      expect(calls, hasLength(1));
      expect(calls.single.method, 'isBiometricAvailable');
      final arguments = Map<String, Object?>.from(
        calls.single.arguments as Map,
      );
      final options = Map<String, Object?>.from(arguments['options'] as Map);
      expect(options['enforceBiometrics'], 'false');
      expect(options['requireBiometricsPerOperation'], isNot('true'));
      expect(options['storageNamespace'], kDeviceVaultMetadataNamespace);
      expect(
        options['storageNamespace'],
        isNot(kDeviceVaultAndroidOptions.toMap()['storageNamespace']),
      );
    },
  );

  test('galat probe dipetakan ke kode allowlist tanpa pesan mentah', () async {
    PlatformException? failure;
    mockPlugin((call) async {
      final error = failure;
      if (error != null) {
        throw error;
      }
      return true;
    });
    final vault = FlutterSecureStorageDeviceKeyVault(androidPlatform: true);

    final cases = <(PlatformException, String)>[
      (
        PlatformException(
          code: 'Exception encountered',
          message: 'Permission failure: android.permission.USE_BIOMETRIC',
        ),
        DeviceVaultUnavailableCode.permission,
      ),
      (
        PlatformException(
          code: 'SecurityException',
          message: 'detail internal perangkat 488',
        ),
        DeviceVaultUnavailableCode.permission,
      ),
      (
        PlatformException(
          code: 'Exception encountered',
          message: 'BIOMETRIC_UNAVAILABLE',
        ),
        DeviceVaultUnavailableCode.noDeviceLock,
      ),
      (
        PlatformException(
          code: 'Exception encountered',
          message:
              'No fingerprint or face enrolled. Please enroll in Settings.',
        ),
        DeviceVaultUnavailableCode.noEnrollment,
      ),
      (
        PlatformException(
          code: 'Exception encountered',
          message:
              'BIOMETRIC_UNAVAILABLE: No fingerprint or face enrolled. '
              'Please enroll in Settings.',
        ),
        DeviceVaultUnavailableCode.noEnrollment,
      ),
      (
        PlatformException(
          code: 'Exception encountered',
          message: 'No biometric hardware detected on this device',
        ),
        DeviceVaultUnavailableCode.noHardware,
      ),
      (
        PlatformException(
          code: 'Exception encountered',
          message: 'Biometric hardware temporarily unavailable',
        ),
        DeviceVaultUnavailableCode.hwUnavailable,
      ),
      (
        PlatformException(
          code: 'KeyPermanentlyInvalidatedException',
          message: 'Key permanently invalidated rahasia perangkat',
        ),
        DeviceVaultUnavailableCode.keystoreInvalidated,
      ),
      (
        PlatformException(
          code: 'Exception encountered',
          message: 'pesan rahasia perangkat 12345',
        ),
        DeviceVaultUnavailableCode.unknown,
      ),
    ];

    for (final (error, expectedCode) in cases) {
      failure = error;
      final probe = await vault.probe();

      expect(probe.available, isFalse);
      expect(probe.unavailableCode, expectedCode);
      // Hanya kode allowlist yang diekspos; tidak ada pesan mentah.
      expect(
        DeviceVaultUnavailableCode.all.contains(probe.unavailableCode),
        isTrue,
      );
      expect('${probe.unavailableCode}', isNot(contains('rahasia')));
    }
  });

  test('probe tanpa plugin menjadi plugin_missing', () async {
    final vault = FlutterSecureStorageDeviceKeyVault(androidPlatform: true);

    final probe = await vault.probe();

    expect(probe.available, isFalse);
    expect(probe.unavailableCode, DeviceVaultUnavailableCode.pluginMissing);
  });

  test(
    'available false tanpa exception membedakan kunci layar vs pendaftaran',
    () async {
      bool? deviceSecure;
      final methods = <String>[];
      mockPlugin((call) async {
        methods.add(call.method);
        if (call.method == 'isDeviceSecure') {
          return deviceSecure;
        }
        return false;
      });
      final vault = FlutterSecureStorageDeviceKeyVault(androidPlatform: true);

      deviceSecure = false;
      var probe = await vault.probe();
      expect(probe.available, isFalse);
      expect(probe.unavailableCode, DeviceVaultUnavailableCode.noDeviceLock);

      deviceSecure = true;
      probe = await vault.probe();
      expect(probe.available, isFalse);
      expect(probe.unavailableCode, DeviceVaultUnavailableCode.noEnrollment);
      expect(methods, contains('isDeviceSecure'));
    },
  );

  test('kegagalan containsKey menjadi kode aman, bukan platform', () async {
    final storage = _FakeSecureStorage()
      ..containsError = PlatformException(
        code: 'Exception encountered',
        message: 'No fingerprint or face enrolled. Please enroll in Settings.',
      );
    final vault = FlutterSecureStorageDeviceKeyVault(
      storage: storage,
      metadataStorage: storage,
      supported: true,
    );

    await expectLater(
      vault.hasEntry(),
      throwsA(
        isA<DeviceVaultUnavailableException>()
            .having(
              (error) => error.unavailableCode,
              'unavailableCode',
              DeviceVaultUnavailableCode.noEnrollment,
            )
            .having(
              (error) => error.message,
              'message',
              isNot(contains('fingerprint')),
            ),
      ),
    );
  });
}
