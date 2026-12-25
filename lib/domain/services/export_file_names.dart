/// Nama berkas ekspor manual Posarus.
///
/// Pola `<kode perangkat>-<jenis>-Posarus.<ekstensi>` menaruh kode perangkat di
/// depan supaya berkas mudah dicari di folder unduhan, sedangkan jenis
/// (`undangan`, `balasan`, `paket`, `katalog`) membedakan isi berkas. Nama
/// sengaja stabil per kode + hari kerja: menyimpan ulang berkas yang sama
/// mengganti berkas lama, bukan menumpuk salinan baru.
library;

/// Nama berkas undangan `O&A -> C&W`.
String invitationExportFileName(String deviceCode) =>
    '${deviceCode.trim()}-undangan-Posarus.pair';

/// Nama berkas balasan `C&W -> O&A`.
String responseExportFileName(String deviceCode) =>
    '${deviceCode.trim()}-balasan-Posarus.pair';

/// Nama berkas paket transaksi `C&W -> O&A` untuk satu hari kerja.
String packetExportFileName(String deviceCode, String businessDate) =>
    '${deviceCode.trim()}-paket-${businessDate.trim()}-Posarus.enc';

/// Nama berkas paket katalog `O&A -> C&W` untuk satu hari kerja.
String catalogExportFileName(String deviceCode, String businessDate) =>
    '${deviceCode.trim()}-katalog-${businessDate.trim()}-Posarus.enc';
