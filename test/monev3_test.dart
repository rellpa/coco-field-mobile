import 'dart:convert';
import 'dart:io';

import 'package:coco/evidence.dart';
import 'package:coco/monev.dart';
import 'package:coco/monev_dev.dart';
import 'package:flutter_test/flutter_test.dart';

/// Paritas P1d app vs web (kebun_dev_host_v14 lpValidate/ltValidate/vtValidate): vektor dari seed/p1d_parity.test.js.
/// Vektor `ok` = hasil web (dan server). Pengecualian: `over` (jumlah > sisa) ditolak web/app, server memotong (opsi B).
void main() {
  final v = jsonDecode(File('test/monev3_vectors.json').readAsStringSync()) as Map<String, dynamic>;
  final today = v['today'] as String;
  final specs = [for (final s in v['specs'] as List) LtSpec('${s['id']}', '${s['t']}', '${s['id']}')];
  final lines = [
    for (final l in v['lines'] as List)
      VtLine(id: '${l['id']}', code: '${l['code']}', label: '${l['label']}', qty: l['qty'] as num, ret: l['ret'] as num, used: l['used'] as num)
  ];
  final geo = (v['geo'] as Map).cast<String, dynamic>();
  EvidenceFile ev(int i) => EvidenceFile(id: '0b6c2f4e-1d2a-4c3b-9e8f-7a6b5c4d3e${(10 + i).toString().padLeft(2, '0')}', name: 'f$i.jpg', sizeBytes: 100,
      sha256: 'a' * 64, mime: 'image/jpeg', source: 'file');
  List<EvidenceFile> evs(Object? l) => [for (var i = 0; i < (l as List? ?? const []).length; i++) ev(i)];
  bool isInt(Object? x) => x == null || x is int;
  final vs = [for (final x in v['vectors'] as List) (x as Map).cast<String, dynamic>()];

  test('lpValidate = web untuk semua vektor', () {
    var n = 0;
    for (final x in vs.where((x) => x['sec'] == 'lp')) {
      final u = x['u'] as Map;
      if (!isInt(u['pct'])) continue; // app: slider selalu bilangan bulat
      final d = LpDraft(date: '${u['date']}', pct: u['pct'] as int?, notes: '${u['notes']}', files: evs(u['lampiran']));
      expect(lpValidate(d, today).isEmpty, x['ok'], reason: '${x['tag']} server: ${x['err']}');
      n++;
    }
    expect(n, greaterThan(200));
  });

  test('ltValidate = web untuk semua vektor (titik, polygon, alasan wajib)', () {
    var n = 0;
    for (final x in vs.where((x) => x['sec'] == 'lt' && x.containsKey('need'))) {
      final u = x['u'] as Map;
      final pts = u['points'] as List;
      if (!isInt(u['n']) || pts.any((p) => p is! List || p.any((c) => c is! num) || ((p[0] as num).abs() > 180))) continue; // app: angka dari peta/GPS
      final m = DevMeta(specs: specs, geo: x['geo'] == true ? geo : null, need: x['need'] == true, lines: lines);
      final d = LtDraft(date: '${u['date']}', n: u['n'] as int?, reason: '${u['reason']}',
          pts: [for (final p in pts) [(p[0] as num).toDouble(), (p[1] as num).toDouble()]]);
      expect(ltValidate(d, m, today).isEmpty, x['ok'], reason: '${x['tag']} server: ${x['err']}');
      n++;
    }
    expect(n, greaterThan(200));
  });

  test('vtValidate = web untuk semua vektor (over = ditolak app, dipotong server)', () {
    var n = 0, over = 0;
    final m = DevMeta(lines: lines, ltLastN: 120);
    for (final x in vs.where((x) => x['sec'] == 'vt')) {
      final u = x['u'] as Map;
      final ls = u['lines'] as List;
      if (ls.any((l) => !isInt(l['h']) || !isInt(l['m']) || !isInt(l['t']))) continue;
      final d = VtDraft(date: '${u['date']}', cond: '${u['cond']}', files: evs(u['lampiran']),
          sig: '${u['signature']}'.isEmpty ? null : ev(9),
          q: {for (final l in ls) '${l['line_id']}': VtQ(h: l['h'] as int?, m: l['m'] as int?, t: l['t'] as int?, why: l['why'] as String?, note: '${l['note'] ?? ''}')});
      final ok = x['ok'] == true && x['over'] != true;
      final e = vtValidate(d, m, today);
      expect(e.isEmpty, ok, reason: '${x['tag']} server: ${x['err']} app: $e');
      if (x['over'] == true) {
        over++;
        expect(e.values.any((s) => s.contains('melebihi sisa')), isTrue);
      }
      n++;
    }
    expect(n, greaterThan(150));
    expect(over, greaterThan(0));
  });

  test('geometri: inGeo / outCount (polygon + lubang)', () {
    final g = parseDevGeo({'type': 'Polygon', 'coordinates': [
      [[0, 0], [10, 0], [10, 10], [0, 10], [0, 0]],
      [[4, 4], [6, 4], [6, 6], [4, 6], [4, 4]],
    ]})!;
    expect(devInGeo([1.0, 1.0], g), isTrue);
    expect(devInGeo([5.0, 5.0], g), isFalse, reason: 'di dalam lubang');
    expect(devInGeo([11.0, 1.0], g), isFalse);
    expect(devOutCount([[1.0, 1.0], [5.0, 5.0], [20.0, 0.0]], g), 2);
    expect(devOutCount([[20.0, 0.0]], null), 0, reason: 'tanpa polygon: tidak dicek');
    expect(parseDevGeo({'type': 'Feature', 'geometry': {'type': 'MultiPolygon', 'coordinates': [[[[0, 0], [1, 0], [1, 1], [0, 0]]]]}}), isNotNull);
    expect(parseDevGeo({'type': 'Point', 'coordinates': [1, 2]}), isNull);
  });

  test('draft lp/lt/vt: round-trip JSON, allFiles, payload (bentuk yang dibaca server)', () {
    final sig = EvidenceFile(id: '0b6c2f4e-1d2a-4c3b-9e8f-7a6b5c4d3e99', name: 'ttd-verifikasi.png', sizeBytes: 50, sha256: 'b' * 64,
        mime: 'image/png', source: 'signature', category: catSignature);
    final d = MonevDraft(id: '0b6c2f4e-1d2a-4c3b-9e8f-7a6b5c4d3e2f', kebunId: 'kb', kebunLabel: 'KBN', stream: 'DEVELOPMENT', date: today,
        sections: {'lp', 'lt', 'vt'});
    d.lp = LpDraft(date: today, pct: 30, notes: ' bersih lahan ', evNote: 'x', files: [ev(1)]);
    d.lt = LtDraft(date: today, n: 816, size: 'sz1', reason: 'ada tanda terima', pts: [[117.5, 2.15]], files: [ev(2)]);
    d.vt = VtDraft(date: today, signer: 'Pak A', files: [ev(3)], sig: sig, q: {'la': VtQ(h: 40, m: 2, t: 3, why: 'RUSAK'), 'lb': VtQ(on: false, h: 1)});
    final back = MonevDraft.fromJson(jsonDecode(jsonEncode(d.toJson())))!;
    expect(jsonEncode(back.toJson()), jsonEncode(d.toJson()));
    expect(back.vt.sig!.category, catSignature);
    expect([for (final f in d.allFiles) f.id], [ev(1).id, ev(2).id, ev(3).id, sig.id]);
    final up = {for (final f in d.allFiles) f.id: <String, dynamic>{'id': f.id == sig.id ? 'sig-uuid' : f.id.hashCode}};
    final p = d.payload(up, userId: 1, username: 'u');
    expect(p['sections'], ['lp', 'lt', 'vt']);
    expect(p['lp'], {'date': today, 'pct': 30, 'notes': 'bersih lahan', 'ev_note': 'x', 'lampiran': [ev(1).id.hashCode]});
    expect(p['lt'], {'date': today, 'n': 816, 'size_id': 'sz1', 'reason': 'ada tanda terima', 'points': [[117.5, 2.15]], 'lampiran': [ev(2).id.hashCode]});
    expect(p['vt'], {'date': today, 'cond': 'OK', 'signer': 'Pak A', 'signature': 'sig-uuid', 'lampiran': [ev(3).id.hashCode],
      'lines': [{'line_id': 'la', 'h': 40, 'm': 2, 't': 3, 'why': 'RUSAK'}]});
    // bagian dimatikan -> tidak ikut payload / unggahan
    d.sections = {'lp'};
    expect(d.payload(up, userId: 1, username: 'u').containsKey('vt'), isFalse);
    expect(d.allFiles.map((f) => f.id), [ev(1).id]);
  });

  test('monevValidate: lp/lt/vt didukung, tanpa data kebun = minta buka saat ada sinyal', () {
    expect(monevSupported, containsAll(['lp', 'lt', 'vt']));
    final d = MonevDraft(id: '0b6c2f4e-1d2a-4c3b-9e8f-7a6b5c4d3e2f', kebunId: 'kb', kebunLabel: 'KBN', stream: 'DEVELOPMENT', date: today,
        sections: {'lt', 'vt'});
    final e = monevValidate(d, today);
    expect(e['lt_meta'], contains('belum terunduh'));
    expect(e['vt_meta'], contains('belum terunduh'));
    expect(e.keys.toList().indexOf('vt'), lessThan(e.keys.toList().indexOf('lt')), reason: 'urutan web: vt, lt, lp');
  });

  test('DevMeta: round-trip, sisa, ringkasan LP', () {
    final m = DevMeta(lpN: 2, lpStart: '2026-09-01', lpLastPct: 40, lpLastDate: '2026-11-01', specs: specs, geo: geo, need: true, ltLastN: 816,
        ltLastDate: '2026-10-01', lines: lines);
    final b = DevMeta.fromJson(jsonDecode(jsonEncode(m.toJson())))!;
    expect(jsonEncode(b.toJson()), jsonEncode(m.toJson()));
    expect(b.open.length, lines.where((l) => l.sisa > 0).length);
    expect(m.lpSummary('2026-11-06'), 'Progres terakhir 40% (01/11/2026) · mulai 01/09/2026 · hari ke-67 dari target ~60 hari (lewat target)');
    expect(const DevMeta().lpSummary(today), startsWith('Belum ada catatan'));
  });
}
