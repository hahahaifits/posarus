/// Halaman **Bantuan & Panduan** penuh (bukan popup).
///
/// Semua penjelasan cara kerja fitur, batas keamanan, dan alur berpindah data
/// dikumpulkan di sini supaya halaman operasional (Sinkronisasi Data, Cadangan,
/// Pengaturan) cukup menampilkan label, status, dan tombol aksi.
///
/// Isi dipisah per topik yang mengikuti menu beranda, lalu dibuka sebagai
/// sub-halaman berisi langkah bernomor dan blok peringatan/tips.
library;

import 'package:material_ui/material_ui.dart';

import '../../domain/services/staff_roles.dart';

/// Nada blok sorotan pada halaman bantuan.
enum HelpCalloutTone {
  /// Informasi biasa.
  info,

  /// Tips pemakaian.
  tip,

  /// Peringatan keamanan/kehilangan data.
  warning,
}

/// Satu blok sorotan (callout) di halaman bantuan.
final class HelpCallout {
  const HelpCallout(this.text, {this.tone = HelpCalloutTone.info});

  final String text;
  final HelpCalloutTone tone;
}

/// Satu topik bantuan.
final class HelpTopic {
  const HelpTopic({
    required this.id,
    required this.title,
    required this.icon,
    required this.intro,
    this.steps = const <String>[],
    this.callouts = const <HelpCallout>[],
    this.capability,
  });

  /// Kunci stabil untuk tes dan navigasi.
  final String id;

  final String title;
  final IconData icon;

  /// Satu kalimat pembuka.
  final String intro;

  /// Langkah bernomor yang ditampilkan sebagai stepper sederhana.
  final List<String> steps;

  /// Blok peringatan/tips penting.
  final List<HelpCallout> callouts;

  /// Kapabilitas yang membuat topik ini relevan; `null` selalu tampil.
  final Capability? capability;
}

