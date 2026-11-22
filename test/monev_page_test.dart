import 'dart:typed_data';

import 'package:coco/evidence.dart';
import 'package:coco/gap.dart';
import 'package:coco/main.dart';
import 'package:coco/monev.dart';
import 'package:coco/monev_page.dart';
import 'package:coco/polygon_editor.dart' show GpsFix, LocationSource;
import 'package:coco/server.dart';
import 'package:coco/session.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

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

class _Loc implements LocationSource {
  @override
  Future<GpsFix> current() async => const GpsFix(2.1559, 117.4986, 4);
}

class _Picker implements EvidencePicker {
  @override
  Future<PickedBytes?> camera() async => PickedBytes('foto.jpg', Uint8List.fromList([0xFF, 0xD8, 0xFF, 0xE0, 1, 2]));
  @override
  Future<List<PickedBytes>> files({required int max}) async => [];
}

/// Server palsu: master Monev + mobile_submission:create (tolak bila [reject]).
class _Srv implements ApiTransport {
  final created = <Map<String, dynamic>>[];
  bool offline = false;
  String reject = '';
  List<Map<String, dynamic>> team = [];
  /// Riwayat dampingan: tunas air sudah 100% (terkunci).
  bool hist = false;
  /// p1d: kebun development punya tanda terima (alasan LT wajib) + polygon.
  bool dev = false;
  final uploads = <String>[];
  int _att = 0;

  ApiResponse _rows(List<Map<String, dynamic>> r) => ApiResponse(200, {'data': r, 'meta': {'count': r.length}});

