// L0 (bagian UI) — bukti bahwa BUKTI FOTO kebun hilang setelah "Jadikan bundel".
//
// Tes fungsi di `bundle_evidence_retention_test.dart` membuktikan aturannya. Tes ini membuktikannya
// lewat alur petugas yang sebenarnya: isi form akuisisi -> lampirkan dokumentasi -> tekan
// "Jadikan bundel" -> pemicu pembersihan (`removeOrphans`) berjalan seperti di `_init`.
//
// Kalau tes ini merah SETELAH perbaikan, artinya folder bundel belum ikut dipertahankan.
import 'dart:typed_data';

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

Uint8List _jpg() => Uint8List.fromList(const [0xFF, 0xD8, 0xFF, 0xE0, 7, 1, 2, 3]);

/// Server tiruan: tes ini tidak butuh jaringan, tapi `canSubmit` menuntut `submit != null`.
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

void main() {
  testWidgets('L0: foto kebun yang tersimpan dibuang oleh pembersihan setelah jadi bundel',
      (tester) async {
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

    // Isi minimum supaya "Jadikan bundel" aktif.
    await pickPetani(tester, 'Petani Contoh A', 'fx-pt-1');
    await pickKampung(tester, 'Kampung Contoh', 'fx-kp-1');
    await setTahun(tester, '2018');
    await pickJenis(tester, 'Lahan KBK');

    // Lampirkan satu dokumentasi kebun.
    await goStep(tester, 3);
    picker.fileQ.add([PickedBytes('kebun.jpg', _jpg())]);
    final add = find.byKey(const Key('evAdd'));
    await tester.scrollUntilVisible(add, 200,
        scrollable: find.descendant(of: find.byType(ListView), matching: find.byType(Scrollable)).first);
    await tester.tap(add);
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const Key('evFile')));
    await tester.pumpAndSettle();

    final folders = ev.files.keys.toList();
    expect(folders, hasLength(1), reason: 'satu folder evidence untuk draft ini');
    final draftFolder = folders.single;

    // Simpan, lalu jadikan bundel.
    await saveForm(tester);
    await goStep(tester, 4);
    final mk = find.byKey(const Key('makeBundle'));
    expect(mk, findsOneWidget, reason: 'mode bundle: tombolnya "Ajukan bundle" / jadikan bundel');
    await tester.tap(mk);
    await tester.pumpAndSettle();

    // Baca pesan halaman kalau bundel tidak jadi — biar kegagalan tes ini bisa didiagnosis.
    final pesan = [
      for (final w in tester.widgetList<Text>(find.byType(Text)))
        if ((w.data ?? '').trim().isNotEmpty) w.data!.trim(),
    ].where((s) => s.startsWith('Belum') || s.contains('Gagal') || s.contains('bundel')).toList();

    // Pembersihan yang dijalankan `_load` setelah membaca draft — sekarang ikut menyebut bundel.
    final bundles = await BundleStore(store: store, userId: 7).load();
    expect(bundles, hasLength(1),
        reason: 'bundel tersimpan setelah "Jadikan bundel". Pesan halaman: $pesan. '
            'Kunci store: ${store.v.keys.toList()}');
    expect(bundles.single.evidenceDirs, contains(draftFolder),
        reason: 'bundel harus mencatat folder evidence yang ia rujuk');
    await ev.removeOrphans(liveEvidenceIds(const [], const [], bundles));

    // Setelah perbaikan: foto kebun masih ada di HP, jadi "Ajukan bundel" bisa mengunggahnya.
    expect(ev.files.containsKey(draftFolder), isTrue,
        reason: 'file harus tetap ada sampai bundel benar-benar terkirim');
  });
}
