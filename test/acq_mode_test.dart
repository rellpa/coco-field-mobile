// Tes layar pemilihan mode di awal akuisisi (owner 2026-11-17).
//
// Owner: "di awal banget sebelum masuk form Akuisisi ini sudah muncul dialog atau konfirmasi untuk
// user mau pilih akuisisi yang mana... kemudian barulah formnya akan menyesuaikan".
// Keputusan owner: layar penuh.
import 'package:coco/acq_mode_page.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

/// Buka layar lalu pilih satu opsi; kembalikan nilai yang di-pop.
Future<AcqMode?> _openAndPick(WidgetTester t, Key key) async {
  AcqMode? out;
  await t.pumpWidget(MaterialApp(home: Builder(builder: (c) => ElevatedButton(
    onPressed: () async => out = await Navigator.push<AcqMode>(
        c, MaterialPageRoute(builder: (_) => const AcqModePage())),
    child: const Text('open'),
  ))));
  await t.tap(find.text('open'));
  await t.pumpAndSettle();
  await t.tap(find.byKey(key));
  await t.pumpAndSettle();
  return out;
}

Future<AcqMode?> _pump(WidgetTester t) async {
  AcqMode? out;
  await t.pumpWidget(MaterialApp(home: Builder(builder: (c) => ElevatedButton(
    onPressed: () async => out = await Navigator.push<AcqMode>(
        c, MaterialPageRoute(builder: (_) => const AcqModePage())),
    child: const Text('open'),
  ))));
  await t.tap(find.text('open'));
  await t.pumpAndSettle();
  return out;
}

void main() {
  testWidgets('menampilkan dua pilihan dengan konsekuensi masing-masing', (tester) async {
    await _pump(tester);
    expect(find.text('Kunjungan ini untuk apa?'), findsOneWidget);
    expect(find.byKey(const Key('modeBiasa')), findsOneWidget);
    expect(find.byKey(const Key('modeBundle')), findsOneWidget);
    // Konsekuensi ditulis, bukan cuma label: ini yang membedakan dua jalur.
    expect(find.textContaining('setelah kebun di-ACC'), findsOneWidget);
    expect(find.textContaining('satu kali ACC'), findsOneWidget);
  });

  testWidgets('pilih bundle mengembalikan AcqMode.bundle', (tester) async {
    final out = await _openAndPick(tester, const Key('modeBundle'));
    expect(out, AcqMode.bundle);
  });

  testWidgets('pilih biasa mengembalikan AcqMode.biasa', (tester) async {
    final out = await _openAndPick(tester, const Key('modeBiasa'));
    expect(out, AcqMode.biasa);
  });

  testWidgets('tombol tutup membatalkan tanpa memilih', (tester) async {
    AcqMode? out;
    var returned = false;
    await tester.pumpWidget(MaterialApp(home: Builder(builder: (c) => ElevatedButton(
      onPressed: () async {
        out = await Navigator.push<AcqMode>(c, MaterialPageRoute(builder: (_) => const AcqModePage()));
        returned = true;
      },
      child: const Text('open'),
    ))));
    await tester.tap(find.text('open'));
    await tester.pumpAndSettle();
    await tester.tap(find.byIcon(Icons.close));
    await tester.pumpAndSettle();
    expect(returned, isTrue);
    expect(out, isNull, reason: 'batal = tidak ada mode dipilih, jangan dianggap biasa');
  });

  testWidgets('menampilkan mode terakhir sebagai info, bukan memilihkan', (tester) async {
    await tester.pumpWidget(const MaterialApp(home: AcqModePage(initial: AcqMode.bundle)));
    await tester.pumpAndSettle();
    expect(find.textContaining('Pilihan terakhir: bundle'), findsOneWidget);
    // tetap dua pilihan yang bisa diklik
    expect(find.byKey(const Key('modeBiasa')), findsOneWidget);
    expect(find.byKey(const Key('modeBundle')), findsOneWidget);
  });
}
