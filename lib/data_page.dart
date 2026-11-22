import 'dart:convert';

import 'package:flutter/material.dart';

import 'bundle_store.dart';
import 'dop.dart' show DopAction, DopStore, DopTask, dopKindLabel;
import 'gap.dart' show GapDraft, decodeGapDrafts;
import 'main.dart' show AcquisitionDraft, DraftStore;
import 'offline_map.dart';
import 'server.dart' show NocoApi, SessionUser;
import 'session.dart' show BootstrapData;
import 'subreview.dart';
import 'theme.dart';

/// Layar "Data & unduh" (doc 189 §3): satu tempat untuk melihat apa yang SUDAH
/// tersimpan di HP (checklist) dan mengirim yang masih menunggu.
///
/// Tidak menambah request baru — semua angka dibaca dari data yang sudah ada di
/// HP (BootstrapData + store lokal yang sama dengan beranda).

/// Perkiraan ukuran satu ubin peta di HP dalam MB (doc 189 §3 blok 4). Angka
/// kasar; hanya untuk memberi gambaran besar/kecil, bukan ukuran pasti.
const _mbPerTile = 0.012;

const _bulan3 = ['Jan', 'Feb', 'Mar', 'Apr', 'Mei', 'Jun', 'Jul', 'Agu', 'Sep', 'Okt', 'Nov', 'Des'];
String _two(int v) => v.toString().padLeft(2, '0');

/// Format tanggal ringkas — sama dengan `timeLabel` di home_page.dart supaya
/// "Terakhir diperbarui" seragam dengan beranda.
String _timeLabel(DateTime? t, DateTime now) {
  if (t == null) return 'Waktu tidak tercatat';
  final d = DateTime(t.year, t.month, t.day), n = DateTime(now.year, now.month, now.day);
  final hm = '${_two(t.hour)}.${_two(t.minute)}';
  if (d == n) return 'Hari ini $hm';
  if (d == n.subtract(const Duration(days: 1))) return 'Kemarin $hm';
  return '${t.day} ${_bulan3[t.month - 1]}${t.year == now.year ? '' : ' ${t.year}'}';
}

class DataPage extends StatefulWidget {
  const DataPage({
    super.key,
    required this.owner,
    required this.store,
    this.user,
    this.data,
    this.api,
    this.onSync,
    this.onFlush,
    this.syncing = false,
    this.now,
  });

  final String owner;
  final DraftStore store;
  final SessionUser? user;
  final BootstrapData? data;
  final NocoApi? api;

  /// "Perbarui sekarang" (blok 1). Null = tombol dimatikan.
  final VoidCallback? onSync;

  /// "Kirim sekarang" untuk antrean tugas/draft (blok 3). Null = tombol dimatikan.
  final VoidCallback? onFlush;

  final bool syncing;
  final DateTime? now;

  @override
  State<DataPage> createState() => _DataPageState();
}

class _DataPageState extends State<DataPage> {
  List<AcquisitionDraft> _acq = [];
  List<GapDraft> _gap = [];
  List<DopTask> _tasks = [];
  List<DopAction> _queue = [];
  List<KebunBundle> _bundles = [];
  List<SavedMapArea> _areas = [];
  /// Ubin peta yang tersimpan sebelum catatan per wilayah ada (blok peta).
  int _savedTiles = 0;
  bool _loading = true;

  @override
  void initState() {
    super.initState();
    _load();
  }

  @override
  void didUpdateWidget(covariant DataPage old) {
    super.didUpdateWidget(old);
    if (old.owner != widget.owner ||
        old.store != widget.store ||
        old.data?.fetchedAt != widget.data?.fetchedAt) {
      _load();
    }
  }

  DateTime _now() => widget.now ?? DateTime.now();