/// Daftar topik bantuan, mengikuti urutan menu beranda.
const List<HelpTopic> kHelpTopics = <HelpTopic>[
  HelpTopic(
    id: 'home',
    title: 'Ringkasan & Navigasi Utama',
    icon: Icons.dashboard_outlined,
    intro:
        'Beranda menampilkan ringkasan hari ini; semua menu ada di tombol '
        'menu (tiga garis) di kiri atas.',
    steps: <String>[
      'Ketuk ikon menu di kiri atas untuk membuka daftar menu, lalu pilih '
          'satu. Menu yang tidak tersedia untuk peran Anda tidak ditampilkan.',
      'Kartu identitas staf tampil beberapa detik setelah masuk, lalu naik '
          'dan hilang agar ringkasan langsung terlihat.',
      'Omzet menghitung penjualan hari ini menurut zona waktu toko.',
      'Laba kotor = omzet dikurangi nilai modal barang yang terjual.',
      'Nilai persediaan = modal barang yang masih ada di gudang.',
      'Stok kritis menandai barang yang qty-nya sudah habis atau minus.',
      'Void menampilkan pembatalan terakhir hari ini beserta alasannya.',
      'Ganti Staf dan Kunci Toko ada di bagian bawah menu samping, jadi '
          'bisa dipakai dari halaman mana pun di beranda.',
    ],
    callouts: <HelpCallout>[
      HelpCallout(
        'Kunci Toko menutup sesi dan mengunci database. Membukanya lagi butuh '
        'kata sandi admin, PIN staf, atau Buka Cepat.',
        tone: HelpCalloutTone.warning,
      ),
    ],
  ),
  HelpTopic(
    id: 'pos',
    title: 'Kasir / POS',
    icon: Icons.point_of_sale,
    intro: 'Alur penjualan: pilih barang, bayar, lalu bagikan struk.',
    steps: <String>[
      'Pindai barcode atau ketik nama barang untuk menambahkannya ke keranjang.',
      'Ubah qty dengan tombol + / -; harga mengikuti satuan yang dipilih.',
      'Isi uang diterima, lalu tekan Bayar. Kembalian dihitung otomatis.',
      'Setelah pembayaran, dialog struk menawarkan Bagikan (gambar PNG ke '
          'WhatsApp/aplikasi lain) dan Salin struk sebagai teks.',
      'Riwayat Transaksi menampilkan struk yang sudah dibayar; Ajukan Void '
          'meminta PIN Pemilik/Admin.',
    ],
    callouts: <HelpCallout>[
      HelpCallout(
        'Struk dibagikan sebagai gambar. Tidak ada isian nomor telepon: pilih '
        'kontak langsung di lembar berbagi sistem.',
        tone: HelpCalloutTone.tip,
      ),
    ],
  ),
  HelpTopic(
    id: 'products',
    title: 'Produk',
    icon: Icons.inventory_2,
    intro: 'Tambah barang, atur satuan, barcode, dan harga jual.',
    steps: <String>[
      'Tekan Tambah Produk, isi nama, kategori, dan satuan dasar.',
      'Isi barcode bila ada; barcode ganda ditolak agar pemindaian tetap tepat.',
      'Tentukan harga jual per satuan dan harga modal bila diketahui.',
      'Produk tanpa harga modal muncul di ringkasan sebagai "modal belum '
          'diketahui" supaya laporan laba tidak menyesatkan.',
    ],
  ),
  HelpTopic(
    id: 'stock',
    title: 'Stok & Gudang',
    icon: Icons.warehouse,
    intro: 'Stok bertambah lewat pembelian/restok dan berkurang saat terjual.',
    steps: <String>[
      'Restok menambah qty dan memperbarui nilai modal rata-rata.',
      'Koreksi dipakai untuk selisih hitung fisik; isi alasan agar jejaknya '
          'jelas di riwayat.',
      'Transfer memindahkan qty antar gudang tanpa mengubah total nilai.',
      'Riwayat menampilkan semua pergerakan stok beserta pelakunya.',
    ],
    callouts: <HelpCallout>[
      HelpCallout(
        'Gunakan Koreksi, bukan Restok, untuk barang rusak atau hilang.',
        tone: HelpCalloutTone.tip,
      ),
    ],
  ),
  HelpTopic(
    id: 'reports',
    title: 'Laporan',
    icon: Icons.bar_chart,
    intro: 'Ringkasan penjualan dan persediaan pada rentang tanggal tertentu.',
    capability: Capability.viewSalesReports,
    steps: <String>[
      'Pilih tanggal awal dan akhir; hari ini dipakai bila tidak diubah.',
      'Ringkasan menampilkan omzet, laba kotor, jumlah transaksi, dan void.',
      'Daftar produk terlaris membantu memutuskan restok berikutnya.',
      'Nilai persediaan dihitung dari qty tersisa dikali modal rata-rata.',
    ],
  ),
  HelpTopic(
    id: 'audit',
    title: 'Audit & Tutup Buku',
    icon: Icons.fact_check,
    intro:
        'Menutup buku harian dan menukar data dengan perangkat Kasir/Gudang.',
    capability: Capability.auditBatchClosing,
    steps: <String>[
      'Impor paket transaksi dari perangkat Kasir/Gudang lewat berkas .enc.',
      'Periksa usulan perubahan (mis. barang baru) sebelum disetujui.',
      'Tutup Buku mengunci batch hari itu dan membuat paket katalog baru.',
      'Paket hasil Tutup Buku diantar kembali ke perangkat lewat berkas.',
    ],
    callouts: <HelpCallout>[
      HelpCallout(
        'Semua pertukaran memakai berkas terenkripsi. Tidak ada internet dan '
        'tidak ada server.',
      ),
      HelpCallout(
        'Paket yang masuk dari perangkat yang sudah diputuskan otomatis masuk '
        'karantina; riwayatnya tetap disimpan.',
        tone: HelpCalloutTone.warning,
      ),
    ],
  ),
  HelpTopic(
    id: 'sync',
    title: 'Sinkronisasi Data',
    icon: Icons.sync,
    intro:
        'Tiga sub-halaman: pertukaran data manual, perangkat terdaftar, dan '
        'batas sesi perangkat.',
    capability: Capability.auditBatchClosing,
    steps: <String>[
      'Pertukaran Data Manual: impor paket transaksi, impor balasan perangkat, '
          'dan pintasan ke Audit & Tutup Buku.',
      'Perangkat Terdaftar: lihat Kasir/Gudang, status pairing, lalu Perbarui '
          'undangan atau Batalkan/Putuskan perangkat.',
      'Pengaturan Sesi Perangkat: tentukan batas sesi C&W. Nilainya dibawa '
          'undangan berikutnya, jadi perbarui undangan setelah mengubahnya.',
      'Undangan baru mengirim roster staf dan batas sesi tanpa mengubah '
          'identitas perangkat, sehingga perangkat tetap terpasang.',
    ],
    callouts: <HelpCallout>[
      HelpCallout(
        'Berkas undangan (.pair) berbeda dari paket transaksi (.enc). Layar '
        'impor paket menolak berkas undangan dengan pesan jelas.',
        tone: HelpCalloutTone.warning,
      ),
      HelpCallout(
        'Memutuskan perangkat butuh konfirmasi kunci layar/biometrik. Paket '
        'berikutnya dari perangkat itu akan dikarantina.',
        tone: HelpCalloutTone.warning,
      ),
    ],
  ),
  HelpTopic(
    id: 'backup',
    title: 'Cadangan / Backup',
    icon: Icons.backup,
    intro:
        'Cadangan otomatis, pembersihan berkas lama, dan pemulihan dari .enc.',
    capability: Capability.createBackup,
    steps: <String>[
      'Cadangan Otomatis: pilih jadwal (harian/beberapa hari/custom). Aplikasi '
          'membuat cadangan sendiri saat dibuka, tanpa internet.',
      'Pembersihan Cadangan Lama: atur jumlah cadangan terbaru yang disimpan, '
          'simpan dengan izin Pemilik, lalu jalankan sekarang bila perlu.',
      'Pulihkan & Ekspor: Ekspor menyalin berkas .enc ke folder pilihan; '
          'Pulihkan memeriksa kata sandi/kunci pemulihan lebih dulu.',
      'Sebelum mengganti data, aplikasi berusaha membuat cadangan pengaman.',
    ],
    callouts: <HelpCallout>[
      HelpCallout(
        'Berkas .enc tetap terkunci walau disalin ke komputer lain. Simpan di '
        'tempat aman; tanpa kata sandi/kunci pemulihan isinya tidak bisa dibuka.',
        tone: HelpCalloutTone.warning,
      ),
      HelpCallout(
        'Pemulihan menutup sesi. Setelah selesai, masuk kembali dengan kata '
        'sandi admin dari cadangan tersebut.',
        tone: HelpCalloutTone.info,
      ),
    ],
  ),
  HelpTopic(
    id: 'settings',
    title: 'Pengaturan',
    icon: Icons.settings,
    intro:
        'Empat sub-halaman: identitas & struk, keamanan & akses, kelola staf, '
        'serta diagnostik & info sistem.',
    capability: Capability.manageStoreProfile,
    steps: <String>[
      'Identitas & Struk: nama toko, zona waktu, nomor HP/alamat/email/tautan '
          'toko, catatan kaki, lalu Kustomisasi Struk.',
      'Kustomisasi Struk: warna aksen dari palet, judul struk, urutan baris '
          'header (nama toko, alamat, HP, tanggal), urutan catatan kaki, dan '
          'urutan nomor struk/kasir. Pakai Pratinjau sebelum menyimpan.',
      'Keamanan & Akses: ganti kata sandi admin, atur/ganti PIN, buka kunci '
          'PIN, dan nyalakan Buka Cepat (biometrik).',
      'Kelola Staf: tambah staf, ubah nama/peran, atur ulang PIN, dan '
          'aktif/nonaktifkan staf.',
      'Diagnostik & Info Sistem: ekspor diagnostik, folder data/cadangan, '
          'versi skema, versi aplikasi, dan ID perangkat.',
    ],
    callouts: <HelpCallout>[
      HelpCallout(
        'Nomor struk dan nama kasir adalah isi tetap: hanya urutan keduanya '
        'yang bisa ditukar, dan keduanya selalu di bawah identitas toko.',
        tone: HelpCalloutTone.info,
      ),
      HelpCallout(
        'Buka Cepat menyimpan kunci harian di perangkat. Mematikannya langsung '
        'menghapus kunci itu.',
        tone: HelpCalloutTone.warning,
      ),
    ],
  ),
];

