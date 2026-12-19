// Entry point Flutter TIPIS untuk uji 1d (Android) Bagian 1.
//
// Jalankan di perangkat Android:
//   flutter run -d android -t spike/android_main.dart
//
// Tidak ada `exit()` di sini: seluruh gate dijalankan oleh
// `runSqlCipherSpike()` (pure Dart) dan hasilnya DITAMPILKAN, supaya aplikasi
// tidak mati sebelum log terbaca. Status LULUS/GAGAL terlihat di layar.

import 'package:material_ui/material_ui.dart';
import 'package:path_provider/path_provider.dart';

import 'sqlcipher_check.dart';

void main() {
  WidgetsFlutterBinding.ensureInitialized();
  runApp(const SpikeApp());
}

class SpikeApp extends StatelessWidget {
  const SpikeApp({super.key});

  @override
  Widget build(BuildContext context) {
    return MaterialApp(
      title: 'posarus spike',
      theme: ThemeData(
        colorScheme: ColorScheme.fromSeed(seedColor: Colors.deepPurple),
      ),
      home: const SpikePage(),
    );
  }
}

class SpikePage extends StatefulWidget {
  const SpikePage({super.key});

  @override
  State<SpikePage> createState() => _SpikePageState();
}

class _SpikePageState extends State<SpikePage> {
  bool _running = false;
  SpikeResult? _result;
  String? _error;

  @override
  void initState() {
    super.initState();
    _run();
  }

  Future<void> _run() async {
    setState(() {
      _running = true;
      _result = null;
      _error = null;
    });
    try {
      final tempDir = await getTemporaryDirectory();
      final result = await runSqlCipherSpike(baseDir: tempDir);
      if (!mounted) return;
      setState(() {
        _result = result;
        _running = false;
      });
    } catch (e) {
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
    final result = _result;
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
          Expanded(child: Text('Menjalankan gate SQLCipher...')),
        ],
      );
    } else if (error != null) {
      status = Text(
        'ERROR: $error',
        style: TextStyle(color: theme.colorScheme.error),
      );
    } else if (result != null) {
      status = Text(
        result.summary,
        style: TextStyle(
          fontWeight: FontWeight.bold,
          color: result.ok ? Colors.green.shade800 : theme.colorScheme.error,
        ),
      );
    } else {
      status = const Text('Belum dijalankan.');
    }

    final logs = result == null ? (error ?? '') : result.logs.join('\n');

    return Scaffold(
      appBar: AppBar(title: const Text('posarus - Spike SQLCipher')),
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
              if (result != null)
                Text(
                  'exitCode = ${result.exitCode}',
                  style: theme.textTheme.bodySmall,
                ),
              const SizedBox(height: 8),
              SelectableText(
                logs,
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