  /// Baca semua yang sudah tersimpan di HP (pola sama dengan _load() beranda).
  Future<void> _load() async {
    if (mounted) setState(() => _loading = true);
    try {
      final raw = await widget.store.read(widget.owner);
      final graw = await widget.store.read('gap:${widget.owner}');
      final u = widget.user;
      final tasks = u == null ? <DopTask>[] : (await DopStore(widget.store, u.id).readTasks()).$1;
      final queue = u == null ? <DopAction>[] : await DopStore(widget.store, u.id).readQueue();
      // Bundel dibaca terpisah: gagal baca bundel tidak boleh menggagalkan yang lain.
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
      final areas = u == null ? <SavedMapArea>[] : await readSavedMapAreas(widget.store, u.id);
      final savedTiles = u == null ? 0 : await readSavedTileCount(widget.store, u.id);
      if (!mounted) return;
      setState(() {
        _acq = acq;
        _gap = decodeGapDrafts(graw);
        _tasks = tasks;
        _queue = queue;
        _bundles = bundles;
        _areas = areas;
        _savedTiles = savedTiles;
      });
    } catch (_) {
      // Data rusak: biarkan tampilan apa adanya (checklist tetap terbuka).
    } finally {
      if (mounted) setState(() => _loading = false);
    }
  }

  /// Aksi/tulisan yang menunggu kirim: antrean aksi + draft + bundel lokal.
  int get _menunggu =>
      _queue.length + _acq.length + _gap.length + _bundles.where((b) => b.status == BundleStatus.lokal).length;

