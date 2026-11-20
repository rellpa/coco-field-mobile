import 'dart:convert';
import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'dart:typed_data';

import 'package:coco/evidence.dart';
import 'package:coco/gap.dart';
import 'package:coco/gap_page.dart';
import 'package:coco/server.dart' show SessionUser;
import 'package:coco/home_page.dart';
import 'package:coco/main.dart';

import '_geo_fake.dart';

class MemStore implements DraftStore {
  final v = <String, String>{};
  @override Future<String?> read(String o) async => v[o];
  @override Future<void> write(String o, String s) async { v[o] = s; }
}

final pkgJson = jsonDecode(File('assets/gap_package_fixture.json').readAsStringSync()) as Map<String, dynamic>;
final pkg = GapPackage.fromJson(pkgJson);

class FilePkg implements GapPackageSource {
  @override Future<GapPackage> load() async => pkg;
}

Uint8List gjpg(int seed) => Uint8List.fromList([0xFF, 0xD8, 0xFF, 0xE0, seed, 9, 9]);

class GapMemEv implements EvidenceStore {
  final files = <String, Map<String, Uint8List>>{};
  @override
  Future<void> put(String d, EvidenceFile f, Uint8List b) async => (files[d] ??= {})[f.id] = b;
  @override
  Future<Uint8List?> read(String d, EvidenceFile f) async => files[d]?[f.id];
  @override
  Future<void> prune(String d, Set<String> keep) async => files[d]?.removeWhere((k, _) => !keep.contains(k));
  @override
  Future<void> removeOrphans(Set<String> live) async => files.removeWhere((k, _) => !live.contains(k));
}

class GapPicker implements EvidencePicker {
  final fileQ = <List<PickedBytes>>[];
  int? lastMax;
  @override Future<PickedBytes?> camera() async => null;
  @override
  Future<List<PickedBytes>> files({required int max}) async { lastMax = max; return fileQ.removeAt(0); }
}

GapParam p(String id, String asp) => GapParam(id, id, id, asp, const []);

