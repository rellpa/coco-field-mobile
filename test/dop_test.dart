import 'dart:convert';
import 'dart:io';

import 'package:coco/dop.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  group('DOP paritas web v12 (seed/p1b_vectors.js)', () {
    final v = jsonDecode(File('test/dop_vectors.json').readAsStringSync()) as Map;
    final today = v['today'] as String, me = v['me'] as int;
    final cases = v['cases'] as List;

    test('${cases.length} kasus: level, status, aksi, pesan error sama', () {
      expect(cases.length, greaterThan(1000));
      for (final c in cases) {
        final t = DopTask.fromJson(c['t'])!;
        final roles = [for (final r in c['roles'] as List) '$r'];
        final lv = dopLevel(roles);
        expect(lv, c['level'], reason: 'level $roles');
        final st = dopStatus(t, today).$2;
        expect(st, c['label'], reason: 'status ${c['t']}');
        final a = dopActions(t, today, me, lv, st);
        expect(a.contains('manual'), c['manual'], reason: 'manual ${c['t']} $roles');
        expect(a.contains('alasan'), c['alasan'], reason: 'alasan ${c['t']} $roles');
        expect(a.contains('kerjakan'), c['kerjakan'], reason: 'kerjakan ${c['t']} $roles');
        expect(a.contains('update'), c['update'], reason: 'update ${c['t']} $roles');
        final h = dopActionHint(t, today, me, lv, st);
        final wh = c['hint'] as Map?;
        expect(h == null, wh == null, reason: 'hint ${c['t']} $roles');
        if (h != null) expect([h.w, h.wOff, h.mOff], [wh!['w'], wh['wOff'], wh['mOff']], reason: 'hint ${c['t']} $roles');
        final inputs = [('', 0), ('', 1), ('ok', 0), ('ok', 1), ('  ', 1)];
        for (var i = 0; i < inputs.length; i++) {
          expect(dopManualErr(t, inputs[i].$1, inputs[i].$2), (c['err'] as List)[i], reason: 'err $i ${c['t']}');
        }
      }
    });
  });

  test('witaDay: batas hari WITA', () {
    expect(witaDay(DateTime.utc(2026, 11, 4, 15, 59)), '2026-11-04');
    expect(witaDay(DateTime.utc(2026, 11, 4, 16, 0)), '2026-11-05');
  });

  test('payload DONE/REASON sesuai yang dibaca server', () {
    final t = DopTask.fromJson({'id': 'T1', 'task_code': 'DOP-1', 'tanggal': '2026-11-05', 'activity_type': 'LAINNYA',
      'status': 'OPEN', 'assigneeId': 7})!;
    final d = DopAction.create(kind: 'DOP_DONE', t: t, text: '  sudah  ', now: DateTime.utc(2026, 11, 5, 3));
    final p = d.payload({}, userId: 7, username: 'ff');
    expect(p['task_id'], 'T1');
    expect(p['catatan_hasil'], 'sudah');
    expect(p['lampiran'], isEmpty);
    expect(p['done_at'], '2026-11-05T03:00:00.000Z');
    expect(p.containsKey('alasan'), isFalse);
    final r = DopAction.create(kind: 'DOP_REASON', t: t, text: 'hujan');
    final pr = r.payload({}, userId: 7, username: 'ff');
    expect(pr['alasan'], 'hujan');
    expect(pr.containsKey('catatan_hasil'), isFalse);
    // round-trip antrean
    expect(DopAction.fromJson(jsonDecode(jsonEncode(d.toJson())))!.at, d.at);
    expect(DopAction.fromJson({'id': 'bukan-uuid', 'kind': 'DOP_DONE'}), isNull);
    // tampilan sesudah apply
    final done = t.applied(d);
    expect(done.status, 'DONE_MANUAL');
    expect(dopStatus(done, '2026-11-05').$2, 'Selesai');
    expect(t.applied(r).alasan, 'hujan');
  });

  test('bypass impact hanya untuk MONEV/SL/AKUISISI', () {
    DopTask mk(String a) => DopTask(id: 'x', code: 'c', tanggal: '2026-11-05', activityType: a);
    expect(dopBypassImpact(mk('MONEV')), hasLength(3));
    expect(dopBypassImpact(mk('LAINNYA')), isEmpty);
    expect(dopReasonErr(' '), 'Alasan wajib diisi.');
    expect(dopReasonErr('x' * 1001), contains('maksimal'));
  });
}
