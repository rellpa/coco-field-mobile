import 'dart:convert';
import 'dart:typed_data';

import 'package:coco/dop.dart';
import 'package:coco/dop_page.dart';
import 'package:coco/evidence.dart';
import 'package:coco/main.dart';
import 'package:coco/server.dart';
import 'package:coco/session.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

import '_geo_fake.dart';

class _Store implements DraftStore {
  final v = <String, String>{};
  @override
  Future<String?> read(String o) async => v[o];
  @override
  Future<void> write(String o, String s) async => v[o] = s;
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

class _Picker implements EvidencePicker {
  @override
  Future<PickedBytes?> camera() async => PickedBytes('foto.jpg', Uint8List.fromList([0xFF, 0xD8, 0xFF, 0xE0, 1, 2]));
  @override
  Future<List<PickedBytes>> files({required int max}) async => [];
}

/// Server palsu: dop_task milik user + mobile_submission:create (tolak bila [reject]).
class _Srv implements ApiTransport {
  _Srv(this.tasks);
  final List<Map<String, dynamic>> tasks;
  final created = <Map<String, dynamic>>[];
  final calls = <String>[];
  bool offline = false;
  String reject = '';
  int _att = 0;

  @override
  Future<ApiResponse> send(String method, String path, {Map<String, String> query = const {}, Object? body,
      String? token, Map<String, String> headers = const {}}) async {
    calls.add('$method $path');
    if (offline) throw const ApiOffline('Koneksi putus');
    switch (path) {
      case 'dop_task:list':
        final f = query['filter'] ?? '';
        expect(f, contains('"assigneeId":{"\$eq":7}'));
        return ApiResponse(200, {'data': [for (final t in tasks) {...t}..remove('kebun_list')], 'meta': {'count': tasks.length}});
      case 'dop_task_kebun:list':
        final rows = [for (final t in tasks) for (final k in t['kebun_list'] as List) {'id': 'x', 'taskId': t['id'], 'kebunId': k['kebunId']}];
        return ApiResponse(200, {'data': rows, 'meta': {'count': rows.length}});
      case 'mobile_submission:list':
        return const ApiResponse(200, {'data': [], 'meta': {'count': 0}});
      case 'mobile_submission:create':
        if (reject.isNotEmpty) return ApiResponse(400, {'errors': [{'message': reject}]});
        created.add((body as Map).cast<String, dynamic>());
        return ApiResponse(200, {'data': {'id': (body)['id']}});
    }
    return const ApiResponse(404, {'errors': [{'message': 'not found'}]});
  }

