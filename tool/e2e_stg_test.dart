// E2E app -> STAGING (bukan bagian suite `flutter test`; ada di tool/). Kode app asli: HttpApiTransport, NocoApi,
// SubmitService, fetchDopTasks/dopActionHint, fetchDevMeta, MonevDraft/monevValidate, DopAction.
// Jalankan: E2E_TOK_FILE=<file token plantpp> E2E_T1=<task monev> E2E_T2=<task lainnya> flutter test tool/e2e_stg_test.dart
// Token hanya dibaca dari file (tidak dicetak). Target dikunci ke staging.
import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:coco/acquisition_rules.dart' show newClientSubmissionId;
import 'package:coco/dop.dart';
import 'package:coco/evidence.dart';
import 'package:coco/main.dart' show DraftStore;
import 'package:coco/monev.dart';
import 'package:coco/monev_dev.dart';
import 'package:coco/server.dart';
import 'package:coco/session.dart';
import 'package:coco/transport_io.dart';
import 'package:flutter_test/flutter_test.dart' hide test, setUpAll;
import 'package:flutter_test/flutter_test.dart' as ft show test, setUpAll, Timeout;

class _Mem implements DraftStore {
  final m = <String, String>{};
  @override
  Future<String?> read(String o) async => m[o];
  @override
  Future<void> write(String o, String v) async => m[o] = v;
}

class _Ev implements EvidenceStore {
  final files = <String, Map<String, Uint8List>>{};
  @override
  Future<void> put(String d, EvidenceFile f, Uint8List b) async => (files[d] ??= {})[f.id] = b;
  @override
  Future<Uint8List?> read(String d, EvidenceFile f) async => files[d]?[f.id];
  @override
  Future<void> prune(String d, Set<String> keep) async {}
  @override
  Future<void> removeOrphans(Set<String> live) async {}
}

const kebun = '2364898a-df96-4bdf-a628-d0f9b4499487'; // KBN-0143 DEVELOPMENT
const me = 236; // plantpp
final png = base64Decode('iVBORw0KGgoAAAANSUhEUgAAAAEAAAABCAYAAAAfFcSJAAAADUlEQVR42mNk+M9QDwADhgGAWjR9awAAAABJRU5ErkJggg==');

/// flutter_test memasang HttpOverrides (semua HTTP -> 400/timeout) di zone tes; jalankan dengan client asli.
class _Real extends HttpOverrides {}
void test(String name, Future<void> Function() body) =>
    ft.test(name, () => HttpOverrides.runWithHttpOverrides(body, _Real()), timeout: const ft.Timeout(Duration(minutes: 3)));
void setUpAll(Future<void> Function() body) => ft.setUpAll(() => HttpOverrides.runWithHttpOverrides(body, _Real()));