/// Halaman bantuan penuh berisi daftar topik.
class HelpScreen extends StatelessWidget {
  const HelpScreen({super.key, this.role});

  /// Peran aktif; menentukan topik yang relevan.
  final StaffRole? role;

  List<HelpTopic> get _topics {
    final active = role;
    if (active == null) {
      return kHelpTopics;
    }
    return [
      for (final topic in kHelpTopics)
        if (topic.capability == null || active.can(topic.capability!)) topic,
    ];
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final topics = _topics;
    return Scaffold(
      key: const Key('help-screen'),
      appBar: AppBar(
        leading: IconButton(
          key: const Key('help-back'),
          onPressed: () => Navigator.of(context).pop(),
          icon: const Icon(Icons.arrow_back),
        ),
        title: const Text('Bantuan & Panduan'),
      ),
      body: SafeArea(
        child: Center(
          child: ConstrainedBox(
            constraints: const BoxConstraints(maxWidth: 760),
            child: ListView(
              padding: const EdgeInsets.all(16),
              children: [
                Text(
                  'Pilih topik untuk melihat langkah dan catatan pentingnya.',
                  style: theme.textTheme.bodyMedium,
                ),
                const SizedBox(height: 12),
                for (final topic in topics) ...[
                  Card(
                    elevation: 0,
                    margin: const EdgeInsets.only(bottom: 8),
                    shape: RoundedRectangleBorder(
                      borderRadius: BorderRadius.circular(12),
                      side: BorderSide(color: theme.colorScheme.outlineVariant),
                    ),
                    child: ListTile(
                      key: Key('help-topic-${topic.id}'),
                      leading: Icon(topic.icon),
                      title: Text(topic.title),
                      trailing: const Icon(Icons.chevron_right),
                      onTap: () => Navigator.of(context).push(
                        MaterialPageRoute<void>(
                          builder: (_) => HelpTopicPage(topic: topic),
                        ),
                      ),
                    ),
                  ),
                ],
              ],
            ),
          ),
        ),
      ),
    );
  }
}

