import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

import 'package:coco/app_shell.dart';
import 'package:coco/calon_petani.dart';
import 'package:coco/evidence.dart';
import 'package:coco/gap.dart';
import 'package:coco/main.dart';
import 'package:coco/offline_map.dart';
import 'package:coco/server.dart';
import 'package:coco/session.dart';

import '_geo_fake.dart';

class MemStore implements DraftStore {
  final v = <String, String>{};
  @override
  Future<String?> read(String o) async => v[o];
  @override
  Future<void> write(String o, String s) async {
    v[o] = s;
  }
}

class MemEv implements EvidenceStore {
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

final gapFixture = jsonDecode(File('assets/gap_package_fixture.json').readAsStringSync()) as Map<String, dynamic>;

/// Server NocoBase palsu: cukup untuk endpoint yang dipakai app, dengan
/// aturan ACL penting (token, unik client_submission_id, view own).
class FakeNoco implements ApiTransport {
  final users = {
    'plantff': {
      'pw': 'rahasia',
      'id': 232,
      'roles': ['plant_ff'],
      'kampung_id': 'kp-1',
      'nickname': 'FF Uji',
    },
    'humas': {
      'pw': 'rahasia',
      'id': 9,
      'roles': ['humas'],
      'kampung_id': 'kp-1',
      'nickname': 'Humas',
    },
  };
  final tokens = <String, int>{};
  final submissions = <Map<String, dynamic>>[];
  final uploads = <String>[];
  final calls = <String>[];
  bool offline = false;

  /// Jaringan putus SETELAH server menyimpan (respon hilang).
  bool dropAfterCreate = false;
  int _n = 0;

  ApiResponse _err(int s, String m) => ApiResponse(s, {
    'errors': [
      {'message': m},
    ],
  });
  int? _uid(String? token) => token == null ? null : tokens[token];

