// Probe dev: ukur tulis/baca data kerja besar (±9.300 petani) di storage Android.
// flutter build apk --debug -t tool/probe_storage_main.dart ; lihat logcat "PROBE".
import 'dart:convert';

import 'package:coco/draft_store_io.dart';
import 'package:flutter/material.dart';

Future<void> main() async {
  WidgetsFlutterBinding.ensureInitialized();
  final rows = [
    for (var i = 0; i < 9300; i++)
      {'id': i, 'nama_lengkap': 'Petani Contoh Nomor $i', 'individual_beneficiary_code': 'IBC-${100000 + i}',
        'nama_desa': 'Kampung Contoh ${i % 112}', 'kampung_id': 'kp-${i % 112}', 'latitude': 2.1 + i / 1e5,
        'longitude': 117.4 + i / 1e5},
  ];
  final raw = jsonEncode({'petani': rows});
  const s = SecureDraftStore();
  var out = 'PROBE size=${raw.length}';
  try {
    final w = Stopwatch()..start();
    await s.write('probe_big', raw);
    out += ' write_ms=${w.elapsedMilliseconds}';
    final r = Stopwatch()..start();
    final back = await s.read('probe_big');
    out += ' read_ms=${r.elapsedMilliseconds} ok=${back == raw}';
    await s.write('probe_big', '');
  } catch (e) {
    out += ' ERROR=$e';
  }
  debugPrint(out);
  runApp(MaterialApp(home: Scaffold(body: Center(child: Text(out)))));
}