/// Sub-halaman satu topik: langkah bernomor + blok peringatan/tips.
class HelpTopicPage extends StatelessWidget {
  const HelpTopicPage({super.key, required this.topic});

  final HelpTopic topic;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    return Scaffold(
      key: const Key('help-topic-page'),
      appBar: AppBar(
        leading: IconButton(
          key: const Key('help-topic-back'),
          tooltip: 'Kembali',
          onPressed: () => Navigator.of(context).pop(),
          icon: const Icon(Icons.arrow_back),
        ),
        title: Text(topic.title),
      ),
      body: SafeArea(
        child: Center(
          child: ConstrainedBox(
            constraints: const BoxConstraints(maxWidth: 760),
            child: ListView(
              padding: const EdgeInsets.all(16),
              children: [
                Row(
                  children: [
                    Icon(topic.icon, color: theme.colorScheme.primary),
                    const SizedBox(width: 8),
                    Expanded(
                      child: Text(
                        topic.intro,
                        style: theme.textTheme.bodyMedium,
                      ),
                    ),
                  ],
                ),
                if (topic.steps.isNotEmpty) ...[
                  const SizedBox(height: 16),
                  for (var index = 0; index < topic.steps.length; index++)
                    _HelpStep(number: index + 1, text: topic.steps[index]),
                ],
                for (final callout in topic.callouts) ...[
                  const SizedBox(height: 12),
                  _HelpCalloutBox(callout: callout),
                ],
              ],
            ),
          ),
        ),
      ),
    );
  }
}

class _HelpStep extends StatelessWidget {
  const _HelpStep({required this.number, required this.text});

  final int number;
  final String text;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    return Padding(
      padding: const EdgeInsets.only(bottom: 10),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Container(
            width: 26,
            height: 26,
            alignment: Alignment.center,
            decoration: BoxDecoration(
              color: theme.colorScheme.primaryContainer,
              shape: BoxShape.circle,
            ),
            child: Text(
              '$number',
              style: theme.textTheme.labelMedium?.copyWith(
                color: theme.colorScheme.onPrimaryContainer,
              ),
            ),
          ),
          const SizedBox(width: 10),
          Expanded(child: Text(text, style: theme.textTheme.bodyMedium)),
        ],
      ),
    );
  }
}

class _HelpCalloutBox extends StatelessWidget {
  const _HelpCalloutBox({required this.callout});

  final HelpCallout callout;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final (icon, background, foreground) = switch (callout.tone) {
      HelpCalloutTone.info => (
        Icons.info_outline,
        theme.colorScheme.surfaceContainerHighest,
        theme.colorScheme.onSurface,
      ),
      HelpCalloutTone.tip => (
        Icons.lightbulb_outline,
        theme.colorScheme.secondaryContainer,
        theme.colorScheme.onSecondaryContainer,
      ),
      HelpCalloutTone.warning => (
        Icons.warning_amber_rounded,
        theme.colorScheme.errorContainer,
        theme.colorScheme.onErrorContainer,
      ),
    };
    return Container(
      padding: const EdgeInsets.all(12),
      decoration: BoxDecoration(
        color: background,
        borderRadius: BorderRadius.circular(12),
      ),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Icon(icon, size: 20, color: foreground),
          const SizedBox(width: 8),
          Expanded(
            child: Text(
              callout.text,
              style: theme.textTheme.bodySmall?.copyWith(color: foreground),
            ),
          ),
        ],
      ),
    );
  }
}
