import 'dart:convert';

import 'package:flutter/material.dart';

import 'bundle_store.dart';
import 'dop.dart' show DopStore, DopTask;
import 'dop_filter.dart' show dopSearchHit;
import 'gap.dart' show GapDraft, decodeGapDrafts;
import 'home_page.dart' show HomeItem, ItemKind, buildHomeItems;
import 'main.dart' show AcquisitionDraft, DraftStore;
import 'server.dart' show NocoApi, SessionUser;
import 'session.dart' show BootstrapData, SubmitService;
import 'theme.dart';

/// Layar "Cari" (doc 187 fase F3): satu kotak pencarian yang menyaring SELURUH data yang sudah
/// ada di HP — tugas DOP, kebun, petani, pengajuan/draft akuisisi, draft GAP, dan bundel.
///
/// Tidak ada permintaan jaringan di layar ini; sumber datanya persis sama dengan yang dipakai
/// beranda (`_load()` di home_page.dart) dan layar "Data & unduh" (data_page.dart) — kunci store
/// yang sama (`owner`, `gap:<owner>`, `dop:<uid>`, `bundle:<uid>`). Membuka hasil memakai
/// tampilan baca yang SUDAH ada (sheet tugas beranda; jalur pengajuan/GAP/bundel beranda), jadi
/// tidak ada jalur tulis kedua.
///
/// Keputusan desain (mockup `proto/beranda_cari_v2.html`): cakupan semua jenis data, pencarian di
/// cache HP, layar terpisah dari bar di beranda, filter jenis terakhir diingat per pengguna, dan
/// catatan "data dari HP" saat tidak ada jaringan.

/// Jenis hasil + label chip (mockup F3). `all` = "Semua".
const searchKinds = <(String, String)>[
  ('all', 'Semua'),
  ('tugas', 'Tugas'),
  ('kebun', 'Kebun'),
  ('petani', 'Petani'),
  ('pengajuan', 'Pengajuan'),
  ('gap', 'GAP'),
  ('bundel', 'Bundel'),
];

/// Kunci store untuk mengingat chip jenis terakhir per pengguna (mockup: "filter terakhir diingat").
String searchFilterKey(int? userId) => 'searchflt:${userId ?? 0}';

/// Urutan grup hasil saat ditampilkan.
const searchGroupOrder = <String>['tugas', 'kebun', 'petani', 'pengajuan', 'gap', 'bundel'];

/// Judul grup hasil.
const searchGroupLabels = <String, String>{
  'tugas': 'TUGAS',
  'kebun': 'KEBUN',
  'petani': 'PETANI',
  'pengajuan': 'PENGAJUAN',
  'gap': 'GAP',
  'bundel': 'BUNDEL',
};

/// Cocok dengan kata kunci (tanpa lihat huruf besar/kecil). Kosong = semua lolos.
bool searchTextHit(String query, Iterable<String> fields) {
  final q = query.trim().toLowerCase();
  if (q.isEmpty) return true;
  return fields.any((f) => f.toLowerCase().contains(q));
}

/// Satu baris hasil pencarian dari salah satu jenis data yang ada di HP.
class SearchHit {
  const SearchHit({
    required this.kind,
    required this.title,
    required this.sub,
    required this.icon,
    this.homeItem,
    this.task,
  });

  /// `tugas` · `kebun` · `petani` · `pengajuan` · `gap` · `bundel`.
  final String kind;
  final String title;
  final String sub;
  final IconData icon;

  /// Hasil pengajuan/draft akuisisi, GAP, atau bundel — dibuka lewat jalur navigasi yang sama
  /// dengan beranda. Null untuk kebun/petani (tidak punya tampilan baca tersendiri).
  final HomeItem? homeItem;

  /// Hasil tugas DOP — dibuka lewat sheet detail yang sama dengan beranda. Null untuk jenis lain.
  final DopTask? task;
}

/// Ikon baris tugas mengikuti jenis aktivitasnya (sama seperti kartu TASK beranda).
IconData _taskIcon(String activityType) => switch (activityType) {
  'MONEV' => Icons.agriculture_outlined,
  'AKUISISI' => Icons.pentagon_outlined,
  'SL' => Icons.school_outlined,
  _ => Icons.event_note_outlined,
};

IconData _itemIcon(String kind) => switch (kind) {
  'gap' => Icons.assignment_outlined,
  'bundel' => Icons.inventory_2_outlined,
  _ => Icons.pentagon_outlined,
};

/// Jenis pencarian untuk satu baris pen(g)ajuan (akuisisi/GAP/bundel).
String _itemKindOf(HomeItem i) =>
    i.kind == ItemKind.bundle ? 'bundel' : i.kind == ItemKind.gap ? 'gap' : 'pengajuan';

