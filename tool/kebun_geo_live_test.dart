// Cek live (staging, bukan bagian suite): fetchKebunGeo dengan token akun lapangan.
// Pakai: E2E_TOK_FILE=/path/token flutter test tool/kebun_geo_live_test.dart   (token tidak disimpan di repo)
import 'dart:convert';
import 'dart:io';

import 'package:coco/kebun_geo.dart';
import 'package:coco/server.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  test('fetchKebunGeo staging (akun lapangan)', () async {
    final api = NocoApi(HttpApiTransport(stagingBaseUrl), token: File(Platform.environment['E2E_TOK_FILE']!).readAsStringSync().trim());
    final sw = Stopwatch()..start();
    final pet = await api.listAll('master_beneficiary', fields: ['id', 'nama_lengkap'], maxRows: 20000);
    final k = await fetchKebunGeo(api, petaniNames: {for (final p in pet) '${p['id']}': '${p['nama_lengkap'] ?? ''}'});
    final byS = <String, int>{};
    for (final x in k) {
      byS[x.stream] = (byS[x.stream] ?? 0) + 1;
    }
    // ignore: avoid_print
    print('KGEO ${jsonEncode({
      'kebun': k.length, 'with_polygon': k.where((x) => x.hasPolygon).length,
      'no_geom': k.where((x) => x.center == null).length, 'with_petani': k.where((x) => x.petani.isNotEmpty).length,
      'stored_bytes': utf8.encode(jsonEncode([for (final x in k) x.toJson()])).length, 'ms': sw.elapsedMilliseconds, 'streams': byS,
    })}');
    expect(k, isNotEmpty);
    expect(k.where((x) => x.hasPolygon), isNotEmpty);
  }, timeout: const Timeout(Duration(minutes: 2)));
}
