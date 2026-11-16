// Entry dev: buka semua form modul COCO dengan data contoh tanpa login,
// untuk cek visual di emulator/web. Bukan bagian build rilis.
//   flutter build web -t tool/preview_forms_main.dart
import 'package:flutter/material.dart';
import 'package:coco/dop.dart';
import 'package:coco/dop_page.dart';
import 'package:coco/gap_page.dart';
import 'package:coco/main.dart';
import 'package:coco/monev.dart';
import 'package:coco/monev_ext.dart';
import 'package:coco/monev_page.dart';
import 'package:coco/sl.dart';
import 'package:coco/sl_page.dart';
import 'package:coco/server.dart';
import 'package:coco/theme.dart';

class _Mem implements DraftStore {
  final v = <String, String>{};
  @override Future<String?> read(String o) async => v[o];
  @override Future<void> write(String o, String s) async => v[o] = s;
}

const me = SessionUser(id: 7, username: 'wiwin', nickname: 'Wiwin Kurnia', roles: ['plantpemandu']);

// ---------------------------------------------------------------- seed SL
SlMaster _slMaster() => const SlMaster(
      fetchedAt: '2026-11-16T07:00:00Z',
      passing: 70,
      streams: [
        SlStream(id: 's1', code: 'DEVELOPMENT', label: 'Development'),
        SlStream(id: 's2', code: 'PRESERVATION', label: 'Preservation'),
      ],
      topics: [
        SlTopic(id: 't1', code: 'OKULASI', label: 'Okulasi', streamId: 's1', sort: 1),
        SlTopic(id: 't2', code: 'SAMBUNG', label: 'Sambung pucuk', streamId: 's1', sort: 2),
        SlTopic(id: 't3', code: 'PANGKAS', label: 'Pangkas pemeliharaan', streamId: 's2', sort: 1),
      ],
      fac: [SlFac(id: 'f1', name: 'Wiwin Kurnia'), SlFac(id: 'f2', name: 'Rudi Hartono')],
    );

const _slKebun = [
  SlKebun(id: 'k1', code: 'KB-0231', petaniId: 'p1', petaniName: 'Ahmad Subandi', kampung: 'Suka Maju', stream: 'DEVELOPMENT'),
  SlKebun(id: 'k2', code: 'KB-0232', petaniId: 'p2', petaniName: 'Siti Aminah', kampung: 'Suka Maju', stream: 'DEVELOPMENT'),
  SlKebun(id: 'k3', code: 'KB-0233', petaniId: 'p3', petaniName: 'Rudi Hartono', kampung: 'Suka Duka', stream: 'PRESERVATION'),
];

SlDraft _slDraft() {
  final d = SlDraft(id: 'sl-1', date: '2026-11-16', streamId: 's1', streamCode: 'DEVELOPMENT',
      topicId: 't1', topicLabel: 'Okulasi', kampung: 'Suka Maju',
      facIds: const ['f1'], facNames: const ['Wiwin Kurnia'], at: '2026-11-16T02:00:00Z');
  d.parts.addAll([
    SlPart(kebunId: 'k1', petaniId: 'p1', code: 'KB-0231', petaniName: 'Ahmad Subandi', kampung: 'Suka Maju',
        stream: 'DEVELOPMENT', att: 'PRESENT', pre: 60, post: 85, note: 'Sudah bisa okulasi sendiri'),
    SlPart(kebunId: 'k2', petaniId: 'p2', code: 'KB-0232', petaniName: 'Siti Aminah', kampung: 'Suka Maju',
        stream: 'DEVELOPMENT', att: 'PRESENT', pre: 40, post: 75),
    SlPart(kebunId: 'k3', petaniId: 'p3', code: 'KB-0233', petaniName: 'Rudi Hartono', kampung: 'Suka Duka',
        stream: 'PRESERVATION', att: 'ABSENT'),
  ]);
  return d;
}

// ------------------------------------------------------------- seed Monev
MonevMaster _monevMaster() => MonevMaster(
      fetchedAt: '2026-11-16T07:00:00Z',
      team: 'PRESERVATION',
      items: const [
        MonevItem(id: 'i1', code: 'PUPUK-UREA', label: 'Pupuk Urea', unitId: 'u1', cat: 'FERTILIZER'),
        MonevItem(id: 'i2', code: 'PUPUK-KCL', label: 'Pupuk KCl', unitId: 'u1', cat: 'FERTILIZER'),
        MonevItem(id: 'i3', code: 'BIBIT-KAKAO', label: 'Bibit Kakao', unitId: 'u2', cat: 'COCOA_SEEDLING'),
        MonevItem(id: 'i4', code: 'BIBIT-NAUNG', label: 'Bibit Penaung', unitId: 'u2', cat: 'SHADE_SEEDLING'),
      ],
      units: const [MonevRef('u1', 'KG', 'Kilogram'), MonevRef('u2', 'BIBIT', 'Bibit')],
      types: const [
        MonevRef('t1', 'BASAH', 'Biji basah', unitId: 'u1'),
        MonevRef('t2', 'KERING', 'Biji kering', unitId: 'u1'),
      ],
    );

