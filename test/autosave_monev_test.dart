// Tes autosave form modul (owner 2026-11-23: "field-field di lubang tanam keulang terus").
//
// Dulu `_set` hanya `setState`, jadi isian baru ditulis ke HP saat tombol "Simpan" ditekan.
// Petugas yang aplikasinya ke-kill OS / keluar aplikasi / menekan kembali kehilangan seluruh isian.
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

import 'package:coco/evidence.dart';
import 'package:coco/main.dart' show DraftStore;
import 'package:coco/monev.dart';
import 'package:coco/monev_dev.dart';
import 'package:coco/monev_page.dart';
import 'package:coco/server.dart' show SessionUser;

class _Store implements DraftStore {
  final v = <String, String>{};
  @override
  Future<String?> read(String o) async => v[o];
  @override
  Future<void> write(String o, String s) async => v[o] = s;
}

const _me = SessionUser(id: 7, username: 'wiwin', nickname: 'Wiwin', roles: ['plantpemandu']);

void main() {
  testWidgets('isian modul tersimpan ke HP tanpa menekan tombol Simpan', (t) async {
    final st = _Store();
    final ms = MonevStore(st, _me.id);
    final d = MonevDraft.create(
      const MonevKebun(id: 'k1', label: 'Alan', stream: 'PRESERVATION', streamCurrent: 'PRESERVATION'),
      today: '2026-11-23',
      gapVersion: 0,
    );
    d.sections = {'lt'};
    d.state = 'DRAFT';

    var saves = 0;
    await t.pumpWidget(MaterialApp(
      home: Scaffold(
        body: MonevForm(
          draft: d,
          kebun: null,
          // Field modul dibangun dari master (item/satuan). Tanpa master, form tidak merender field.
          master: const MonevMaster(items: [], units: [], types: []),
          // Bagian LT butuh DevMeta (polygon, ukuran, riwayat). Tanpa meta, form hanya menampilkan
          // "belum terunduh" dan tidak ada field untuk diketik.
          dev: const DevMeta(lpN: 10, specs: [], geo: {
            'type': 'Polygon',
            'coordinates': [[[110.0, -7.0], [110.1, -7.0], [110.1, -7.1], [110.0, -7.1], [110.0, -7.0]]],
          }),
          gap: null,
          today: '2026-11-23',
          user: _me,
          picker: const PlatformEvidencePicker(),
          evidenceStore: const AppDirEvidenceStore(folder: 'evidence_monev_test'),
          onSave: (_) async {},
          onSubmit: null,
          onDelete: (_) async {},
          only: 'lt',
          onAutosave: (_) async {
            saves++;
            await ms.write([d]);
          },
        ),
      ),
    ));
    await t.pumpAndSettle();

    // Ketik jumlah lubang tanam.
    final n = find.byKey(const Key('monevLtN'));
    expect(n, findsOneWidget, reason: 'field jumlah lubang tanam harus ada');
    await t.enterText(n, '35');
    // Tunggu debounce autosave (700 ms).
    await t.pump(const Duration(milliseconds: 900));
    await t.pumpAndSettle();

    expect(saves, greaterThan(0), reason: 'autosave harus terpanggil tanpa menekan Simpan');
    // INTI TES: nilai benar-benar sampai ke simpanan HP.
    final saved = await ms.read();
    final row = saved.firstWhere((x) => x.id == d.id);
    expect(row.lt.n, 35, reason: 'isian harus tersimpan di HP, bukan hanya di memori form');
  });
}