  @override
  Future<ApiResponse> send(
    String method,
    String path, {
    Map<String, String> query = const {},
    Object? body,
    String? token,
    Map<String, String> headers = const {},
  }) async {
    calls.add('$method $path');
    if (offline) throw const ApiOffline('Tidak ada koneksi ke server');
    if (path == 'auth:signIn') {
      final b = body as Map;
      final u = users[b['account']];
      if (u == null || u['pw'] != b['password']) return _err(401, 'Username atau password salah');
      final t = 'tok${++_n}';
      tokens[t] = u['id'] as int;
      return ApiResponse(200, {
        'data': {'token': t},
      });
    }
    final uid = _uid(token);
    if (uid == null) return _err(401, 'Unauthenticated');
    final user = users.entries.firstWhere((e) => e.value['id'] == uid);
    if (path == 'auth:check') {
      return ApiResponse(200, {
        'data': {
          'id': uid,
          'username': user.key,
          'nickname': user.value['nickname'],
          'kampung_id': user.value['kampung_id'],
          'roles': [
            for (final r in user.value['roles'] as List) {'name': r},
          ],
        },
      });
    }
    if (path == 'auth:signOut') {
      tokens.remove(token);
      return const ApiResponse(200, {'data': null});
    }
    final filter = query['filter'] == null ? null : jsonDecode(query['filter']!) as Map;
    List<Map<String, dynamic>> rows;
    switch (path) {
      case 'kampung:list':
        rows = [
          {'id': 'kp-1', 'name': 'Kampung Satu', 'code': 'Kampung Satu'},
          {'id': 'kp-2', 'name': 'Kampung Dua', 'code': 'KD', 'kecamatan': 'Segah'},
        ];
      case 'master_jenis_lahan:list':
        rows = [
          {'id': 'jl-1', 'jenis_lahan_label': 'Kebun campur', 'jenis_lahan_code': 'KC', 'is_active': true},
          {'id': 'jl-x', 'jenis_lahan_label': 'Nonaktif', 'is_active': false},
        ];
      case 'master_beneficiary:list':
        final all = [
          {
            'id': 1,
            'nama_lengkap': 'Budi Lokal',
            'individual_beneficiary_code': 'B1',
            'kampung_id': 'kp-1',
            'nama_desa': 'Kampung Satu',
            'latitude': 2.2,
            'longitude': 117.6,
          },
          {'id': 2, 'nama_lengkap': 'Sari Lokal', 'kampung_id': 'kp-1', 'latitude': 2.4, 'longitude': 117.8},
          {'id': 3, 'nama_lengkap': 'Joko Jauh', 'kampung_id': 'kp-2', 'nama_desa': 'Kampung Dua'},
        ];
        final f = jsonEncode(filter);
        rows = filter == null || filter.isEmpty
            ? all
            : f.contains('Joko')
            ? [all[2]]
            : [];
      case 'kebun:list':
        rows = [
          {
            'id': 'kb-1',
            'kode_kebun': 'KB-001',
            'stream_source': 'DERIVED',
            'petani': {'nama_lengkap': 'Budi Lokal'},
            'stream_current': {'stream_code': 'PRESERVATION'},
          },
        ];
      case 'gap_assessment:list':
        rows = [
          {'id': 'ga-1', 'kebunId': 'kb-1', 'scope_code': 'DEV', 'status': 'FINAL'},
        ];
      case 'gap_formula_activation:list':
        rows = [
          {'id': 'a2', 'to_version': 2},
        ];
      case 'gap_formula_config:list':
        rows = [
          {
            'id': gapFixture['config_id'],
            'version_no': 2,
            'config': {
              ...gapFixture['formula'] as Map,
              'set': {'p': gapFixture['params'], 's': gapFixture['scopes'], 'asp': gapFixture['aspects']},
            },
          },
        ];
      case 'mobile_submission:list':
        final id = ((filter?['client_submission_id'] as Map?)?[r'$eq']);
        final ids = ((filter?['id'] as Map?)?[r'$in'] as List?) ?? const [];
        rows = [
          for (final s in submissions)
            if (s['createdById'] == uid && (s['client_submission_id'] == id || ids.contains(s['id']))) s,
        ];
      case 'mobile_submission:create':
        if (!(user.value['roles'] as List).any((r) => submitterRoles.contains(r))) return _err(403, 'No permissions');
        final v = (body as Map).cast<String, dynamic>();
        if (submissions.any((s) => s['client_submission_id'] == v['client_submission_id'])) {
          return _err(400, 'client_submission_id must be unique');
        }
        if (v.containsKey('review_status')) return _err(400, 'field review_status not allowed');
        submissions.add({...v, 'createdById': uid, 'review_status': 'PENDING_REVIEW'});
        if (dropAfterCreate) {
          dropAfterCreate = false;
          throw const ApiOffline('Koneksi putus');
        }
        return ApiResponse(200, {
          'data': {'id': v['id']},
        });
      default:
        return _err(404, 'not found $path');
    }
    final page = int.parse(query['page'] ?? '1'), size = int.parse(query['pageSize'] ?? '20');
    final slice = rows.skip((page - 1) * size).take(size).toList();
    return ApiResponse(200, {
      'data': slice,
      'meta': {'count': rows.length},
    });
  }

