import 'dart:convert';

import 'package:flutter/material.dart';

import 'bundle_store.dart';
import 'dop.dart' show DopAction, DopStore, DopTask, dopKindLabel;
import 'gap.dart' show GapDraft, decodeGapDrafts;
import 'kebun_geo.dart' show readKebunGeo;
import 'main.dart' show AcquisitionDraft, DraftStore;
import 'offline_map.dart';
import 'tile_cache.dart' show TileXYZ;
import 'server.dart' show NocoApi, SessionUser;
import 'session.dart' show BootstrapData;
import 'subreview.dart';
import 'theme.dart';

/// Layar "Data & unduh" (doc 189 §3): satu tempat untuk melihat apa yang SUDAH
/// tersimpan di HP (checklist) dan mengirim yang masih menunggu.
///
/// Tidak menambah request baru — semua angka dibaca dari data yang sudah ada di
/// HP (BootstrapData + store lokal yang sama dengan beranda).

/// 99840 -> "99.840" (pemisah ribuan gaya Indonesia untuk jumlah tile).
String _ribu(int n) {
  final s = '$n';
  final b = StringBuffer();
  for (var i = 0; i < s.length; i++) {
    if (i > 0 && (s.length - i) % 3 == 0) b.write('.');
    b.write(s[i]);
  }
  return b.toString();
}