/// Bangun daftar hasil pencarian murni dari data cache (tanpa widget, supaya mudah diuji).
///
/// [kind] `all` = semua jenis. Cakupan sama dengan layar Cari: tugas, kebun, petani, pengajuan/
/// draft akuisisi, draft GAP, dan bundel. Data kebun/petani/tugas berasal dari cache HP
/// (BootstrapData + DopStore) — tidak ada permintaan jaringan di sini.
List<SearchHit> buildSearchHits({
  required String kind,
  required String query,
  required List<DopTask> tasks,
  required List<Map<String, dynamic>> kebun,
  required List<Map<String, dynamic>> petani,
  required List<HomeItem> items,
  Map<String, String> kebunLabels = const {},
  Map<String, String> petaniLabels = const {},
}) {
  bool want(String k) => kind == 'all' || kind == k;
  final out = <SearchHit>[];

  if (want('tugas')) {
    for (final t in tasks) {
      if (!dopSearchHit(t, query, kebunLabels: kebunLabels, petaniLabels: petaniLabels)) continue;
      final kb = [for (final id in t.kebunIds) kebunLabels[id] ?? ''].where((e) => e.isNotEmpty).join(', ');
      final pn = petaniLabels[t.targetPetaniId] ?? '';
      final sub = [if (kb.isNotEmpty) kb, if (pn.isNotEmpty) pn].join(' · ');
      out.add(SearchHit(
        kind: 'tugas',
        title: t.code.isEmpty ? t.actLabel : '${t.actLabel} · ${t.code}',
        sub: sub.isEmpty ? t.actLabel : sub,
        icon: _taskIcon(t.activityType),
        task: t,
      ));
    }
  }

  if (want('kebun')) {
    for (final k in kebun) {
      final id = '${k['id']}';
      final label = '${k['label'] ?? ''}'.trim();
      if (!searchTextHit(query, [id, label])) continue;
      out.add(SearchHit(
        kind: 'kebun',
        title: label.isEmpty ? id : label,
        sub: id,
        icon: Icons.pentagon_outlined,
      ));
    }
  }

  if (want('petani')) {
    for (final p in petani) {
      final id = '${p['id']}';
      final nama = '${p['nama_lengkap'] ?? ''}'.trim();
      if (!searchTextHit(query, [id, nama])) continue;
      out.add(SearchHit(
        kind: 'petani',
        title: nama.isEmpty ? id : nama,
        sub: id,
        icon: Icons.person_outline,
      ));
    }
  }

  for (final i in items) {
    final k = _itemKindOf(i);
    if (!want(k)) continue;
    if (!searchTextHit(query, [i.title, i.code, i.sub])) continue;
    out.add(SearchHit(kind: k, title: i.title, sub: '${i.code} · ${i.sub}', icon: _itemIcon(k),
        homeItem: i));
  }

  return out;
}

class SearchPage extends StatefulWidget {
  const SearchPage({
    super.key,
    required this.owner,
    required this.store,
    this.user,
    this.data,
    this.api,
    this.submit,
    this.onOpenTask,
    this.onOpenItem,
  });

  final String owner;
  final DraftStore store;

  /// Null = mode contoh tanpa login (tes / demo).
  final SessionUser? user;
  final BootstrapData? data;
  final NocoApi? api;
  final SubmitService? submit;

  /// Buka satu tugas — beranda memasok aksi yang sama dengan kartu TASK (`showDopTaskSheet`).
  final Future<void> Function(DopTask task)? onOpenTask;

  /// Buka satu pengajuan/GAP/bundel — beranda memasok jalur navigasi yang sama dengan daftarnya.
  final void Function(HomeItem item)? onOpenItem;

  @override
  State<SearchPage> createState() => _SearchPageState();
}

class _SearchPageState extends State<SearchPage> {
  final _q = TextEditingController();
  String _kind = 'all';
  List<AcquisitionDraft> _acq = [];
  List<GapDraft> _gap = [];
  List<DopTask> _tasks = [];
  List<KebunBundle> _bundles = [];
  bool _loading = true;

  String get _fltKey => searchFilterKey(widget.user?.id);

  @override
  void initState() {
    super.initState();
    _q.addListener(() => setState(() {}));
    _loadFilter();
    _load();
  }

  @override
  void dispose() {
    _q.dispose();
    super.dispose();
  }