  @override
  Future<ApiResponse> upload(String path, {required String filename, required String mime, required List<int> bytes, String? token}) async {
    calls.add('UPLOAD $filename');
    if (offline) throw const ApiOffline('Koneksi putus saat upload');
    if (_uid(token) == null) return _err(401, 'Unauthenticated');
    uploads.add(filename);
    return ApiResponse(200, {
      'data': {'id': uploads.length, 'url': '/storage/$filename', 'filename': filename},
    });
  }
}

EvidenceFile ev(String id, String cat, {String name = 'foto.jpg'}) =>
    EvidenceFile(id: id, name: name, sizeBytes: 4, sha256: 'a' * 64, mime: 'image/jpeg', source: 'file', category: cat);

const uKebun = '11111111-1111-4111-8111-111111111111';
const uCalon = '22222222-2222-4222-8222-222222222222';
const uEvK = '33333333-3333-4333-8333-333333333333';
const uEvP = '44444444-4444-4444-8444-444444444444';
const uDraft = '55555555-5555-4555-8555-555555555555';

void main() {
  useNoGps();
  group('NocoApi + bootstrap', () {
    test('login: password salah ditolak, token tidak disimpan', () async {
      final s = FakeNoco();
      final api = NocoApi(s);
      await expectLater(api.signIn('plantff', 'salah'), throwsA(isA<ApiException>()));
      expect(api.token, isNull);
      final (t, u) = await api.signIn(' plantff ', 'rahasia');
      expect(t, isNotEmpty);
      expect(u.id, 232);
      expect(u.roles, ['plant_ff']);
      expect(u.kampungId, 'kp-1');
    });

    test('bootstrap: semua petani terdaftar (tanpa NIK), jenis nonaktif dibuang, centroid, kebun scope, GAP aktif', () async {
      final s = FakeNoco();
      final api = NocoApi(s);
      final (_, u) = await api.signIn('plantff', 'rahasia');
      final b = await fetchBootstrap(api, u);
      expect(b.petani.map((p) => p['nama_lengkap']), ['Budi Lokal', 'Sari Lokal', 'Joko Jauh']);
      expect(b.petani.every((p) => !p.containsKey('nomor_nik')), isTrue, reason: 'NIK tidak diunduh');
      expect(b.jenisLahan, hasLength(1));
      expect(b.gapPackage!['version_no'], 2);
      final pkg = GapPackage.fromJson(b.gapPackage!);
      expect(pkg.paramsFor('PRES_CONT'), hasLength(23));
      final kb = gapKebunFrom(b);
      expect(kb.single.label, 'KB-001 · Budi Lokal');
      expect(gapScopeFor(kb.single), 'PRES_CONT');
      final lk = ServerLookups(BootstrapData.fromJson(jsonDecode(jsonEncode(b.toJson())))!, api: api);
      final k1 = lk.kampung.firstWhere((k) => k.id == 'kp-1');
      expect(k1.lat, closeTo(2.3, 1e-9));
      expect(k1.lng, closeTo(117.7, 1e-9));
      expect(k1.code, '', reason: 'kode = nama tidak diulang');
      expect(lk.kampung.firstWhere((k) => k.id == 'kp-2').lat, isNull);
      expect(lk.searchPetani('budi').single.id, '1');
      expect(lk.searchPetani('joko').single.label, 'Joko Jauh', reason: 'petani luar kampung ikut terunduh (offline)');
      expect((await lk.searchPetaniOnline('Joko')).single.label, 'Joko Jauh');
      expect(await lk.searchPetaniOnline('Jo'), isEmpty, reason: 'min 3 huruf');
    });

    test('token habis → ApiUnauthorized', () async {
      final s = FakeNoco();
      final api = NocoApi(s, token: 'basi');
      await expectLater(api.me(), throwsA(isA<ApiUnauthorized>()));
      await expectLater(api.list('kampung'), throwsA(isA<ApiUnauthorized>()));
    });
  });

  group('kirim', () {
    test('hash kanonik tidak tergantung urutan key', () {
      expect(
        canonicalJson({
          'b': 1,
          'a': [
            true,
            null,
            {'d': 'x', 'c': 2.5},
          ],
        }),
        '{"a":[true,null,{"c":2.5,"d":"x"}],"b":1}',
      );
      expect(payloadHash({'a': 1, 'b': 2}), payloadHash({'b': 2, 'a': 1}));
      expect(payloadHash({'a': 1}), matches(RegExp(r'^[0-9a-f]{64}$')));
    });

    test('akuisisi petani baru: KTP tetap di HP, foto kebun di-upload, kirim ulang tidak dobel', () async {
      final s = FakeNoco();
      final store = MemStore();
      final api = NocoApi(s);
      final (_, u) = await api.signIn('plantff', 'rahasia');
      final evs = MemEv();
      final fk = ev(uEvK, catDokumentasi), fp = ev(uEvP, 'ktp', name: 'ktp.jpg');
      await evs.put(uKebun, fk, Uint8List.fromList([1, 2, 3, 4]));
      await evs.put(uCalon, fp, Uint8List.fromList([5, 6, 7, 8]));
      final cp = CalonPetani(id: uCalon, nama: 'Ani', hp: '081234567890', nik: '6405010101010001', dokumen: [fp]);
      final d = AcquisitionDraft(
        petani: 'Ani',
        petaniMode: 'baru',
        calonPetaniId: uCalon,
        kampungId: 'kp-1',
        kampung: 'Kampung Satu',
        tahun: '2020',
        jenisId: 'jl-1',
        jenis: 'Kebun campur',
        clientSubmissionId: uKebun,
        polygon: const [
          [117.6, 2.2],
          [117.61, 2.2],
          [117.61, 2.21],
          [117.6, 2.2],
        ],
        evidence: [fk],
      );
      final svc = SubmitService(api: api, store: store, userId: u.id);
      await svc.load();

      // Putus sinyal saat upload: belum ada apa-apa di server, draft bisa dicoba lagi.
      s.offline = true;
      await expectLater(svc.uploadAll([(uKebun, fk), (uCalon, fp)], evs), throwsA(isA<ApiOffline>()));
      s.offline = false;

      final up = await svc.uploadAll([(uKebun, fk), (uCalon, fp)], evs);
      expect(s.uploads, ['foto.jpg'], reason: 'KTP tidak di-upload');
      final payload = acquisitionPayload(d, cp, up, user: u);
      expect((payload['petani'] as Map)['dokumen'].single['upload'], 'LOCAL_ONLY');
      expect((payload['evidence'] as List).single['attachment_id'], 1);
      expect((payload['kebun'] as Map).containsKey('overlap'), isFalse);
      final ov = acquisitionPayload(d, cp, up, user: u, overlap: [{'kebun_id': 'k9', 'kode_kebun': 'KBN-9', 'm2': 120}]);
      expect((ov['kebun'] as Map)['overlap'], [{'kebun_id': 'k9', 'kode_kebun': 'KBN-9', 'm2': 120}]);
      expect(payload.containsKey('geo_check'), isFalse, reason: 'draft tanpa lokasi');
      final g = {'status': 'ON_SITE', 'lat': 2.2, 'lng': 117.6, 'acc_m': 5, 'at': 'x', 'n': 1};
      final dg = AcquisitionDraft.fromJson({...d.toJson(), 'geo': g});
      expect(dg.geo, g);
      expect(acquisitionPayload(dg, cp, up, user: u)['geo_check'], g);

      // Server menyimpan tapi respon hilang → retry harus jadi SENT tanpa dobel.
      s.dropAfterCreate = true;
      await expectLater(svc.submit(id: uKebun, kind: 'ACQUISITION', payload: payload, capturedAt: 'x'), throwsA(isA<ApiOffline>()));
      expect(svc.status(uKebun)!.status, 'FAILED');
      final e = await svc.submit(id: uKebun, kind: 'ACQUISITION', payload: payload, capturedAt: 'x');
      expect(e.sent, isTrue);
      expect(s.submissions, hasLength(1));
      expect(s.submissions.single['id'], uKebun);
      expect(s.submissions.single['payload_hash'], payloadHash(payload));
      expect(s.submissions.single.containsKey('review_status'), isTrue);
      expect(s.submissions.single['createdById'], 232);

      // Upload ulang tidak dobel (pakai cache uploads), status tersimpan per user.
      await svc.uploadAll([(uKebun, fk)], evs);
      expect(s.uploads, hasLength(1));
      final again = SubmitService(api: api, store: store, userId: u.id);
      await again.load();
      expect(again.isSent(uKebun), isTrue);
      final other = SubmitService(api: api, store: store, userId: 9);
      await other.load();
      expect(other.isSent(uKebun), isFalse);
    });

    test('id sama tapi isi beda → ditolak 409, bukan dianggap terkirim', () async {
      final s = FakeNoco();
      final api = NocoApi(s);
      final (_, u) = await api.signIn('plantff', 'rahasia');
      final svc = SubmitService(api: api, store: MemStore(), userId: u.id);
      await svc.load();
      await svc.submit(id: uKebun, kind: 'GAP', payload: {'a': 1}, capturedAt: 'x');
      final svc2 = SubmitService(api: api, store: MemStore(), userId: u.id);
      await svc2.load();
      await expectLater(
        svc2.submit(id: uKebun, kind: 'GAP', payload: {'a': 2}, capturedAt: 'x'),
        throwsA(isA<ApiException>().having((e) => e.status, 'status', 409)),
      );
      expect(svc2.isSent(uKebun), isFalse);
    });

    test('role bukan pengaju → 403; token habis → callback login ulang', () async {
      final s = FakeNoco();
      final api = NocoApi(s);
      final (_, u) = await api.signIn('humas', 'rahasia');
      final svc = SubmitService(api: api, store: MemStore(), userId: u.id);
      await expectLater(svc.submit(id: uKebun, kind: 'GAP', payload: {}, capturedAt: 'x'), throwsA(isA<ApiForbidden>()));
      var expired = 0;
      api.token = 'basi';
      final svc2 = SubmitService(api: api, store: MemStore(), userId: 1, onUnauthorized: () => expired++);
      await expectLater(svc2.submit(id: uKebun, kind: 'GAP', payload: {}, capturedAt: 'x'), throwsA(isA<ApiUnauthorized>()));
      expect(expired, 1);
    });

    test('payload GAP membawa jawaban, versi rumus, dan skor pratinjau', () async {
      final pkg = GapPackage.fromJson(gapFixture);
      final p0 = pkg.paramsFor('DEV').first;
      final d = GapDraft(
        id: uDraft,
        kebunId: 'kb-1',
        kebunLabel: 'KB-001',
        scope: 'DEV',
        packageVersion: 2,
        configId: pkg.configId,
        date: '2026-11-04',
        answers: {p0.id: p0.rubrics.last.id},
      );
      final p = gapPayload(d, pkg, {}, user: const SessionUser(id: 232, username: 'plantff'));
      expect(p['answers'], [
        {'parameter_id': p0.id, 'rubric_id': p0.rubrics.last.id},
      ]);
      expect(p['formula_version'], 2);
      expect((p['preview'] as Map)['expected'], 48);
    });
  });

  group('UI', () {
    Future<(FakeNoco, MemStore)> login(WidgetTester tester, {String pw = 'rahasia', String user = 'plantff'}) async {
      final s = FakeNoco();
      final store = MemStore();
      await tester.pumpWidget(
        MaterialApp(
          home: AppShell(store: store, transport: s),
        ),
      );
      await tester.pumpAndSettle();
      await tester.enterText(find.byKey(const Key('loginAccount')), user);
      await tester.enterText(find.byKey(const Key('loginPassword')), pw);
      await tester.tap(find.byKey(const Key('loginSubmit')));
      await tester.pumpAndSettle();
      return (s, store);
    }

    testWidgets('login salah → pesan; login benar → menu + data, sesi tanpa password', (tester) async {
      final (_, store) = await login(tester, pw: 'salah');
      expect(find.text('Username atau password salah'), findsOneWidget);
      await tester.enterText(find.byKey(const Key('loginPassword')), 'rahasia');
      await tester.tap(find.byKey(const Key('loginSubmit')));
      await tester.pumpAndSettle();
      await tester.tap(find.byKey(const Key('navAkun')));
      await tester.pumpAndSettle();
      expect(find.text('Masuk sebagai FF Uji'), findsOneWidget);
      expect(find.textContaining('3 petani · 1 kebun · GAP v2'), findsOneWidget);
      expect(store.v['session'], isNot(contains('rahasia')));
      expect(store.v['bootstrap:232'], isNotNull);
    });

    testWidgets('sinkron menawarkan peta offline dengan ukuran; unduh; sinkron lagi = perbarui', (tester) async {
      final s = FakeNoco();
      final store = MemStore();
      var saved = 0;
      await tester.pumpWidget(MaterialApp(home: AppShell(store: store, transport: s,
          mapSaver: (_) async { saved++; return true; })));
      await tester.pumpAndSettle();
      await tester.enterText(find.byKey(const Key('loginAccount')), 'plantff');
      await tester.enterText(find.byKey(const Key('loginPassword')), 'rahasia');
      await tester.tap(find.byKey(const Key('loginSubmit')));
      await tester.pumpAndSettle();
      expect(find.text('Unduh peta offline?'), findsOneWidget);
      expect(find.textContaining('2 titik petani'), findsOneWidget);
      expect(find.byKey(const Key('mapOfferSize')), findsOneWidget);
      await tester.tap(find.byKey(const Key('mapOfferGo')));
      await tester.pumpAndSettle();
      expect(saved, greaterThan(0));
      expect(store.v['maptiles:232'], isNotNull);
      expect(find.textContaining('Peta offline tersimpan'), findsOneWidget);
      // semua sudah tersimpan → sinkron berikutnya tidak bertanya
      await tester.tap(find.byKey(const Key('syncData')));
      await tester.pumpAndSettle();
      expect(find.byKey(const Key('mapOffer')), findsNothing);
      // sebagian catatan hilang (mis. petani baru) → ditanya "Perbarui"
      store.v['maptiles:232'] = '["13/0/0"]';
      await tester.pumpWidget(const SizedBox());
      await tester.pumpWidget(MaterialApp(home: AppShell(store: store, transport: s,
          mapSaver: (_) async => true)));
      await tester.pumpAndSettle();
      await tester.tap(find.byKey(const Key('syncData')));
      await tester.pumpAndSettle();
      expect(find.text('Perbarui peta offline?'), findsOneWidget);
      await tester.tap(find.byKey(const Key('mapOfferLater')));
      await tester.pumpAndSettle();
      expect(find.byKey(const Key('mapStatus')), findsNothing, reason: 'Nanti = tidak mengunduh');
      expect(tilesAroundPoints([(2.2, 117.6)]), isNotEmpty);
    });

    testWidgets('role non-pengaju tidak bisa masuk', (tester) async {
      await login(tester, user: 'humas');
      expect(find.textContaining('bukan petugas lapangan'), findsOneWidget);
      expect(find.byKey(const Key('whoami')), findsNothing);
    });

    testWidgets('sesi tersimpan dipulihkan offline + logout', (tester) async {
      final (s, store) = await login(tester);
      s.offline = true;
      await tester.pumpWidget(const SizedBox());
      await tester.pumpWidget(
        MaterialApp(
          home: AppShell(store: store, transport: s),
        ),
      );
      await tester.pumpAndSettle();
      await tester.tap(find.byKey(const Key('navAkun')));
      await tester.pumpAndSettle();
      expect(find.text('Masuk sebagai FF Uji'), findsOneWidget, reason: 'tanpa jaringan tetap masuk');
      expect(find.textContaining('3 petani'), findsOneWidget);
      await tester.tap(find.byKey(const Key('logout')));
      await tester.pumpAndSettle();
      await tester.tap(find.byKey(const Key('confirmLogout')));
      await tester.pumpAndSettle();
      expect(find.byKey(const Key('loginAccount')), findsOneWidget);
      expect(StoredSession.fromRaw(store.v['session']), isNull);
    });

    testWidgets('pita offline muncul saat server tak terjangkau, hilang lagi saat online', (tester) async {
      final (s, _) = await login(tester);
      expect(find.byKey(const Key('netOffline')), findsNothing);
      s.offline = true;
      await tester.tap(find.byKey(const Key('syncData')));
      await tester.pumpAndSettle();
      expect(find.byKey(const Key('netOffline')), findsOneWidget);
      expect(find.text('Draft tetap bisa diisi'), findsOneWidget);
      expect(find.byType(AlertDialog), findsNothing, reason: 'tidak memblokir layar');
      s.offline = false;
      await tester.tap(find.byKey(const Key('syncData')));
      await tester.pumpAndSettle();
      expect(find.byKey(const Key('netOffline')), findsNothing);
    });

    testWidgets('unduh ulang gagal karena token habis → tombol login ulang', (tester) async {
      final (s, _) = await login(tester);
      s.tokens.clear();
      await tester.tap(find.byKey(const Key('syncData')));
      await tester.pumpAndSettle();
      expect(find.byKey(const Key('relogin')), findsOneWidget);
      await tester.tap(find.byKey(const Key('relogin')));
      await tester.pumpAndSettle();
      expect(find.widgetWithText(TextField, 'plantff'), findsOneWidget, reason: 'username terisi');
      await tester.enterText(find.byKey(const Key('loginPassword')), 'rahasia');
      await tester.tap(find.byKey(const Key('loginSubmit')));
      await tester.pumpAndSettle();
      expect(find.byKey(const Key('relogin')), findsNothing);
      await tester.tap(find.byKey(const Key('navAkun')));
      await tester.pumpAndSettle();
      expect(find.text('Masuk sebagai FF Uji'), findsOneWidget);
    });

    testWidgets('GAP: isi → simpan → ajukan → terkunci', (tester) async {
      tester.view.physicalSize = const Size(1080, 2400);
      addTearDown(tester.view.reset);
      final (s, _) = await login(tester);
      // Modul pindah ke FAB "Buat baru" (doc 188).
      await tester.tap(find.byKey(const Key('fabBuatBaru')));
      await tester.pumpAndSettle();
      await tester.tap(find.byKey(const Key('menuGap')));
      await tester.pumpAndSettle();
      expect(find.textContaining('Paket GAP v2 ·'), findsOneWidget);
      await tester.tap(find.byKey(const Key('gapNew')));
      await tester.pumpAndSettle();
      expect(find.textContaining('GAP continuation Preservation'), findsWidgets);
      await tester.tap(find.byKey(const Key('kebun-kb-1')));
      await tester.pumpAndSettle();
      // Belum disimpan → ditolak.
      await tester.tap(find.byKey(const Key('gapSubmit')));
      await tester.pumpAndSettle();
      expect(find.text('Simpan draft dulu sebelum diajukan'), findsOneWidget);
      // tanggal default = hari ini
      final pkg = GapPackage.fromJson(gapFixture);
      final first = pkg.paramsFor('PRES_CONT').first;
      await tester.tap(find.byKey(Key('gapAsp_${first.aspectCode}')));
      await tester.pumpAndSettle();
      await tester.tap(find.byKey(Key('gapRb_${first.code}_${first.rubrics.last.score}')));
      await tester.pumpAndSettle();
      await tester.tap(find.byKey(const Key('gapSave')));
      await tester.pumpAndSettle();
      await tester.tap(find.byKey(const Key('gapSubmit')));
      await tester.pumpAndSettle();
      await tester.tap(find.byKey(const Key('gapConfirmSubmit')));
      await tester.pumpAndSettle();
      expect(find.text('Terkirim · menunggu review'), findsOneWidget);
      expect(find.byKey(const Key('gapSent')), findsOneWidget);
      expect(find.byKey(const Key('gapSave')), findsNothing);
      expect(s.submissions.single['kind'], 'GAP');
      expect((s.submissions.single['payload_original'] as Map)['scope_code'], 'PRES_CONT');
      // Kembali ke beranda (editor → daftar GAP → beranda).
      await tester.pageBack();
      await tester.pumpAndSettle();
      await tester.pageBack();
      await tester.pumpAndSettle();
      // Beranda: item GAP (perlu ditinjau) status default "Menunggu ditinjau" (doc 194).
      expect(find.text('Menunggu ditinjau'), findsOneWidget);
      // Reviewer menolak di server → perbarui → "Ditolak" + perlu tindakan.
      s.submissions.single['review_status'] = 'REJECTED';
      await tester.tap(find.byKey(const Key('syncData')));
      await tester.pumpAndSettle();
      expect(find.text('Ditolak'), findsOneWidget);
      // Saring per status dilakukan di halaman Pengajuan (daftar penuh).
      final more = find.byKey(const Key('homeMore'));
      await tester.ensureVisible(more);
    await tester.pumpAndSettle();
      await tester.tap(more);
      await tester.pumpAndSettle();
      final page = find.byKey(const Key('pengajuanList'));
      Finder inPage(String k) => find.descendant(of: page, matching: find.byKey(Key(k)));
      await tester.tap(inPage('stat-proses'));
      await tester.pumpAndSettle();
      expect(find.text('Ditolak'), findsNothing, reason: 'filter Diproses');
      expect(find.text('DIPROSES · 0'), findsOneWidget);
      await tester.tap(inPage('chip-act'));
      await tester.pumpAndSettle();
      expect(find.text('Ditolak'), findsOneWidget);
      await tester.tap(find.text('Ditolak'));
      await tester.pumpAndSettle();
      expect(find.byKey(const Key('detail')), findsOneWidget);
      expect(find.text('PERJALANAN PENGAJUAN'), findsOneWidget);
      expect(find.text('Tidak bisa · koreksi oleh reviewer'), findsOneWidget);
      expect(find.byKey(const Key('detailContinue')), findsNothing, reason: 'terkirim tidak bisa diubah');
    });
  });
}