void main() {
  useNoGps();
  group('paket fixture (export staging)', () {
    test('jumlah parameter per scope sesuai doc 101', () {
      expect(pkg.paramsFor('DEV'), hasLength(48));
      expect(pkg.paramsFor('PRES_CONT'), hasLength(23));
      expect(pkg.paramsFor('FULL'), hasLength(71));
      expect(pkg.aspects, hasLength(9));
      expect({for (final x in pkg.paramsFor('DEV')) x.aspectCode}, hasLength(5));
      expect({for (final x in pkg.paramsFor('PRES_CONT')) x.aspectCode}, hasLength(4));
    });
    test('setiap parameter punya rubrik dengan skor 0..max', () {
      for (final x in pkg.params.values) {
        expect(x.rubrics, isNotEmpty, reason: x.code);
        for (final r in x.rubrics) {
          expect(r.score >= 0 && r.score <= r.max, isTrue, reason: x.code);
        }
      }
    });
  });

  group('auto-scope (B9 gapScopeFor)', () {
    test('DEV / PRES_CONT / FULL', () {
      expect(gapScopeFor(const GapKebunContext(id: 'a', label: '', stream: 'DEVELOPMENT')), 'DEV');
      expect(gapScopeFor(const GapKebunContext(id: 'a', label: '', stream: 'PRESERVATION', devFinal: true)), 'PRES_CONT');
      expect(gapScopeFor(const GapKebunContext(id: 'a', label: '', stream: 'PRESERVATION', devFinal: true, contDone: true)), 'FULL');
      expect(gapScopeFor(const GapKebunContext(id: 'a', label: '', stream: 'PRESERVATION')), 'FULL');
      expect(gapScopeFor(const GapKebunContext(id: 'a', label: '', stream: 'REHABILITATION', devFinal: true)), 'FULL');
    });
  });

  group('gapCalc (port gfCalc)', () {
    final ps = [p('a', 'A01'), p('b', 'A01'), p('c', 'A02'), p('d', 'A03')];
    test('param: rata-rata parameter terisi; kosong bukan 0', () {
      final r = gapCalc(const GapFormula(), 'DEV', ps, {'a': 3, 'b': 1, 'c': 2});
      expect(r.finalScore, 2.0);
      expect(r.answered, 3);
      expect(r.completenessPct, 75.0);
      expect(r.missingAspects, ['A03']);
      expect(r.status, 'CALCULATED');
    });
    test('aspect: rata-rata skor aspek, round 2', () {
      final r = gapCalc(const GapFormula(finalMode: 'aspect', round: 2), 'DEV', ps, {'a': 3, 'b': 2, 'c': 1});
      expect(r.finalScore, 1.75); // (2.5 + 1) / 2
    });
    test('weighted: aspek berbobot kosong -> belum tersedia', () {
      const f = GapFormula(finalMode: 'weighted', weights: {'DEV': {'A01': 50, 'A02': 50, 'A03': 0}});
      expect(gapCalc(f, 'DEV', ps, {'a': 3}).finalScore, isNull);
      expect(gapCalc(f, 'DEV', ps, {'a': 3}).status, 'NEEDS_REVIEW');
      expect(gapCalc(f, 'DEV', ps, {'a': 3, 'c': 1}).finalScore, 2.0);
    });
    test('min_fill dan tanpa jawaban', () {
      expect(gapCalc(const GapFormula(minFill: 50), 'DEV', ps, {'a': 3}).low, isTrue);
      expect(gapCalc(const GapFormula(), 'DEV', ps, {}).status, 'UNAVAILABLE_NO_ANSWERS');
    });
    test('median & min', () {
      final q = [p('a', 'A01'), p('b', 'A01'), p('c', 'A01'), p('d', 'A01')];
      expect(gapCalc(const GapFormula(finalMode: 'aspect', aspect: 'median'), 'X', q, {'a': 0, 'b': 1, 'c': 3, 'd': 3}).finalScore, 2.0);
      expect(gapCalc(const GapFormula(finalMode: 'aspect', aspect: 'min'), 'X', q, {'a': 1, 'b': 3}).finalScore, 1.0);
    });
    test('GapFormula.fromJson menormalkan seperti gfNorm', () {
      final f = GapFormula.fromJson({'final': 'param', 'aspect': 'min', 'round': 3, 'min_fill': 150});
      expect(f.aspect, 'avg');
      expect(f.round, 4);
      expect(f.minFill, 100);
    });
  });

  test('skor sama dengan gfCalc JS B6 v14 (node)', () async {
    final node = await Process.run('which', ['node']);
    if (node.exitCode != 0) { markTestSkipped('node tidak ada'); return; }
    final js = File('../../js_blocks/kebun/kebun_b6_gap_awal_v14.js').readAsStringSync();
    final lib = RegExp(r'const GF_DEFAULT[\s\S]*?\nfunction gfMiss').firstMatch(js)!.group(0)!
        .replaceAll('\nfunction gfMiss', '');
    final params = pkg.paramsFor('FULL');
    final score = <String, num?>{};
    for (var i = 0; i < params.length; i++) {
      if (i % 3 != 0) score[params[i].id] = params[i].rubrics[i % params[i].rubrics.length].score;
    }
    final cfgs = [
      pkgJson['formula'],
      {'final': 'param', 'round': 4},
      {'final': 'aspect', 'aspect': 'median', 'round': 2},
      {'final': 'weighted', 'weights': {'FULL': {for (final a in pkg.aspects) a.code: 10}}, 'round': 4},
    ];
    final psJ = [for (final x in params) {'id': x.id, 'asp': x.aspectCode}];
    final f = File('${Directory.systemTemp.path}/gfcalc_${DateTime.now().microsecondsSinceEpoch}.js');
    f.writeAsStringSync('$lib\nconst cs=${jsonEncode(cfgs)};const ps=${jsonEncode(psJ)};'
        'const sc=${jsonEncode(score)};console.log(JSON.stringify(cs.map(c=>gfCalc(c,"FULL",ps,sc).final_gap_score)));');
    final r = await Process.run('node', [f.path]);
    f.deleteSync();
    expect(r.exitCode, 0, reason: '${r.stderr}');
    final want = (jsonDecode(r.stdout as String) as List).cast<num?>();
    final got = [for (final c in cfgs) gapCalc(GapFormula.fromJson((c as Map).cast<String, dynamic>()), 'FULL', params, score).finalScore];
    expect(got, want);
  });

  group('GapDraft', () {
    test('round-trip JSON + data rusak diabaikan', () {
      final d = GapDraft(kebunId: 'k', kebunLabel: 'K', scope: 'DEV', packageVersion: 2, configId: 'c',
          date: '2026-10-01', answers: {'p1': 'r1'});
      final back = decodeGapDrafts(encodeGapDrafts([d]));
      expect(back.single.toJson(), d.toJson());
      expect(decodeGapDrafts('{"drafts":[{"id":"bukan-uuid"}]}'), isEmpty);
      expect(decodeGapDrafts('xx'), isEmpty);
    });
    test('validasi lokal: tanggal, versi, minimal 1 jawaban', () {
      final x = pkg.paramsFor('DEV').first;
      final d = GapDraft(kebunId: 'k', kebunLabel: 'K', scope: 'DEV', packageVersion: pkg.versionNo, configId: 'c');
      final today = DateTime(2026, 11, 4);
      expect(gapMissing(d, pkg, today: today), ['Tanggal penilaian', 'Minimal satu parameter dijawab']);
      d.date = '2026-11-05';
      d.answers[x.id] = x.rubrics.first.id;
      expect(gapMissing(d, pkg, today: today), ['Tanggal penilaian (tidak boleh di masa depan)']);
      d.date = '2026-11-04';
      expect(gapMissing(d, pkg, today: today), isEmpty);
      final old = GapDraft.fromJson({...d.toJson(), 'packageVersion': 1})!;
      expect(gapMissing(old, pkg, today: today).single, startsWith('Versi GAP berubah'));
    });
    test('rubrik tak dikenal = jawaban basi, tidak dihitung', () {
      final x = pkg.paramsFor('DEV').first;
      final d = GapDraft(kebunId: 'k', kebunLabel: 'K', scope: 'DEV', packageVersion: 2, configId: 'c',
          answers: {x.id: 'tidak-ada'});
      expect(d.staleAnswers(pkg), [x.id]);
      expect(d.scores(pkg)[x.id], isNull);
    });
  });

  testWidgets('GAP tanpa kebun: tampilan kosong, tanpa tombol GAP baru', (tester) async {
    for (final (kp, title) in [('', 'Belum ada kebun di HP'), ('kp-x', 'Belum ada kebun di HP')]) {
      await tester.pumpWidget(MaterialApp(key: UniqueKey(), home: GapPage(owner: 'fx', store: MemStore(), packages: FilePkg(),
          kebun: const [], user: SessionUser(id: 1, username: 'u', kampungId: kp), today: DateTime(2026, 11, 4))));
      await tester.pumpAndSettle();
      expect(find.byKey(const Key('gapEmpty')), findsOneWidget);
      expect(find.text(title), findsOneWidget);
      expect(find.byKey(const Key('gapNew')), findsNothing);
    }
  });

  testWidgets('alur GAP: pilih kebun -> scope otomatis -> jawab -> simpan -> buka ulang', (tester) async {
    final store = MemStore();
    Future<void> pump() async {
      await tester.pumpWidget(MaterialApp(home: GapPage(owner: 'fx', store: store,
          packages: FilePkg(), today: DateTime(2026, 11, 4))));
      await tester.pumpAndSettle();
    }
    await pump();
    expect(find.text('Belum ada draft Assessment GAP.'), findsOneWidget);
    await tester.tap(find.byKey(const Key('gapNew')));
    await tester.pumpAndSettle();
    expect(find.textContaining('Petani Contoh B · GAP continuation Preservation'), findsOneWidget);
    await tester.tap(find.byKey(const Key('kebun-fx-kb-pres1')));
    await tester.pumpAndSettle();
    expect(find.textContaining('GAP continuation Preservation · GAP v'), findsOneWidget);
    expect(find.textContaining('0/23 terisi'), findsWidgets);
    expect(find.text('Belum siap diajukan'), findsOneWidget);

    final first = pkg.paramsFor('PRES_CONT').first;
    await tester.tap(find.byKey(Key('gapAsp_${first.aspectCode}')));
    await tester.pumpAndSettle();
    final top = first.rubrics.reduce((a, b) => a.score >= b.score ? a : b);
    await tester.tap(find.byKey(Key('gapRb_${first.code}_${top.score}')));
    await tester.pumpAndSettle();
    expect(find.textContaining('Pratinjau skor ${fmtScore(top.score.toDouble())} · 1/23 terisi'), findsOneWidget);
    // tanggal default = hari ini
    await tester.pumpAndSettle();
    await tester.scrollUntilVisible(find.byKey(const Key('gapReadiness')), 300,
        scrollable: find.byType(Scrollable).first);
    expect(find.text('Siap diajukan untuk review saat sync tersedia'), findsOneWidget);
    await tester.tap(find.byKey(const Key('gapSave')));
    await tester.pumpAndSettle();
    expect(find.text('Draft Assessment GAP tersimpan di perangkat'), findsOneWidget);

    // kosongkan jawaban -> dirty -> back minta konfirmasi
    await tester.ensureVisible(find.byKey(Key('gapClear_${first.code}')));
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(Key('gapClear_${first.code}')));
    await tester.pumpAndSettle();
    final nav = tester.state<NavigatorState>(find.byType(Navigator));
    await nav.maybePop();
    await tester.pumpAndSettle();
    expect(find.text('Perubahan belum disimpan'), findsOneWidget);
    await tester.tap(find.text('Buang perubahan'));
    await tester.pumpAndSettle();
    expect(find.textContaining('1/23 terisi · 2026-11-04'), findsOneWidget);

    // halaman dibuat ulang: draft tetap ada dengan jawaban tersimpan
    await tester.pumpWidget(const SizedBox.shrink());
    await pump();
    final saved = decodeGapDrafts(store.v['gap:fx']).single;
    expect(saved.scope, 'PRES_CONT');
    expect(saved.packageVersion, pkg.versionNo);
    expect(saved.answers, {first.id: top.id});
    await tester.tap(find.byKey(Key('gapDraft-${saved.id}')));
    await tester.pumpAndSettle();
    expect(find.textContaining('Pratinjau skor ${fmtScore(top.score.toDouble())} · 1/23 terisi'), findsOneWidget);
  });

  testWidgets('evidence GAP: tambah, batas 5, preview, simpan, hapus draft', (tester) async {
    final store = MemStore();
    final ev = GapMemEv();
    final picker = GapPicker();
    Future<void> pump() async {
      await tester.pumpWidget(MaterialApp(home: GapPage(owner: 'fx', store: store, packages: FilePkg(),
          today: DateTime(2026, 11, 4), picker: picker, evidenceStore: ev)));
      await tester.pumpAndSettle();
    }
    Future<void> tapKey(String k) async {
      await tester.scrollUntilVisible(find.byKey(Key(k)), 300, scrollable: find.byType(Scrollable).first);
      await tester.pumpAndSettle();
      await tester.tap(find.byKey(Key(k)));
      await tester.pumpAndSettle();
    }
    const orphan = '44444444-4444-4444-8444-444444444444';
    ev.files[orphan] = {'x': Uint8List(1)};
    await pump();
    expect(ev.files, isEmpty, reason: 'folder yatim dibersihkan saat load');
    await tester.tap(find.byKey(const Key('gapNew')));
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const Key('kebun-fx-kb-dev')));
    await tester.pumpAndSettle();

    picker.fileQ.add([for (var i = 1; i <= 6; i++) PickedBytes('g$i.jpg', gjpg(i))]);
    await tapKey('gapEvFile');
    expect(picker.lastMax, 5);
    expect(find.text('Evidence GAP (opsional) · 5/5'), findsOneWidget);
    expect(find.textContaining('Maksimal 5 file per pengajuan'), findsOneWidget);
    expect(tester.widget<OutlinedButton>(find.byKey(const Key('gapEvCamera'))).onPressed, isNull);

    final id = ev.files.keys.single;
    final first = find.text('g1.jpg');
    await tester.tap(first);
    await tester.pumpAndSettle();
    expect(find.byKey(const Key('previewDialog')), findsOneWidget);
    await tester.tap(find.text('Tutup'));
    await tester.pumpAndSettle();

    await tester.tap(find.byTooltip('Lepas g5.jpg'));
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const Key('gapSave')));
    await tester.pumpAndSettle();
    final saved = decodeGapDrafts(store.v['gap:fx']).single;
    expect(saved.id, id);
    expect(saved.evidence.map((e) => e.name), ['g1.jpg', 'g2.jpg', 'g3.jpg', 'g4.jpg']);
    expect(ev.files[id], hasLength(4), reason: 'file yang dilepas dibuang saat simpan');

    await tester.pumpWidget(const SizedBox.shrink());
    await pump();
    expect(ev.files[id], hasLength(4));
    await tester.tap(find.byKey(Key('gapDraft-$id')));
    await tester.pumpAndSettle();
    expect(find.text('Evidence GAP (opsional) · 4/5', skipOffstage: false), findsOneWidget);
    await tester.tap(find.byKey(const Key('gapDelete')));
    await tester.pumpAndSettle();
    expect(find.textContaining('beserta 4 evidence'), findsOneWidget);
    await tester.tap(find.byKey(const Key('gapConfirmDelete')));
    await tester.pumpAndSettle();
    expect(find.text('Belum ada draft Assessment GAP.'), findsOneWidget);
    expect(decodeGapDrafts(store.v['gap:fx']), isEmpty);
    expect(ev.files, isEmpty);
  });

  test('draft GAP lama tanpa evidence tetap terbaca', () {
    final d = GapDraft(kebunId: 'k', kebunLabel: 'K', scope: 'DEV', packageVersion: 2, configId: 'c');
    final j = d.toJson()..remove('evidence');
    expect(GapDraft.fromJson(j)!.evidence, isEmpty);
  });

  testWidgets('home membuka akuisisi dan GAP', (tester) async {
    await tester.pumpWidget(MaterialApp(home: HomePage(owner: 'fx', store: MemStore())));
    await tester.pumpAndSettle();
    // Modul pindah ke FAB "Buat baru" (doc 188): buka sheet dulu.
    await tester.tap(find.byKey(const Key('fabBuatBaru')));
    await tester.pumpAndSettle();
    expect(find.text('Akuisisi kebun'), findsOneWidget);
    expect(find.text('Assessment GAP'), findsOneWidget);
    expect(find.text('Belum ada pengajuan'), findsOneWidget, reason: 'state kosong');
  });

  testWidgets('home: draft akuisisi + GAP digabung, cari, kelompok hari, lanjutkan dari detail', (tester) async {
    tester.view.physicalSize = const Size(1080, 2400);
    addTearDown(tester.view.reset);
    final now = DateTime(2026, 11, 4, 10);
    final store = MemStore();
    store.v['fx'] = jsonEncode({'drafts': [
      const AcquisitionDraft(petani: 'Petani Uji C', kampung: 'Kampung Uji', savedAt: '2026-11-04T09:12:00').toJson(),
      const AcquisitionDraft(petani: 'Petani Lama', savedAt: '2026-10-20T08:00:00').toJson(),
    ], 'activeIndex': 0});
    store.v['gap:fx'] = encodeGapDrafts([GapDraft(kebunId: 'k', kebunLabel: 'KB-0231', scope: 'DEV', packageVersion: 2,
        configId: 'c', createdAt: '2026-11-03T16:40:00')]);
    await tester.pumpWidget(MaterialApp(home: HomePage(owner: 'fx', store: store, now: now)));
    await tester.pumpAndSettle();
    // Home cuma menampilkan 3 pengajuan terbaru.
    expect(find.text('Akuisisi · Petani Uji C'), findsOneWidget);
    expect(find.text('Assessment GAP · KB-0231'), findsOneWidget);
    // Daftar penuh + kelompok hari ada di halaman Pengajuan.
    final more = find.byKey(const Key('homeMore'));
    await tester.ensureVisible(more);
    await tester.pumpAndSettle();
    await tester.tap(more);
    await tester.pumpAndSettle();
    expect(find.byKey(const Key('pengajuanList')), findsOneWidget);
    expect(find.text('Akuisisi · Petani Uji C'), findsOneWidget);
    expect(find.text('Assessment GAP · KB-0231'), findsOneWidget);
    for (final g in ['HARI INI', 'KEMARIN', 'SEBELUMNYA']) { expect(find.text(g), findsOneWidget); }
    expect(find.text('Draft'), findsNWidgets(3));
    expect(find.text('Hari ini 09.12'), findsOneWidget);
    await tester.enterText(find.byKey(const Key('homeSearch')), 'lama');
    await tester.pumpAndSettle();
    expect(find.text('Akuisisi · Petani Uji C'), findsNothing);
    expect(find.text('Akuisisi · Petani Lama'), findsOneWidget);
    await tester.enterText(find.byKey(const Key('homeSearch')), 'zzz');
    await tester.pumpAndSettle();
    expect(find.text('Tidak ada yang cocok'), findsOneWidget);
    await tester.tap(find.byKey(const Key('resetFilter')));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Akuisisi · Petani Lama'));
    await tester.pumpAndSettle();
    expect(find.text('Belum diajukan · tersimpan di HP'), findsOneWidget);
    await tester.tap(find.byKey(const Key('detailContinue')));
    await tester.pumpAndSettle();
    expect(find.byKey(const Key('petani')), findsOneWidget, reason: 'form akuisisi terbuka');
    expect(find.text('Petani Lama'), findsWidgets, reason: 'draft yang dipilih yang dibuka');
  });

  test('status review server → label pengaju', () {
    expect(subStFromServer('PENDING_REVIEW'), SubSt.review);
    expect(subStFromServer('PENDING_SIDX'), SubSt.sidx);
    expect(subStFromServer('NEEDS_REVIEW_CORRECTION'), SubSt.conflict);
    expect(subStFromServer('REJECTED'), SubSt.rej);
    expect(subStFromServer('PROMOTED'), SubSt.ok);
    expect(subStFromServer('APA_SAJA'), SubSt.review);
    expect(timeLabel(DateTime(2026, 11, 3, 7, 5), DateTime(2026, 11, 4)), 'Kemarin 07.05');
    expect(timeLabel(DateTime(2025, 1, 2), DateTime(2026, 11, 4)), '2 Jan 2025');
  });
  testWidgets('home: 3 pengajuan terbaru, "Lihat semua" buka daftar penuh (45 item)', (tester) async {
    tester.view.physicalSize = const Size(1080, 2400);
    addTearDown(tester.view.reset);
    final store = MemStore();
    store.v['fx'] = jsonEncode({'drafts': [
      for (var i = 0; i < 45; i++)
        AcquisitionDraft(petani: 'Petani P${i.toString().padLeft(2, '0')}', savedAt: '2026-11-04T09:${(i % 60).toString().padLeft(2, '0')}:00').toJson(),
    ], 'activeIndex': 0});
    await tester.pumpWidget(MaterialApp(home: HomePage(owner: 'fx', store: store, now: DateTime(2026, 11, 4, 10))));
    await tester.pumpAndSettle();
    final more = find.byKey(const Key('homeMore'));
    await tester.ensureVisible(more);
    await tester.pumpAndSettle();
    expect(find.text('Lihat semua 45 pengajuan'), findsOneWidget);
    await tester.tap(more);
    await tester.pumpAndSettle();
    expect(find.byKey(const Key('pengajuanList')), findsOneWidget);
    expect(find.text('45/45'), findsOneWidget);
    await tester.enterText(find.byType(TextField).first, 'Petani P07');
    await tester.pumpAndSettle();
    expect(find.text('1/45'), findsOneWidget);
    expect(find.text('Petani P07'), findsOneWidget);
    expect(find.text('Petani P08'), findsNothing);
  });

  testWidgets('dari Peta kebun: langsung draft baru kebun itu (tanggal hari ini), buka lagi = draft yang sama', (tester) async {
    final store = MemStore();
    Future<void> pump() async {
      await tester.pumpWidget(MaterialApp(key: UniqueKey(), home: GapPage(owner: 'fx', store: store, packages: FilePkg(),
          today: DateTime(2026, 11, 4), kebunId: 'fx-kb-dev')));
      await tester.pumpAndSettle();
    }
    await pump();
    expect(find.byKey(const Key('gapGap')), findsOneWidget);
    expect(find.text('2026-11-04'), findsOneWidget);
    await tester.tap(find.byKey(const Key('gapSave')));
    await tester.pumpAndSettle();
    await pump();
    expect(find.byKey(const Key('gapGap')), findsOneWidget);
    final raw = await store.read('gap_drafts_fx') ?? await store.read(store.v.keys.firstWhere((k) => k.contains('gap')));
    expect(RegExp('"kebunId":"fx-kb-dev"').allMatches(raw!).length, 1, reason: 'tidak dobel');
  });
}
