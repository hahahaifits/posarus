// Entry point Flutter TIPIS untuk spike KDF PIN di perangkat (ADR 0006 §10).
//
// Jalankan di perangkat Android/Windows:
//   flutter run -d android -t spike/pin_kdf_bench_android.dart
//
// Hasil tampil di layar: iterasi 25k/50k/100k, rata-rata/min/maks, dan apakah
// rata-ratanya masuk pita diterima 500-2.000 ms. Salin angka + model perangkat
// ke laporan; konstanta final tetap menunggu keputusan pemilik.

import 'package:material_ui/material_ui.dart';

import 'pin_kdf_bench.dart';

void main() {
  WidgetsFlutterBinding.ensureInitialized();
  runApp(const PinKdfBenchApp());
}

class PinKdfBenchApp extends StatelessWidget {
  const PinKdfBenchApp({super.key});

  @override
  Widget build(BuildContext context) {
    return MaterialApp(
      title: 'posarus spike KDF PIN',
      theme: ThemeData(
        colorScheme: ColorScheme.fromSeed(seedColor: Colors.deepPurple),
      ),
      home: const PinKdfBenchPage(),
    );
  }
}

class PinKdfBenchPage extends StatefulWidget {
  const PinKdfBenchPage({super.key});

  @override
  State<PinKdfBenchPage> createState() => _PinKdfBenchPageState();
}

class _PinKdfBenchPageState extends State<PinKdfBenchPage> {
  static const int _rounds = 5;

  bool _running = false;
  String? _output;
  String? _error;

  @override
  void initState() {
    super.initState();
    _run();
  }

  Future<void> _run() async {
    setState(() {
      _running = true;
      _output = null;
      _error = null;
    });
    try {
      final rows = await runPinKdfBench(rounds: _rounds);
      final output = formatPinKdfBenchRows(rows, rounds: _rounds);
      debugPrint('[pin_kdf_bench] $output');
      if (!mounted) return;
      setState(() {
        _output = output;
        _running = false;
      });
    } catch (e) {
      debugPrint('[pin_kdf_bench] ERROR: $e');
      if (!mounted) return;
      setState(() {
        _error = '$e';
        _running = false;
      });
    }
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final output = _output;
    final error = _error;

    final Widget status;
    if (_running) {
      status = const Row(
        children: [
          SizedBox(
            width: 18,
            height: 18,
            child: CircularProgressIndicator(strokeWidth: 2),
          ),
          SizedBox(width: 12),
          Expanded(child: Text('Mengukur PBKDF2 25k/50k/100k...')),
        ],
      );
    } else if (error != null) {
      status = Text(
        'ERROR: $error',
        style: TextStyle(color: theme.colorScheme.error),
      );
    } else {
      status = const Text(
        'Selesai. Catat angka + model perangkat ke laporan.',
        style: TextStyle(fontWeight: FontWeight.bold),
      );
    }

    return Scaffold(
      appBar: AppBar(title: const Text('posarus - Spike KDF PIN')),
      body: SafeArea(
        child: SingleChildScrollView(
          padding: const EdgeInsets.all(16),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              Card(
                child: Padding(
                  padding: const EdgeInsets.all(12),
                  child: status,
                ),
              ),
              const SizedBox(height: 12),
              SelectableText(
                output ?? error ?? '',
                style: const TextStyle(fontFamily: 'monospace', fontSize: 12),
              ),
              const SizedBox(height: 16),
              ElevatedButton(
                onPressed: _running ? null : _run,
                child: Text(_running ? 'Menjalankan...' : 'Jalankan ulang'),
              ),
            ],
          ),
        ),
      ),
    );
  }
}
