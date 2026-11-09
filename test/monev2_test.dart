import 'dart:convert';
import 'dart:io';

import 'package:coco/monev.dart';
import 'package:coco/monev_ext.dart';
import 'package:flutter_test/flutter_test.dart';

/// Paritas P1c-2 app vs web (host dmp v6 validate, D7 utValidate): vektor dari seed/p1c2_parity.test.js.
void main() {
  final v = jsonDecode(File('test/monev2_vectors.json').readAsStringSync()) as Map<String, dynamic>;
  final ms = v['master'] as Map<String, dynamic>;
  List<Map<String, dynamic>> rows(String k) => [for (final x in ms[k] as List) (x as Map).cast<String, dynamic>()];
  final m = ExtMaster.fromRows(acts: rows('acts'), pars: rows('pars'), pests: rows('pests'), units: rows('units'), sts: rows('sts'), rsn: rows('rsn'));
  final today = v['today'] as String;
  final hist = {for (final e in (v['hist'] as Map).entries) e.key as String: DmpHist.fromJson(e.value)};

  test('dmpValidate = web validate untuk semua vektor', () {
    final vs = v['dmp'] as List;
    for (final x in vs) {
      final c = x['c'] as Map;
      final u = DmpDraft.fromJson(c['dmp']);
      final e = dmpValidate(u, m, hist[c['hist']]!, c['stream'] as String, today, c['att'] as int);
      expect(e, Map<String, String>.from(x['e'] as Map), reason: '$c');
    }
    expect(vs.length, greaterThan(80));
  });

  test('utilValidate = web utValidate untuk semua vektor', () {
    final lines = {for (final l in v['lines'] as List) (l as Map)['id'] as String:
      UtilLine(id: l['id'] as String, label: '${l['al'] ?? l['pl'] ?? '—'}', rcCode: '${l['rc']}', rcDate: '', got: l['got'] as num,
          ret: l['ret'] as num, unit: '${l['unit']}')};
    for (final x in v['util'] as List) {
      final sel = [for (final u in x['util'] as List) UtilVal.fromJson(u as Map)];
      expect(utilValidate(sel, m, lines), Map<String, String>.from(x['e'] as Map), reason: '${x['util']}');
    }
  });

  test('periode, state, stagePick (salinan host dmp)', () {
    final fe = m.acts.firstWhere((a) => a.code == 'PRES_FERTILIZATION');
    final mp = m.acts.firstWhere((a) => a.code == 'PRES_MAINTENANCE_PRUNING');
    expect(dmpPeriodKey(fe, '2026-11-05'), '2026');
    expect(dmpPeriodKey(mp, '2026-11-05'), '2026-P6');
    expect(dmpPeriodKey(mp, '2026-01-31'), '2026-P1');
    expect(dmpPStart(mp, '2026-P6'), '2026-11-01');
    expect(dmpPeriodLabel(mp, '2026-P6'), 'Nov–Des 2026');
    expect(dmpPeriodLabel(fe, '2026'), 'tahun 2026');
    final st = dmpStateOf(fe, hist['busy']!, today);
    expect(st.stages.length, 1);
    final open = dmpOpenStages(fe, m, st);
    expect(dmpStagePick(fe, m, st, open[2].id, true), [open[0].id, open[1].id, open[2].id]);
    expect(dmpStagePick(fe, m, st, open[1].id, false), [open[0].id]);
    final ws = m.acts.firstWhere((a) => a.code == 'PRES_WATER_SHOOT_PRUNING');
    expect(dmpStateOf(ws, hist['busy']!, today).lockedAt, '2026-09-01');
    expect(dmpStateOf(ws, hist['busy']!, '2026-08-31').lockedAt, isNull);
  });

  test('payload dmp + util (bentuk yang dibaca server)', () {
    final or = m.acts.firstWhere((a) => a.code == 'PRES_ORGANIC_FERTILIZATION');
    final poc = m.parOf[or.id]!.first;
    final d = MonevDraft(id: '0b6c2f4e-1d2a-4c3b-9e8f-7a6b5c4d3e2f', kebunId: 'k', kebunLabel: 'K', stream: 'PRESERVATION', date: today, sections: {'dmp', 'util'},
        dmp: DmpDraft(a: {or.id: DmpVal(chk: {poc.id: true}, pqty: {poc.id: 10}), 'kosong': DmpVal()}, pests: ['p1'], sev: {'p1': 'LOW', 'p2': 'HIGH'}, note: ' x '),
        util: [UtilVal(lineId: 'l1', statusId: 's', qty: 2, note: ' ok ')]);
    final p = d.payload({}, userId: 1, username: 'u');
    expect(p['dmp'], {'a': {or.id: {'qty': {poc.id: 10}, 'chk': {poc.id: true}}}, 'pests': ['p1'], 'sev': {'p1': 'LOW'}, 'note': 'x'});
    expect(p['util'], [{'line_id': 'l1', 'status_id': 's', 'qty': 2, 'note': 'ok'}]);
    final back = MonevDraft.fromJson(jsonDecode(jsonEncode(d.toJson())));
    expect(back!.dmp.toJson(), d.dmp.toJson());
    expect(back.util.first.toJson(), d.util.first.toJson());
  });

  test('monevValidate: dmp/util tanpa data unduhan -> pesan jelas; lp kini divalidasi di app (p1d)', () {
    final d = MonevDraft(id: 'x', kebunId: 'k', kebunLabel: 'K', stream: 'PRESERVATION', date: today, sections: {'dmp', 'util'});
    final e = monevValidate(d, today);
    expect(e['dmp'], contains('belum terunduh'));
    expect(e['util'], contains('belum terunduh'));
    final e2 = monevValidate(d, today, ext: m, kx: const KebunExt());
    expect(e2['dmp'], 'Isi minimal satu aktivitas atau hama/penyakit teramati');
    expect(e2['util'], 'Pilih minimal 1 barang yang diterima.');
    final dv = MonevDraft(id: 'x', kebunId: 'k', kebunLabel: 'K', stream: 'DEVELOPMENT', date: today, sections: {'lp'});
    expect(monevValidate(dv, today)['lp'], 'Lengkapi isian persiapan lahan yang ditandai.'); // p1d: lp didukung
  });
}