ExtMaster _extMaster() => ExtMaster.fromRows(
      acts: const [
        {'id': 'a1', 'activity_code': 'PANGKAS', 'activity_label': 'Pangkas pemeliharaan', 'stream_code': 'PRESERVATION',
          'input_type': 'PERCENT', 'reset_rule': 'LOCK_AT_100', 'percent_step': 25, 'is_active': true, 'sort_order': 1},
        {'id': 'a2', 'activity_code': 'PUPUK', 'activity_label': 'Pemupukan', 'stream_code': 'PRESERVATION',
          'input_type': 'QTY', 'reset_rule': 'PERIOD', 'period_months': 3, 'qty_label': 'Dosis', 'is_active': true, 'sort_order': 2},
      ],
      pars: const [
        {'id': 'p1', 'activityId': 'a1', 'parameter_code': 'CABANG', 'parameter_label': 'Cabang dipangkas', 'is_active': true, 'sort_order': 1},
        {'id': 'p2', 'activityId': 'a2', 'parameter_code': 'UREA', 'parameter_label': 'Urea', 'unitId': 'u1', 'is_active': true, 'sort_order': 1},
      ],
      pests: const [
        {'id': 'pd1', 'pest_disease_code': 'VSD', 'pest_disease_label': 'VSD', 'category': 'PENYAKIT', 'is_active': true, 'sort_order': 1},
        {'id': 'pd2', 'pest_disease_code': 'PBK', 'pest_disease_label': 'Penggerek buah kakao', 'category': 'HAMA', 'is_active': true, 'sort_order': 2},
      ],
      units: const [
        {'id': 'u1', 'unit_code': 'KG', 'unit_label': 'Kilogram'},
        {'id': 'u2', 'unit_code': 'BIBIT', 'unit_label': 'Bibit'},
      ],
      sts: const [
        {'id': 'us1', 'status_code': 'USED', 'status_label': 'Digunakan', 'is_active': true, 'sort_order': 1},
        {'id': 'us2', 'status_code': 'NOT_AS_EXPECTED', 'status_label': 'Tidak sesuai', 'is_active': true, 'sort_order': 2},
      ],
      rsn: const [
        {'reason_code': 'DAMAGED', 'reason_label': 'Rusak', 'is_active': true, 'sort_order': 1},
      ],
    );

const _monevKebun = [
  MonevKebun(id: 'kb-1', label: 'KB-0231 · Ahmad Subandi', stream: 'PRESERVATION', streamCurrent: 'PRESERVATION'),
  MonevKebun(id: 'kb-2', label: 'KB-0232 · Siti Aminah', stream: 'DEVELOPMENT', streamCurrent: 'DEVELOPMENT'),
];

// ------------------------------------------------------------------ app
void main() {
  final store = _Mem();
  _seed(store);
  // ?f=acq|gap|monev|sl|dop membuka satu form langsung (untuk screenshot).
  final f = Uri.base.queryParameters['f'] ?? '';
  final now = DateTime(2026, 11, 16, 8);
  final pages = <String, Widget>{
    'acq': AcquisitionDraftPage(owner: 'preview', store: store, mapTiles: false, user: me),
    'gap': GapPage(owner: 'preview', store: store, user: me, today: now),
    'monev': MonevPage(store: store, user: me, kebun: _monevKebun, now: now, mapTiles: false),
    'sl': SlPage(store: store, user: me, kampungs: const ['Suka Maju', 'Suka Duka'], now: () => now),
    'dop': DopPage(store: store, user: me, now: now),
  };
  runApp(MaterialApp(
    debugShowCheckedModeBanner: false,
    theme: kakaoTheme(),
    home: pages[f] ?? _Menu(store: store),
  ));
}

Future<void> _seed(DraftStore store) async {
  final now = DateTime(2026, 11, 16, 8);
  await SlStore(store, me.id).writeMaster(_slMaster());
  await SlStore(store, me.id).writeKebun(_slKebun);
  await SlStore(store, me.id).write([_slDraft()]);
  await MonevStore(store, me.id).writeMaster(_monevMaster());
  await MonevStore(store, me.id).writeExt(_extMaster());
  await DopStore(store, me.id).writeTasks([
    DopTask(id: 'd1', code: 'DOP-2609-0042', tanggal: '2026-11-16', assigneeId: me.id, activityType: 'MONEV',
        sections: const ['gap', 'req'], kebunIds: const ['kb-1'], catatanTugas: 'Pemupukan baris 3'),
    DopTask(id: 'd2', code: 'SL-2609-0008', tanggal: '2026-11-16', assigneeId: me.id, activityType: 'SL',
        kebunIds: const ['kb-2'], catatanTugas: '18 peserta · 09.00'),
    DopTask(id: 'd3', code: 'DOP-2609-0043', tanggal: '2026-11-17', assigneeId: me.id, activityType: 'MONEV',
        kebunIds: const ['kb-1']),
  ], now.toIso8601String());
}

class _Menu extends StatelessWidget {
  const _Menu({required this.store});
  final DraftStore store;

  @override
  Widget build(BuildContext context) {
    final now = DateTime(2026, 11, 16, 8);
    void go(String t, Widget page) => Navigator.push(
        context, MaterialPageRoute(builder: (_) => Scaffold(
          appBar: AppBar(title: Text(t)),
          body: page,
        )));
    return Scaffold(
      appBar: AppBar(title: const Text('Preview form modul')),
      body: ListView(padding: const EdgeInsets.all(14), children: [
        for (final (t, w) in <(String, Widget)>[
          ('Akuisisi kebun', AcquisitionDraftPage(owner: 'preview', store: store, mapTiles: false, user: me)),
          ('Assessment GAP', GapPage(owner: 'preview', store: store, user: me, today: now)),
          ('Monev', MonevPage(store: store, user: me, kebun: _monevKebun, now: now, mapTiles: false)),
          ('Sekolah Lapang', SlPage(store: store, user: me, kampungs: const ['Suka Maju', 'Suka Duka'], now: () => now)),
          ('DOP', DopPage(store: store, user: me, now: now)),
        ])
          Padding(
            padding: const EdgeInsets.only(bottom: 8),
            child: OutlinedButton(
              key: Key('open-${t.replaceAll(' ', '_')}'),
              onPressed: () => go(t, w),
              child: Align(alignment: Alignment.centerLeft, child: Text(t)),
            ),
          ),
      ]),
    );
  }
}