  /// Item antrean + kind kirimannya (untuk keterangan "perlu ditinjau / langsung").
  List<(String kind, String label)> get _antrean => [
        for (final a in _queue) (a.kind, '${dopKindLabel(a.kind)} · ${a.taskCode}'),
        for (final d in _acq)
          ('ACQUISITION', 'Akuisisi · ${d.petani.trim().isEmpty ? 'petani belum dipilih' : d.petani.trim()}'),
        for (final d in _gap) ('GAP', 'Assessment GAP · ${d.kebunLabel}'),
        for (final b in _bundles.where((b) => b.status == BundleStatus.lokal))
          ('BUNDLE', 'Bundel · ${b.petaniNama.isEmpty ? 'petani belum diisi' : b.petaniNama}'),
      ];

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      appBar: AppBar(
        title: const Text('Data & unduh'),
        leading: IconButton(
          key: const Key('dataBack'),
          icon: const Icon(Icons.arrow_back),
          tooltip: 'Kembali',
          onPressed: () => Navigator.maybePop(context),
        ),
      ),
      body: Column(
        children: [
          ApiNetBanner(api: widget.api),
          Expanded(
            child: _loading
                ? const Center(child: CircularProgressIndicator())
                : ListView(
                    key: const Key('dataList'),
                    padding: const EdgeInsets.only(bottom: 26),
                    children: [
                      const SizedBox(height: 6),
                      _ringkasan(),
                      _secTitle('DATA POKOK'),
                      _card(_dataPokok()),
                      _secTitle('TUGAS & KIRIMAN'),
                      _card(_tugasKiriman()),
                      _secTitle('PETA OFFLINE'),
                      _peta(),
                    ],
                  ),
          ),
        ],
      ),
    );
  }

  // ------------------------------------------------------------- blok 1

  Widget _ringkasan() {
    final b = widget.data;
    final updated = b == null ? 'Belum pernah' : _fmtIso(b.fetchedAt);
    return _card([
      Padding(
        padding: const EdgeInsets.fromLTRB(16, 14, 16, 4),
        child: Row(
          children: [
            const Icon(Icons.sync, size: 20, color: KC.text2),
            const SizedBox(width: 12),
            Expanded(
              child: Text(
                'Terakhir diperbarui: $updated',
                key: const Key('dataUpdated'),
                style: const TextStyle(fontSize: 14, color: KC.text),
              ),
            ),
          ],
        ),
      ),
      Padding(
        padding: const EdgeInsets.fromLTRB(12, 8, 12, 12),
        child: SizedBox(
          width: double.infinity,
          child: OutlinedButton.icon(
            key: const Key('dataRefresh'),
            onPressed: widget.syncing ? null : widget.onSync,
            icon: const Icon(Icons.refresh, size: 18),
            label: Text(widget.syncing ? 'Memperbarui...' : 'Perbarui sekarang'),
          ),
        ),
      ),
    ]);
  }

  String _fmtIso(String iso) {
    final t = DateTime.tryParse(iso);
    return t == null ? '-' : _timeLabel(t.toLocal(), _now());
  }

  // ------------------------------------------------------------- blok 2

  List<Widget> _dataPokok() {
    final b = widget.data;
    return [
      _row(Icons.people_outline, 'Petani', _saved(b?.petani.length ?? 0), const Key('dataRow_petani')),
      _row(Icons.pentagon_outlined, 'Kebun & batas', _saved(b?.kebun.length ?? 0), const Key('dataRow_kebun')),
      _row(Icons.holiday_village_outlined, 'Kampung', _saved(b?.kampung.length ?? 0), const Key('dataRow_kampung')),
      _row(Icons.event_available_outlined, 'Agenda tugas', _saved(_tasks.length), const Key('dataRow_agenda')),
      _row(Icons.assignment_outlined, 'Pengajuan', _saved(_acq.length), const Key('dataRow_pengajuan')),
      _row(Icons.checklist_outlined, 'GAP', _saved(_gap.length), const Key('dataRow_gap')),
    ];
  }

  /// "N tersimpan" bila ada, "belum ada" bila kosong (doc 189 §3).
  String _saved(int n) => n > 0 ? '$n tersimpan' : 'belum ada';

  // ------------------------------------------------------------- blok 3

  /// Keterangan singkat sebelum kirim (doc 194): menyebut mana yang langsung masuk
  /// dan mana yang ditinjau tim (SUP-AL) dulu. Satu baris per item antrean.
  Widget _hintRow(int i, String kind, String label) {
    final hint = kirimHint(kind);
    if (hint.isEmpty) return const SizedBox.shrink();
    return Padding(
      key: Key('dataHint_$i'),
      padding: const EdgeInsets.fromLTRB(16, 8, 16, 0),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text(label, style: const TextStyle(fontSize: 13, color: KC.text)),
          const SizedBox(height: 1),
          Text(hint, style: const TextStyle(fontSize: 11.5, color: KC.muted)),
        ],
      ),
    );
  }

  List<Widget> _tugasKiriman() => [
        _row(Icons.task_outlined, 'Tugas di HP', '${_tasks.length}'),
        _row(Icons.cloud_upload_outlined, 'Menunggu kirim', '$_menunggu', const Key('dataQueue')),
        Padding(
          padding: const EdgeInsets.fromLTRB(12, 8, 12, 12),
          child: SizedBox(
            width: double.infinity,
            child: FilledButton.icon(
              key: const Key('dataQueueSend'),
              onPressed: widget.onFlush,
              icon: const Icon(Icons.send, size: 18),
              label: const Text('Kirim sekarang'),
            ),
          ),
        ),
        // Keterangan singkat per item antrean (doc 194). Ditaruh setelah tombol supaya
        // tombol "Kirim sekarang" tetap terjangkau tanpa menggeser tata letak lama.
        for (final (i, e) in _antrean.indexed) _hintRow(i, e.$1, e.$2),
      ];

  // ------------------------------------------------------------- blok 4

  Widget _peta() {
    if (_areas.isEmpty) {
      // Peta lama (disimpan sebelum catatan per wilayah ada) tetap dihitung supaya blok ini
      // tidak salah bilang "belum ada". Rincian per wilayah menyusul saat alur simpan peta
      // mencatat wilayahnya.
      if (_savedTiles > 0) {
        return _card([
          _row(
            Icons.map_outlined,
            'Peta tersimpan',
            '$_savedTiles ubin · perkiraan ${(_savedTiles * _mbPerTile).toStringAsFixed(1)} MB',
            const Key('dataMapTiles'),
          ),
        ]);
      }
      return _card([
        const Padding(
          padding: EdgeInsets.all(16),
          child: Text('Belum ada peta tersimpan', key: Key('dataMapEmpty'), style: TextStyle(fontSize: 13.5, color: KC.muted)),
        ),
      ]);
    }
    return _card([for (var i = 0; i < _areas.length; i++) _areaRow(i, _areas[i])]);
  }

  Widget _areaRow(int i, SavedMapArea a) {
    // perkiraan — 0.012 MB/ubin hanya gambaran kasar ukuran peta wilayah ini.
    final mb = a.tiles * _mbPerTile;
    return Container(
      key: Key('dataMapArea_$i'),
      padding: const EdgeInsets.fromLTRB(16, 10, 6, 10),
      decoration: const BoxDecoration(border: Border(bottom: BorderSide(color: KC.border2))),
      child: Row(
        children: [
          const Icon(Icons.map_outlined, size: 20, color: KC.text2),
          const SizedBox(width: 12),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(a.name, style: const TextStyle(fontSize: 14, color: KC.text)),
                Text(
                  '${a.tiles} ubin · perkiraan ${mb.toStringAsFixed(1)} MB',
                  key: Key('dataMapSize_$i'),
                  style: const TextStyle(fontSize: 12, color: KC.muted),
                ),
              ],
            ),
          ),
          IconButton(
            key: Key('dataMapDelete_$i'),
            tooltip: 'Hapus wilayah',
            icon: const Icon(Icons.delete_outline),
            color: KC.error,
            onPressed: () => _confirmDelete(a),
          ),
        ],
      ),
    );
  }

  /// Hapus wilayah WAJIB lewat konfirmasi; baru setelah itu API hapus di
  /// offline_map.dart dipanggil.
  Future<void> _confirmDelete(SavedMapArea a) async {
    final ok = await showDialog<bool>(
      context: context,
      builder: (c) => AlertDialog(
        title: const Text('Hapus peta wilayah ini?'),
        content: Text('Peta offline "${a.name}" (${a.tiles} ubin) akan dihapus dari HP.'),
        actions: [
          TextButton(
            key: const Key('dataMapDeleteCancel'),
            onPressed: () => Navigator.pop(c, false),
            child: const Text('Batal'),
          ),
          FilledButton(
            key: const Key('dataMapDeleteConfirm'),
            onPressed: () => Navigator.pop(c, true),
            child: const Text('Hapus'),
          ),
        ],
      ),
    );
    final u = widget.user;
    if (ok != true || u == null) return;
    await deleteSavedMapArea(widget.store, u.id, a.id);
    if (mounted) await _load();
  }

  // ------------------------------------------------------------- helper visual

  Widget _secTitle(String t) => Padding(
        padding: const EdgeInsets.fromLTRB(18, 16, 18, 6),
        child: Text(
          t,
          style: const TextStyle(fontSize: 12, fontWeight: FontWeight.w700, color: KC.muted, letterSpacing: .6),
        ),
      );

  Widget _card(List<Widget> kids) => Container(
        margin: const EdgeInsets.symmetric(horizontal: 14),
        decoration: BoxDecoration(
          color: Colors.white,
          borderRadius: BorderRadius.circular(16),
          border: Border.all(color: KC.border2),
        ),
        clipBehavior: Clip.antiAlias,
        child: Column(children: kids),
      );

  Widget _row(IconData ic, String label, String value, [Key? valueKey]) => Container(
        padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 13),
        decoration: const BoxDecoration(border: Border(bottom: BorderSide(color: KC.border2))),
        child: Row(
          children: [
            Icon(ic, size: 20, color: KC.text2),
            const SizedBox(width: 12),
            Expanded(child: Text(label, style: const TextStyle(fontSize: 14, color: KC.text))),
            const SizedBox(width: 12),
            Text(
              value,
              key: valueKey,
              textAlign: TextAlign.right,
              style: const TextStyle(fontSize: 13.5, fontWeight: FontWeight.w600, color: KC.text2),
            ),
          ],
        ),
      );
}
