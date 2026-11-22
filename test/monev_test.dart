import 'dart:convert';
import 'dart:io';

import 'package:coco/gap.dart';
import 'package:coco/monev.dart';
import 'package:flutter_test/flutter_test.dart';

/// Paritas Monev app vs web B9 v29 (+ server p1c_monev.js): vektor dari seed/p1c_parity.test.js.
void main() {
  final v = jsonDecode(File('test/monev_vectors.json').readAsStringSync()) as Map<String, dynamic>;
  final set = v['set'] as Map<String, dynamic>;
  final today = v['today'] as String;
  GapPackage pkg(int no) {
    final c = (v['cfg'] as Map)['$no'] as Map;
    return GapPackage.fromJson({
      'version_no': no, 'config_id': 'cfg$no',
      'formula': {'aspect': c['aspect'], 'final': c['final'], 'weights': c['weights'], 'min_fill': c['min_fill'], 'round': c['round']},
      'aspects': set['asp'], 'scopes': set['s'], 'params': set['p'],
    });
  }
  final master = MonevMaster(
    items: [for (final x in v['items'] as List) if (x['active'] == 1)
      MonevItem(id: x['id'], code: x['kode'], label: x['label'], unitId: x['unit'], cat: x['cat'])],
    units: const [MonevRef('u-bibit', 'BIBIT', 'Bibit'), MonevRef('u-kg', 'KG', 'Kg')],
    types: const [MonevRef('t-wet', 'COCOA_WET_POD', 'Buah basah', unitId: 'u-kg')],
  );

  test('validateMonev + gapScopeFor + skor GAP = web untuk semua vektor', () {
    final vs = v['vectors'] as List;
    var n = 0, gap = 0;
    for (final x in vs) {
      final c = x['c'] as Map;
      // item nonaktif tidak ada di master app (web: hanya item aktif di pilihan); kasus itu khusus server.
      final stream = c['stream'] as String;
      final scope = monevGapScope(stream, devFinal: c['devFinal'] == true, contDone: c['contDone'] == true);
      expect(scope, x['scope'], reason: '$c');
      final p = pkg(c['gv'] as int);
      final d = MonevDraft(id: 'x', kebunId: '${c['kebun']}', kebunLabel: '', stream: stream, date: c['date'] as String,
          sections: {for (final s in c['sections'] as List) '$s'}, gapVersion: c['gv'] as int, gapScope: scope,
          gapAns: {for (final e in ((c['gap'] as Map?)?['answers'] as Map? ?? const {}).entries) '${e.key}': '${e.value}'},
          req: [for (final r in (c['req'] as List? ?? const [])) MonevReq.fromJson(r as Map)],
          yld: [for (final y in (c['yld'] as List? ?? const [])) MonevYield.fromJson(y as Map)]);
      final e = monevValidate(d, today, params: p.paramsFor(scope), minFill: p.formula.minFill, gapVersion: p.versionNo, master: master);
      final we = Map<String, String>.from(x['e'] as Map);
      expect(e, we, reason: '$c');
      expect(e.isEmpty, x['ok'], reason: '$c');
      if (x['sum'] != null) {
        final s = x['sum'] as Map;
        final g = monevGapPreview(d, p)!;
        expect([g.expected, g.answered, g.finalScore, g.completenessPct, g.status],
            [s['exp'], s['ans'], s['fin'] == null ? null : (s['fin'] as num).toDouble(), (s['pct'] as num).toDouble(), s['st']], reason: '$c');
        gap++;
      }
      n++;
    }
    expect(n, vs.length);
    expect(gap, greaterThan(200));
  });

  test('streamAt / stream tim (kbCanEditByStream) / peran terbatas', () {
    expect(monevStreamAt(source: 'OVERRIDE', override: 'REHABILITATION', current: 'DEVELOPMENT'), 'REHABILITATION');
    expect(monevStreamAt(source: 'DERIVED', current: 'PRESERVATION'), 'PRESERVATION');
    expect(monevStreamAt(source: 'DERIVED', current: 'X'), 'UNKNOWN');
    expect(monevStreamOk('PRESERVATION', 'PRESERVATION', true), isTrue);
    expect(monevStreamOk('PRESERVATION', 'DEVELOPMENT', true), isFalse);
    expect(monevStreamOk('PRESERVATION', null, true), isFalse);
    expect(monevStreamOk('UNKNOWN', 'DEVELOPMENT', true), isTrue);
    expect(monevStreamOk('PRESERVATION', '*', true), isTrue);
    expect(monevStreamOk('PRESERVATION', null, false), isTrue);
    expect(monevLimited(['plant_ff']), isTrue);
    expect(monevLimited(['plant_fieldCoor']), isTrue);
    expect(monevLimited(['plant_ff', 'plant_spv']), isFalse);
    expect(monevLimited(['plantpemandu']), isFalse);
    expect(monevLimited(['plantext']), isFalse);
  });

  test('payload: hanya bagian aktif, evidence id server, versi GAP saat isi', () {
    final d = MonevDraft(id: 'e1000000-0000-4000-8000-000000000001', kebunId: 'kb', kebunLabel: 'KB', stream: 'PRESERVATION',
        date: '2026-11-05', sections: {'gap', 'req', 'lp'}, gapVersion: 1, gapScope: 'FULL', gapAns: {'p0': 'p0r2'},
        req: [MonevReq(itemId: 'it-sul', qty: 3, reason: ' mati ', purpose: 'TANAM_BARU')], catatan: ' ok ');
    final p = d.payload({}, userId: 7, username: 'u');
    expect(p['kind'], 'MONEV');
    // lp kini ikut terkirim: LP/LT/VT dibuka untuk semua stream (owner 2026-11-16, paritas web v30).
    expect(p['sections'], ['gap', 'req', 'lp']);
    expect(p['gap'], {'version_no': 1, 'scope': 'FULL', 'answers': {'p0': 'p0r2'}, 'note': ''});
    expect(p.containsKey('yield'), isFalse);
    expect(p['catatan'], 'ok');
    expect(p['lampiran'], []);
    final back = MonevDraft.fromJson(jsonDecode(jsonEncode(d.toJson())))!;
    expect(back.payload({}, userId: 7, username: 'u'), p);
  });

  /// Doc 192: `dop_task_id` hanya ikut bila form dibuka DARI task DOP (server menutup task itu).
  /// Form dari halaman kebun tidak mengisinya → field tidak boleh ada di payload.
  test('payload MONEV: dop_task_id hanya saat dibuka dari task DOP', () {
    final d = MonevDraft(id: 'e1000000-0000-4000-8000-000000000002', kebunId: 'kb', kebunLabel: 'KB',
        stream: 'PRESERVATION', date: '2026-11-05', sections: {'yield'}, gapVersion: 1, gapScope: 'FULL');
    final dariKebun = d.payload({}, userId: 7, username: 'u');
    expect(dariKebun.containsKey('dop_task_id'), isFalse, reason: 'dari halaman kebun tanpa dop_task_id');
    final dariTask = d.payload({}, userId: 7, username: 'u', taskId: 'dop-task-uuid-1');
    expect(dariTask['dop_task_id'], 'dop-task-uuid-1');
    expect(dariTask['kind'], 'MONEV');
    expect(dariTask['kebun_id'], 'kb');
    // taskId kosong (bukan dari task) juga tidak disertakan, sama seperti tidak diisi.
    expect(d.payload({}, userId: 7, username: 'u', taskId: '').containsKey('dop_task_id'), isFalse);
  });

  test('newYield default buah basah + satuan produk', () {
    final y = monevNewYield(master, '2026-11-05');
    expect([y.typeId, y.unitId, y.date], ['t-wet', 'u-kg', '2026-11-05']);
  });
}
