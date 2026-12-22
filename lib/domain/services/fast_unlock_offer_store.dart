/// Status penawaran "Buka Cepat" per instalasi.
///
/// Disimpan di berkas lokal terpisah dari `auth_meta.json` dan paket backup
/// `.enc`; isinya hanya penghitung tawaran (bukan kunci/rahasia):
/// - tawaran #1 di akhir setup toko baru,
/// - tawaran #2 sekali saat login kata sandi berikutnya bila #1 dilewati.
///
/// Setelah pengguna memilih aktif/lewati di #2 (atau mengaktifkan di #1),
/// tawaran selesai permanen.
library;

import 'dart:convert';
import 'dart:io';

import '../../core/crypto/device_key_vault.dart';

/// Nama berkas state penawaran di folder data aplikasi.
const String kFastUnlockOfferFileName = 'fast_unlock_offer_state.json';

/// Tahap kapan penawaran ditampilkan.
enum FastUnlockOfferStage { setup, login }

/// Satu penawaran Buka Cepat yang siap ditampilkan.
final class FastUnlockOffer {
  const FastUnlockOffer({required this.stage});

  final FastUnlockOfferStage stage;
}

/// State internal penawaran yang disimpan lokal.
final class FastUnlockOfferState {
  const FastUnlockOfferState({required this.offersShown, required this.done});

  const FastUnlockOfferState.initial() : offersShown = 0, done = false;

  final int offersShown;
  final bool done;

  Map<String, Object?> toJson() => <String, Object?>{
    'schema_version': 1,
    'offers_shown': offersShown,
    'done': done,
  };

  static FastUnlockOfferState fromJsonString(String source) {
    final Object? decoded;
    try {
      decoded = jsonDecode(source);
    } on FormatException {
      return const FastUnlockOfferState.initial();
    }
    if (decoded is! Map) {
      return const FastUnlockOfferState.initial();
    }
    final offersShown = decoded['offers_shown'];
    final done = decoded['done'];
    if (offersShown is! int || done is! bool || offersShown < 0) {
      return const FastUnlockOfferState.initial();
    }
    return FastUnlockOfferState(offersShown: offersShown, done: done);
  }
}

/// Penyimpanan state penawaran berbasis berkas JSON kecil.
class FastUnlockOfferStore {
  const FastUnlockOfferStore();

  File _file(Directory directory) => File(
    '${directory.path}${Platform.pathSeparator}$kFastUnlockOfferFileName',
  );

  Future<FastUnlockOfferState> read(Directory directory) async {
    final file = _file(directory);
    try {
      if (!await file.exists()) {
        return const FastUnlockOfferState.initial();
      }
      return FastUnlockOfferState.fromJsonString(await file.readAsString());
    } on Object {
      // State rusak/tidak terbaca tidak boleh menggagalkan aplikasi.
      return const FastUnlockOfferState.initial();
    }
  }

  Future<void> write(Directory directory, FastUnlockOfferState state) async {
    final file = _file(directory);
    final temp = File('${file.path}.tmp');
    try {
      if (!await directory.exists()) {
        await directory.create(recursive: true);
      }
      await temp.writeAsString(jsonEncode(state.toJson()), flush: true);
      await temp.rename(file.path);
    } on Object {
      try {
        if (await temp.exists()) {
          await temp.delete();
        }
      } on Object {
        // Abaikan sisa berkas sementara.
      }
      // Kegagalan menulis state tidak boleh menggagalkan setup/login.
    }
  }

  /// Menghapus state agar tawaran dapat muncul lagi setelah reset Buka Cepat.
  Future<void> reset(Directory directory) async {
    final file = _file(directory);
    try {
      if (await file.exists()) {
        await file.delete();
      }
    } on Object {
      // Reset state best effort; entri vault tetap sudah dibersihkan.
    }
  }
}

/// Logika tawaran 2x yang memakai [DeviceKeyVault] dan [FastUnlockOfferStore].
class FastUnlockOfferCoordinator {
  const FastUnlockOfferCoordinator({
    required this.vault,
    this.store = const FastUnlockOfferStore(),
  });

  final DeviceKeyVault vault;
  final FastUnlockOfferStore store;

  /// Mengambil penawaran yang layak ditampilkan, atau null.
  ///
  /// Perangkat tanpa dukungan (Windows/tanpa kunci layar) dilewati diam-diam.
  Future<FastUnlockOffer?> take({
    required Directory directory,
    required bool atSetup,
  }) async {
    if (!await vault.isSupported()) {
      return null;
    }
    if (await vault.isOptedIn()) {
      await _markDone(directory);
      return null;
    }
    final state = await store.read(directory);
    if (state.done) {
      return null;
    }
    if (atSetup) {
      if (state.offersShown != 0) {
        return null;
      }
      await store.write(
        directory,
        const FastUnlockOfferState(offersShown: 1, done: false),
      );
      return const FastUnlockOffer(stage: FastUnlockOfferStage.setup);
    }
    if (state.offersShown != 1) {
      return null;
    }
    await store.write(
      directory,
      const FastUnlockOfferState(offersShown: 2, done: false),
    );
    return const FastUnlockOffer(stage: FastUnlockOfferStage.login);
  }

  /// Menyimpan pilihan pengguna atas [offer].
  ///
  /// Mengaktifkan di #1 atau memilih apa pun di #2 menandai tawaran selesai
  /// permanen.
  Future<void> recordChoice({
    required Directory directory,
    required FastUnlockOffer offer,
    required bool enabled,
  }) async {
    if (enabled) {
      await vault.setOptedIn(true);
    }
    final state = await store.read(directory);
    final shown = switch (offer.stage) {
      FastUnlockOfferStage.setup =>
        state.offersShown < 1 ? 1 : state.offersShown,
      FastUnlockOfferStage.login =>
        state.offersShown < 2 ? 2 : state.offersShown,
    };
    final done =
        enabled || offer.stage == FastUnlockOfferStage.login || state.done;
    await store.write(
      directory,
      FastUnlockOfferState(offersShown: shown, done: done),
    );
  }

  /// Menghapus state penawaran (dipakai reset Buka Cepat).
  Future<void> reset(Directory directory) async {
    await store.reset(directory);
  }

  Future<void> _markDone(Directory directory) => store.write(
    directory,
    const FastUnlockOfferState(offersShown: 2, done: true),
  );
}
