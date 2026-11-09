// Penggerak form akuisisi 5 langkah untuk widget test (mockup s1).
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

Future<void> goStep(WidgetTester t, int step) async {
  t.testTextInput.hide();
  await t.tap(find.byKey(Key('step-$step')));
  await t.pumpAndSettle();
}

/// Simpan draft dari langkah mana pun (tombol bawah di langkah 1, ikon di
/// app bar untuk langkah lain).
Future<void> saveForm(WidgetTester t) async {
  t.testTextInput.hide();
  await t.pumpAndSettle();
  final icon = find.byKey(const Key('saveIcon'));
  await t.tap(icon.evaluate().isNotEmpty ? icon : find.byKey(const Key('saveDraft')));
  await t.pumpAndSettle();
}

/// Isi koordinat manual di langkah Batas.
Future<void> setPolygon(WidgetTester t, String text) async {
  await goStep(t, 2);
  if (find.byKey(const Key('polygonInput')).evaluate().isEmpty) {
    await t.tap(find.byKey(const Key('toggleCoords')));
    await t.pumpAndSettle();
  }
  await t.enterText(find.byKey(const Key('polygonInput')), text);
  await t.pumpAndSettle();
}

String polygonText(WidgetTester t) =>
    t.widget<TextFormField>(find.byKey(const Key('polygonInput'))).controller!.text;

Future<void> pickFromSheet(WidgetTester t, String tileKey, String query, String optId) async {
  await t.tap(find.byKey(Key(tileKey)));
  await t.pumpAndSettle();
  if (query.isNotEmpty) {
    await t.enterText(find.byKey(const Key('sheetSearch')), query);
    await t.pumpAndSettle();
  }
  await t.tap(find.byKey(Key('opt-$optId')));
  await t.pumpAndSettle();
}

Future<void> pickPetani(WidgetTester t, String query, String id) async {
  await goStep(t, 0);
  await pickFromSheet(t, 'petani', query, id);
}

Future<void> pickKampung(WidgetTester t, String query, String id) async {
  await goStep(t, 0);
  await pickFromSheet(t, 'kampung', query, id);
}

/// Tahun tanam: '2023' = mode tahun; 'yyyy-mm-dd' = hari di bulan berjalan
/// kalender (harus sudah terlihat).
Future<void> setTahun(WidgetTester t, String year) async {
  await goStep(t, 1);
  await t.tap(find.byKey(const Key('tahun')));
  await t.pumpAndSettle();
  await t.tap(find.byKey(const Key('tanamModeYear')));
  await t.pumpAndSettle();
  await t.scrollUntilVisible(find.byKey(Key('year-$year')), 120,
      scrollable: find.descendant(of: find.byType(GridView), matching: find.byType(Scrollable)).first);
  await t.tap(find.byKey(Key('year-$year')));
  await t.pumpAndSettle();
}

Future<void> pickJenis(WidgetTester t, String label) async {
  await goStep(t, 1);
  await t.tap(find.byKey(const Key('jenis')));
  await t.pumpAndSettle();
  await t.tap(find.text(label).last);
  await t.pumpAndSettle();
}

Future<void> openDrafts(WidgetTester t) async {
  t.testTextInput.hide();
  await t.tap(find.byKey(const Key('draftsMenu')));
  await t.pumpAndSettle();
}

Future<void> newDraft(WidgetTester t) async {
  await openDrafts(t);
  await t.tap(find.byKey(const Key('newDraft')));
  await t.pumpAndSettle();
}

/// Nilai yang tampil di tile pilihan (petani/kampung/tahun), '' bila kosong.
String tileValue(WidgetTester t, String key) {
  final texts = t.widgetList<Text>(find.descendant(of: find.byKey(Key(key)), matching: find.byType(Text)))
      .map((x) => x.data ?? '').toList();
  if (texts.isEmpty) return '';
  const placeholders = {'Pilih petani', 'Pilih kampung', 'Pilih tanggal tanam'};
  return placeholders.contains(texts.first) ? '' : texts.first;
}