void main() {
  final env = Platform.environment;
  final out = <String, Object?>{};
  late NocoApi api;
  late SubmitService svc;
  final ev = _Ev();

  setUpAll(() async {
    expect(stagingBaseUrl, contains('noco-scm-stg'));
    api = NocoApi(HttpApiTransport(stagingBaseUrl), token: File(env['E2E_TOK_FILE']!).readAsStringSync().trim());
    svc = SubmitService(api: api, store: _Mem(), userId: me);
    await svc.load();
  });
  tearDownAll(() => File(env['E2E_OUT'] ?? '/dev/null').writeAsStringSync(const JsonEncoder.withIndent(' ').convert(out)));

  Future<Map<String, dynamic>> readBack(String id) async {
    final (rows, _) = await api.list('mobile_submission', filter: {'id': {r'$eq': id}},
        fields: ['id', 'kind', 'review_status', 'apply_result', 'createdById']);
    return rows.single;
  }

  Future<EvidenceFile> photo(String draftId, String name) async {
    final f = validateEvidence(rawName: name, bytes: png, existing: const [], source: 'camera');
    await ev.put(draftId, f, png);
    return f;
  }

  test('1. Tugas saya: task tes terbaca + tombol v12', () async {
    final ts = await fetchDopTasks(api, me);
    final t1 = ts.singleWhere((t) => t.id == env['E2E_T1']), t2 = ts.singleWhere((t) => t.id == env['E2E_T2']);
    final today = witaDay(DateTime.now());
    final h1 = dopActionHint(t1, today, me, dopLevel(['plantpemandu']), dopStatus(t1, today).$2)!;
    final h2 = dopActionHint(t2, today, me, dopLevel(['plantpemandu']), dopStatus(t2, today).$2)!;
    out['tasks'] = {'t1': [t1.code, t1.kebunIds, t1.sections, h1.w, h1.wOff, h1.mOff, dopWorkHint(t1, h1.w)],
      't2': [t2.code, h2.w, h2.wOff, h2.mOff]};
    expect(t1.kebunIds, [kebun]);
    expect([h1.wOff, h1.mOff, dopWorkHint(t1, h1.w)], ['', '', '']);
    expect([h2.wOff, h2.mOff], ['Aktivitas Lainnya diselesaikan lewat Tandai selesai.', '']);
  });

  test('2. Kerjakan T1 -> Monev LP dari app -> APPLIED + progres DOP terbaca', () async {
    final today = witaDay(DateTime.now());
    final dev = await fetchDevMeta(api, kebun);
    out['dev'] = {'lpN': dev.lpN, 'lpLastPct': dev.lpLastPct, 'specs': dev.specs.length, 'geo': dev.geo != null};
    final d = MonevDraft.create(const MonevKebun(id: kebun, label: 'KBN-0143', stream: 'DEVELOPMENT', streamCurrent: 'DEVELOPMENT'),
        today: today);
    d.sections = {'lp'};
    d.date = d.lp.date = today;
    d.lp.pct = (dev.lpLastPct ?? 0) + 5 > 100 ? 100 : (dev.lpLastPct ?? 0) + 5;
    d.lp.notes = 'TES e2e app p1 (Ian) - pembersihan lahan';
    d.lp.files = [await photo(d.id, 'lp-tes.png')];
    final err = monevValidate(d, today, dev: dev);
    expect(err, isEmpty, reason: '$err');
    final up = await svc.uploadAll([for (final f in d.allFiles) (d.id, f)], ev);
    final p = d.payload(up, userId: me, username: 'plantpp');
    final at = DateTime.now().toUtc().toIso8601String();
    await svc.submit(id: d.id, kind: 'MONEV', payload: p, capturedAt: at);
    final r = await readBack(d.id);
    out['monev${env['E2E_RUN'] ?? ''}'] = {'id': d.id, 'review': r['review_status'], 'createdById': r['createdById'], 'apply': r['apply_result']};
    expect(r['review_status'], 'APPLIED');
    // syarat dopProgress web: monev SAVED, kebun, createdById = assignee, tanggal_monev = tanggal task; anak LP tertaut
    final ms = await api.listAll('monev', filter: {'kebunId': {r'$eq': kebun}, 'createdById': {r'$eq': me}, 'status': {r'$eq': 'SAVED'}},
        fields: ['id', 'monev_code', 'tanggal_monev', 'createdById']);
    final mine = [for (final m in ms) if ('${m['tanggal_monev']}'.startsWith(today)) m];
    final lp = await api.listAll('land_preparation_record',
        filter: {'monevId': {r'$in': [for (final m in mine) m['id']]}}, fields: ['id', 'monevId', 'progress_pct', 'is_voided']);
    out['progress'] = {'monev': mine, 'lp': lp};
    expect(lp.where((x) => x['is_voided'] != true && x['progress_pct'] == d.lp.pct), isNotEmpty);
    // kirim ulang id sama (jaringan putus) -> dianggap sudah terkirim, tidak dobel
    final again = await submitToServer(api, id: d.id, kind: 'MONEV', payload: p, capturedAt: at);
    expect(again.status, 'SENT');
    // id sama isi beda -> konflik 409, tidak menimpa
    await expectLater(submitToServer(api, id: d.id, kind: 'MONEV', payload: {...p, 'catatan': 'beda'}, capturedAt: at),
        throwsA(isA<ApiException>().having((e) => e.status, 'status', 409)));
    final ms2 = await api.listAll('monev', filter: {'kebunId': {r'$eq': kebun}, 'createdById': {r'$eq': me}, 'status': {r'$eq': 'SAVED'}},
        fields: ['id', 'tanggal_monev']);
    expect([for (final m in ms2) if ('${m['tanggal_monev']}'.startsWith(today)) m].length, mine.length, reason: 'replay tidak dobel');
  });

  test('3. Tandai selesai T2 (Lainnya): tanpa evidence ditolak lokal, dengan evidence APPLIED', () async {
    final ts = await fetchDopTasks(api, me);
    final t2 = ts.singleWhere((t) => t.id == env['E2E_T2']);
    expect(dopManualErr(t2, 'TES e2e app', 0), isNotEmpty);
    final id = newClientSubmissionId();
    final a = DopAction.create(kind: 'DOP_DONE', t: t2, text: 'TES e2e app p1 (Ian) selesai', id: id,
        evidence: [await photo(id, 'dop-tes.png')]);
    expect(dopManualErr(t2, a.text, a.evidence.length), isEmpty);
    final up = await svc.uploadAll([for (final f in a.evidence) (a.id, f)], ev);
    await svc.submit(id: a.id, kind: a.kind, payload: a.payload(up, userId: me, username: 'plantpp'), capturedAt: a.at);
    final r = await readBack(a.id);
    final t2b = (await fetchDopTasks(api, me)).singleWhere((t) => t.id == env['E2E_T2']);
    out['done'] = {'id': a.id, 'review': r['review_status'], 'apply': r['apply_result'], 'task_status': t2b.status};
    expect(r['review_status'], 'APPLIED');
    expect(t2b.status, 'DONE_MANUAL');
    // aksi kedua pada task yang sudah selesai -> ditolak server dengan pesan
    final a2 = DopAction.create(kind: 'DOP_DONE', t: t2, text: 'ulang', evidence: []);
    await expectLater(svc.submit(id: a2.id, kind: a2.kind, payload: a2.payload(const {}, userId: me, username: 'plantpp'), capturedAt: a2.at),
        throwsA(isA<ApiException>()));
    out['done_again'] = svc.status(a2.id)?.error;
  });
}
