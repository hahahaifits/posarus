/// Teks loading bersama agar semua layar memakai kalimat yang sama.
///
/// Semua konstanta hanya menyebut perkiraan durasi yang jujur (tidak ada angka
/// keras seperti "7 detik" atau "di Windows bisa ..."). Durasi nyata KDF
/// berbeda antar perangkat, jadi teks cukup memberi tahu bahwa proses berjalan.
library;

/// Verifikasi kata sandi admin (login, buka kunci, ganti kata sandi).
const String kVerifyPasswordText =
    'Sedang memverifikasi kata sandi. Proses berlangsung sekitar 5 detik.';

/// Verifikasi PIN admin/staf (void, atur PIN).
const String kVerifyPinText =
    'Sedang memverifikasi PIN. Proses berlangsung sekitar 5 detik.';

/// Pembuatan toko baru (kunci enkripsi + migrasi skema).
const String kCreateStoreText =
    'Sedang menyiapkan kunci toko dan menyiapkan data awal. Jangan tutup '
    'aplikasi selama proses berjalan.';

/// Penyimpanan PIN admin pertama kali atau PIN baru.
const String kSavePinText =
    'Sedang menyimpan PIN. Jangan tutup aplikasi selama proses berjalan.';

/// Penggantian kata sandi admin tanpa enkripsi ulang database.
const String kChangePasswordText =
    'Sedang mengganti kata sandi admin. Jangan tutup aplikasi selama proses '
    'berjalan.';

/// Penyimpanan pengaturan toko.
const String kSaveSettingsText =
    'Sedang menyimpan pengaturan. Jangan tutup aplikasi selama proses berjalan.';

/// Pembuatan berkas cadangan `.enc`.
const String kCreateBackupText =
    'Sedang membuat berkas cadangan. Jangan tutup aplikasi selama proses '
    'berjalan.';

/// Pemeriksaan berkas cadangan sebelum dipulihkan.
const String kPrepareRestoreText =
    'Sedang memeriksa berkas cadangan dan membuka kuncinya. Jangan tutup '
    'aplikasi selama proses berjalan.';

/// Penerapan isi cadangan (termasuk cadangan pengaman).
const String kApplyRestoreText =
    'Sedang membuat cadangan pengaman lalu memulihkan data. Jangan tutup '
    'aplikasi selama proses berjalan.';

/// Penerapan isi cadangan tanpa data toko lama (tanpa cadangan pengaman).
const String kApplyRestoreDataText =
    'Sedang memulihkan data dari cadangan. Jangan tutup aplikasi selama '
    'proses berjalan.';

/// Proses umum yang belum punya teks khusus.
const String kWorkingText =
    'Sedang bekerja. Jangan tutup aplikasi selama proses berjalan.';
