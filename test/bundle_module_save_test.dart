// Tes bug owner 2026-11-18 (lanjutan):
//
//   "ceklis kunjungan yg diisi ga kecentang dan status bagian terisi juga ga keupdate. aku coba untuk
//    isi Lubang Tanam -> Simpan & Kembali tapi pas kembali ke halaman kunjungan bundle ga keupdate
//    statusnya."
//
// Akar: "Simpan & kembali" hanya menulis draft ke HP (`_save`), sedangkan penyerapan ke bundle
// (`_absorbToBundle`) hanya dipanggil dari "Ajukan". Untuk kebun bundle tombol "Ajukan" SENGAJA
// disembunyikan, jadi modul bundle tidak pernah sampai ke bundel. Akibatnya hub membaca bundle lama
// dan semua bagian tetap "belum terisi".
//
// Tes ini mengunci perilakunya: setelah simpan, isi bundle di HP HARUS sudah berubah.
import 'dart:typed_data';

import 'package:coco/bundle_hub.dart';
import 'package:coco/bundle_send.dart';
import 'package:coco/bundle_store.dart';
import 'package:coco/evidence.dart';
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

/// Server palsu: cukup untuk master Monev supaya form bisa dibuka.
class _Srv implements ApiTransport {
  final created = <Map<String, dynamic>>[];
  ApiResponse _rows(List<Map<String, dynamic>> r) => ApiResponse(200, {'data': r, 'meta': {'count': r.length}});

  @override
  Future<ApiResponse> upload(String path, {required String filename, required String mime,
      required List<int> bytes, String? token}) async =>
      ApiResponse(200, {'data': {'id': 'att-1', 'url': '/x', 'filename': filename}});

  @override
  Future<ApiResponse> send(String method, String path, {Map<String, String> query = const {}, Object? body,
      String? token, Map<String, String> headers = const {}}) async {
    switch (path) {
      case 'master_distribution_item:list':
        return _rows([
          {'id': 'it-sul', 'kode_item': 'COCOA-SUL02', 'item_label': 'Bibit SUL 02', 'categoryId': 'c-seed', 'defaultUnitId': 'u-bibit', 'is_active': true, 'sort_order': 1},
        ]);
      case 'master_distribution_item_category:list':
        return _rows([{'id': 'c-seed', 'category_label': 'Bibit', 'kode_kategori': 'SEED', 'is_active': true}]);
      case 'master_unit:list':
        return _rows([{'id': 'u-bibit', 'unit_label': 'Batang', 'unit_code': 'BTG'}]);
      case 'master_dampingan_activity:list':
        return _rows([{'id': 'a-pangkas', 'activity_label': 'Pangkas', 'activity_code': 'PANGKAS',
          'stream_id': '59283c64-1e8e-4594-b6fc-06d7dca14e6a', 'input_type': 'STATUS', 'sort_order': 1}]);
      case 'master_pest_disease:list':
        return _rows([]);
      case 'master_yield_product_type:list':
        return _rows([{'id': 't-wet', 'type_label': 'Buah basah', 'product_code': 'COCOA_WET_POD', 'defaultUnitId': 'u-kg'}]);
      case 'master_stream:list':
        return _rows([
          {'id': '59283c64-1e8e-4594-b6fc-06d7dca14e6a', 'stream_code': 'DEVELOPMENT', 'stream_label': 'Development'},
          {'id': '68f4d928-de48-4edc-8b94-b932191de1ac', 'stream_code': 'PRESERVATION', 'stream_label': 'Preservation'},
        ]);
      case 'mobile_submission:create':
        created.add((body as Map).cast<String, dynamic>());
        return ApiResponse(200, {'data': {'id': 'sub-1'}});
      default:
        return _rows([]);
    }
  }
}

KebunBundle _bundle(String id, {Map<String, dynamic>? sections}) => KebunBundle(
      localId: id,
      createdAt: '2026-11-17T03:00:00Z',
      sections: sections,
      acquisition: {
        'petani': {'mode': 'SIDX', 'nama': 'Alan Manrunrun Pinzon'},
        'kebun': {'tahun_tanam': '2018', 'kampung': 'Meraang'},
      },
    );