  /// Baca chip jenis terakhir yang diingat (kunci `searchflt:<uid>`).
  Future<void> _loadFilter() async {
    try {
      final v = await widget.store.read(_fltKey);
      if (mounted && v != null && searchKinds.any((k) => k.$1 == v)) setState(() => _kind = v);
    } catch (_) {
      /* chip tetap "Semua" kalau riwayat filter tidak terbaca */
    }
  }

  /// Baca semua yang sudah tersimpan di HP — pola yang sama dengan `_load()` beranda.
  Future<void> _load() async {
    if (mounted) setState(() => _loading = true);
    try {
      final raw = await widget.store.read(widget.owner);
      final graw = await widget.store.read('gap:${widget.owner}');
      final u = widget.user;
      final tasks = u == null ? <DopTask>[] : (await DopStore(widget.store, u.id).readTasks()).$1;
      // Bundel dibaca terpisah: gagal baca bundel tidak boleh menggagalkan daftar lain.
      var bundles = <KebunBundle>[];
      if (u != null) {
        try {
          bundles = await BundleStore(store: widget.store, userId: u.id).load();
        } catch (_) {
          bundles = <KebunBundle>[];
        }
      }
      var acq = <AcquisitionDraft>[];
      if (raw != null && raw.isNotEmpty) {
        final j = jsonDecode(raw);
        acq = j is Map && j['drafts'] is List
            ? [
                for (final x in j['drafts'] as List)
                  if (x is Map) AcquisitionDraft.fromJson(x.cast<String, dynamic>()),
              ]
            : j is Map
            ? [AcquisitionDraft.fromJson(j.cast<String, dynamic>())]
            : [];
      }
      if (!mounted) return;
      setState(() {
        _acq = acq;
        _gap = decodeGapDrafts(graw);
        _tasks = tasks;
        _bundles = bundles;
      });
    } catch (_) {
      // Data rusak: biarkan tampilan apa adanya. Pencarian tetap murni baca.
    } finally {
      if (mounted) setState(() => _loading = false);
    }
  }

  Future<void> _pickKind(String k) async {
    setState(() => _kind = k);
    try {
      await widget.store.write(_fltKey, k);
    } catch (_) {
      /* gagal simpan filter tidak boleh menghalangi pencarian */
    }
  }

  @override
  Widget build(BuildContext context) {
    final data = widget.data;
    final kebun = data?.kebun ?? const <Map<String, dynamic>>[];
    final petani = data?.petani ?? const <Map<String, dynamic>>[];
    final items = buildHomeItems(_acq, _gap, widget.submit, bundles: _bundles);
    final hits = buildSearchHits(
      kind: _kind,
      query: _q.text,
      tasks: _tasks,
      kebun: kebun,
      petani: petani,
      items: items,
      kebunLabels: {for (final k in kebun) '${k['id']}': '${k['label'] ?? ''}'},
      petaniLabels: {for (final p in petani) '${p['id']}': '${p['nama_lengkap'] ?? ''}'},
    );
    return Scaffold(
      appBar: AppBar(title: const Text('Cari')),
      body: Column(
        children: [
          _input(),
          _chips(),
          if (widget.api != null) _offlineNote(widget.api!),
          _summary(hits),
          _results(hits),
        ],
      ),
    );
  }

  Widget _input() => Padding(
    padding: const EdgeInsets.fromLTRB(14, 12, 14, 8),
    child: TextField(
      key: const Key('searchInput'),
      controller: _q,
      autofocus: true,
      decoration: InputDecoration(
        hintText: 'kode, nama petani, kebun, kampung…',
        isDense: true,
        contentPadding: const EdgeInsets.symmetric(horizontal: 12, vertical: 12),
        prefixIcon: const Icon(Icons.search, size: 20, color: KC.faint),
        hintStyle: const TextStyle(fontSize: 13.5, color: KC.faint),
        prefixIconConstraints: const BoxConstraints(minWidth: 42),
        suffixIcon: _q.text.isEmpty
            ? null
            : IconButton(
                key: const Key('searchClear'),
                icon: const Icon(Icons.close, size: 18),
                tooltip: 'Bersihkan',
                onPressed: () {
                  _q.clear();
                  _pickKind('all');
                },
              ),
      ),
      style: const TextStyle(fontSize: 14),
    ),
  );

  Widget _chips() => SizedBox(
    height: 42,
    child: ListView(
      scrollDirection: Axis.horizontal,
      padding: const EdgeInsets.symmetric(horizontal: 14),
      children: [
        for (final (k, label) in searchKinds)
          Padding(
            padding: const EdgeInsets.only(right: 6),
            child: ChoiceChip(
              key: Key('searchKind_$k'),
              label: Text(label),
              selected: _kind == k,
              onSelected: (_) => _pickKind(k),
            ),
          ),
      ],
    ),
  );