  @override
  Future<ApiResponse> upload(String path, {required String filename, required String mime, required List<int> bytes,
      String? token}) async {
    calls.add('UPLOAD $filename');
    if (offline) throw const ApiOffline('Koneksi putus');
    return ApiResponse(200, {'data': {'id': 900 + (++_att), 'url': '/x', 'filename': filename}});
  }
}

Map<String, dynamic> _t(String code, String day, String act, {int assignee = 7, String status = 'OPEN', String alasan = '',
    String type = 'PLAN', List<String> kebun = const ['kb-1'], String petani = '', String kampung = ''}) => {
  'id': 'id-$code', 'task_code': code, 'tanggal': day, 'task_type': type, 'activity_type': act, 'status': status,
  'assigneeId': assignee, 'assignerId': 9, 'createdById': 9, 'alasan': alasan, 'kebun_list': [for (final k in kebun) {'kebunId': k}],
  'monev_sections': ['gap', 'lp'], 'targetPetaniId': petani, 'targetKampungId': kampung,
};

const _user = SessionUser(id: 7, username: 'ff', roles: ['plantext']);
final _now = DateTime.utc(2026, 11, 5, 4); // 12:00 WITA

Future<(_Srv, _Store, _Ev)> _pump(WidgetTester tester, List<Map<String, dynamic>> tasks, {bool offline = false,
    _Store? store, Future<void> Function(DopTask, String)? onWork, String? kebunId,
    Future<void> Function(DopTask)? onSl, Future<void> Function(DopTask)? onAcq,
    Map<String, String>? kebunLabels, Map<String, String>? petaniLabels}) async {
  final srv = _Srv(tasks)..offline = offline;
  final st = store ?? _Store();
  final api = NocoApi(srv)..token = 'tok';
  final svc = SubmitService(api: api, store: st, userId: 7);
  await svc.load();
  final ev = _Ev();
  await tester.pumpWidget(MaterialApp(home: DopPage(store: st, user: _user, api: api, submit: svc,
      kebunLabels: kebunLabels ?? const {'kb-1': 'KB-001 · Budi', 'kb-2': 'KB-002 · Sari'},
      petaniLabels: petaniLabels ?? const {}, picker: _Picker(), evidenceStore: ev, now: _now,
      onWork: onWork, onSl: onSl, onAcq: onAcq, kebunId: kebunId)));
  await tester.pumpAndSettle();
  return (srv, st, ev);
}

/// P3: task SL sekarang bisa dikerjakan di HP (buka catatan Sekolah Lapang).
void _slTest() {
  testWidgets('P3: Kerjakan task SL membuka catatan Sekolah Lapang di HP', (tester) async {
    final opened = <String>[];
    await _pump(tester, [_t('S1', '2026-11-05', 'SL')], onWork: (t, k) async {}, onSl: (t) async => opened.add(t.code));
    expect(find.byKey(const Key('dopHint_S1')), findsNothing, reason: 'SL tidak lagi diarahkan ke web');
    final w = tester.widget<FilledButton>(find.byKey(const Key('dopWork_S1')));
    expect(w.onPressed, isNotNull);
    await tester.tap(find.byKey(const Key('dopWork_S1')));
    await tester.pumpAndSettle();
    expect(opened, ['S1']);
  });
}

/// Task Akuisisi kebun (owner 2026-11-20): dulu di HP diarahkan "lewat web", padahal web
/// menolak PFF/Pemandu ("Peran Anda tidak bisa menambah kebun"). Sekarang dikerjakan di app:
/// tombol Kerjakan membuka form akuisisi dengan petani/kampung target task.
void _acqTest() {
  testWidgets('Akuisisi: Kerjakan membuka form akuisisi + target task ikut', (tester) async {
    final opened = <String>[];
    await _pump(tester, [_t('A1', '2026-11-05', 'AKUISISI', kebun: const [], petani: '33', kampung: '77')],
        onAcq: (t) async => opened.add('${t.code}|${t.targetPetaniId}|${t.targetKampungId}'));
    expect(find.byKey(const Key('dopHint_A1')), findsNothing, reason: 'Akuisisi tidak lagi diarahkan ke web');
    expect(tester.widget<FilledButton>(find.byKey(const Key('dopWork_A1'))).onPressed, isNotNull);
    await tester.tap(find.byKey(const Key('dopWork_A1')));
    await tester.pumpAndSettle();
    expect(opened, ['A1|33|77']);
  });

  testWidgets('Akuisisi tanpa onAcq (mode contoh): disabled dengan alasan', (tester) async {
    await _pump(tester, [_t('A2', '2026-11-05', 'AKUISISI', kebun: const [])]);
    expect(tester.widget<FilledButton>(find.byKey(const Key('dopWork_A2'))).onPressed, isNull);
    expect(tester.widget<Text>(find.byKey(const Key('dopHint_A2'))).data, 'Akuisisi dibuka dari Beranda.');
  });
}

Future<void> _fillSend(WidgetTester tester, String text) async {
  await tester.enterText(find.byKey(const Key('dopText')), text);
  await tester.tap(find.byKey(const Key('dopSend')));
  await tester.pumpAndSettle();
}

void main() {
  useNoGps();
  _slTest();
  _acqTest();

  // Ikon tombol kerja disamakan dengan beranda (laporan user 2026-11-21: di halaman DOP masih play).
  testWidgets('ikon tombol kerja = ikon beranda: Kerjakan pakai play, Update laporan pakai pensil-catatan', (tester) async {
    IconData workIcon(String code) => tester
        .widget<Icon>(find.descendant(of: find.byKey(Key('dopWork_$code')), matching: find.byType(Icon)))
        .icon!;
    await _pump(tester, [
      _t('K1', '2026-11-05', 'MONEV'), // hari ini -> Kerjakan
      _t('U1', '2026-11-04', 'MONEV'), // sudah lewat -> Update laporan
    ]);
    await tester.tap(find.byKey(const Key('dopFlt_all')));
    await tester.pumpAndSettle();

    expect(workIcon('K1'), Icons.play_arrow_rounded);
    expect(find.descendant(of: find.byKey(const Key('dopWork_K1')), matching: find.text('Kerjakan')), findsOneWidget);
    expect(workIcon('U1'), Icons.edit_note_outlined);
    expect(find.descendant(of: find.byKey(const Key('dopWork_U1')), matching: find.text('Update laporan')), findsOneWidget);
  });
  testWidgets('Lainnya: wajib evidence, lalu terkirim + task jadi Selesai', (tester) async {
    final (srv, st, _) = await _pump(tester, [_t('D1', '2026-11-05', 'LAINNYA'), _t('D2', '2026-11-06', 'LAINNYA')]);
    expect(find.text('KB-001 · Budi'), findsWidgets);
    // task besok: belum bisa ditandai (filter Perlu tindakan menyembunyikannya)
    expect(find.byKey(const Key('dopTask_D2')), findsNothing);
    await tester.tap(find.byKey(const Key('dopDone_D1')));
    await tester.pumpAndSettle();
    await _fillSend(tester, 'sudah dikunjungi');
    expect(find.text('Activity Lainnya ditutup dengan lampiran evidence.'), findsOneWidget);
    expect(srv.created, isEmpty);
    await tester.tap(find.byKey(const Key('dopEvCamera')));
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const Key('dopSend')));
    await tester.pumpAndSettle();
    expect(srv.created, hasLength(1));
    final c = srv.created.single;
    expect(c['kind'], 'DOP_DONE');
    expect(c['id'], c['client_submission_id']);
    final p = c['payload_original'] as Map;
    expect(p['task_id'], 'id-D1');
    expect(p['lampiran'], [901]);
    expect(c['payload_hash'], payloadHash(p.cast<String, dynamic>()));
    expect(find.textContaining('D1 ditandai selesai'), findsOneWidget);
    // cek lokasi ikut payload (tanpa GPS → ditandai, tetap terkirim)
    expect((p['geo_check'] as Map)['status'], 'NO_GPS');
    await tester.tap(find.byKey(const Key('dopFlt_all')));
    await tester.pumpAndSettle();
    expect(find.descendant(of: find.byKey(const Key('dopTask_D1')), matching: find.text('Selesai')), findsOneWidget);
    expect(find.byKey(const Key('dopDone_D1')), findsNothing);
    final (cached, _) = await DopStore(st, 7).readTasks();
    expect(cached.firstWhere((t) => t.code == 'D1').status, 'DONE_MANUAL');
  });

  testWidgets('Monev: konfirmasi bypass seperti web', (tester) async {
    final (srv, _, _) = await _pump(tester, [_t('M1', '2026-11-05', 'MONEV')]);
    await tester.tap(find.byKey(const Key('dopDone_M1')));
    await tester.pumpAndSettle();
    await _fillSend(tester, 'monev manual');
    expect(find.text('Tandai selesai tanpa isi form?'), findsOneWidget);
    await tester.tap(find.text('Kembali'));
    await tester.pumpAndSettle();
    expect(srv.created, isEmpty);
    await tester.tap(find.byKey(const Key('dopSend')));
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const Key('dopImpactOk')));
    await tester.pumpAndSettle();
    expect(srv.created.single['kind'], 'DOP_DONE');
  });

  testWidgets('alasan: hanya task lewat milik sendiri; ditolak server tampil di sheet', (tester) async {
    final (srv, _, _) = await _pump(tester, [_t('R1', '2026-11-03', 'SL'), _t('R2', '2026-11-03', 'SL', assignee: 8)]);
    expect(find.byKey(const Key('dopReason_R1')), findsOneWidget);
    expect(find.byKey(const Key('dopTask_R2')), findsNothing, reason: 'task orang lain tidak perlu tindakan');
    await tester.tap(find.byKey(const Key('dopReason_R1')));
    await tester.pumpAndSettle();
    await _fillSend(tester, '   ');
    expect(find.text('Alasan wajib diisi.'), findsOneWidget);
    srv.reject = 'Task DOP-R1 sudah tidak terbuka (CANCELLED).';
    await _fillSend(tester, 'hujan deras');
    expect(find.textContaining('Ditolak server: Task DOP-R1 sudah tidak terbuka'), findsOneWidget);
    srv.reject = '';
    await tester.tap(find.byKey(const Key('dopSend')));
    await tester.pumpAndSettle();
    final p = srv.created.single['payload_original'] as Map;
    expect(p['alasan'], 'hujan deras');
    expect(srv.created.single['kind'], 'DOP_REASON');
    expect(find.text('Ubah alasan'), findsOneWidget);
  });

  testWidgets('offline: aksi diantre, dikirim saat perbarui', (tester) async {
    final st = _Store();
    // cache dari sinkron sebelumnya
    await DopStore(st, 7).writeTasks([DopTask.fromJson(_t('O1', '2026-11-05', 'SL'))!], '2026-11-05T01:00:00Z');
    final (srv, _, _) = await _pump(tester, [_t('O1', '2026-11-05', 'SL')], offline: true, store: st);
    expect(find.byKey(const Key('dopError')), findsOneWidget);
    expect(find.byKey(const Key('dopTask_O1')), findsOneWidget, reason: 'data HP tetap tampil');
    await tester.tap(find.byKey(const Key('dopDone_O1')));
    await tester.pumpAndSettle();
    await _fillSend(tester, 'SL jalan');
    await tester.tap(find.byKey(const Key('dopImpactOk')));
    await tester.pumpAndSettle();
    expect(find.byKey(const Key('dopQueued')), findsOneWidget);
    expect(find.text('Menunggu kirim'), findsOneWidget);
    expect(find.byKey(const Key('dopDone_O1')), findsNothing, reason: 'tidak bisa dobel');
    expect(jsonDecode(st.v['dopq:7']!), hasLength(1));
    srv.offline = false;
    await tester.tap(find.byKey(const Key('dopRefresh')));
    await tester.pumpAndSettle();
    expect(srv.created, hasLength(1));
    expect(jsonDecode(st.v['dopq:7']!), isEmpty);
    expect(find.byKey(const Key('dopQueued')), findsNothing);
  });

  testWidgets('kosong + error belum terunduh', (tester) async {
    await _pump(tester, []);
    expect(find.text('Belum ada tugas'), findsOneWidget);
  });

  testWidgets('offline tanpa cache: pesan belum terunduh + coba lagi', (tester) async {
    await _pump(tester, [], offline: true);
    expect(find.text('Daftar tugas belum terunduh'), findsOneWidget);
    expect(find.byKey(const Key('dopRetry')), findsOneWidget);
  });

  testWidgets('v12: Kerjakan + Tandai selesai selalu berdampingan, disabled + alasan tertulis', (tester) async {
    final work = <String>[];
    await _pump(tester, [
      _t('P0', '2026-11-05', 'MONEV', kebun: ['kb-1', 'kb-2']), // plan hari ini
      _t('P1', '2026-11-06', 'MONEV'), // plan besok
      _t('C1', '2026-11-03', 'MONEV', type: 'CATATAN'),
      _t('B1', '2026-11-05', 'MONEV', assignee: 8), // bukan milik saya (dan bukan atasan) -> tidak tampil di filter perlu tindakan
      _t('L1', '2026-11-05', 'LAINNYA'),
      _t('S1', '2026-11-05', 'SL'),
      _t('X1', '2026-11-03', 'MONEV'), // tidak terlaksana
      _t('D1', '2026-11-05', 'MONEV', status: 'DONE_MANUAL'),
    ], onWork: (t, k) async => work.add('${t.code}:$k'));
    await tester.tap(find.byKey(const Key('dopFlt_all')));
    await tester.pumpAndSettle();
    FilledButton w(String c) => tester.widget<FilledButton>(find.byKey(Key('dopWork_$c')));
    OutlinedButton m(String c) => tester.widget<OutlinedButton>(find.byKey(Key('dopDone_$c')));
    String hint(String c) => tester.widget<Text>(find.byKey(Key('dopHint_$c'))).data!;
    Future<void> see(String c) async {
      await tester.scrollUntilVisible(find.byKey(Key('dopTask_$c')), 200, scrollable: find.byType(Scrollable).first);
      await tester.pumpAndSettle();
    }
    expect(w('P0').onPressed, isNotNull);
    expect(m('P0').onPressed, isNotNull);
    expect(find.byKey(const Key('dopHint_P0')), findsNothing);
    await see('P1');
    expect(w('P1').onPressed, isNull);
    expect(m('P1').onPressed, isNull);
    expect(hint('P1'), 'Bisa dikerjakan mulai 06/11. Bisa ditandai selesai mulai 06/11.');
    await see('C1');
    expect(w('C1').onPressed, isNotNull);
    expect(m('C1').onPressed, isNotNull);
    await see('B1');
    expect(w('B1').onPressed, isNull);
    expect(m('B1').onPressed, isNull);
    expect(hint('B1'), 'Hanya petugas task yang bisa mengerjakan. Hanya petugas, pemberi tugas, atau SUP/AL.');
    await see('L1');
    expect(w('L1').onPressed, isNull);
    expect(m('L1').onPressed, isNotNull);
    expect(hint('L1'), 'Aktivitas Lainnya diselesaikan lewat Tandai selesai.');
    await see('S1');
    // P3: SL sudah bisa dicatat di HP lewat onSl; tanpa onSl (mis. mode contoh) tetap diarahkan ke web.
    expect(w('S1').onPressed, isNull, reason: 'tanpa onSl: SL dikerjakan lewat web');
    expect(hint('S1'), 'Kerjakan lewat web.');
    await see('X1');
    // Update laporan sekarang aktif di app (perilaku web): kirim DOP_UPDATE lalu buka form laporan.
    expect(find.descendant(of: find.byKey(const Key('dopWork_X1')), matching: find.text('Update laporan')), findsOneWidget);
    expect(w('X1').onPressed, isNotNull, reason: 'update laporan tidak lagi diarahkan ke web');
    expect(find.byKey(const Key('dopHint_X1')), findsNothing, reason: 'tidak ada lagi alasan "lewat web"');
    expect(m('X1').onPressed, isNotNull);
    expect(find.byKey(const Key('dopReason_X1')), findsOneWidget);
    await see('D1');
    expect(find.byKey(const Key('dopWork_D1')), findsNothing, reason: 'selesai: disembunyikan');
    expect(find.byKey(const Key('dopDone_D1')), findsNothing);
    // kerjakan: 2 kebun -> pilih kebun dulu
    await tester.scrollUntilVisible(find.byKey(const Key('dopWork_P0')), -200, scrollable: find.byType(Scrollable).first);
    await tester.tap(find.byKey(const Key('dopWork_P0')));
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const Key('dopPick_kb-2')));
    await tester.pumpAndSettle();
    expect(work, ['P0:kb-2']);
    await see('C1');
    await tester.tap(find.byKey(const Key('dopWork_C1')));
    await tester.pumpAndSettle();
    expect(work, ['P0:kb-2', 'C1:kb-1']);
  });

  testWidgets('v12: tanpa onWork (bukan dari beranda) Kerjakan disabled "lewat web"', (tester) async {
    await _pump(tester, [_t('P0', '2026-11-05', 'MONEV')]);
    expect(tester.widget<FilledButton>(find.byKey(const Key('dopWork_P0'))).onPressed, isNull);
    expect(tester.widget<Text>(find.byKey(const Key('dopHint_P0'))).data, 'Kerjakan lewat web.');
  });

  testWidgets('dari Peta kebun: hanya tugas kebun itu', (tester) async {
    await _pump(tester, [_t('T1', '2026-11-05', 'MONEV'), _t('T2', '2026-11-05', 'MONEV', kebun: ['kb-2'])], kebunId: 'kb-2');
    await tester.tap(find.byKey(const Key('dopFlt_all')).evaluate().isEmpty ? find.byType(ChoiceChip).last : find.byKey(const Key('dopFlt_all')));
    await tester.pumpAndSettle();
    expect(find.text('Tugas · KB-002 · Sari'), findsOneWidget);
    expect(find.byKey(const Key('dopTask_T2')), findsOneWidget);
    expect(find.byKey(const Key('dopTask_T1')), findsNothing);
  });

  // --- F2 (doc 187, opsi B3): daftar tugas padat + pencarian + filter, semua dari cache HP ---
  testWidgets('F2: cari kode tugas menyaring daftar', (tester) async {
    await _pump(tester, [_t('DOP-1042', '2026-11-05', 'MONEV'), _t('DOP-1043', '2026-11-05', 'MONEV')]);
    expect(find.byKey(const Key('dopTask_DOP-1042')), findsOneWidget);
    expect(find.byKey(const Key('dopTask_DOP-1043')), findsOneWidget);
    await tester.enterText(find.byKey(const Key('dopSearch')), 'dop-1042');
    await tester.pumpAndSettle();
    expect(find.byKey(const Key('dopTask_DOP-1042')), findsOneWidget);
    expect(find.byKey(const Key('dopTask_DOP-1043')), findsNothing);
    expect(find.text('Tidak ada tugas yang cocok'), findsNothing);
  });

  testWidgets('F2: cari nama kebun/petani menyaring daftar', (tester) async {
    await _pump(tester, [
      _t('KB-A', '2026-11-05', 'MONEV', kebun: ['kb-2']),
      _t('PT-A', '2026-11-05', 'MONEV', kebun: ['kb-1'], petani: '33'),
    ], kebunLabels: const {'kb-1': 'KB-001 · Budi', 'kb-2': 'KB-002 · Melati'},
        petaniLabels: const {'33': 'Sari Dewi'});
    await tester.enterText(find.byKey(const Key('dopSearch')), 'sari');
    await tester.pumpAndSettle();
    expect(find.byKey(const Key('dopTask_PT-A')), findsOneWidget, reason: 'cocok nama petani');
    expect(find.byKey(const Key('dopTask_KB-A')), findsNothing);
    await tester.enterText(find.byKey(const Key('dopSearch')), 'melati');
    await tester.pumpAndSettle();
    expect(find.byKey(const Key('dopTask_KB-A')), findsOneWidget, reason: 'cocok nama kebun');
    expect(find.byKey(const Key('dopTask_PT-A')), findsNothing);
  });

  testWidgets('F2: chip status menyaring daftar (Terlambat / Hari ini / Besok)', (tester) async {
    await _pump(tester, [
      _t('LATE', '2026-11-03', 'MONEV'),
      _t('TODAY', '2026-11-05', 'MONEV'),
      _t('TOMORROW', '2026-11-06', 'MONEV'),
    ]);
    await tester.tap(find.byKey(const Key('dopFlt_terlambat')));
    await tester.pumpAndSettle();
    expect(find.byKey(const Key('dopTask_LATE')), findsOneWidget);
    expect(find.byKey(const Key('dopTask_TODAY')), findsNothing);
    expect(find.byKey(const Key('dopTask_TOMORROW')), findsNothing);
    await tester.tap(find.byKey(const Key('dopFlt_hari')));
    await tester.pumpAndSettle();
    expect(find.byKey(const Key('dopTask_TODAY')), findsOneWidget);
    expect(find.byKey(const Key('dopTask_LATE')), findsNothing);
    await tester.tap(find.byKey(const Key('dopFlt_besok')));
    await tester.pumpAndSettle();
    expect(find.byKey(const Key('dopTask_TOMORROW')), findsOneWidget);
    expect(find.byKey(const Key('dopTask_TODAY')), findsNothing);
  });

  testWidgets('F2: filter jenis aktivitas + pencarian jalan bersamaan', (tester) async {
    await _pump(tester, [
      _t('M-KB1', '2026-11-05', 'MONEV', kebun: ['kb-1']),
      _t('M-KB2', '2026-11-05', 'MONEV', kebun: ['kb-2']),
      _t('S-KB1', '2026-11-05', 'SL', kebun: ['kb-1']),
    ]);
    await tester.tap(find.byKey(const Key('dopFltKind_MONEV')));
    await tester.pumpAndSettle();
    expect(find.byKey(const Key('dopTask_S-KB1')), findsNothing, reason: 'filter jenis: MONEV saja');
    await tester.enterText(find.byKey(const Key('dopSearch')), 'budi');
    await tester.pumpAndSettle();
    expect(find.byKey(const Key('dopTask_M-KB1')), findsOneWidget);
    expect(find.byKey(const Key('dopTask_M-KB2')), findsNothing);
    expect(find.byKey(const Key('dopTask_S-KB1')), findsNothing);
  });

  testWidgets('F2: hasil kosong menampilkan pesan "Tidak ada tugas yang cocok"', (tester) async {
    await _pump(tester, [_t('Z9', '2026-11-05', 'MONEV')]);
    await tester.enterText(find.byKey(const Key('dopSearch')), 'tidak-ada-sama-sekali');
    await tester.pumpAndSettle();
    expect(find.byKey(const Key('dopKosong')), findsOneWidget);
    expect(find.text('Tidak ada tugas yang cocok'), findsOneWidget);
    expect(find.byKey(const Key('dopTask_Z9')), findsNothing);
  });

  testWidgets('F2: ketuk baris tugas membuka sheet detail (showDopTaskSheet)', (tester) async {
    await _pump(tester, [_t('DONE1', '2026-11-05', 'MONEV', status: 'DONE_MANUAL')]);
    await tester.tap(find.byKey(const Key('dopFlt_all')));
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const Key('dopTask_DONE1')));
    await tester.pumpAndSettle();
    expect(find.byKey(const Key('homeTaskMeta')), findsOneWidget);
  });

  // --- Update laporan (perilaku web): task tanggal lewat → kirim DOP_UPDATE lalu buka form laporan ---
  testWidgets('update: tugas hari ini tombolnya Kerjakan dan aktif', (tester) async {
    await _pump(tester, [_t('UT1', '2026-11-05', 'MONEV')], onWork: (t, k) async {});
    expect(find.descendant(of: find.byKey(const Key('dopWork_UT1')), matching: find.text('Kerjakan')), findsOneWidget);
    expect(tester.widget<FilledButton>(find.byKey(const Key('dopWork_UT1'))).onPressed, isNotNull);
    expect(find.byKey(const Key('dopHint_UT1')), findsNothing);
  });

  testWidgets('update: tugas tanggal lewat tombol "Update laporan" AKTIF (tidak lagi lewat web)', (tester) async {
    await _pump(tester, [_t('UL1', '2026-11-04', 'MONEV')], onWork: (t, k) async {});
    await tester.tap(find.byKey(const Key('dopFlt_all')));
    await tester.pumpAndSettle();
    expect(find.descendant(of: find.byKey(const Key('dopWork_UL1')), matching: find.text('Update laporan')), findsOneWidget);
    expect(tester.widget<FilledButton>(find.byKey(const Key('dopWork_UL1'))).onPressed, isNotNull);
    expect(find.byKey(const Key('dopHint_UL1')), findsNothing);
  });

  testWidgets('update: menekan tombol kirim tepat satu DOP_UPDATE {task_id} lalu buka form laporan', (tester) async {
    final opened = <String>[];
    final (srv, _, _) = await _pump(tester, [_t('UX1', '2026-11-04', 'MONEV')],
        onWork: (t, k) async => opened.add('${t.code}:$k'));
    await tester.tap(find.byKey(const Key('dopFlt_all')));
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const Key('dopWork_UX1')));
    await tester.pumpAndSettle();
    expect(srv.created, hasLength(1), reason: 'tepat satu kiriman');
    final c = srv.created.single;
    expect(c['kind'], 'DOP_UPDATE');
    expect(c['id'], c['client_submission_id']);
    expect(c['payload_original'], {'task_id': 'id-UX1'}, reason: 'payload cuma task_id; server mengisi followup+report_updated_at');
    expect(opened, ['UX1:kb-1'], reason: 'form laporan (jalur Kerjakan) dibuka setelah kirim sukses');
  });

  testWidgets('update: offline → kiriman masuk antrean dopq, tidak ada yang terkirim', (tester) async {
    final st = _Store();
    await DopStore(st, 7).writeTasks([DopTask.fromJson(_t('UO1', '2026-11-04', 'MONEV'))!], '2026-11-05T01:00:00Z');
    final (srv, _, _) = await _pump(tester, [_t('UO1', '2026-11-04', 'MONEV')], offline: true, store: st,
        onWork: (t, k) async {});
    await tester.tap(find.byKey(const Key('dopFlt_all')));
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const Key('dopWork_UO1')));
    await tester.pumpAndSettle();
    expect(srv.created, isEmpty, reason: 'offline: tidak ada kiriman terkirim');
    final q = jsonDecode(st.v['dopq:7']!) as List;
    expect(q, hasLength(1));
    expect(q.single['kind'], 'DOP_UPDATE');
    expect(q.single['taskId'], 'id-UO1');
  });
}