void main() {
  group('bundleHubItems membaca isi bundle (ceklis hub)', () {
    test('bagian yang tersimpan di bundle tampil sebagai terisi', () {
      final b = _bundle('bd-a', sections: {'lt': {'date': '2026-11-18', 'n': 40}});
      final items = bundleHubItems(b);
      final lt = items.singleWhere((i) => i.key == 'lt');
      expect(lt.filled, isTrue, reason: 'lt ada isinya -> ceklis harus menyala');
      expect(bundleHubSummary(items), contains('1 dari'));
    });

    test('bagian kosong tetap belum terisi', () {
      final b = _bundle('bd-b', sections: {'lt': <String, dynamic>{}});
      expect(bundleHubItems(b).singleWhere((i) => i.key == 'lt').filled, isFalse);
    });
  });

  group('Monev: Simpan & kembali pada kebun bundle menyerap modul ke bundle', () {
    testWidgets('modul LT tersimpan masuk ke bundle di HP', (t) async {
      t.view.physicalSize = const Size(900, 2400);
      t.view.devicePixelRatio = 1;
      addTearDown(t.view.reset);

      final st = _Store();
      final srv = _Srv();
      final api = NocoApi(srv)..token = 'tok';
      final svc = SubmitService(api: api, store: st, userId: 7);
      await svc.load();
      // Bundle sudah ada di HP dengan kebun bundel yang belum terdaftar di server.
      await BundleStore(store: st, userId: 7).put(_bundle('bd-lt'));

      await t.pumpWidget(MaterialApp(home: MonevPage(
        store: st,
        user: const SessionUser(id: 7, username: 'pp', roles: ['plantpemandu']),
        kebun: const [
          MonevKebun(id: 'bd-lt', label: 'Alan Manrunrun Pinzon', stream: 'PRESERVATION', streamCurrent: 'PRESERVATION'),
        ],
        gap: null,
        api: api,
        submit: svc,
        picker: _Picker(),
        evidenceStore: _Ev(),
        now: DateTime.utc(2026, 11, 18, 4),
        location: _Loc(),
        mapTiles: false,
        kebunId: 'bd-lt',
        section: 'lt',
      )));
      await t.pumpAndSettle();

      // Isi modul Lubang tanam: jumlah lubang wajib > 0.
      final n = find.byKey(const Key('monevLtN'));
      expect(n, findsOneWidget, reason: 'modul LT harus terbuka, bukan modul lain');
      await t.enterText(n, '40');
      await t.pumpAndSettle();

      await t.tap(find.byKey(const Key('monevSoloDone')));
      await t.pumpAndSettle();

      // INTI TES: bundle di HP harus sudah memuat bagian lt.
      final saved = (await BundleStore(store: st, userId: 7).load()).single;
      expect(saved.sections.containsKey('lt'), isTrue,
          reason: 'tanpa penyerapan di _save, "Simpan & kembali" hanya menulis draft HP '
              'sehingga hub tetap menampilkan modul sebagai belum terisi');
      expect((saved.sections['lt'] as Map)['n'], 40);
      expect(bundleFilledSections(saved), contains('lt'));
      // Dan hub yang membaca ulang akan menyalakan ceklisnya.
      expect(bundleHubItems(saved).singleWhere((i) => i.key == 'lt').filled, isTrue);
      // Tidak ada yang terkirim ke server: bundle tetap satu pengajuan nanti.
      expect(srv.created, isEmpty);
    });

    testWidgets('modul tanpa isi tidak menyerap bagian kosong', (t) async {
      t.view.physicalSize = const Size(900, 2400);
      t.view.devicePixelRatio = 1;
      addTearDown(t.view.reset);

      final st = _Store();
      final srv = _Srv();
      final api = NocoApi(srv)..token = 'tok';
      final svc = SubmitService(api: api, store: st, userId: 7);
      await svc.load();
      await BundleStore(store: st, userId: 7).put(_bundle('bd-empty'));

      await t.pumpWidget(MaterialApp(home: MonevPage(
        store: st,
        user: const SessionUser(id: 7, username: 'pp', roles: ['plantpemandu']),
        kebun: const [
          MonevKebun(id: 'bd-empty', label: 'Alan', stream: 'PRESERVATION', streamCurrent: 'PRESERVATION'),
        ],
        gap: null,
        api: api,
        submit: svc,
        picker: _Picker(),
        evidenceStore: _Ev(),
        now: DateTime.utc(2026, 11, 18, 4),
        location: _Loc(),
        mapTiles: false,
        kebunId: 'bd-empty',
        section: 'lt',
      )));
      await t.pumpAndSettle();

      // Simpan tanpa mengisi apa pun.
      await t.tap(find.byKey(const Key('monevSoloDone')));
      await t.pumpAndSettle();

      final saved = (await BundleStore(store: st, userId: 7).load()).single;
      expect(bundleFilledSections(saved), isEmpty,
          reason: 'bagian kosong jangan dicatat "terisi" — server menolak bagian kosong');
    });
  });

  group('evidence belum ter-upload tidak mematikan simpan', () {
    test('_ids melewati file yang belum punya id server', () {
      // Bundle disimpan offline: evidence belum di-upload, jadi peta `up` kosong.
      final b = _bundle('bd-ev');
      final payload = {
        'date': '2026-11-18',
        'pct': 40,
        'notes': 'gulma',
        'lampiran': const <Object>[],
      };
      bundleAbsorbMonev(b, {'sections': ['lp'], 'lp': payload, 'tanggal_monev': '2026-11-18'}, now: 'n');
      expect(bundleFilledSections(b), contains('lp'));
    });
  });
}
