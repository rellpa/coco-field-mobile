// Entry dev: beranda dengan data contoh berbagai status, tanpa login dan
// tanpa server, untuk cek visual di emulator/web. Bukan bagian build rilis.
//   flutter build apk --debug -t tool/preview_home_main.dart
import 'dart:convert';

import 'package:flutter/material.dart';
import 'package:coco/dop.dart';
import 'package:coco/gap.dart';
import 'package:coco/main.dart';
import 'package:coco/server.dart';
import 'package:coco/session.dart';
import 'package:coco/theme.dart';

class _Mem implements DraftStore {
  final v = <String, String>{};
  @override Future<String?> read(String o) async => v[o];
  @override Future<void> write(String o, String s) async { v[o] = s; }
}

class _NoNet implements ApiTransport {
  @override
  Future<ApiResponse> send(String method, String path,
          {Map<String, String> query = const {}, Object? body, String? token, Map<String, String> headers = const {}}) =>
      throw const ApiOffline('preview');
  @override
  Future<ApiResponse> upload(String path,
          {required String filename, required String mime, required List<int> bytes, String? token}) =>
      throw const ApiOffline('preview');
}

Future<void> main() async {
  WidgetsFlutterBinding.ensureInitialized();
  final now = DateTime.now();
  String at(int days, int h, int m) => DateTime(now.year, now.month, now.day - days, h, m).toIso8601String();
  const sq = [[117.0, 2.0], [117.001, 2.0], [117.001, 2.001], [117.0, 2.001], [117.0, 2.0]];
  final store = _Mem();
  final ids = ['11111111-1111-4111-8111-111111111111', '22222222-2222-4222-8222-222222222222',
    '33333333-3333-4333-8333-333333333333', '44444444-4444-4444-8444-444444444444'];
  AcquisitionDraft d(String p, String k, String id, String t, {bool full = true}) => AcquisitionDraft(
      petani: p, kampung: k, kampungId: '1', jenisId: full ? '1' : '', tahun: full ? '2019' : '',
      polygon: full ? sq : const [], clientSubmissionId: id, savedAt: t);
  store.v['preview'] = jsonEncode({'drafts': [
    d('Petani Contoh A', 'Kampung Contoh Satu', '', at(0, 9, 12), full: false).toJson(),
    d('Petani Uji C', 'Kampung Uji Hulu', ids[0], at(0, 8, 30)).toJson(),
    d('Petani Contoh D', 'Kampung Contoh Dua', ids[1], at(1, 14, 5)).toJson(),
    d('Petani Contoh E', 'Kampung Contoh Tiga', ids[2], at(6, 10, 0)).toJson(),
  ], 'activeIndex': 0});
  store.v['gap:preview'] = encodeGapDrafts([
    GapDraft(kebunId: 'k', kebunLabel: 'KB-0231 · Petani Contoh B', scope: 'FULL', packageVersion: 2, configId: 'c',
        createdAt: at(1, 16, 40), answers: {'a': '1', 'b': '2', 'c': '1'}),
    GapDraft(id: ids[3], kebunId: 'k2', kebunLabel: 'KB-0198 · Petani Contoh F', scope: 'DEV', packageVersion: 2,
        configId: 'c', createdAt: at(0, 7, 50)),
  ]);
  store.v['outbox:1'] = encodeOutbox({
    ids[0]: OutboxEntry(id: ids[0], kind: 'ACQUISITION', status: 'FAILED', at: at(0, 8, 31), error: 'Tidak ada sinyal, coba lagi'),
    ids[1]: OutboxEntry(id: ids[1], kind: 'ACQUISITION', status: 'SENT', at: at(1, 14, 6)),
    ids[2]: OutboxEntry(id: ids[2], kind: 'ACQUISITION', status: 'SENT', at: at(6, 10, 1)),
    ids[3]: OutboxEntry(id: ids[3], kind: 'GAP', status: 'SENT', at: at(0, 7, 55)),
  });
  store.v['review:1'] = jsonEncode({'at': at(0, 9, 0), 's': {ids[1]: 'PENDING_SIDX', ids[2]: 'PROMOTED', ids[3]: 'REJECTED'}});
  await DopStore(store, 1).writeTasks([
    DopTask(id: 'p1', code: 'DOP-2609-0042', tanggal: at(0, 8, 0), activityType: 'MONEV', status: 'OPEN',
        assigneeId: 1, kebunIds: const ['3', '7'], catatanTugas: 'Pemupukan baris 3'),
    DopTask(id: 'p2', code: 'SL-2609-0008', tanggal: at(0, 9, 0), activityType: 'SL', status: 'OPEN',
        assigneeId: 1, kebunIds: const ['9']),
    DopTask(id: 'p3', code: 'DOP-2609-0039', tanggal: at(0, 10, 0), activityType: 'AKUISISI', status: 'OPEN',
        assigneeId: 1, kebunIds: const []),
  ], at(0, 7, 12));
  final api = NocoApi(_NoNet());
  final submit = SubmitService(api: api, store: store, userId: 1);
  await submit.load();
  runApp(MaterialApp(
    debugShowCheckedModeBanner: false,
    theme: kakaoTheme(),
    home: HomePage(owner: 'preview', store: store, submit: submit, api: api, onSync: () {}, onLogout: () {},
        data: BootstrapData(userId: 1, fetchedAt: at(0, 7, 12), kampung: const [], jenisLahan: const [],
            petani: List.generate(42, (i) => {'id': i}), kebun: List.generate(17, (i) => {'id': i}),
            gapPackage: const {'version_no': 2}),
        user: const SessionUser(id: 1, username: 'akun-contoh-01', nickname: 'FF Contoh', roles: ['plant_ff'])),
  ));
}
