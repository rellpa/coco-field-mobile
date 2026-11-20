import 'dart:convert';
import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

import 'package:coco/gap.dart';
import 'package:coco/gap_page.dart';
import 'package:coco/main.dart' show DraftStore;
import 'package:coco/server.dart' show SessionUser;
import 'package:coco/session.dart';

import '_geo_fake.dart';

/// Pemilih paket penilaian GAP di app (owner 2026-11-20): default otomatis per stream,
/// boleh diganti dengan penjagaan. Aturannya sendiri diuji `gap_scope_test.dart`
/// (vektor dari `seed/gap_scope_parity.test.js`); di sini yang diuji perilaku UI-nya.
class MemStore implements DraftStore {
  final v = <String, String>{};
  @override
  Future<String?> read(String o) async => v[o];
  @override
  Future<void> write(String o, String s) async {
    v[o] = s;
  }
}

final pkg = GapPackage.fromJson(
    jsonDecode(File('assets/gap_package_fixture.json').readAsStringSync()) as Map<String, dynamic>);

class FilePkg implements GapPackageSource {
  @override
  Future<GapPackage> load() async => pkg;
}

void main() {
  useNoGps();

  Future<void> buka(WidgetTester tester, String kebunId,
      {List<GapKebunContext>? kebun, DraftStore? store}) async {
    await tester.pumpWidget(MaterialApp(key: UniqueKey(),
        home: GapPage(owner: 'fx', store: store ?? MemStore(), packages: FilePkg(),
            kebun: kebun ?? fixtureGapKebun, kebunId: kebunId, today: DateTime(2026, 11, 20))));
    await tester.pumpAndSettle();
  }

  Future<void> tapKey(WidgetTester tester, String k) async {
    final f = find.byKey(Key(k));
    await tester.ensureVisible(f);
    await tester.pumpAndSettle();
    await tester.tap(f);
    await tester.pumpAndSettle();
  }

  bool chipAktif(WidgetTester tester, String code) =>
      tester.widget<ChoiceChip>(find.byKey(Key('gapScope-$code'))).onSelected != null;

  test('GapDraft.switchScope: tandai sumber pilihan + lepas jawaban di luar paket', () {
    final dev = pkg.paramsFor('DEV').first;
    final fullOnly = pkg.paramsFor('FULL').firstWhere((p) => !pkg.paramsFor('DEV').any((q) => q.id == p.id));
    final d = GapDraft(kebunId: 'k', kebunLabel: 'K', scope: 'DEV', packageVersion: pkg.versionNo,
        configId: pkg.configId, answers: {dev.id: dev.rubrics.first.id, fullOnly.id: fullOnly.rubrics.first.id});

    expect(d.scopeSource, 'AUTO');
    expect(d.switchScope(pkg, 'FULL', auto: 'DEV'), 0);      // DEV ⊂ FULL: tidak ada yang dilepas
    expect(d.scope, 'FULL');
    expect(d.scopeSource, 'OVERRIDE');
    expect(d.answers.length, 2);
    expect(d.switchScope(pkg, 'DEV', auto: 'DEV'), 1);        // satu jawaban FULL-only dilepas
    expect(d.answers.keys, [dev.id]);
    expect(d.scopeSource, 'AUTO');                            // kembali ke default stream
    expect(d.switchScope(pkg, 'FULL', auto: 'DEV'), 0);
    d.scopeReason = 'kebun baru';
    expect(d.switchScope(pkg, 'DEV', auto: 'DEV'), 0);
    expect(d.scopeReason, '');                                // alasan dibuang saat kembali otomatis
    // bertahan lewat simpan/baca
    final lagi = GapDraft.fromJson(d.toJson())!;
    expect(lagi.scope, 'DEV');
    expect(lagi.scopeSource, 'AUTO');
  });

  test('gapPayload membawa scope_source + scope_reason', () {
    final d = GapDraft(kebunId: 'k', kebunLabel: 'K', scope: 'FULL', packageVersion: pkg.versionNo,
        configId: pkg.configId, date: '2026-11-20', scopeSource: 'OVERRIDE', scopeReason: 'tanggal tanam belum ada');
    final p = gapPayload(d, pkg, {}, user: const SessionUser(id: 232, username: 'plantff'));
    expect(p['scope_code'], 'FULL');
    expect(p['scope_source'], 'OVERRIDE');
    expect(p['scope_reason'], 'tanggal tanam belum ada');
    final auto = GapDraft(kebunId: 'k', kebunLabel: 'K', scope: 'DEV', packageVersion: pkg.versionNo, configId: pkg.configId);
    expect(gapPayload(auto, pkg, {}, user: const SessionUser(id: 232, username: 'plantff'))['scope_source'], 'AUTO');
  });

  testWidgets('Development: default DEV; FULL boleh; PRES_CONT terkunci + alasannya', (tester) async {
    await buka(tester, 'fx-kb-dev');
    expect(find.textContaining('Default dari stream kebun: Development GAP'), findsOneWidget);
    expect(find.byKey(const Key('gapScopeTag')), findsOneWidget);
    expect(tester.widget<Text>(find.byKey(const Key('gapScopeTag'))).data, 'otomatis');
    expect(chipAktif(tester, 'DEV'), isTrue);
    expect(chipAktif(tester, 'FULL'), isTrue);
    expect(chipAktif(tester, 'PRES_CONT'), isFalse);
    expect(find.byKey(const Key('gapScopeWhy-PRES_CONT')), findsOneWidget);
    expect(find.byKey(const Key('gapScopeReason')), findsNothing);      // belum menimpa
    expect(find.textContaining('Development GAP (48)'), findsOneWidget);
    expect(find.textContaining('GAP lengkap (9 aspek) (71)'), findsOneWidget);
  });

  testWidgets('tukar paket: tag "dipilih sendiri", alasan muncul, jawaban di luar paket dilepas', (tester) async {
    // Draft tersimpan: paket FULL (dipilih sendiri) + 1 jawaban yang hanya ada di paket lengkap.
    final fullOnly = pkg.paramsFor('FULL').firstWhere((p) => !pkg.paramsFor('DEV').any((q) => q.id == p.id));
    final store = MemStore();
    store.v['gap:fx'] = encodeGapDrafts([
      GapDraft(id: '11111111-1111-4111-8111-111111111111', kebunId: 'fx-kb-dev',
          kebunLabel: 'KB-FX-001 · Petani Contoh A', scope: 'FULL', packageVersion: pkg.versionNo,
          configId: pkg.configId, date: '2026-11-20', scopeSource: 'OVERRIDE',
          scopeReason: 'tanggal tanam belum ada',
          answers: {fullOnly.id: fullOnly.rubrics.first.id}),
    ]);
    await buka(tester, 'fx-kb-dev', store: store);
    expect(tester.widget<Text>(find.byKey(const Key('gapScopeTag'))).data, 'dipilih sendiri');
    expect(chipAktif(tester, 'FULL'), isTrue);
    expect(find.byKey(const Key('gapScopeReason')), findsOneWidget);
    expect(tester.widget<TextFormField>(find.byKey(const Key('gapScopeReason'))).controller?.text,
        'tanggal tanam belum ada');
    expect(tester.widget<Text>(find.byKey(const Key('gapGapHead'))).data, contains('1/71 terisi'));

    // kembali ke paket Development: jawaban di luar paket dilepas + jumlahnya diberitahukan
    await tapKey(tester, 'gapScope-DEV');
    expect(tester.widget<Text>(find.byKey(const Key('gapScopeTag'))).data, 'otomatis');
    expect(tester.widget<Text>(find.byKey(const Key('gapMessage'))).data, contains('1 jawaban dilepas'));
    expect(tester.widget<Text>(find.byKey(const Key('gapGapHead'))).data, contains('0/48 terisi'));
    expect(find.byKey(const Key('gapScopeReason')), findsNothing);      // alasan dibuang saat kembali otomatis
  });

  testWidgets('Preservation dengan GAP DEV FINAL: default continuation, DEV terkunci', (tester) async {
    await buka(tester, 'fx-kb-pres1');
    expect(tester.widget<Text>(find.byKey(const Key('gapScopeTag'))).data, 'otomatis');
    expect(chipAktif(tester, 'PRES_CONT'), isTrue);
    expect(chipAktif(tester, 'FULL'), isTrue);
    expect(chipAktif(tester, 'DEV'), isFalse);
    expect(find.byKey(const Key('gapScopeWhy-DEV')), findsOneWidget);
    expect(find.textContaining('sudah lewat fase Development'), findsOneWidget);
  });

  testWidgets('Preservation dengan continuation sudah ada: hanya FULL', (tester) async {
    await buka(tester, 'fx-kb-pres2');
    expect(chipAktif(tester, 'FULL'), isTrue);
    expect(chipAktif(tester, 'PRES_CONT'), isFalse);
    expect(chipAktif(tester, 'DEV'), isFalse);
    expect(find.textContaining('Continuation untuk kebun ini sudah ada'), findsOneWidget);
  });

  testWidgets('UNKNOWN (tanggal tanam belum ada): boleh FULL dan DEV', (tester) async {
    await buka(tester, 'fx-kb-unknown', kebun: const [
      GapKebunContext(id: 'fx-kb-unknown', label: 'KB-FX-005 · Petani Uji D', stream: 'UNKNOWN'),
    ]);
    expect(chipAktif(tester, 'FULL'), isTrue);
    expect(chipAktif(tester, 'DEV'), isTrue);
    expect(chipAktif(tester, 'PRES_CONT'), isFalse);
    expect(tester.widget<Text>(find.byKey(const Key('gapScopeTag'))).data, 'otomatis');
  });

  testWidgets('kebun di luar data HP: tidak ada editor, kembali ke daftar (tanpa pemilih)', (tester) async {
    await buka(tester, 'fx-kb-dev', kebun: const [
      GapKebunContext(id: 'fx-kb-dev', label: 'KB-FX-001 · Petani Contoh A', stream: 'DEVELOPMENT'),
    ]);
    expect(find.byKey(const Key('gapScope-DEV')), findsOneWidget);   // kebun ada di HP
    // kebun tidak ada di daftar HP -> editor tidak dibuka sama sekali, bukan pemilih kosong
    await buka(tester, 'fx-kb-hilang');
    expect(find.byKey(const Key('gapScope-DEV')), findsNothing);
    expect(find.text('Belum ada draft Assessment GAP.'), findsOneWidget);
  });
}
