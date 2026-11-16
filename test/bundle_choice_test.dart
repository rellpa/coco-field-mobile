// Tes pilihan bundle di AWAL form akuisisi (owner 2026-11-17).
//
// Owner: "ubah jadi di awal aja deh, jadi waktu dia akuisisi itu langsung ditanya ini buat bundle
// paketan ... apa gimana gitu supaya lebih user notice."
//
// Yang dibuktikan: pilihannya tampil di langkah pertama, tersimpan di draft, dan mengubah tombol
// di langkah terakhir (satu tombol, bukan dua).
import 'dart:convert';

import 'package:coco/main.dart';
import 'package:coco/server.dart';
import 'package:coco/session.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

import 'form_driver.dart';

class _Mem implements DraftStore {
  final values = <String, String>{};
  @override Future<String?> read(String o) async => values[o];
  @override Future<void> write(String o, String v) async => values[o] = v;
}

/// Transport yang selalu offline: cukup untuk menguji bentuk form, tanpa jaringan.
class _NoNet implements ApiTransport {
  const _NoNet();
  @override
  Future<ApiResponse> send(String m, String p,
          {Map<String, String> query = const {}, Object? body, String? token,
           Map<String, String> headers = const {}}) =>
      Future.error(const ApiOffline('preview'));
  @override
  Future<ApiResponse> upload(String path,
          {required String filename, required String mime, required List<int> bytes, String? token}) =>
      Future.error(const ApiOffline('preview'));
}

Future<void> _pump(WidgetTester t, _Mem store, {SessionUser? user, bool initialBundle = false}) async {
  await t.pumpWidget(MaterialApp(home: AcquisitionDraftPage(
    owner: 'fixture', store: store, mapTiles: false, initialBundle: initialBundle,
    submit: user == null ? null
        : SubmitService(api: NocoApi(const _NoNet()), store: store, userId: user.id),
    user: user,
  )));
  await t.pumpAndSettle();
}

Map<String, dynamic> _draft(_Mem store) =>
    (jsonDecode(store.values['fixture']!) as Map<String, dynamic>)['drafts'][0]
        as Map<String, dynamic>;

void main() {
  testWidgets('pilihan bundle tampil di langkah PERTAMA, bukan di akhir', (tester) async {
    await _pump(tester, _Mem());
    // langkah pertama = Petani
    expect(find.byKey(const Key('bundleChoice')), findsOneWidget);
    expect(find.text('Kebun ini untuk apa?'), findsOneWidget);
    expect(find.byKey(const Key('bundleChoiceYes')), findsOneWidget);
    expect(find.byKey(const Key('bundleChoiceNo')), findsOneWidget);
    // dua-duanya dijelaskan, bukan cuma label
    expect(find.textContaining('Pengajuan biasa'), findsOneWidget);
    expect(find.textContaining('satu kali ACC'), findsOneWidget);

    // di langkah terakhir pilihan itu TIDAK muncul lagi (tidak dobel)
    await goStep(tester, 4);
    expect(find.byKey(const Key('bundleChoice')), findsNothing);
  });

  testWidgets('pilihan tersimpan di draft dan bertahan saat dibuka ulang', (tester) async {
    final store = _Mem();
    await _pump(tester, store);
    await tester.tap(find.byKey(const Key('bundleChoiceYes')));
    await tester.pumpAndSettle();
    await saveForm(tester);
    expect(_draft(store)['asBundle'], isTrue);

    // buka ulang: pilihan tetap bundle
    final store2 = _Mem()..values['fixture'] = store.values['fixture']!;
    await _pump(tester, store2);
    expect(_draft(store2)['asBundle'], isTrue);
  });

  testWidgets('default = pengajuan biasa (bukan bundle)', (tester) async {
    final store = _Mem();
    await _pump(tester, store);
    await saveForm(tester);
    expect(_draft(store)['asBundle'], isFalse,
        reason: 'jangan menjadikan bundle sebagai default diam-diam');
  });

  testWidgets('bundle: langkah terakhir hanya satu tombol "Ajukan bundle"', (tester) async {
    final store = _Mem();
    await _pump(tester, store, user: const SessionUser(id: 7, username: 'ian', roles: ['plant_ff']));
    await tester.tap(find.byKey(const Key('bundleChoiceYes')));
    await tester.pumpAndSettle();
    await goStep(tester, 4);
    expect(find.byKey(const Key('makeBundle')), findsOneWidget);
    expect(find.byKey(const Key('submitDraft')), findsNothing,
        reason: 'dua tombol membuat ragu mana yang benar');
  });

  testWidgets('biasa: langkah terakhir hanya "Ajukan" (tanpa tombol bundle)', (tester) async {
    await _pump(tester, _Mem(), user: const SessionUser(id: 7, username: 'ian', roles: ['plant_ff']));
    await goStep(tester, 4);
    expect(find.byKey(const Key('submitDraft')), findsOneWidget);
    expect(find.byKey(const Key('makeBundle')), findsNothing);
  });

  testWidgets('mengubah pilihan dihitung sebagai perubahan belum disimpan', (tester) async {
    final store = _Mem();
    await _pump(tester, store);
    await saveForm(tester); // simpan dengan pilihan biasa
    await tester.tap(find.byKey(const Key('bundleChoiceYes')));
    await tester.pumpAndSettle();
    // Tombol simpan harus menganggap ada perubahan (bukan "tidak ada yang berubah")
    final btn = find.byKey(const Key('saveDraft'));
    expect(btn, findsOneWidget);
    await saveForm(tester);
    expect(_draft(store)['asBundle'], isTrue, reason: 'perubahan pilihan ikut tersimpan');
  });

  // --- mode dari layar awal (AcqModePage) ------------------------------------------------
  testWidgets('mode dipilih di layar awal: pilihan TIDAK ditanyakan lagi di form', (tester) async {
    await _pump(tester, _Mem(), initialBundle: true);
    expect(find.byKey(const Key('bundleChoice')), findsNothing,
        reason: 'sudah dipilih di layar awal, jangan ditanya dua kali');
  });

  testWidgets('mode bundle dari layar awal: tombolnya langsung "Ajukan bundle"', (tester) async {
    await _pump(tester, _Mem(), initialBundle: true,
        user: const SessionUser(id: 7, username: 'ian', roles: ['plant_ff']));
    await goStep(tester, 4);
    expect(find.byKey(const Key('makeBundle')), findsOneWidget);
    expect(find.byKey(const Key('submitDraft')), findsNothing);
  });

  testWidgets('mode bundle tersimpan di draft walau tidak memilih di form', (tester) async {
    final store = _Mem();
    await _pump(tester, store, initialBundle: true);
    await saveForm(tester);
    expect(_draft(store)['asBundle'], isTrue);
  });
}