/// Perkiraan ukuran satu tile peta di HP dalam MB (doc 189 §3 blok 4). Angka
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
    this.offlineMap,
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

  /// Pengelola unduhan peta (dimiliki app_shell). Null = blok unduh dimatikan.
  final OfflineMapController? offlineMap;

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
  /// Pilihan unduhan peta (blok 4, doc 189): paket "semua area" + satu baris per kampung.
  List<_Paket> _paket = [];
  final Set<String> _pilih = {};
  final TextEditingController _cariCtl = TextEditingController();
  String _cari = '';
  /// Daftar kampung: tersembunyi dulu (halaman tetap pendek), lalu dibuka bertahap.
  bool _semuaKampung = false;
  int _batas = 8;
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
      final paket = await _hitungPaket(u);
      if (!mounted) return;
      setState(() {
        _acq = acq;
        _gap = decodeGapDrafts(graw);
        _tasks = tasks;
        _queue = queue;
        _bundles = bundles;
        _areas = areas;
        _savedTiles = savedTiles;
        _paket = paket;
        // Pilihan awal: kampung pengguna sendiri (sekali saja, tidak menimpa pilihan manual).
        if (_pilih.isEmpty && paket.isNotEmpty) {
          final kp = u?.kampungId ?? '';
          _pilih.add(paket.any((p) => p.id == kp) ? kp : paket.first.id);
        }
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
      bottomNavigationBar: (_loading || _paket.isEmpty || widget.offlineMap == null)
          ? null
          : Material(
              color: KC.bg,
              child: SafeArea(top: false, child: _petaFooter(widget.offlineMap!)),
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

  /// Blok 4 = pengelola unduhan peta (doc 189 §3 blok 4 + permintaan owner
  /// 2026-11-23: user bebas memilih paketnya, ukuran terlihat sebelum mulai).
  /// Isinya: wilayah yang sudah tersimpan + daftar paket unduhan + ringkasan ukuran.
  Widget _peta() {
    final ctl = widget.offlineMap;
    final kids = <Widget>[
      _petaTersimpan(),
      const Divider(height: 1, color: KC.border2),
      _petaHead(),
    ];
    if (ctl == null) {
      kids.add(const Padding(
        padding: EdgeInsets.fromLTRB(16, 4, 16, 14),
        child: Text('Unduh peta belum siap di sesi ini.', key: Key('dataPetaOff'),
            style: TextStyle(fontSize: 12.5, color: KC.muted)),
      ));
    } else if (_paket.isEmpty) {
      kids.add(const Padding(
        padding: EdgeInsets.fromLTRB(16, 4, 16, 14),
        child: Text('Belum ada titik petani/kebun yang bisa diunduh.', key: Key('dataPaketEmpty'),
            style: TextStyle(fontSize: 12.5, color: KC.muted)),
      ));
    } else {
      kids.add(_petaSemua(_paket.first));
      if (_paket.length > 1) {
        final total = _paket.length - 1;
        final cocok = [
          for (var i = 1; i < _paket.length; i++)
            if (_cocokCari(_paket[i])) _paket[i]
        ];
        // Tersembunyi: 8 baris dulu. Terbuka: 8 + 12 per klik (atau semua saat mencari).
        final tampil = _semuaKampung
            ? (_cari.isEmpty ? cocok.take(_batas).toList() : cocok)
            : cocok.take(8).toList();
        final sisa = cocok.length - tampil.length;
        kids.add(const Divider(height: 1, color: KC.border2));
        kids.add(_petaLabelKampung(cocok.length, total));
        if (_semuaKampung && total > 6) kids.add(_petaCari());
        kids.add(_petaPilih());
        if (cocok.isEmpty) {
          kids.add(const Padding(
            padding: EdgeInsets.fromLTRB(16, 6, 16, 10),
            child: Text('Tidak ada kampung yang cocok.', key: Key('dataPaketKosong'),
                style: TextStyle(fontSize: 12.5, color: KC.muted)),
          ));
        } else {
          for (final p in tampil) {
            kids.add(_paketRow(_paket.indexOf(p), p));
          }
        }
        if (sisa > 0) {
          kids.add(Padding(
            padding: const EdgeInsets.fromLTRB(8, 0, 8, 4),
            child: TextButton(
              key: Key(_semuaKampung ? 'dataPaketLagi' : 'dataPaketSemua'),
              onPressed: () => setState(() {
                if (!_semuaKampung) {
                  _semuaKampung = true;
                  _batas = 16;
                } else {
                  _batas += 12;
                }
              }),
              child: Text(_semuaKampung
                  ? 'Tampilkan ${sisa > 12 ? 12 : sisa} lagi (sisa $sisa)'
                  : 'Lihat semua $total kampung'),
            ),
          ));
        }
        if (_semuaKampung && total > 8) {
          kids.add(Padding(
            padding: const EdgeInsets.fromLTRB(8, 0, 8, 4),
            child: TextButton(
              key: const Key('dataPaketTutup'),
              onPressed: () => setState(() => _semuaKampung = false),
              child: const Text('Sembunyikan daftar'),
            ),
          ));
        }
      }
    }
    return _card(kids);
  }

  /// Wilayah yang sudah tersimpan di HP (perilaku lama dipertahankan, termasuk peta yang
  /// disimpan sebelum catatan per wilayah ada).
  @override
  void dispose() {
    _cariCtl.dispose();
    super.dispose();
  }

  Widget _petaTersimpan() {
    if (_areas.isEmpty) {
      if (_savedTiles > 0) {
        return _row(Icons.map_outlined, 'Peta tersimpan',
            '${_ribu(_savedTiles)} tile · ${fmtTileSize(_savedTiles)}', const Key('dataMapTiles'));
      }
      return const Padding(
        padding: EdgeInsets.all(16),
        child: Text('Belum ada peta tersimpan', key: Key('dataMapEmpty'),
            style: TextStyle(fontSize: 13.5, color: KC.muted)),
      );
    }
    final total = _areas.fold<int>(0, (a, b) => a + b.tiles);
    return Column(children: [
      _row(Icons.map_outlined, 'Peta tersimpan di HP',
          '${_areas.length} wilayah · ${fmtTileSize(total)}', const Key('dataMapSummary')),
      for (var i = 0; i < _areas.length; i++) _areaRow(i, _areas[i]),
    ]);
  }

  Widget _petaHead() => const Padding(
        padding: EdgeInsets.fromLTRB(16, 12, 16, 2),
        child: Row(children: [
          Icon(Icons.download_for_offline_outlined, size: 20, color: KC.text2),
          SizedBox(width: 12),
          Expanded(
            child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
              Text('Unduh peta offline',
                  style: TextStyle(fontSize: 14, fontWeight: FontWeight.w700, color: KC.text)),
              SizedBox(height: 1),
              Text('Pilih yang mau disimpan di HP — peta tetap tampil tanpa sinyal.',
                  style: TextStyle(fontSize: 11.5, color: KC.muted)),
            ]),
          ),
        ]),
      );

  /// Paket "semua area tercover" disorot terpisah supaya jelas ini pilihan paling besar.
  Widget _petaSemua(_Paket p) {
    final on = _pilih.contains(p.id);
    final besar = p.tile > 2000; // ± >25 MB: sarankan unduh lewat Wi-Fi
    void ubah(bool v) => setState(() => v ? _pilih.add(p.id) : _pilih.remove(p.id));
    return Container(
      margin: const EdgeInsets.fromLTRB(12, 8, 12, 6),
      decoration: BoxDecoration(
        color: KC.greenSoft,
        borderRadius: BorderRadius.circular(12),
        border: Border.all(color: on ? KC.green : KC.border2, width: on ? 1.4 : 1),
      ),
      child: InkWell(
        key: const Key('dataMapPaket_0'),
        borderRadius: BorderRadius.circular(12),
        onTap: () => ubah(!on),
        child: Row(children: [
          Checkbox(key: const Key('dataMapPick_0'), value: on, onChanged: (v) => ubah(v == true)),
          Expanded(
            child: Padding(
              padding: const EdgeInsets.symmetric(vertical: 8),
              child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                const Text('Semua area tercover',
                    style: TextStyle(fontSize: 13.5, fontWeight: FontWeight.w700, color: KC.greenDark)),
                Text(p.ringkas, key: const Key('dataMapPaketSize_0'), maxLines: 2,
                    style: const TextStyle(fontSize: 11.5, color: KC.text2)),
                if (besar)
                  const Text('paling besar — sebaiknya lewat Wi-Fi',
                      style: TextStyle(fontSize: 11, color: KC.warn)),
              ]),
            ),
          ),
          if (p.tile > 0)
            IconButton(
              key: const Key('dataMapGo_0'),
              tooltip: 'Unduh semua area',
              icon: const Icon(Icons.download_outlined, size: 20),
              color: KC.green,
              onPressed: () => _unduh([p]),
            )
          else
            const Padding(padding: EdgeInsets.only(right: 16),
                child: Icon(Icons.check_circle, size: 18, color: KC.green)),
        ]),
      ),
    );
  }

  Widget _petaLabelKampung(int n, int total) => Padding(
        padding: const EdgeInsets.fromLTRB(16, 10, 16, 2),
        child: Text('PER KAMPUNG · $n${n == total ? '' : ' dari $total'}',
            style: const TextStyle(fontSize: 11, fontWeight: FontWeight.w700, color: KC.muted)),
      );

  Widget _petaCari() => Padding(
        padding: const EdgeInsets.fromLTRB(12, 2, 12, 2),
        child: TextField(
          key: const Key('dataPaketCari'),
          controller: _cariCtl,
          style: const TextStyle(fontSize: 13.5),
          decoration: const InputDecoration(
            isDense: true,
            hintText: 'Cari kampung…',
            prefixIcon: Icon(Icons.search, size: 18),
            contentPadding: EdgeInsets.symmetric(vertical: 8, horizontal: 8),
          ),
          onChanged: (v) => setState(() => _cari = v.trim().toLowerCase()),
        ),
      );

  bool _cocokCari(_Paket p) => _cari.isEmpty || p.nama.toLowerCase().contains(_cari);

  Widget _paketRow(int i, _Paket p) {
    final on = _pilih.contains(p.id);
    void ubah(bool v) => setState(() => v ? _pilih.add(p.id) : _pilih.remove(p.id));
    return InkWell(
      key: Key('dataMapPaket_$i'),
      onTap: () => ubah(!on),
      child: Padding(
        padding: const EdgeInsets.fromLTRB(4, 0, 4, 0),
        child: Row(children: [
          Checkbox(key: Key('dataMapPick_$i'), value: on, onChanged: (v) => ubah(v == true)),
          Expanded(
            child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
              Text(p.nama, maxLines: 1, overflow: TextOverflow.ellipsis,
                  style: const TextStyle(fontSize: 13.5, color: KC.text)),
              Text(p.ringkas, key: Key('dataMapPaketSize_$i'), maxLines: 1, overflow: TextOverflow.ellipsis,
                  style: TextStyle(fontSize: 11.5, fontWeight: FontWeight.w600,
                      color: p.tile == 0 ? KC.green : KC.muted)),
            ]),
          ),
          if (p.tile > 0)
            IconButton(
              key: Key('dataMapGo_$i'),
              tooltip: 'Unduh wilayah ini',
              icon: const Icon(Icons.download_outlined, size: 20),
              color: KC.green,
              onPressed: widget.offlineMap == null ? null : () => _unduh([p]),
            )
          else
            const Padding(padding: EdgeInsets.only(right: 16),
                child: Icon(Icons.check_circle, size: 18, color: KC.green)),
        ]),
      ),
    );
  }

  Widget _petaPilih() => Padding(
        padding: const EdgeInsets.fromLTRB(8, 0, 8, 0),
        child: Wrap(children: [
          TextButton(
            key: const Key('dataSelAll'),
            onPressed: () => setState(() => _pilih.addAll([for (final p in _paket) p.id])),
            child: const Text('Pilih semua'),
          ),
          TextButton(
            key: const Key('dataSelNone'),
            onPressed: () => setState(_pilih.clear),
            child: const Text('Kosongkan'),
          ),
        ]),
      );

  /// Ringkasan pilihan + tombol unduh (ukuran terlihat sebelum mulai) + status unduhan.
  Widget _petaFooter(OfflineMapController ctl) => ListenableBuilder(
        listenable: ctl,
        builder: (_, _) {
          final sel = [for (final p in _paket) if (_pilih.contains(p.id)) p];
          final jml = sel.fold<int>(0, (a, p) => a + p.tile);
          return Column(mainAxisSize: MainAxisSize.min, children: [
            Padding(
              padding: const EdgeInsets.fromLTRB(16, 6, 16, 2),
              child: Row(children: [
                const Icon(Icons.sd_storage_outlined, size: 18, color: KC.text2),
                const SizedBox(width: 8),
                Expanded(
                  child: Text(
                    sel.isEmpty
                        ? 'Belum ada yang dipilih'
                        : 'Terpilih ${sel.length} paket · ${_ribu(jml)} tile · ${fmtTileSize(jml)}',
                    key: const Key('dataSelInfo'),
                    style: const TextStyle(fontSize: 12.5, color: KC.text),
                  ),
                ),
              ]),
            ),
            if (ctl.running)
              Padding(
                padding: const EdgeInsets.fromLTRB(16, 8, 8, 0),
                child: Row(children: [
                  const Expanded(
                    child: Text('Mengunduh peta...',
                        key: Key('dataUnduhProg'), style: TextStyle(fontSize: 12.5, color: KC.text)),
                  ),
                  Text('${ctl.done}/${ctl.total}', style: const TextStyle(fontSize: 12.5, color: KC.muted)),
                  TextButton(
                    key: const Key('dataUnduhStop'),
                    onPressed: ctl.stop,
                    child: const Text('Hentikan'),
                  ),
                ]),
              ),
            Padding(
              padding: const EdgeInsets.fromLTRB(12, 6, 12, 12),
              child: SizedBox(
                width: double.infinity,
                child: FilledButton.icon(
                  key: const Key('dataUnduhPick'),
                  onPressed: sel.isEmpty || ctl.running ? null : () => _unduh(sel),
                  icon: const Icon(Icons.download, size: 18),
                  label: Text(sel.isEmpty ? 'Unduh terpilih' : 'Unduh terpilih (${sel.length})'),
                ),
              ),
            ),
          ]);
        },
      );

  // ------------------------------------------------- blok 4: hitung & jalankan

  /// Daftar paket unduh: "semua area tercover" + satu paket per kampung yang ada datanya.
  /// Semua angka dihitung dari data yang sudah ada di HP (tidak menambah request baru).
  Future<List<_Paket>> _hitungPaket(SessionUser? u) async {
    final b = widget.data;
    if (u == null || b == null) return [];
    try {
      final (kgeo, _) = await readKebunGeo(widget.store, u.id);
      final out = <_Paket>[];
      final all = offlinePlan(b.petani, kebun: kgeo, kampungId: u.kampungId);
      if (all.isNotEmpty) {
        out.add(_Paket(
          id: '*',
          nama: 'Semua area tercover',
          petani: petaniPoints(b.petani).length,
          kebun: kgeo.where((k) => k.bounds != null).length,
          tiles: all,
        ));
      }
      for (final kp in b.kampung) {
        final id = '${kp['id']}';
        final nama = '${kp['nama'] ?? kp['name'] ?? id}';
        final pt = [for (final p in b.petani) if ('${p['kampung_id']}' == id) p];
        final kb = [for (final k in kgeo) if (k.kampungId == id) k];
        if (pt.isEmpty && kb.isEmpty) continue;
        final t = offlinePlan(pt, kebun: kb, kampungId: id);
        if (t.isEmpty) continue;
        out.add(_Paket(
          id: id,
          nama: nama,
          petani: petaniPoints(pt).length,
          kebun: kb.where((k) => k.bounds != null).length,
          tiles: t,
        ));
      }
      return _dgnSisa(out);
    } catch (_) {
      return [];
    }
  }

  /// Hitung ulang sisa (tile yang belum tersimpan) tiap paket.
  Future<List<_Paket>> _dgnSisa(List<_Paket> paket) async {
    final ctl = widget.offlineMap;
    if (ctl == null || paket.isEmpty) return paket;
    final out = <_Paket>[];
    for (final p in paket) {
      out.add(p.dgnUbin((await ctl.missingOf(p.tiles)).length));
    }
    return out;
  }

  Future<void> _unduh(List<_Paket> pk) async {
    final ctl = widget.offlineMap;
    if (ctl == null) return;
    final seen = <String>{};
    final all = <TileXYZ>[];
    for (final p in pk) {
      for (final t in p.tiles) {
        if (seen.add(tileId(t))) all.add(t);
      }
    }
    final sisa = await ctl.missingOf(all);
    if (!mounted) return;
    if (sisa.isEmpty) {
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(content: Text('Peta pilihan sudah tersimpan semua.')),
      );
      return;
    }
    await ctl.run(sisa);
    if (!mounted) return;
    final sisaLagi = await _dgnSisa(_paket);
    if (mounted) setState(() => _paket = sisaLagi);
  }

  Widget _areaRow(int i, SavedMapArea a) {
    // perkiraan — 0.012 MB/tile hanya gambaran kasar ukuran peta wilayah ini.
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
                  '${_ribu(a.tiles)} tile · perkiraan ${mb.toStringAsFixed(1)} MB',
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
        content: Text('Peta offline "${a.name}" (${_ribu(a.tiles)} tile) akan dihapus dari HP.'),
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

/// Satu paket unduhan peta di layar Data & unduh (blok 4, doc 189).
class _Paket {
  _Paket({required this.id, required this.nama, required this.petani, required this.kebun,
      required this.tiles, this.sisa = -1});
  final String id, nama;
  final int petani, kebun;

  /// Semua tile paket ini (rencana `offlinePlan`), belum dikurangi yang sudah tersimpan.
  final List<TileXYZ> tiles;

  /// Ubin yang BELUM tersimpan; -1 = belum dihitung (dianggap seluruhnya belum).
  final int sisa;

  _Paket dgnUbin(int n) =>
      _Paket(id: id, nama: nama, petani: petani, kebun: kebun, tiles: tiles, sisa: n);

  int get tile => sisa < 0 ? tiles.length : sisa;
  String get meta => '$petani titik petani · $kebun kebun';
  String get ukuran => tile == 0 ? 'sudah tersimpan' : '${fmtTileSize(tile)} · ${_ribu(tile)} tile';

  /// Satu baris ringkas untuk daftar: ukuran + jumlah titik (yang tersedia).
  String get ringkas {
    if (tile == 0) return 'sudah tersimpan';
    final b = <String>[ukuran];
    if (petani > 0) b.add('$petani petani');
    if (kebun > 0) b.add('$kebun kebun');
    return b.join(' · ');
  }
}