  /// Catatan kecil saat tidak ada jaringan: hasil tetap muncul (dari cache HP).
  Widget _offlineNote(NocoApi api) => ValueListenableBuilder<bool?>(
    valueListenable: api.online,
    builder: (_, on, _) => on == false
        ? Container(
            key: const Key('searchOfflineNote'),
            width: double.infinity,
            margin: const EdgeInsets.fromLTRB(14, 2, 14, 4),
            padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 7),
            decoration: BoxDecoration(color: KC.warnSoft, borderRadius: BorderRadius.circular(10)),
            child: const Row(
              children: [
                Icon(Icons.cloud_off_outlined, size: 15, color: KC.warn),
                SizedBox(width: 7),
                Expanded(
                  child: Text('Data dari HP — hasil pencarian dari penyimpanan, belum tersinkron.',
                      style: TextStyle(fontSize: 11.5, fontWeight: FontWeight.w600, color: KC.warn)),
                ),
              ],
            ),
          )
        : const SizedBox.shrink(),
  );

  Widget _summary(List<SearchHit> hits) => Padding(
    padding: const EdgeInsets.fromLTRB(18, 4, 18, 4),
    child: Row(
      children: [
        Expanded(
          child: Text(
            '${hits.length} hasil · cari lokal',
            key: const Key('searchCount'),
            style: const TextStyle(fontSize: 11.5, fontWeight: FontWeight.w700, color: KC.muted),
          ),
        ),
      ],
    ),
  );

  Widget _results(List<SearchHit> hits) {
    if (_loading) return const Expanded(child: Center(child: CircularProgressIndicator()));
    if (hits.isEmpty) {
      return const Expanded(
        child: Center(
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              Icon(Icons.search_off, size: 42, color: KC.faint),
              SizedBox(height: 10),
              Text('Tidak ada yang cocok',
                  key: Key('searchEmpty'),
                  style: TextStyle(fontSize: 15, fontWeight: FontWeight.w700, color: KC.text)),
              SizedBox(height: 4),
              Text('Coba kata lain atau ketuk "Semua".', style: TextStyle(fontSize: 12.5, color: KC.muted)),
            ],
          ),
        ),
      );
    }
    var n = 0;
    final rows = <Widget>[];
    for (final g in searchGroupOrder) {
      final grp = [for (final h in hits) if (h.kind == g) h];
      if (grp.isEmpty) continue;
      rows.add(_groupHeader(searchGroupLabels[g]!, grp.length));
      for (final h in grp) {
        n++;
        rows.add(_hitRow(h, n));
      }
    }
    return Expanded(
      child: ListView(
        key: const Key('searchList'),
        padding: const EdgeInsets.only(bottom: 26),
        children: rows,
      ),
    );
  }

  Widget _groupHeader(String label, int n) => Padding(
    padding: const EdgeInsets.fromLTRB(18, 12, 18, 2),
    child: Row(
      children: [
        Text(label,
            style: const TextStyle(fontSize: 11, fontWeight: FontWeight.w800, letterSpacing: .6,
                color: KC.muted)),
        const SizedBox(width: 5),
        Text('· $n',
            style: const TextStyle(fontSize: 11, fontWeight: FontWeight.w700, color: KC.muted)),
      ],
    ),
  );

  Widget _hitRow(SearchHit h, int n) {
    final task = h.task;
    final item = h.homeItem;
    final onTap = task != null && widget.onOpenTask != null
        ? () => widget.onOpenTask!(task)
        : item != null && widget.onOpenItem != null
        ? () => widget.onOpenItem!(item)
        : null;
    return InkWell(
      key: Key('searchResult_$n'),
      onTap: onTap,
      child: Container(
        padding: EdgeInsets.fromLTRB(16, 11, onTap == null ? 16 : 12, 11),
        decoration: const BoxDecoration(border: Border(bottom: BorderSide(color: KC.border2))),
        child: Row(
          children: [
            Container(
              width: 38,
              height: 38,
              decoration: BoxDecoration(color: KC.greenSoft, borderRadius: BorderRadius.circular(11)),
              child: Icon(h.icon, size: 19, color: KC.green),
            ),
            const SizedBox(width: 12),
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(h.title,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: const TextStyle(fontSize: 14, fontWeight: FontWeight.w700, color: KC.text)),
                  if (h.sub.isNotEmpty)
                    Text(h.sub,
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: const TextStyle(fontSize: 12, color: KC.muted)),
                ],
              ),
            ),
            if (onTap != null) const Icon(Icons.chevron_right, size: 18, color: KC.muted),
          ],
        ),
      ),
    );
  }
}
