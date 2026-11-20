import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

import 'package:coco/dop.dart';
import 'package:coco/home_page.dart';
import 'package:coco/main.dart' show DraftStore;
import 'package:coco/server.dart';
import 'package:coco/session.dart';

/// Penyimpanan di memori (pola sama dengan test lain).
class _Store implements DraftStore {
  final v = <String, String>{};
  @override
  Future<String?> read(String o) async => v[o];
  @override
  Future<void> write(String o, String s) async {
    v[o] = s;
  }
}

/// Transport palsu: semua request dijawab 200 (dan bisa dibuat "tanpa sinyal").
class _Ok implements ApiTransport {
  final calls = <String>[];
  bool offline = false;
  @override
  Future<ApiResponse> send(String m, String p,
      {Map<String, String> query = const {}, Object? body, String? token, Map<String, String> headers = const {}}) async {
    calls.add('$m $p');
    if (offline) throw const ApiOffline('putus');
    return ApiResponse(200, {'data': {'id': 'srv-1'}});
  }

  @override
  Future<ApiResponse> upload(String path,
      {required String filename, required String mime, required List<int> bytes, String? token}) async {
    if (offline) throw const ApiOffline('putus');
    return ApiResponse(200, {'data': {'id': 1, 'url': '/x', 'filename': filename}});
  }
}

const _me = SessionUser(id: 7, username: 'wiwin', roles: ['plantpemandu']);
final _now = DateTime(2026, 11, 16, 9, 15);

DopTask _task(String id, String code, String day) => DopTask(
    id: id, code: code, tanggal: day, activityType: 'MONEV', status: 'OPEN', assigneeId: _me.id, kebunIds: const ['k1']);

Future<void> _pumpHome(WidgetTester tester, _Store store) async {
  tester.view.physicalSize = const Size(1080, 2600);
  tester.view.devicePixelRatio = 3;
  addTearDown(tester.view.reset);
  await tester.pumpWidget(MaterialApp(home: HomePage(owner: 'fx', store: store, user: _me, now: _now)));
  await tester.pumpAndSettle();
}

void main() {
  testWidgets('beranda: ikon "Data & unduh" membuka layar checklist (dan bisa kembali)', (tester) async {
    await _pumpHome(tester, _Store());
    expect(find.byKey(const Key('dataStatus')), findsOneWidget);
    await tester.tap(find.byKey(const Key('dataStatus')));
    await tester.pumpAndSettle();
    expect(find.text('Data & unduh'), findsOneWidget);
    expect(find.byKey(const Key('dataBack')), findsOneWidget);
    expect(find.text('DATA POKOK'), findsOneWidget);
    expect(find.text('TUGAS & KIRIMAN'), findsOneWidget);
    expect(find.text('PETA OFFLINE'), findsOneWidget);
    await tester.tap(find.byKey(const Key('dataBack')));
    await tester.pumpAndSettle();
    expect(find.byKey(const Key('homeList')), findsOneWidget);
  });

  test('dopFlushQueue: tanpa sinyal aksi TETAP mengantre (tidak hilang)', () async {
    final st = _Store();
    final ds = DopStore(st, _me.id);
    await ds.writeQueue([DopAction.create(kind: 'DOP_DONE', t: _task('t1', 'DOP-001', '2026-11-16'), text: 'selesai', now: _now)]);
    final api = _Ok()..offline = true;
    final svc = SubmitService(api: NocoApi(api), store: st, userId: _me.id);
    await svc.load();

    final r = await dopFlushQueue(store: st, user: _me, submit: svc);

    expect(r.sent, 0);
    expect(r.left, 1);
    expect((await ds.readQueue()).length, 1, reason: 'aksi tidak boleh hilang saat tidak ada sinyal');
    expect(r.note, contains('menunggu sinyal'));
  });

  test('dopFlushQueue: ada sinyal antrean terkirim dan jadi kosong', () async {
    final st = _Store();
    final ds = DopStore(st, _me.id);
    await ds.writeQueue([
      DopAction.create(kind: 'DOP_DONE', t: _task('t1', 'DOP-001', '2026-11-16'), text: 'selesai', now: _now),
      DopAction.create(kind: 'DOP_REASON', t: _task('t2', 'DOP-002', '2026-11-16'), text: 'hujan', now: _now),
    ]);
    final api = _Ok();
    final svc = SubmitService(api: NocoApi(api), store: st, userId: _me.id);
    await svc.load();

    final r = await dopFlushQueue(store: st, user: _me, submit: svc);

    expect(r.sent, 2);
    expect(r.left, 0);
    expect(await ds.readQueue(), isEmpty);
    expect(api.calls.where((c) => c.contains('mobile_submission:create')).length, 2);
    expect(r.note, contains('2 aksi terkirim'));
  });

  test('dopFlushQueue: antrean kosong = pesan jelas, tidak ada request', () async {
    final st = _Store();
    final api = _Ok();
    final svc = SubmitService(api: NocoApi(api), store: st, userId: _me.id);
    await svc.load();

    final r = await dopFlushQueue(store: st, user: _me, submit: svc);

    expect(r.sent, 0);
    expect(r.left, 0);
    expect(r.note, 'Tidak ada aksi yang menunggu kirim.');
    expect(api.calls.where((c) => c.contains('mobile_submission')), isEmpty);
  });
}