  @override
  Future<ApiResponse> send(String method, String path, {Map<String, String> query = const {}, Object? body,
      String? token, Map<String, String> headers = const {}}) async {
    if (offline) throw const ApiOffline('Koneksi putus');
    switch (path) {
      case 'master_distribution_item:list':
        return _rows([
          {'id': 'it-sul', 'kode_item': 'COCOA-SUL02', 'item_label': 'Bibit SUL 02', 'categoryId': 'c-seed', 'defaultUnitId': 'u-bibit', 'is_active': true, 'sort_order': 1},
          {'id': 'it-kom', 'kode_item': 'ENV-KOMPOS', 'item_label': 'Kompos', 'categoryId': 'c-env', 'defaultUnitId': 'u-kg', 'is_active': true, 'sort_order': 2},
          {'id': 'it-off', 'kode_item': 'X', 'item_label': 'Nonaktif', 'categoryId': 'c-env', 'defaultUnitId': 'u-kg', 'is_active': false, 'sort_order': 3},
        ]);
      case 'master_distribution_item_category:list':
        return _rows([{'id': 'c-seed', 'category_code': 'COCOA_SEEDLING'}, {'id': 'c-env', 'category_code': 'COMPOST_DOLOMITE'}]);
      case 'master_unit:list':
        return _rows([{'id': 'u-bibit', 'unit_code': 'BIBIT', 'unit_label': 'Bibit', 'is_active': true}, {'id': 'u-kg', 'unit_code': 'KG', 'unit_label': 'Kg', 'is_active': true}]);
      case 'master_yield_product_type:list':
        return _rows([{'id': 't-wet', 'product_type_code': 'COCOA_WET_POD', 'product_type_label': 'Buah basah', 'unitId': 'u-kg', 'is_active': true}]);
      case 'stream_team_member:list':
        return _rows(team);
      case 'master_stream:list':
        return _rows([{'id': 's-pres', 'stream_code': 'PRESERVATION'}, {'id': 's-dev', 'stream_code': 'DEVELOPMENT'}]);
      case 'mobile_submission:list':
        return _rows([]);
      // --- p1c-2: master dampingan/pemanfaatan + data kebun ---
      case 'master_dampingan_activity:list':
        return _rows([
          {'id': 'a-ws', 'activity_code': 'PRES_WATER_SHOOT_PRUNING', 'activity_label': 'Pemangkasan Tunas Air', 'stream_code': 'PRESERVATION',
            'input_type': 'PERCENT', 'reset_rule': 'LOCK_AT_100', 'percent_step': 25, 'is_active': true, 'sort_order': 1},
          {'id': 'a-fr', 'activity_code': 'PRES_FRUITING_STARTED', 'activity_label': 'Mulai Berbuah', 'stream_code': 'PRESERVATION',
            'input_type': 'DONE_NOTE', 'reset_rule': 'LOCK_AT_100', 'note_label': 'Keterangan', 'is_active': true, 'sort_order': 2},
          {'id': 'a-fe', 'activity_code': 'PRES_FERTILIZATION', 'activity_label': 'Pemupukan', 'stream_code': 'PRESERVATION',
            'input_type': 'STAGE', 'reset_rule': 'PERIOD', 'period_months': 12, 'is_active': true, 'sort_order': 3},
        ]);
      case 'master_dampingan_parameter:list':
        return _rows([
          for (final i in [1, 2])
            {'id': 'st$i', 'activityId': 'a-fe', 'parameter_code': 'PF_STAGE_$i', 'parameter_label': 'Pemupukan $i', 'is_active': true, 'sort_order': i},
        ]);
      case 'master_pest_disease:list':
        return _rows([{'id': 'pd-vsd', 'pest_disease_code': 'VSD', 'pest_disease_label': 'VSD', 'category': 'PENYAKIT', 'is_active': true, 'sort_order': 1}]);
      case 'master_pemanfaatan_status:list':
        return _rows([
          {'id': 'us-used', 'status_code': 'USED', 'status_label': 'Digunakan', 'is_active': true, 'sort_order': 10},
          {'id': 'us-nae', 'status_code': 'NOT_AS_EXPECTED', 'status_label': 'Tidak sesuai', 'is_active': true, 'sort_order': 40},
        ]);
      case 'master_pemanfaatan_reason:list':
        return _rows([{'id': 'r1', 'reason_code': 'DAMAGED', 'reason_label': 'Rusak', 'is_active': true, 'sort_order': 1}]);
      case 'dampingan_monitoring:list':
        return _rows(hist ? [{'id': 'dm1', 'monitoring_date': '2026-09-01T00:00:00.000Z', 'monevId': 'mv1'}] : []);
      case 'dampingan_activity_observation:list':
        return _rows(hist ? [{'id': 'o1', 'dampinganMonitoringId': 'dm1', 'activityId': 'a-ws', 'percent_value': 100, 'activity_status': 'DONE'}] : []);
      case 'dampingan_parameter_observation:list' || 'kebun_data_awal:list':
        return _rows([]);
      case 'monev:list':
        return _rows([{'id': 'mv1', 'status': 'SAVED'}]);
      case 'delivery_receipt:list':
        return _rows([{'id': 'rc1', 'receipt_code': 'RC-1', 'delivery_date_actual': '2026-11-01T00:00:00.000Z'}]);
      case 'delivery_receipt_line:list':
        return _rows([
          {'id': 'l1', 'receiptId': 'rc1', 'actual_qty': 10, 'actual_item_label_snapshot': 'Kompos', 'unit_code_snapshot': 'KG'},
          {'id': 'l2', 'receiptId': 'rc1', 'actual_qty': 30, 'actual_item_label_snapshot': 'Bibit SUL', 'unit_code_snapshot': 'BIBIT'},
        ]);
      case 'distribution_return:list':
        return _rows([{'id': 'rt1', 'receiptLineId': 'l1', 'return_qty': 2}]);
      // --- p1d: data kebun development ---
      case 'land_preparation_record:list':
        return _rows(dev ? [{'id': 'lp0', 'activity_date': '2026-10-01T00:00:00.000Z', 'progress_pct': 40, 'createdAt': '2026-10-01'}] : []);
      case 'master_lt_spec:list':
        return _rows([{'id': 'sz1', 'spec_type': 'SIZE', 'spec_label': '40cm x 40cm x 40cm', 'sort_order': 1},
          {'id': 'ds1', 'spec_type': 'DISTANCE', 'spec_label': '4m x 4m', 'sort_order': 2}]);
      case 'kebun_polygon:list':
        return _rows([{'id': 'pg', 'geometry_geojson': '{"type":"Polygon","coordinates":[[[117.498,2.155],[117.499,2.155],[117.499,2.157],[117.498,2.157],[117.498,2.155]]]}'}]);
      case 'distribution_plan_line:list':
        return _rows([]);
      case 'lubang_tanam_actual:list':
        return _rows([{'id': 'lt0', 'jumlah_lt_aktual': 120, 'tanggal_lt_actual': '2026-10-02T00:00:00.000Z', 'createdAt': '2026-10-02'}]);
      case 'verifikasi_tertanam:list' || 'verifikasi_tertanam_receipt_link:list':
        return _rows([]);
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
    if (offline) throw const ApiOffline('Koneksi putus');
    uploads.add(path);
    if (path.startsWith('verifikasi_signature_files')) return const ApiResponse(200, {'data': {'id': 'sig-uuid-1', 'url': '/s'}});
    return ApiResponse(200, {'data': {'id': 900 + (++_att), 'url': '/x', 'filename': filename}});
  }
}

final _pkg = GapPackage.fromJson({
  'version_no': 2, 'config_id': 'cfg2', 'formula': {'final': 'param', 'round': 4},
  'aspects': [{'c': 'A01', 'k': 'K1', 'l': 'Lahan'}],
  'scopes': {'FULL': ['p0', 'p1'], 'PRES_CONT': ['p0']},
  'params': {
    for (final i in [0, 1])
      'p$i': {'c': 'A01-P$i', 'l': 'Param $i', 'a': 'A01', 'r': [for (final s in [0, 1, 2, 3]) {'i': 'p${i}r$s', 'l': 'Skor $s', 's': s, 'x': 3}]},
  },
});
const _kebun = [
  MonevKebun(id: 'kb-p', label: 'KBN-0140 · Budi', stream: 'PRESERVATION', streamCurrent: 'PRESERVATION'),
  MonevKebun(id: 'kb-d', label: 'KBN-0200 · Ani', stream: 'DEVELOPMENT', streamCurrent: 'DEVELOPMENT'),
];
final _now = DateTime.utc(2026, 11, 5, 4); // 12:00 WITA

Future<(_Srv, _Store)> _pump(WidgetTester tester, {List<String> roles = const ['plantpemandu'], bool offline = false,
    List<MonevKebun> kebun = _kebun, _Srv? srv, _Store? store, ({String kebunId, List<String> sections, String date, String taskId})? task,
    String? kebunId}) async {
  tester.view.physicalSize = const Size(900, 2400);
  tester.view.devicePixelRatio = 1;
  addTearDown(tester.view.reset);
  final s = (srv ?? _Srv())..offline = offline;
  final st = store ?? _Store();
  final api = NocoApi(s)..token = 'tok';
  final svc = SubmitService(api: api, store: st, userId: 7);
  await svc.load();
  await tester.pumpWidget(MaterialApp(home: MonevPage(store: st, user: SessionUser(id: 7, username: 'pp', roles: roles),
      kebun: kebun, gap: _pkg, api: api, submit: svc, picker: _Picker(), evidenceStore: _Ev(), now: _now, location: _Loc(), mapTiles: false, task: task, kebunId: kebunId)));
  await tester.pumpAndSettle();
  return (s, st);
}

/// Kunjungan baru = pilih kebun, lalu pilih MODUL (owner 2026-11-18: modul dipilih sebelum form).
Future<void> _newOn(WidgetTester tester, String kebunId, String modul) async {
  await tester.tap(find.byKey(const Key('monevNew')));
  await tester.pumpAndSettle();
  await tester.tap(find.byKey(Key('monevKebun_$kebunId')));
  await tester.pumpAndSettle();
  await tester.tap(find.byKey(Key('modulPick_$modul')));
  await tester.pumpAndSettle();
}

/// Buka langkah form Kunjungan kebun (stepper).
Future<void> _go(WidgetTester tester, String id) async {
  final f = find.byKey(Key('step-$id'));
  await tester.ensureVisible(f);
  await tester.pumpAndSettle();
  await tester.tap(f);
  await tester.pumpAndSettle();
}

/// Ke langkah Kirim lalu tekan Kirim.
Future<void> _send(WidgetTester tester) async {
  if (find.byKey(const Key('step-kirim')).evaluate().isNotEmpty) await _go(tester, 'kirim');
  await tester.tap(find.byKey(const Key('monevSend')));
  await tester.pumpAndSettle();
}

void main() {
  testWidgets('empty state lalu kunjungan baru: GAP + bantuan + evidence terkirim', (tester) async {
    final (srv, st) = await _pump(tester);
    expect(find.byKey(const Key('monevEmpty')), findsOneWidget);
    // Owner 2026-11-18: kunjungan baru = pilih kebun, lalu pilih MODUL. Yang terbuka HANYA modul
    // itu: tidak ada langkah Umum, tidak ada stepper, tidak ada chip "bagian yang diisi".
    await _newOn(tester, 'kb-p', 'gap');
    expect(find.byKey(const Key('step-umum')), findsNothing);
    expect(find.byKey(const Key('monevGap')), findsOneWidget);
    expect(find.byKey(const Key('monevSoloDone')), findsOneWidget);
    // GAP disimpan, kembali ke daftar; kunjungan tetap draft (bukan terkirim)
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const Key('monevAsp_A01')));
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const Key('monevRb_A01-P0_2')));
    await tester.pumpAndSettle();
    expect(find.byKey(const Key('monevGapPreview')), findsOneWidget);
    await tester.tap(find.byKey(const Key('monevSoloDone')));
    await tester.pumpAndSettle();
    // Bantuan (req) modul terpisah
    await _newOn(tester, 'kb-p', 'req');
    await tester.tap(find.byKey(const Key('monevReqItem_0')));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Bibit SUL 02 · COCOA-SUL02').last);
    await tester.pumpAndSettle();
    expect(find.byKey(const Key('monevReqPurpose_0')), findsOneWidget);
    await tester.enterText(find.byKey(const Key('monevReqQty_0')), '10');
    await tester.enterText(find.byKey(const Key('monevReqReason_0')), 'tanaman mati');
    // evidence ada di layar modul (tidak ada langkah Kirim terpisah di mode modul)
    await tester.tap(find.byKey(const Key('monevEvCamera')));
    await tester.pumpAndSettle();
    // Ajukan tetap dari dalam modul untuk kebun yang sudah terdaftar (bukan bundle):
    // satu tombol, dan yang terkirim adalah SEMUA modul yang sudah diisi hari ini.
    expect(find.byKey(const Key('monevSend')), findsOneWidget);
    await tester.tap(find.byKey(const Key('monevSend')));
    await tester.pumpAndSettle();
    expect(srv.created, hasLength(1));
    final c = srv.created.single;
    expect(c['kind'], 'MONEV');
    final p = (c['payload_original'] as Map).cast<String, dynamic>();
    // cek lokasi ikut terkirim (peta kebun belum disinkron di tes → NO_BOUNDARY, GPS tetap tercatat)
    final g = p['geo_check'] as Map;
    expect(g['status'], 'NO_BOUNDARY');
    expect(g['lat'], 2.1559);
    expect(g['acc_m'], 4);
    expect(p['kebun_id'], 'kb-p');
    expect(p['tanggal_monev'], '2026-11-05');
    expect(p['sections'], ['gap', 'req']);
    expect(p['gap'], {'version_no': 2, 'scope': 'FULL', 'answers': {'p0': 'p0r2'}, 'note': ''});
    expect(p['req'], [{'item_id': 'it-sul', 'qty': 10, 'reason': 'tanaman mati', 'note': '', 'planting_purpose': 'SULAMAN'}]);
    expect(p['lampiran'], [901]);
    expect(c['payload_hash'], payloadHash(p));
    expect((await MonevStore(st, 7).read()).single.state, 'SENT');
  });

  testWidgets('ditolak server: pesan tampil, draft Perlu diperbaiki, kirim ulang id sama', (tester) async {
    final srv = _Srv()..reject = 'Kebun ini di luar stream tim Anda. Monev hanya bisa dilihat.';
    final (_, st) = await _pump(tester, srv: srv);
    await _newOn(tester, 'kb-p', 'gap');
    await tester.tap(find.byKey(const Key('monevAsp_A01')));
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const Key('monevRb_A01-P1_3')));
    await tester.pumpAndSettle();
    await _send(tester);
    expect(find.byKey(const Key('monevServerErr')), findsOneWidget);
    final d0 = (await MonevStore(st, 7).read()).single;
    expect(d0.state, 'REJECTED');
    srv.reject = '';
    await tester.tap(find.byKey(const Key('monevSend')));
    await tester.pumpAndSettle();
    expect(srv.created.single['id'], d0.id);
    expect((await MonevStore(st, 7).read()).single.state, 'SENT');
  });

  testWidgets('offline: disimpan di HP lalu terkirim saat diperbarui', (tester) async {
    final srv = _Srv();
    final (_, st) = await _pump(tester, srv: srv);
    await _newOn(tester, 'kb-p', 'yield');
    await tester.enterText(find.byKey(const Key('monevYldQty_0')), '12,5');
    srv.offline = true;
    await _send(tester);
    expect(find.text('Menunggu kirim'), findsOneWidget);
    expect((await MonevStore(st, 7).read()).single.state, 'QUEUED');
    srv.offline = false;
    await tester.tap(find.byKey(const Key('monevRefresh')));
    await tester.pumpAndSettle();
    expect(srv.created, hasLength(1));
    final y = ((srv.created.single['payload_original'] as Map)['yield'] as List).single as Map;
    expect([y['type_id'], y['unit_id'], y['qty'], y['date']], ['t-wet', 'u-kg', 12.5, '2026-11-05']);
    // Bukan dari task DOP → payload tidak boleh membawa dop_task_id (doc 192).
    expect((srv.created.single['payload_original'] as Map).containsKey('dop_task_id'), isFalse);
    expect(find.text('Terkirim'), findsOneWidget);
  });

  testWidgets('PFF: kebun di luar stream tim tetap bisa dipilih di HP (owner 2026-11-10); Development: LP/LT/VT + Pemanfaatan bisa diisi', (tester) async {
    final srv = _Srv()..team = [{'id': 'm', 'streamId': 's-dev'}];
    await _pump(tester, roles: const ['plant_ff'], srv: srv);
    await tester.tap(find.byKey(const Key('monevNew')));
    await tester.pumpAndSettle();
    expect(tester.widget<ListTile>(find.byKey(const Key('monevKebun_kb-p'))).enabled, isTrue);
    expect(find.textContaining('Di luar stream tim Anda'), findsNothing);
    expect(tester.widget<ListTile>(find.byKey(const Key('monevKebun_kb-d'))).enabled, isTrue);
    await tester.tap(find.byKey(const Key('monevKebun_kb-d')));
    await tester.pumpAndSettle();
    // p1d: tidak ada lagi "isi lewat web"
    expect(find.textContaining('isi lewat web dulu'), findsNothing);
    // Modul yang tersedia ditawarkan di pemilih modul, bukan chip di dalam form
    expect(find.byKey(const Key('modulPick_lt')), findsOneWidget);
    // tanda terima kebun ini cuma 1 baris bibit (l2, 30) -> VT ditawarkan
    expect(find.byKey(const Key('modulPick_vt')), findsOneWidget);
    await tester.tap(find.byKey(const Key('modulPick_lp')));
    await tester.pumpAndSettle();
    expect(find.byKey(const Key('monevLp')), findsOneWidget);
  });

  testWidgets('p1d: LP, LT (titik GPS), VT (tanda tangan) diisi per modul lalu terkirim', (tester) async {
    final srv = _Srv()..dev = true;
    final (_, st) = await _pump(tester, srv: srv);

    // Owner 2026-11-18: satu modul = satu form. LP dulu.
    await _newOn(tester, 'kb-d', 'lp');
    expect(find.byKey(const Key('monevLp')), findsOneWidget);
    expect(find.textContaining('Progres terakhir 40% (01/10/2026)'), findsOneWidget);
    await tester.enterText(find.byKey(const Key('monevLpNotes')), 'bersih lahan');
    tester.widget<Slider>(find.byKey(const Key('monevLpPct'))).onChanged!(30);
    await tester.pumpAndSettle();
    expect(find.textContaining('Status tercatat: Sedang berjalan · lebih rendah dari progres terakhir (40%)'), findsOneWidget);
    await tester.tap(find.byKey(const Key('monevSoloDone')));
    await tester.pumpAndSettle();

    // LT: jumlah, alasan, titik dari GPS (di dalam polygon)
    await _newOn(tester, 'kb-d', 'lt');
    expect(find.byKey(const Key('monevLtNeed')), findsOneWidget);
    await tester.enterText(find.byKey(const Key('monevLtN')), '816');
    await tester.enterText(find.byKey(const Key('monevLtReason')), 'hitung ulang');
    await tester.tap(find.byKey(const Key('monevLtGps')));
    await tester.pumpAndSettle();
    expect(find.text('1 / 816 titik · sisa 815'), findsOneWidget);
    expect(find.text('Di dalam'), findsOneWidget);
    await tester.tap(find.byKey(const Key('monevLtMap')));
    await tester.pumpAndSettle();
    expect(find.byKey(const Key('monevLtMapView')), findsOneWidget);
    await tester.tap(find.byKey(const Key('monevLtMap')));
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const Key('monevSoloDone')));
    await tester.pumpAndSettle();

    // VT: jumlah melebihi sisa -> pesan web, tidak terkirim
    await _newOn(tester, 'kb-d', 'vt');
    expect(tester.widget<CheckboxListTile>(find.byKey(const Key('monevVtChk_l2'))).value, isTrue);
    expect(find.textContaining('sisa 30'), findsWidgets);
    await tester.enterText(find.byKey(const Key('monevVtH_l2')), '31');
    await tester.tap(find.byKey(const Key('monevVtEvCam')));
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const Key('monevSend')));
    await tester.pumpAndSettle();
    expect(find.textContaining('Total 31 melebihi sisa 30'), findsWidgets);
    expect(srv.created, isEmpty);
    await tester.enterText(find.byKey(const Key('monevVtH_l2')), '25');
    await tester.enterText(find.byKey(const Key('monevVtT_l2')), '2');
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(Key('monevVtWhy_l2')));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Hilang').last);
    await tester.pumpAndSettle();
    // tanda tangan
    await tester.ensureVisible(find.byKey(const Key('sigCanvas')));
    await tester.drag(find.byKey(const Key('sigCanvas')), const Offset(120, 30));
    await tester.pumpAndSettle();
    // Encode PNG tanda tangan berjalan async sungguhan: tunggu sampai selesai (maks 10 dtk),
    // bukan jeda tetap 300 ms (rawan gagal saat mesin sibuk).
    await tester.runAsync(() async {
      await tester.tap(find.byKey(const Key('sigDone')));
      for (var i = 0; i < 100 && find.byKey(const Key('monevVtSigOk')).evaluate().isEmpty; i++) {
        await Future<void>.delayed(const Duration(milliseconds: 100));
        await tester.pump();
      }
    });
    await tester.pumpAndSettle();
    expect(find.byKey(const Key('monevVtSigOk')), findsOneWidget);
    // Ajukan: satu pengajuan berisi SEMUA modul yang sudah diisi hari ini.
    await tester.tap(find.byKey(const Key('monevSend')));
    await tester.pumpAndSettle();
    expect(srv.created, hasLength(1));
    final p = (srv.created.single['payload_original'] as Map).cast<String, dynamic>();
    expect(p['sections'], ['lp', 'lt', 'vt']);
    expect(p['lp'], {'date': '2026-11-05', 'pct': 30, 'notes': 'bersih lahan', 'lampiran': []});
    expect(p['lt'], {'date': '2026-11-05', 'n': 816, 'reason': 'hitung ulang', 'points': [[117.4986, 2.1559]], 'lampiran': []});
    expect(p['vt'], {'date': '2026-11-05', 'cond': 'OK', 'signature': 'sig-uuid-1', 'lampiran': [901],
      'lines': [{'line_id': 'l2', 'h': 25, 'm': 0, 't': 2, 'why': 'HILANG'}]});
    expect(srv.uploads, ['attachments:create', 'verifikasi_signature_files:create']);
    expect((await MonevStore(st, 7).read()).single.state, 'SENT');
  });

  testWidgets('PFF tanpa tim: tidak diblokir di HP', (tester) async {
    await _pump(tester, roles: const ['plant_ff']);
    await tester.tap(find.byKey(const Key('monevNew')));
    await tester.pumpAndSettle();
    expect(find.textContaining('Anda belum masuk tim stream'), findsNothing);
  });

  testWidgets('peran lain: tidak ada tombol kunjungan baru; offline awal tetap tampil error state', (tester) async {
    await _pump(tester, roles: const ['member'], offline: true);
    expect(find.byKey(const Key('monevNew')), findsNothing);
    expect(find.byKey(const Key('monevNoRole')), findsOneWidget);
    expect(find.byKey(const Key('monevError')), findsOneWidget);
    expect(find.byKey(const Key('monevRetry')), findsOneWidget);
  });

  testWidgets('p1c-2: aktivitas dampingan + pemanfaatan per modul, foto pemanfaatan ikut terunggah', (tester) async {
    final srv = _Srv()..hist = true;
    final (_, st) = await _pump(tester, srv: srv);

    // Modul Aktivitas Dampingan (dmp) — hama & aktivitas.
    await _newOn(tester, 'kb-p', 'dmp');
    // riwayat: tunas air terkunci, tidak bisa diisi
    expect(find.textContaining('Selesai 100% sejak 01/09/2026'), findsOneWidget);
    expect(find.byKey(const Key('monevActPct_PRES_WATER_SHOOT_PRUNING')), findsNothing);
    // mulai berbuah tanpa evidence -> wajib foto saat diajukan
    await tester.tap(find.byKey(const Key('monevActChk_PRES_FRUITING_STARTED')));
    await tester.pumpAndSettle();
    await tester.enterText(find.byKey(const Key('monevActNote_PRES_FRUITING_STARTED')), 'buah pertama');
    // pupuk: centang tahap 2 -> tahap 1 ikut
    await tester.tap(find.byKey(const Key('monevStage_PF_STAGE_2')));
    await tester.pumpAndSettle();
    expect(find.text('ikut, melengkapi'), findsOneWidget);
    await tester.tap(find.byKey(const Key('monevPest_VSD')));
    await tester.pumpAndSettle();
    // Evidence dmp: di mode modul, evidence ada di layar modul itu sendiri (bukan langkah Kirim).
    await tester.tap(find.byKey(const Key('monevEvCamera')));
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const Key('monevSoloDone')));
    await tester.pumpAndSettle();

    // Modul Pemanfaatan (util) terpisah — draft hari itu yang sama dipakai lagi.
    await _newOn(tester, 'kb-p', 'util');
    // bibit tidak muncul; kompos sisa 8 KG (10 - retur 2)
    expect(find.byKey(const Key('monevUt_l2')), findsNothing);
    expect(find.textContaining('sisa 8 KG'), findsOneWidget);
    // qty melebihi sisa -> ditahan
    await tester.tap(find.byKey(const Key('monevUtChk_l1')));
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const Key('monevUtSt_l1')));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Digunakan').last);
    await tester.pumpAndSettle();
    await tester.enterText(find.byKey(const Key('monevUtQty_l1')), '9');
    await tester.tap(find.byKey(const Key('monevSend')));
    await tester.pumpAndSettle();
    expect(find.text('Jumlah dimanfaatkan maksimal 8 KG (diterima - retur).'), findsOneWidget);
    expect(srv.created, isEmpty);
    await tester.enterText(find.byKey(const Key('monevUtQty_l1')), '8');
    await tester.tap(find.byKey(const Key('monevUtCam_l1')));
    await tester.pumpAndSettle();
    // satu pengajuan berisi kedua modul yang sudah diisi hari ini
    await tester.tap(find.byKey(const Key('monevSend')));
    await tester.pumpAndSettle();
    expect(srv.created, hasLength(1));
    final p = (srv.created.single['payload_original'] as Map).cast<String, dynamic>();
    expect(p['sections'], ['dmp', 'util']);
    expect(p['dmp'], {
      'a': {'a-fr': {'status': 'DONE', 'note': 'buah pertama'}, 'a-fe': {'stages': ['st1', 'st2']}},
      'pests': ['pd-vsd'], 'sev': <String, dynamic>{}, 'note': '',
    });
    expect(p['lampiran'], [901]);
    expect(p['util'], [{'line_id': 'l1', 'status_id': 'us-used', 'qty': 8, 'lampiran': [902]}]);
    expect((await MonevStore(st, 7).read()).single.state, 'SENT');
  });

  testWidgets('owner 2026-11-18: modul yang dipilih BENAR-BENAR yang terbuka (bukan bagian pertama)', (tester) async {
    final (_, st) = await _pump(tester);
    await tester.tap(find.byKey(const Key('monevNew')));
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const Key('monevKebun_kb-d')));
    await tester.pumpAndSettle();

    // Kebun DEVELOPMENT menawarkan LP/LT/VT/util/dmp. Bagian PERTAMA adalah LP.
    // Kalau pilihan dibuang, LT akan membuka LP — inilah bug yang dilaporkan owner.
    await tester.tap(find.byKey(const Key('modulPick_lt')));
    await tester.pumpAndSettle();
    expect(find.byKey(const Key('monevLt')), findsOneWidget, reason: 'LT harus membuka LT');
    expect(find.byKey(const Key('monevLp')), findsNothing, reason: 'LT tidak boleh membuka LP');
    // Hanya modul itu: tidak ada bagian lain, tidak ada Umum.
    expect(find.byKey(const Key('step-umum')), findsNothing);
    expect(find.byKey(const Key('monevSec_lp')), findsNothing);
    // Kembali, lalu pilih modul lain: yang terbuka juga harus modul itu.
    await tester.tap(find.byKey(const Key('monevSoloDone')));
    await tester.pumpAndSettle();
    await _newOn(tester, 'kb-d', 'vt');
    expect(find.byKey(const Key('monevVt')), findsOneWidget);
    expect(find.byKey(const Key('monevLt')), findsNothing);
    // Draft yang sama dipakai lagi, dan bagiannya bertambah (bukan draft baru).
    final ds = await MonevStore(st, 7).read();
    expect(ds, hasLength(1));
    expect(ds.single.sections.toList()..sort(), ['lt', 'vt']);
  });

  testWidgets('dari DOP Kerjakan: kebun, bagian preset, tanggal task terisi; bagian tak tersedia diberitahu', (tester) async {
    await _pump(tester, task: (kebunId: 'kb-d', sections: ['lp', 'vt', 'gap'], date: '2026-11-03', taskId: 'dop-task-1'));
    expect(find.byKey(const Key('step-lp')), findsOneWidget);
    expect(find.byKey(const Key('step-vt')), findsOneWidget);
    expect(tester.widget<FilterChip>(find.byKey(const Key('monevSec_lp'))).selected, isTrue);
    expect(tester.widget<FilterChip>(find.byKey(const Key('monevSec_vt'))).selected, isTrue);
    expect(find.descendant(of: find.byKey(const Key('monevDate')), matching: find.text('2026-11-03')), findsOneWidget);
    await tester.pageBack();
    await tester.pumpAndSettle();
    expect(find.text('Bagian Assessment GAP tidak tersedia di HP untuk kebun ini.'), findsOneWidget);
  });

  testWidgets('dari DOP Kerjakan: kebun tidak ada di HP -> pesan, form tidak dibuka', (tester) async {
    await _pump(tester, task: (kebunId: 'kb-x', sections: ['gap'], date: '2026-11-05', taskId: 'dop-task-1'));
    expect(find.text('Kebun ini belum ada di data Monev HP. Perbarui data di beranda saat ada sinyal.'), findsOneWidget);
    expect(find.byKey(const Key('monevSend')), findsNothing);
  });

  testWidgets('dari Peta kebun: kunjungan hari ini kebun itu langsung terbuka, bagian default', (tester) async {
    await _pump(tester, kebunId: 'kb-p');
    expect(find.byKey(const Key('step-umum')), findsOneWidget);
    expect(find.byKey(const Key('step-gap')), findsOneWidget);
    expect(find.byKey(const Key('monevSave')), findsOneWidget);
  });

  testWidgets('dari Peta kebun: kebun tidak ada di data Monev -> pesan', (tester) async {
    await _pump(tester, kebunId: 'kb-x');
    expect(find.textContaining('Kebun ini belum ada di data Monev HP'), findsOneWidget);
    expect(find.byKey(const Key('step-umum')), findsNothing);
  });

  // --- bug owner 2026-11-17: dari Peta kebun, form harus LANGSUNG terbuka ---------------
  testWidgets('dari kebun: form langsung terbuka, bukan daftar Monev dulu', (tester) async {
    await _pump(tester, kebunId: 'kb-p');
    // form kunjungan terbuka (bukan daftar)
    expect(find.byKey(const Key('monevForm')), findsOneWidget);
    expect(find.byKey(const Key('monevList')), findsNothing);
    // tombol "Kunjungan baru" tidak boleh tampil — itu yang bikin user mengira harus klik lagi
    expect(find.byKey(const Key('monevNew')), findsNothing);
    // layar tunggu juga sudah hilang
    expect(find.byKey(const Key('monevOpening')), findsNothing);
  });

  testWidgets('dari kebun OFFLINE: form tetap langsung terbuka', (tester) async {
    // Inti bugnya: dulu master diunduh lebih dulu, jadi offline = menunggu lama / gagal.
    await _pump(tester, kebunId: 'kb-p', offline: true);
    expect(find.byKey(const Key('monevForm')), findsOneWidget);
    expect(find.byKey(const Key('monevNew')), findsNothing);
  });

  testWidgets('dari task: form juga langsung terbuka', (tester) async {
    await _pump(tester, task: (kebunId: 'kb-d', sections: const ['lp'], date: '2026-11-05', taskId: 'dop-task-1'));
    expect(find.byKey(const Key('monevForm')), findsOneWidget);
    expect(find.byKey(const Key('monevNew')), findsNothing);
  });

  /// Doc 192: form yang dibuka DARI task DOP mengirim `dop_task_id` (server menutup task itu).
  /// Bukti end-to-end lewat payload yang benar-benar sampai ke `mobile_submission:create`.
  /// Kasus kebalikannya (dari halaman kebun → tanpa `dop_task_id`) dicek di tes offline di bawah.
  testWidgets('dari task DOP: kiriman Monev membawa dop_task_id', (tester) async {
    final srv = _Srv();
    final st = _Store();
    // 1) buka sekali tanpa task: master terunduh & tersimpan di HP (syarat "master belum terunduh").
    await _pump(tester, srv: srv, store: st);
    // 2) buka DARI task: form langsung terbuka (stepper penuh) → isi GAP lalu Ajukan.
    //    Lepas pohon widget dulu supaya state halaman dibangun ulang (initState → baca master dari HP).
    await tester.pumpWidget(const SizedBox());
    await _pump(tester, srv: srv, store: st,
        task: (kebunId: 'kb-p', sections: const ['gap'], date: '2026-11-05', taskId: 'dop-task-1'));
    await _go(tester, 'gap');
    await tester.tap(find.byKey(const Key('monevAsp_A01')));
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const Key('monevRb_A01-P0_2')));
    await tester.pumpAndSettle();
    await _send(tester);
    expect(srv.created, hasLength(1));
    final p = (srv.created.single['payload_original'] as Map).cast<String, dynamic>();
    expect(p['dop_task_id'], 'dop-task-1');
    expect(p['kebun_id'], 'kb-p');
  });

  testWidgets('tanpa kebun tujuan: daftar Monev tetap normal + tombol Kunjungan baru', (tester) async {
    await _pump(tester);
    expect(find.byKey(const Key('monevList')), findsOneWidget);
    expect(find.byKey(const Key('monevNew')), findsOneWidget);
    expect(find.byKey(const Key('monevForm')), findsNothing);
  });
}
