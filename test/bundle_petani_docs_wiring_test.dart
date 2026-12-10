// Regresi bug 2026-12-10 (submission a50c4e49): bundel petani BARU berisi KTP/KK/foto, tapi
// `petani_dokumen_files` di server NOL baris — tidak ada satu pun request upload.
//
// Akarnya bukan di unggah, tapi di pencatatan: `_makeBundle` memanggil `bundleAttachFiles` tanpa
// penanda dokumen petani, jadi `bundlePetaniRefs` kosong dan unggahannya tidak pernah dijalankan.
// Tes unit lama hijau karena menguji flag, bukan pemanggilan yang dipakai produksi.
//
// Tes ini menempuh alur petugas yang sebenarnya: pilih "petani baru" → isi → lampirkan KTP →
// simpan → "Jadikan bundel" → bundel tersimpan HARUS punya rujukan dokumen petani.
import 'dart:typed_data';

import 'package:coco/bundle_send.dart';
import 'package:coco/bundle_store.dart';
import 'package:coco/evidence.dart';
import 'package:coco/main.dart';
import 'package:coco/polygon_editor.dart' show GpsFix, LocationSource;
import 'package:coco/server.dart' show ApiResponse, ApiTransport, NocoApi, SessionUser;
import 'package:coco/session.dart' show SubmitService;
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

import 'form_driver.dart';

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
  Future<void> prune(String d, Set<String> keep) async =>
      files[d]?.removeWhere((k, _) => !keep.contains(k));
  @override
  Future<void> removeOrphans(Set<String> live) async => files.removeWhere((k, _) => !live.contains(k));
}

class _Loc implements LocationSource {
  @override
  Future<GpsFix> current() async => const GpsFix(2.1559, 117.4986, 4);
}

class _Picker implements EvidencePicker {
  final fileQ = <List<PickedBytes>>[];
  @override
  Future<PickedBytes?> camera() async => null;
  @override
  Future<List<PickedBytes>> files({required int max}) async => fileQ.removeAt(0);
}

class _Srv implements ApiTransport {
  @override
  Future<ApiResponse> upload(String path,
          {required String filename, required String mime, required List<int> bytes, String? token}) async =>
      ApiResponse(200, {'data': {'id': 1, 'filename': filename, 'url': '/f/$filename'}});
  @override
  Future<ApiResponse> send(String method, String path,
          {Map<String, String> query = const {}, Object? body, String? token,
          Map<String, String> headers = const {}}) async =>
      ApiResponse(200, {'data': <String, dynamic>{}, 'meta': {'count': 0}});
}

Uint8List _jpg() => Uint8List.fromList(const [0xFF, 0xD8, 0xFF, 0xE0, 7, 1, 2, 3]);

void main() {
  testWidgets('wiring: bundel petani baru mencatat KTP sebagai dokumen petani (bukan lampiran)', (tester) async {
    tester.view.physicalSize = const Size(1000, 2600);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);

    final store = _Store();
    final ev = _Ev();
    final picker = _Picker();
    final api = NocoApi(_Srv())..token = 'tok';
    final svc = SubmitService(api: api, store: store, userId: 7);
    await svc.load();

    await tester.pumpWidget(MaterialApp(
      home: AcquisitionDraftPage(
        owner: 'fx',
        store: store,
        mapTiles: false,
        initialBundle: true,
        picker: picker,
        evidenceStore: ev,
        location: _Loc(),
        user: const SessionUser(id: 7, username: 'ian', roles: ['plant_ff']),
        submit: svc,
      ),
    ));
    await tester.pumpAndSettle();

    // Petani BARU: buka sheet petani, ketik nama, tekan "Tambah petani baru".
    await goStep(tester, 0);
    picker.fileQ.clear();
    await tester.tap(find.byKey(const Key('petani')));
    await tester.pumpAndSettle();
    await tester.enterText(find.byKey(const Key('sheetSearch')), 'Petani Baru Uji');
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const Key('addPetaniBaru')));
    await tester.pumpAndSettle();
    expect(find.byKey(const Key('cpNama')), findsOneWidget, reason: 'mode petani baru aktif');

    await tester.enterText(find.byKey(const Key('cpHp')), '081234567890');
    await tester.pumpAndSettle();

    // Lampirkan KTP (dokumen petani) lewat tombol file pada slot KTP.
    picker.fileQ.add([PickedBytes('ktp.jpg', _jpg())]);
    final slot = find.byKey(const Key('docFile-ktp'));
    final scrollable = find.descendant(of: find.byType(ListView), matching: find.byType(Scrollable)).first;
    await tester.scrollUntilVisible(slot, 200, scrollable: scrollable);
    await tester.tap(slot);
    await tester.pumpAndSettle();
    expect(find.byKey(const Key('doc-ktp')), findsOneWidget);

    // Sisa isian minimum + simpan + jadikan bundel.
    await pickFromSheet(tester, 'kampung', 'Kampung Contoh', 'fx-kp-1');
    await setTahun(tester, '2018');
    await pickJenis(tester, 'Lahan KBK');
    await saveForm(tester);
    await goStep(tester, 4);
    final mk = find.byKey(const Key('makeBundle'));
    expect(mk, findsOneWidget);
    await tester.tap(mk);
    await tester.pumpAndSettle();

    final bundles = await BundleStore(store: store, userId: 7).load();
    expect(bundles, hasLength(1), reason: 'bundel tersimpan setelah "Jadikan bundel"');
    final b = bundles.single;

    // INTI TES: dokumen petani tercatat di jalur petani, bukan lampiran biasa.
    final refs = bundlePetaniRefs(b);
    expect(refs, isNotEmpty,
        reason: 'KTP yang dilampirkan saat petani baru harus tercatat sebagai dokumen petani, '
            'kalau kosong berkasnya tidak akan pernah terunggah (bug a50c4e49)');
    expect(refs.values.map((r) => r.$2.category), ['ktp']);
    expect(bundleUploadRefsByStore(b).values.expand((v) => v).map((r) => r.$2.category),
        isNot(contains('ktp')), reason: 'dokumen petani tidak boleh ikut jalur attachments');

    // Payload final membawa rujukan placeholder dokumen, dan pagar mendeteksinya sebelum submit.
    final payload = bundlePayload(b,
        clientSubmissionId: 'sub-x', userId: 7, username: 'ian', app: const {});
    final dok = (((payload['acquisition'] as Map)['petani'] as Map)['dokumen'] as List).single as Map;
    expect(dok['petani_file_id'], isA<int>());
    expect((dok['petani_file_id'] as int) < 0, isTrue);
    expect(dok['upload'], 'LOCAL_ONLY', reason: 'placeholder bukan bukti sudah terunggah');
    expect(bundleUnresolvedRefs(payload),
        contains('payload.acquisition.petani.dokumen[0].petani_file_id'));
  });
}
