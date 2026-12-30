import 'dart:convert';

import 'package:flutter/material.dart';

import 'app_env.dart' show appMeta, cocoInspectionStaging;
import 'app_shell.dart' show BootstrapGapSource;
import 'bundle_send.dart';
import 'acq_mode_page.dart';
import 'bundle_hub.dart';
import 'bundle_store.dart';
import 'data_page.dart';
import 'demo_ui.dart' show DemoPill;
import 'evidence.dart' show AppDirEvidenceStore;
import 'dop.dart' show DopAction, DopStore, DopTask, dopActLabel, dopActionPair, dopFlushQueue, dopFmtDay, dopLevel;
import 'dop_page.dart';
import 'dop_task_sheet.dart' show showDopTaskSheet, dopTaskCommand;
import 'form_kit.dart';
import 'gap.dart';
import 'gap_page.dart';
import 'install_prompt.dart';
import 'inspeksi_ai/kakao_inspection.dart';
import 'inspeksi_ai/field_ui.dart';
import 'package:material_symbols_icons/symbols.dart';
import 'kebun_map_page.dart';
import 'monev.dart' show monevKebunFrom, MonevStore;
import 'monev_page.dart';
import 'offline_map.dart';
import 'main.dart' show AcquisitionDraft, AcquisitionDraftPage, DraftStore;
import 'search_page.dart';
import 'server.dart';
import 'session.dart';
import 'sl.dart' show slCanInput;
import 'sl_page.dart';
import 'subreview.dart';
import 'pengajuan_filter.dart';
import 'theme.dart';

/// Beranda v2 (mockup Stella s2 opsi B+C): dua tombol besar, kotak ringkasan
/// yang sekaligus filter, cari + chip menempel, daftar per hari, detail dengan
/// perjalanan pengajuan, menu bawah Beranda · Akun.

/// Status pengajuan versi pengaju (disederhanakan dari doc 101 §3).
enum SubSt { draft, fail, review, sidx, conflict, approved, rej, ok, blocked }

const _stInfo = <SubSt, (String, PillTone, String)>{
  SubSt.draft: ('Draft', PillTone.neutral, 'Belum diajukan · tersimpan di HP'),
  SubSt.fail: ('Gagal kirim', PillTone.bad, 'Buka lalu kirim ulang saat ada sinyal'),
  SubSt.review: ('Menunggu review', PillTone.info, 'Sudah diterima server'),
  SubSt.sidx: ('Tertahan · SIDX', PillTone.warn, 'Petani belum terdaftar di SIDX'),
  SubSt.conflict: ('Tertahan · cek ulang', PillTone.warn, 'Reviewer sedang mengecek / mengoreksi'),
  SubSt.approved: ('Disetujui', PillTone.info, 'Sedang dimasukkan ke data utama'),
  SubSt.rej: ('Ditolak', PillTone.bad, 'Ditolak reviewer'),
  SubSt.ok: ('Diterima', PillTone.ok, 'Sudah diterapkan ke data utama'),
  SubSt.blocked: ('Sebagian masuk', PillTone.warn,
    'Sebagian data masuk — sisanya perlu dikirim ulang'),
};

/// Kata status pengaju per baris pengajuan (doc 194). **Makna [SubSt] tidak berubah** —
/// hanya kata menunggu/selesai yang menyesuaikan jenis kiriman: yang perlu ditinjau
/// berbunyi "Menunggu ditinjau"/"Diterapkan", yang langsung "Menunggu diproses"/"Diterapkan".
(String, PillTone, String) stInfoFor(SubSt st, String kind) {
  final (label, tone, desc) = _stInfo[st]!;
  return switch (st) {
    SubSt.review => (statusMenungguLabel(kind), tone, desc),
    SubSt.ok => (statusDiterapkanLabel, tone, desc),
    _ => (label, tone, desc),
  };
}

/// Kind kiriman server untuk satu baris pengajuan (baris beranda = jenis yang perlu
/// ditinjau: akuisisi/GAP/bundel). Dipakai memilih kata status ([stInfoFor]).
String subKind(HomeItem i) => switch (i.kind) {
  ItemKind.bundle => 'BUNDLE',
  ItemKind.gap => 'GAP',
  ItemKind.akuisisi => 'ACQUISITION',
};

/// `review_status` server → status pengaju. Nilai tak dikenal = masih diproses.
SubSt subStFromServer(String s) => switch (s) {
  'PENDING_SIDX' => SubSt.sidx,
  'NEEDS_REVIEW_CORRECTION' || 'CONFLICT' || 'PROMOTION_FAILED' => SubSt.conflict,
  'APPROVED' || 'PROMOTING' => SubSt.approved,
  'REJECTED' => SubSt.rej,
  'APPLIED' || 'PROMOTED' => SubSt.ok,
  'REVIEW_BLOCKED' => SubSt.blocked,
  _ => SubSt.review,
};

/// Status bundel di HP → status baris pengajuan.
///
/// Owner 2026-11-18: bundel lokal HARUS tampil sebagai Draft (belum diajukan), bukan "menunggu
/// review" — dulu tidak pernah muncul sama sekali sehingga petugas tidak tahu bundelnya masih
/// tertahan di HP. Menunggu ACC = sudah diterima server; Ditolak = perlu dikoreksi.
SubSt subStFromBundle(BundleStatus s) => switch (s) {
  BundleStatus.lokal => SubSt.draft,
  BundleStatus.menungguAcc => SubSt.review,
  BundleStatus.ditolak => SubSt.rej,
};

/// Jenis baris pengajuan — dasar filter "Jenis" di daftar pengajuan.
///
/// Dipakai supaya petugas bisa memisahkan bundle dari akuisisi/GAP saat daftarnya sudah panjang.
enum ItemKind { akuisisi, gap, bundle }

String _group(SubSt s) => switch (s) {
  SubSt.draft => 'draft',
  SubSt.fail => 'kirim',
  SubSt.rej || SubSt.ok => 'selesai',
  _ => 'proses',
};
bool _needAct(SubSt s) => s == SubSt.draft || s == SubSt.fail || s == SubSt.rej;

/// Urutan daftar pengajuan. Owner 2026-11-18: "bisa ditambahin filter dan sort biar enak
/// navigatenya" — sort dipisah dari filter supaya bisa dipakai bersama filter apa pun.
enum HomeSort { terbaru, terlama, jenis, nama }

const homeSortLabels = <HomeSort, String>{
  HomeSort.terbaru: 'Terbaru',
  HomeSort.terlama: 'Terlama',
  HomeSort.jenis: 'Jenis',
  HomeSort.nama: 'Nama',
};

/// Saring baris pengajuan menurut filter status + filter jenis.
///
/// [kind] `null` = semua jenis. Status memakai [matchFilter] yang sudah ada supaya chip angka di
/// atas daftar dan daftar penuh tidak pernah berbeda pendapat.
List<HomeItem> filterHomeItems(List<HomeItem> all, String flt, {ItemKind? kind}) => [
      for (final i in all)
        if (matchFilter(i, flt) && (kind == null || i.kind == kind)) i,
    ];

/// Urutkan baris pengajuan. Baris tanpa waktu ditaruh paling belakang pada urutan waktu supaya
/// draft yang belum punya tanggal tidak menutupi yang sudah jelas tanggalnya.
List<HomeItem> sortHomeItems(List<HomeItem> list, HomeSort sort) => [...list]..sort((a, b) {
      switch (sort) {
        case HomeSort.jenis:
          final c = a.kind.index.compareTo(b.kind.index);
          return c != 0 ? c : _byTimeDesc(a, b);
        case HomeSort.nama:
          final c = a.title.toLowerCase().compareTo(b.title.toLowerCase());
          return c != 0 ? c : _byTimeDesc(a, b);
        case HomeSort.terbaru:
          return _byTimeDesc(a, b);
        case HomeSort.terlama:
          return -_byTimeDesc(a, b);
      }
    });

int _byTimeDesc(HomeItem a, HomeItem b) {
  final x = a.time, y = b.time;
  if (x == null && y == null) return 0;
  if (x == null) return 1;
  if (y == null) return -1;
  return y.compareTo(x);
}

class HomeItem {
  const HomeItem({
    required this.gap,
    required this.id,
    required this.title,
    required this.sub,
    required this.st,
    this.time,
    this.prog = 0,
    this.of = 0,
    this.draftIndex,
    this.note = '',
    this.bundleId,
  });
  final bool gap;
  final String id;
  final String title;
  final String sub;
  final SubSt st;
  final DateTime? time;
  final int prog;
  final int of;
  final int? draftIndex;
  final String note;

  /// `localId` bundel bila baris ini berasal dari bundel (owner 2026-11-18). Kosong = draft biasa.
  /// Dipakai untuk membuka hub kunjungan, bukan editor akuisisi/GAP.
  final String? bundleId;

  /// Jenis baris — dipakai filter "Jenis" di daftar pengajuan.
  ItemKind get kind => bundleId != null ? ItemKind.bundle : (gap ? ItemKind.gap : ItemKind.akuisisi);

  String get code => bundleId != null
      ? 'BDL-${id.length >= 6 ? id.substring(0, 6).toUpperCase() : id}'
      : '${gap ? 'GAP' : 'AKS'}-${id.length >= 6 ? id.substring(0, 6).toUpperCase() : id}';
}

const _bulan3 = ['Jan', 'Feb', 'Mar', 'Apr', 'Mei', 'Jun', 'Jul', 'Agu', 'Sep', 'Okt', 'Nov', 'Des'];
String _two(int v) => v.toString().padLeft(2, '0');

String timeLabel(DateTime? t, DateTime now) {
  if (t == null) return 'Waktu tidak tercatat';
  // Semua waktu tersimpan sebagai UTC (ISO). Kartu pengajuan dulu menampilkan jam UTC apa adanya,
  // jadi 08:44 WITA terbaca 00:44 (laporan owner 2026-11-23). Header status & halaman Akun sudah
  // benar karena memakai `.toLocal()`; helper ini yang belum.
  final l = t.toLocal(), ln = now.toLocal();
  final d = DateTime(l.year, l.month, l.day), n = DateTime(ln.year, ln.month, ln.day);
  final hm = '${_two(l.hour)}.${_two(l.minute)}';
  if (d == n) return 'Hari ini $hm';
  if (d == n.subtract(const Duration(days: 1))) return 'Kemarin $hm';
  return '${l.day} ${_bulan3[l.month - 1]}${l.year == ln.year ? '' : ' ${l.year}'}';
}

String dayGroup(DateTime? t, DateTime now) {
  final l = timeLabel(t, now);
  return l.startsWith('Hari ini')
      ? 'HARI INI'
      : l.startsWith('Kemarin')
      ? 'KEMARIN'
      : 'SEBELUMNYA';
}

SubSt _stOf(SubmitService? s, String id) {
  final e = id.isEmpty ? null : s?.status(id);
  if (e == null) return SubSt.draft;
  if (!e.sent) return SubSt.fail;
  return subStFromServer(s!.reviewOf(id));
}

/// Gabungan draft akuisisi + GAP di HP dengan status kirim/review.
///
/// Owner 2026-11-18: bundel yang SUDAH diajukan juga harus muncul di PENGAJUAN. Sebelumnya bundel
/// hanya punya kartu sendiri ("BUNDLE KEBUN BARU") dan tidak pernah masuk daftar ini, jadi petugas
/// tidak melihatnya di bagian pengajuan sama sekali.
List<HomeItem> buildHomeItems(
  List<AcquisitionDraft> acq,
  List<GapDraft> gap,
  SubmitService? submit, {
  GapPackage? pkg,
  List<KebunBundle> bundles = const [],
}) {
  final out = <HomeItem>[];
  for (var i = 0; i < acq.length; i++) {
    final d = acq[i];
    final area = d.areaHa;
    final prog = [
      d.petani.trim().isNotEmpty,
      d.kampungId.isNotEmpty && d.jenisId.isNotEmpty && d.tahun.trim().isNotEmpty,
      d.evidence.isNotEmpty,
    ].where((x) => x).length;
    final e = d.clientSubmissionId.isEmpty ? null : submit?.status(d.clientSubmissionId);
    out.add(
      HomeItem(
        gap: false,
        id: d.clientSubmissionId.isEmpty ? 'draft$i' : d.clientSubmissionId,
        title: 'Akuisisi · ${d.petani.trim().isEmpty ? 'petani belum dipilih' : d.petani.trim()}',
        sub: [
          d.kampung.trim().isEmpty ? 'kampung belum dipilih' : d.kampung.trim(),
          if (area != null) '${area.toStringAsFixed(2).replaceAll('.', ',')} ha',
          if (d.evidence.isNotEmpty) '${d.evidence.length} foto',
        ].join(' · '),
        st: _stOf(submit, d.clientSubmissionId),
        prog: prog,
        of: 3,
        draftIndex: i,
        time: DateTime.tryParse(e?.at ?? '') ?? DateTime.tryParse(d.savedAt),
        note: e != null && !e.sent ? e.error : '',
      ),
    );
  }
  for (final d in gap) {
    final e = submit?.status(d.id);
    out.add(
      HomeItem(
        gap: true,
        id: d.id,
        title: 'Assessment GAP · ${d.kebunLabel}',
        sub: GapPackage.scopeLabels[d.scope] ?? d.scope,
        st: _stOf(submit, d.id),
        prog: d.answers.length,
        of: pkg?.paramsFor(d.scope).length ?? 0,
        time: DateTime.tryParse(e?.at ?? '') ?? DateTime.tryParse(d.createdAt),
        note: e != null && !e.sent ? e.error : '',
      ),
    );
  }
  out.sort((a, b) => (b.time ?? DateTime(0)).compareTo(a.time ?? DateTime(0)));
  // Bundel: SEMUA bundel masuk daftar ini (owner 2026-11-18: "digabung di pengajuan aja deh biar ga
  // bingung"). Bundel lokal berstatus DRAFT — itu memang pengajuan yang belum dikirim, sama seperti
  // draft akuisisi/GAP. Section terpisah "BUNDLE KEBUN BARU" dihapus supaya tidak ada dua tempat
  // membaca hal yang sama.
  for (final b in bundles) {
    final id = b.submissionId.trim().isNotEmpty ? b.submissionId.trim() : b.localId;
    final e = submit?.status(id);
    final filled = bundleFilledSections(b);
    final allowed = bundleAllowedSections(b);
    out.add(
      HomeItem(
        gap: false,
        bundleId: b.localId,
        id: id,
        title: 'Bundle · ${b.petaniNama.isEmpty ? 'petani belum diisi' : b.petaniNama}',
        sub: [
          bundleStreamCode(b.tahunTanam),
          if (b.kampungNama.isNotEmpty) b.kampungNama,
          filled.isEmpty ? 'hanya akuisisi' : '${filled.length}/${allowed.length} bagian',
        ].join(' · '),
        // Bug yang diperbaiki di sini (owner 2026-11-18): bundel yang SUDAH diajukan dulu tampil
        // seperti sedang memuat karena statusnya tidak pernah dibaca dari server.
        st: e != null ? _stOf(submit, id) : subStFromBundle(b.status),
        prog: filled.isEmpty ? 0 : filled.length,
        of: allowed.length,
        time: DateTime.tryParse(e?.at ?? '') ??
            DateTime.tryParse(bundleVisitDate(b)) ??
            DateTime.tryParse(b.createdAt),
        note: e != null && !e.sent ? e.error : '',
      ),
    );
  }
  out.sort((a, b) => (b.time ?? DateTime(0)).compareTo(a.time ?? DateTime(0)));
  return out;
}

class HomePage extends StatefulWidget {
  const HomePage({
    super.key,
    required this.owner,
    required this.store,
    this.user,
    this.data,
    this.api,
    this.submit,
    this.syncing = false,
    this.error = '',
    this.onSync,
    this.onLogout,
    this.onRelogin,
    this.now,
    this.install,
    this.offlineMap,
    this.demo = false,
  });
  final String owner;
  final DraftStore store;
  /// Mode demo (server staging): tampilkan pil DEMO di judul beranda.
  final bool demo;

  /// Null = mode contoh tanpa login (tes / demo).
  final SessionUser? user;
  final BootstrapData? data;
  final NocoApi? api;
  final SubmitService? submit;
  final bool syncing;
  final String error;
  final VoidCallback? onSync;
  final VoidCallback? onLogout;
  final VoidCallback? onRelogin;
  final DateTime? now;

  /// Ajakan pasang di layar utama (web HP). Null = deteksi dari browser.
  final InstallSupport? install;

  /// Status unduh peta offline (dari sinkron). Null = tidak ditampilkan.
  final OfflineMapController? offlineMap;
  @override
  State<HomePage> createState() => _HomePageState();
}

const _filters = [
  ('all', 'Semua'),
  ('act', 'Perlu tindakan'),
  ('kirim', 'Antrean'),
  ('proses', 'Diproses'),
  ('selesai', 'Selesai'),
];

/// Jumlah item pengajuan yang tampil di Home sebelum pindah ke halaman penuh.
const homePreview = 3;

/// Satu-satunya aturan saring status (dipakai kartu angka & halaman daftar).
bool matchFilter(HomeItem i, String flt) =>
    flt == 'all' ? true : (flt == 'act' ? _needAct(i.st) : _group(i.st) == flt);

class _HomePageState extends State<HomePage> {
  int _tab = 0;
  String _flt = 'all';
  /// Filter jenis + urutan daftar pengajuan (owner 2026-11-18: bundle digabung ke sini, perlu
  /// dipisah lagi biar enak dinavigasi).
  ItemKind? _kind;
  HomeSort _sort = HomeSort.terbaru;
  List<AcquisitionDraft> _acq = [];
  List<GapDraft> _gap = [];
  /// Cache task DOP/SL di HP (`dop:<uid>`) — dipakai kartu "Hari ini".
  List<DopTask> _tasks = [];
  /// Antrean aksi DOP yang belum terkirim (offline) — tombol cepat menyesuaikan (dopActionPair).
  List<DopAction> _dopQueue = [];
  /// Bundel kebun baru (doc 140): kebun yang belum terdaftar, diisi penuh lalu diajukan sekali.
  List<KebunBundle> _bundles = [];
  bool _loading = true;
  String _loadError = '';
  late final InstallSupport _inst = widget.install ?? InstallSupport.detect();
  late bool _instHidden = _inst.dismissed;

  @override
  void initState() {
    super.initState();
    _load();
  }

  @override
  void didUpdateWidget(covariant HomePage old) {
    super.didUpdateWidget(old);
    if (old.owner != widget.owner ||
        old.store != widget.store ||
        old.data?.fetchedAt != widget.data?.fetchedAt) {
      _load();
    }
  }

  @override
  void dispose() {
    super.dispose();
  }

  Future<void> _load() async {
    setState(() {
      _loading = true;
      _loadError = '';
    });
    try {
      final raw = await widget.store.read(widget.owner);
      final graw = await widget.store.read('gap:${widget.owner}');
      final u = widget.user;
      final tasks = u == null ? <DopTask>[] : (await DopStore(widget.store, u.id).readTasks()).$1;
      final dopQueue = u == null ? <DopAction>[] : await DopStore(widget.store, u.id).readQueue();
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
        _dopQueue = dopQueue;
        _bundles = bundles;
      });
    } catch (_) {
      if (mounted) setState(() => _loadError = 'Daftar pengajuan di HP tidak bisa dibaca.');
    } finally {
      if (mounted) setState(() => _loading = false);
    }
  }

  GapPackage? get _pkg {
    final j = widget.data?.gapPackage;
    if (j == null) return null;
    try {
      return GapPackage.fromJson(j);
    } catch (_) {
      return null;
    }
  }

  bool get _canAcq => widget.user == null || widget.data != null;
  bool get _canGap => widget.user == null || widget.data?.gapPackage != null;

  /// Pencatat SL = peran CAN_INPUT web (lihat sl.dart).
  bool get _canSl {
    final u = widget.user;
    if (u == null) return false;
    final roles = u.roles.isEmpty ? [u.username] : u.roles;
    return roles.any(slCanInput);
  }

  Future<void> _openAcq({int? index, bool fresh = false, bool here = false, bool? asBundle,
      String taskPetaniId = '', String taskPetani = '', String taskKampungId = '', String taskKampung = '',
      String taskId = ''}) async {
    final b = widget.data;
    // Owner 2026-11-17: pilihan mode ditanyakan SEBELUM form, bukan di dalamnya. Hanya untuk
    // kunjungan BARU (fresh) — membuka draft lama tidak perlu ditanya lagi, modenya sudah tersimpan.
    var bundleMode = asBundle;
    if (bundleMode == null && fresh) {
      final mode = await Navigator.push<AcqMode>(context,
          MaterialPageRoute(builder: (_) => const AcqModePage()));
      if (mode == null || !mounted) return; // dibatalkan
      bundleMode = mode == AcqMode.bundle;
    }
    final made = await Navigator.push<String>(
      context,
      MaterialPageRoute(
        builder: (_) => b == null
            ? AcquisitionDraftPage(owner: widget.owner, store: widget.store, openIndex: index,
                startNew: fresh, initialBundle: bundleMode ?? false,
                initialPetaniId: taskPetaniId, initialPetani: taskPetani,
                initialKampungId: taskKampungId, initialKampung: taskKampung,
                initialTaskId: taskId)
            : AcquisitionDraftPage(
                owner: widget.owner,
                store: widget.store,
                openIndex: index,
                startNew: fresh,
                startHere: here,
                lookups: ServerLookups(b, api: widget.api),
                submit: widget.submit,
                user: widget.user,
                initialBundle: bundleMode ?? false,
                initialPetaniId: taskPetaniId, initialPetani: taskPetani,
                initialKampungId: taskKampungId, initialKampung: taskKampung,
                initialTaskId: taskId,
              ),
      ),
    );
    if (!mounted) return;
    await _load();
    // Form akuisisi mengembalikan id bundle bila petugas memilih jalur bundle: lanjut langsung ke
    // hub kunjungan, bukan menyuruh dia mencari sendiri di Home.
    if (made != null && made.isNotEmpty) await _openBundleHub(made);
  }

  /// Buka hub kunjungan untuk satu bundle lokal.
  ///
  /// `onFill` memakai jalur navigasi yang SUDAH ada (`_openMonev` / `_openGap` dengan kebunId), jadi
  /// aturan bagian, penyerapan ke bundle, dan validasi tidak diduplikasi di sini.
  Future<void> _openBundleHub(String localId) async {
    final u = widget.user;
    if (u == null) return;
    var bundles = <KebunBundle>[];
    try {
      bundles = await BundleStore(store: widget.store, userId: u.id).load();
    } catch (_) {
      return;
    }
    final b = bundles.where((x) => x.localId == localId).firstOrNull;
    if (b == null || !mounted) return;
    await Navigator.push(context, MaterialPageRoute(builder: (_) => BundleHubPage(
      bundle: b,
      // Modul yang dipilih petugas DITERUSKAN (owner 2026-11-18). Sebelumnya `k` cuma dipakai untuk
      // memilih antara GAP dan Monev, lalu sisanya dibuang sehingga form selalu jatuh ke bagian
      // pertama — tap "Lubang tanam" membuka "Persiapan lahan".
      onFill: (k) async => k == 'gap' ? _openGap(kebunId: b.localId) : _openMonev(kebunId: b.localId, section: k),
      // Bawa bundle terbaru dari hub: bagian yang baru diisi harus ikut saat diajukan.
      onSubmit: (fresh) => _submitBundle(fresh),
      // Setiap kali kembali dari form bagian, hub membaca ulang bundle: status "terisi" harus
      // langsung berubah, bukan menunggu hub ditutup.
      reload: () async {
        try {
          final all = await BundleStore(store: widget.store, userId: u.id).load();
          return all.where((x) => x.localId == localId).firstOrNull;
        } catch (_) {
          return null;
        }
      },
      // Hapus kunjungan dari HP. Bundel yang sudah masuk NocoBase dimatikan di hub
      // (owner 2026-11-19: "yang statusnya sudah menunggu review tidak bisa dihapus").
      onDelete: (b) async {
        await BundleStore(store: widget.store, userId: u.id).remove(b.localId);
        await _load();
      },
    )));
    if (mounted) _load();
  }

  /// Daftar kebun efektif = baris server (bootstrap) + bundel lokal.
  ///
  /// Penting: bundel bisa dibuat SETELAH sync terakhir, jadi `widget.data.kebun` belum memuatnya.
  /// Menggabungkan di sini membuat kebun bundel langsung bisa dipilih tanpa menunggu sync berikutnya.
  List<Map<String, dynamic>> _kebunRows() =>
      mergeKebunWithBundles(widget.data?.kebun ?? const [], _bundles);

  Future<void> _openGap({String? id, String? kebunId}) async {
    final b = widget.data;
    await Navigator.push(
      context,
      MaterialPageRoute(
        builder: (_) => b == null
            ? GapPage(owner: widget.owner, store: widget.store, openId: id)
            : GapPage(
                owner: widget.owner,
                store: widget.store,
                packages: BootstrapGapSource(b.gapPackage),
                kebun: [for (final k in _kebunRows())
                  GapKebunContext(id: '${k['id']}', label: '${k['label']}', stream: '${k['stream']}',
                      devFinal: k['devFinal'] == true, contDone: k['contDone'] == true,
                      hint: '${k['stream']}'.isEmpty ? '' : '${k['stream']}'[0] + '${k['stream']}'.substring(1).toLowerCase())],
                submit: widget.submit,
                user: widget.user,
                openId: id,
                kebunId: kebunId,
                userId: widget.user?.id,
                onBundleAbsorbed: (_) => _load(),
              ),
      ),
    );
    if (mounted) _load();
  }

  void _openItem(HomeItem i) {
    // Bundel: buka hub kunjungan (bukan editor akuisisi/GAP). Hub itu tempat bagian-bagiannya
    // diisi dan tempat pengajuan diulang kalau ditolak.
    if (i.bundleId != null) {
      final b = _bundles.where((x) => x.localId == i.bundleId).firstOrNull;
      if (b != null) {
        _openBundle(b);
        return;
      }
    }
    final edit = i.st == SubSt.draft || i.st == SubSt.fail;
    void cont() => i.gap ? _openGap(id: i.id) : _openAcq(index: i.draftIndex);
    Navigator.push(
      context,
      MaterialPageRoute(
        builder: (_) => SubmissionDetailPage(
          item: i,
          now: widget.now,
          reviewNote: widget.submit?.reviewNoteOf(i.id) ?? '',
          account: widget.user?.username ?? 'mode contoh',
          onContinue: edit
              ? () {
                  Navigator.pop(context);
                  cont();
                }
              : null,
          onView: edit
              ? null
              : () {
                  Navigator.pop(context);
                  cont();
                },
          // Hapus hanya untuk yang MASIH draft/gagal — kiriman yang sudah masuk server bukan milik HP
          // lagi (owner 2026-11-19: "yang statusnya sudah menunggu review tidak bisa dihapus").
          // Halaman detail ditutup oleh tombolnya sendiri setelah penghapusan selesai.
          onDelete: edit ? () => _deleteItem(i) : null,
        ),
      ),
    );
  }

  String get _roleLabel {
    final r = widget.user?.roles ?? const [];
    return r.contains('plantpemandu')
        ? 'Pemandu'
        : r.contains('plant_ff')
        ? 'FF'
        : 'Petugas';
  }

  /// Tab: 0 Home · 1 Kebun (hanya akun login) · 2 Akun.
  bool get _mapTab => widget.user != null && _tab == 1;

  Widget _mapPage() {
    final u = widget.user!;
    return KebunMapPage(
      key: ValueKey('map-${widget.data?.fetchedAt ?? ''}'),
      store: widget.store, userId: u.id, kampungId: u.kampungId, embedded: true,
      canGap: _canGap,
      onWork: (k, a) => switch (a) {
        'gap' => _openGap(kebunId: k.id),
        'dop' => _openDop(kebunId: k.id),
        _ => _openMonev(kebunId: k.id),
      },
      onNewHere: _canAcq ? () => _openAcq(fresh: true, here: true) : null,
      kampungNames: {for (final k in widget.data?.kampung ?? const <Map<String, dynamic>>[]) '${k['id']}': '${k['name'] ?? ''}'},
    );
  }

  @override
  Widget build(BuildContext context) {
    final u = widget.user;
    return Scaffold(
      appBar: _mapTab ? null : AppBar(
        titleSpacing: 16,
        toolbarHeight: _tab == 0 ? 66 : kToolbarHeight,
        title: _tab == 0
            ? _greeting(u)
            : Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  const Text('Akun'),
                  Text(
                    u == null ? 'Mode contoh · belum login' : '$_roleLabel · ${u.username}',
                    style: const TextStyle(fontSize: 12, fontWeight: FontWeight.w500, color: Color(0xFFCFE8D9)),
                  ),
                ],
              ),
        actions: [
          IconButton(
            key: const Key('homeSearchIcon'),
            tooltip: 'Cari',
            onPressed: _openSearch,
            icon: const Icon(Icons.search),
          ),
          IconButton(
            key: const Key('dataStatus'),
            tooltip: 'Data & unduh',
            onPressed: _openData,
            icon: const Icon(Icons.download_for_offline_outlined),
          ),
          if (widget.onSync != null)
            IconButton(
              key: const Key('syncData'),
              tooltip: 'Perbarui data & status',
              onPressed: widget.syncing ? null : widget.onSync,
              icon: widget.syncing
                  ? const SizedBox(
                      width: 18,
                      height: 18,
                      child: CircularProgressIndicator(strokeWidth: 2, color: Colors.white),
                    )
                  : const Icon(Icons.sync),
            ),
        ],
      ),
      body: withNetBanner(
        widget.api,
        busy: widget.syncing ? 'Memperbarui data & status…' : '',
        _tab == 0 ? Theme(data:FieldUI.theme(context),child:_home()) : _mapTab ? _mapPage() : _akun(),
      ),
      floatingActionButton: _tab == 0 && !_mapTab
          ? FloatingActionButton(
              key: const Key('fabBuatBaru'),
              onPressed: _openModulSheet,
              tooltip: 'Buat data baru',
              child: const Icon(Icons.edit_note),
            )
          : null,
      bottomNavigationBar: DecoratedBox(
        decoration: const BoxDecoration(
          border: Border(top: BorderSide(color: KC.border2)),
        ),
        child: NavigationBar(
          height: 64,
          backgroundColor: Colors.white,
          indicatorColor: KC.greenSoft,
          elevation: 0,
          selectedIndex: _tab,
          onDestinationSelected: (i) => setState(() => _tab = i),
          destinations: [
            const NavigationDestination(
              key: Key('navHome'),
              icon: Icon(Icons.home_outlined),
              selectedIcon: Icon(Icons.home, color: KC.green),
              label: 'Home',
            ),
            if (u != null)
              const NavigationDestination(
                key: Key('navPeta'),
                icon: Icon(Icons.map_outlined),
                selectedIcon: Icon(Icons.map, color: KC.green),
                label: 'Kebun',
              ),
            const NavigationDestination(
              key: Key('navAkun'),
              icon: Icon(Icons.person_outline),
              selectedIcon: Icon(Icons.person, color: KC.green),
              label: 'Akun',
            ),
          ],
        ),
      ),
    );
  }

  // ---------------------------------------------------------------- beranda

  // Beranda B1 (owner 2026-11-04): sapaan + info data di header hijau, 4 angka jadi
  // satu kartu yang menempel di bawah header, menu akuisisi/GAP jadi tombol ringkas.
  Widget _greeting(SessionUser? u) {
    final h = (widget.now ?? DateTime.now()).hour;
    final salam = h < 11
        ? 'Selamat pagi'
        : h < 15
        ? 'Selamat siang'
        : h < 18
        ? 'Selamat sore'
        : 'Selamat malam';
    final b = widget.data;
    final info = u == null
        ? 'Mode contoh · belum login'
        : b == null
        ? '$_roleLabel · data kerja belum terunduh'
        : '$_roleLabel · diperbarui ${_fmtIso(b.fetchedAt).toLowerCase()} · ${b.petani.length} petani';
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Text(
          u == null ? 'COCO' : '$salam,',
          style: const TextStyle(fontSize: 12.5, fontWeight: FontWeight.w500, color: Color(0xFFCFE8D9)),
        ),
        Row(children: [
          Flexible(
            child: Text(
              u == null ? 'Home' : u.display,
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
              style: const TextStyle(fontSize: 18, fontWeight: FontWeight.w800, color: Colors.white),
            ),
          ),
          if (widget.demo) const Padding(padding: EdgeInsets.only(left: 8), child: DemoPill()),
        ]),
        Text(
          info,
          key: const Key('homeInfo'),
          maxLines: 1,
          overflow: TextOverflow.ellipsis,
          style: const TextStyle(fontSize: 11.5, fontWeight: FontWeight.w500, color: Color(0xFFB9DEC8)),
        ),
      ],
    );
  }

  // Home opsi A (owner 2026-11-16): kartu TASK di atas, menu jadi grid di section MODUL
  // 2×2, angka status + filter jadi satu kontrol, cari sebaris, daftar per hari.

  String _todayStr() {
    final n = widget.now ?? DateTime.now();
    return '${n.year.toString().padLeft(4, '0')}-${n.month.toString().padLeft(2, '0')}-${n.day.toString().padLeft(2, '0')}';
  }

  String _kebunLabel(String id) {
    for (final k in widget.data?.kebun ?? const <Map<String, dynamic>>[]) {
      if ('${k['id']}' != id) continue;
      final l = k['label'];
      return l is String && l.trim().isNotEmpty ? l.trim() : '';
    }
    return '';
  }

  /// Batas baris tugas di beranda (sisanya lewat halaman "Semua tugas").
  static const _homeTaskCap = 12;

  /// `yyyy-MM-dd` + n hari — grup "Besok"/tanggal berikutnya butuh pembanding tanggal.
  String _dayPlus(String day, int n) {
    final d = DateTime.tryParse(day);
    if (d == null) return day;
    final x = d.add(Duration(days: n));
    String p2(int v) => v.toString().padLeft(2, '0');
    return '${x.year.toString().padLeft(4, '0')}-${p2(x.month)}-${p2(x.day)}';
  }

  static int _byDay(DopTask a, DopTask b) => a.day.compareTo(b.day);

  /// Pasangan tombol tugas (aturan [dopActionPair]), termasuk antrean offline di HP.
  ({String w, String wOff, String mOff})? _taskPair(DopTask t) {
    final u = widget.user;
    if (u == null) return null;
    return dopActionPair(t, today: _todayStr(), me: u.id, level: dopLevel(u.roles),
        queued: _dopQueue.any((a) => a.taskId == t.id), hasWork: true, hasSl: _canSl, hasAcq: _canAcq);
  }

  /// Baris ini punya aksi cepat yang bisa dipakai? (minimal satu ikon aktif, aturan [dopActionPair])
  bool _taskActionable(DopTask t) {
    final p = _taskPair(t);
    return p != null && (p.wOff.isEmpty || p.mOff.isEmpty);
  }

  Widget _taskGroupHeader(String label, int n, {bool warn = false}) => Padding(
    padding: const EdgeInsets.fromLTRB(16, 16, 16, 4),
    child: Row(children: [
      if (warn) ...[
        const Icon(Icons.schedule, size: 16, color: FieldUI.warning),
        const SizedBox(width: 8),
      ],
      Expanded(child: Text(label.toUpperCase(),
        style: FieldUI.caption.copyWith(fontSize: 12, fontWeight: FontWeight.w600,
            letterSpacing: .5, color: warn ? FieldUI.warning : FieldUI.muted))),
      Text('· $n', style: FieldUI.figure.copyWith(
        color: warn ? FieldUI.warning : FieldUI.muted)),
    ]),
  );

  /// Aksi cepat ber-ikon (satu baris dengan teks tugas) — Kerjakan + Tandai selesai.
  /// Aturannya tetap [dopActionPair]; teks penjelasan pindah ke tooltip (tekan lama) dan
  /// sheet detail. Ikon hanya dipasang bila minimal satu aksi aktif.
  Widget _taskActions(DopTask t) {
    final pair = _taskPair(t);
    if (pair == null) return const SizedBox.shrink();
    final workOn = pair.wOff.isEmpty;
    final doneOn = pair.mOff.isEmpty;
    return Row(mainAxisSize: MainAxisSize.min, children: [
      IconButton(
        key: Key('homeWork_${t.code}'),
        tooltip: workOn ? (pair.w == 'update' ? 'Update laporan' : 'Kerjakan') : pair.wOff,
        onPressed: workOn ? () => _quickTask(t, 'work') : null,
        visualDensity: VisualDensity.standard,
        padding: EdgeInsets.zero,
        constraints: const BoxConstraints.tightFor(width: 48, height: 48),
        iconSize: 20,
        style: IconButton.styleFrom(
          foregroundColor: workOn ? KC.green : KC.muted,
        ),
        icon: Icon(pair.w == 'update' ? Icons.edit_note_outlined : Icons.play_arrow_rounded),
      ),
      IconButton(
        key: Key('homeDone_${t.code}'),
        tooltip: doneOn ? 'Tandai selesai' : pair.mOff,
        onPressed: doneOn ? () => _quickTask(t, 'done') : null,
        visualDensity: VisualDensity.standard,
        padding: EdgeInsets.zero,
        constraints: const BoxConstraints.tightFor(width: 48, height: 48),
        iconSize: 20,
        style: IconButton.styleFrom(foregroundColor: doneOn ? KC.green : KC.muted),
        icon: const Icon(Icons.task_alt_outlined),
      ),
    ]);
  }

  /// Layar "Cari" (doc 187 fase F3): menyaring seluruh data yang ada di HP. Dijalankan dari ikon
  /// AppBar ([homeSearchIcon]) atau bar cari di beranda ([homeSearchBar]). Hasil dibuka lewat jalur
  /// baca yang sama dengan beranda — tugas dengan sheet detail, pengajuan/GAP/bundel dengan
  /// navigasinya. Setelah kembali, beranda dimuat ulang supaya statusnya ikut berubah.
  Future<void> _openSearch() async {
    await Navigator.of(context).push(MaterialPageRoute<void>(
      builder: (_) => SearchPage(
        owner: widget.owner,
        store: widget.store,
        user: widget.user,
        data: widget.data,
        api: widget.api,
        submit: widget.submit,
        onOpenTask: _openTaskSheet,
        onOpenItem: _openItem,
      ),
    ));
    if (mounted) await _load();
  }

  /// Layar "Data & unduh" (doc 189): checklist apa yang sudah tersimpan di HP + kirim antrean.
  Future<void> _openData() async {
    await Navigator.of(context).push(MaterialPageRoute<void>(
      builder: (_) => DataPage(
        owner: widget.owner,
        store: widget.store,
        user: widget.user,
        data: widget.data,
        api: widget.api,
        onSync: widget.onSync,
        onFlush: widget.user == null ? null : _flushQueue,
        syncing: widget.syncing,
        now: widget.now,
        offlineMap: widget.offlineMap,
      ),
    ));
    if (mounted) await _load();
  }

  /// Kirim aksi DOP yang masih mengantre di HP (tombol "Kirim sekarang" di layar Data & unduh).
  Future<void> _flushQueue() async {
    final u = widget.user;
    if (u == null) return;
    final r = await dopFlushQueue(store: widget.store, user: u, submit: widget.submit);
    if (!mounted) return;
    ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text(r.note)));
    await _load();
  }

  /// Aksi cepat dari baris tugas beranda — satu jalur dengan sheet detail ([dopTaskCommand]):
  /// `work` = Kerjakan, `done` = Tandai selesai. Tidak ada aturan/jalur tulis kedua.
  Future<void> _quickTask(DopTask t, String cmd) async {
    final u = widget.user;
    if (u == null) return;
    final b = widget.data;
    final petaniLabels = {for (final p in b?.petani ?? const <Map<String, dynamic>>[])
      '${p['id']}': '${p['nama_lengkap'] ?? 'Petani'}'};
    final kampungLabels = {for (final k in b?.kampung ?? const <Map<String, dynamic>>[])
      '${k['id']}': '${k['name'] ?? 'Kampung'}'};
    await dopTaskCommand(context, t, cmd, user: u, store: widget.store, submit: widget.submit, now: widget.now,
      kebunLabels: {for (final k in b?.kebun ?? const <Map<String, dynamic>>[]) '${k['id']}': '${k['label']}'},
      onWork: (t, kid) => _openMonev(task: (kebunId: kid, sections: t.sections, date: t.day, taskId: t.id)),
      onSl: (t) => _openSl(date: t.day),
      onAcq: (t) => _openAcq(fresh: true,
          taskPetaniId: t.targetPetaniId, taskPetani: petaniLabels[t.targetPetaniId] ?? '',
          taskKampungId: t.targetKampungId, taskKampung: kampungLabels[t.targetKampungId] ?? '',
          taskId: t.id),
      onChanged: () { if (mounted) _load(); },
    );
  }

  /// Baris satu tugas di kartu TASK — diketuk untuk buka detail + aksi (doc 186).
  Widget _taskRow(DopTask t, {bool first = false}) {
    final (icon, blue) = switch (t.activityType) {
      'MONEV' => (Icons.agriculture_outlined, true),
      'AKUISISI' => (Icons.pentagon_outlined, false),
      'SL' => (Icons.school_outlined, false),
      _ => (Icons.event_note_outlined, true),
    };
    final kb = [
      for (final id in t.kebunIds.take(2)) _kebunLabel(id),
    ].where((e) => e.isNotEmpty).join(', ');
    final sub = kb.isNotEmpty
        ? kb
        : (t.catatanTugas.trim().isNotEmpty ? t.catatanTugas.trim() : 'Hari ini');
    final label = dopActLabel[t.activityType] ?? (t.activityType.isEmpty ? 'Tugas' : t.activityType);
    final acts = _taskActionable(t);
    return InkWell(
      key: Key('homeTask_${t.code}'),
      onTap: () => _openTaskSheet(t),
      child: Padding(
        padding: EdgeInsets.fromLTRB(16, first ? 4 : 8, acts ? 8 : 16, 8),
        child: Row(children: [
          Icon(icon, size: 20, color: blue ? KC.blue : KC.green),
          const SizedBox(width: 12),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  t.code.isEmpty ? label : '$label · ${t.code}',
                  maxLines: 2,
                  overflow: TextOverflow.ellipsis,
                  style: const TextStyle(fontSize: 15, fontWeight: FontWeight.w600, color: KC.text),
                ),
                Text(
                  sub,
                  maxLines: 2,
                  overflow: TextOverflow.ellipsis,
                  style: FieldUI.caption,
                ),
              ],
            ),
          ),
          if (acts)
            _taskActions(t)
          else
            const Icon(Icons.chevron_right, size: 20, color: KC.text2),
        ]),
      ),
    );
  }

  /// Bar cari di beranda (mockup `proto/beranda_cari_v2.html`): satu pintu ke layar Cari, di atas
  /// kartu TASK. Murni navigasi — tidak menyaring apa pun di sini, sehingga perilaku kartu TASK,
  /// kartu MODUL/FAB, dan status peta tidak berubah.
  Widget _homeSearchBar() => Padding(
    padding: const EdgeInsets.fromLTRB(16, 12, 16, 0),
    child: InkWell(
      key: const Key('homeSearchBar'),
      onTap: _openSearch,
      borderRadius: BorderRadius.circular(12),
      child: Container(
        padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 12),
        decoration: BoxDecoration(
          color: Colors.white,
          borderRadius: BorderRadius.circular(12),
          border: Border.all(color: FieldUI.line),
        ),
        child: const Row(
          children: [
            Icon(Symbols.search_rounded, size: 20, color: KC.text2),
            SizedBox(width: 8),
            Expanded(
              child: Text('Cari tugas, pengajuan, petani, kebun…',
                  maxLines: 1, overflow: TextOverflow.ellipsis,
                  style: TextStyle(fontSize: 14, color: KC.text2)),
            ),
          ],
        ),
      ),
    ),
  );

  /// Kartu TASK di beranda: timeline padat (docs 185/187, opsi A3) — daftar penuh dari cache,
  /// dikelompokkan Terlewat -> Hari ini -> Besok -> tanggal berikutnya -> Selesai (hari ini).
  /// Tombol Kerjakan / Tandai selesai tampil di tugas pertama yang masih bisa dikerjakan.
  Widget _heroCard() {
    final today = _todayStr();
    final tomorrow = _dayPlus(today, 1);
    final open = [for (final t in _tasks) if (t.status == 'OPEN') t];
    final late = [for (final t in open) if (t.day.compareTo(today) < 0) t]..sort(_byDay);
    final dueToday = [for (final t in open) if (t.day == today) t];
    final nextDay = [for (final t in open) if (t.day == tomorrow) t];
    final later = [for (final t in open) if (t.day.compareTo(tomorrow) > 0) t]..sort(_byDay);
    final closedToday = [for (final t in _tasks) if (t.status != 'OPEN' && t.day == today) t];
    final laterKeys = <String>{for (final t in later) t.day}.toList()..sort();
    final groups = <({String label, bool warn, List<DopTask> items})>[
      (label: 'Terlewat', warn: true, items: late),
      (label: 'Hari ini', warn: false, items: dueToday),
      (label: 'Besok', warn: false, items: nextDay),
      for (final d in laterKeys) (label: dopFmtDay(d), warn: false, items: [for (final t in later) if (t.day == d) t]),
      (label: 'Selesai', warn: false, items: closedToday),
    ];
    final flat = <({String group, bool head, DopTask task})>[];
    for (final g in groups) {
      for (var i = 0; i < g.items.length; i++) {
        flat.add((group: g.label, head: i == 0, task: g.items[i]));
      }
    }
    final shown = flat.length > _homeTaskCap ? flat.sublist(0, _homeTaskCap) : flat;
    final rest = flat.length - shown.length;
    return _section(
      'Daftar Tugas',
      Icons.event_note_outlined,
      key: const Key('menuDop'),
      trailing: Flexible(
        child: Text(
          open.isEmpty ? '' : '${open.length} perlu tindakan',
          maxLines: 1,
          overflow: TextOverflow.ellipsis,
          textAlign: TextAlign.right,
          style: FieldUI.figure.copyWith(color: late.isEmpty ? KC.green : FieldUI.warning),
        ),
      ),
      children: [
        if (shown.isEmpty)
          Padding(
            padding: const EdgeInsets.fromLTRB(16, 12, 16, 12),
            child: Row(
              children: [
                const Icon(Icons.event_available_outlined, size: 20, color: KC.green),
                const SizedBox(width: 12),
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(
                        _tasks.isEmpty ? 'Data tugas belum tersimpan' : 'Tidak ada tugas hari ini',
                        style: const TextStyle(fontSize: 15, fontWeight: FontWeight.w600, color: KC.text),
                      ),
                      Text(
                        _tasks.isEmpty
                            ? 'Perbarui data saat ada sinyal, lalu buka kembali.'
                            : 'Buka Tugas saya untuk melihat semua jadwal.',
                        maxLines: 2,
                        overflow: TextOverflow.ellipsis,
                        style: FieldUI.caption,
                      ),
                    ],
                  ),
                ),
              ],
            ),
          )
        else
          for (var i = 0; i < shown.length; i++) ...[
            if (shown[i].head)
              _taskGroupHeader(shown[i].group, [for (final e in shown) if (e.group == shown[i].group) e].length,
                  warn: shown[i].group == 'Terlewat'),
            _taskRow(shown[i].task, first: shown[i].head),
          ],
        InkWell(
          onTap: _openDop,
          child: Container(
            constraints: const BoxConstraints(minHeight: 48),
            padding: const EdgeInsets.fromLTRB(16, 12, 16, 12),
            decoration: const BoxDecoration(border: Border(top: BorderSide(color: KC.border2))),
            child: Row(
              children: [
                Expanded(
                  child: Text(
                    rest > 0 ? 'Filter & semua tugas · $rest lagi' : 'Filter & semua tugas',
                    style: const TextStyle(fontSize: 14, fontWeight: FontWeight.w600, color: KC.green),
                  ),
                ),
                const Icon(Icons.chevron_right, size: 20, color: KC.green),
              ],
            ),
          ),
        ),
      ],
    );
  }

  /// Detail satu task DOP dari beranda (doc 186): info lengkap + Kerjakan / Tandai selesai /
  /// Isi alasan, tanpa masuk halaman "Tugas saya". Aturannya sama dengan halaman itu
  /// (`dop_task_sheet.dart`). Setelah aksi, beranda dimuat ulang supaya statusnya ikut berubah.
  Future<void> _openTaskSheet(DopTask t) async {
    final u = widget.user;
    if (u == null) return;
    final b = widget.data;
    final petaniLabels = {for (final p in b?.petani ?? const <Map<String, dynamic>>[])
      '${p['id']}': '${p['nama_lengkap'] ?? 'Petani'}'};
    final kampungLabels = {for (final k in b?.kampung ?? const <Map<String, dynamic>>[])
      '${k['id']}': '${k['name'] ?? 'Kampung'}'};
    await showDopTaskSheet(context, task: t, user: u, store: widget.store, api: widget.api, submit: widget.submit,
      now: widget.now,
      kebunLabels: {for (final k in b?.kebun ?? const <Map<String, dynamic>>[]) '${k['id']}': '${k['label']}'},
      petaniLabels: petaniLabels,
      kampungLabels: kampungLabels,
      onWork: (t, kid) => _openMonev(task: (kebunId: kid, sections: t.sections, date: t.day, taskId: t.id)),
      onSl: (t) => _openSl(date: t.day),
      // Task Akuisisi: buka form akuisisi dengan petani/kampung target task sudah terisi.
      onAcq: (t) => _openAcq(fresh: true,
          taskPetaniId: t.targetPetaniId, taskPetani: petaniLabels[t.targetPetaniId] ?? '',
          taskKampungId: t.targetKampungId, taskKampung: kampungLabels[t.targetKampungId] ?? '',
          taskId: t.id),
      onChanged: () { if (mounted) _load(); },
    );
  }

  /// Hapus satu baris pengajuan dari HP.
  ///
  /// Bug owner 2026-11-23: menekan hapus pada draft pengajuan hanya membawa petugas kembali ke
  /// beranda tanpa menghapus apa pun — karena halaman detail memang tidak punya jalur hapus, dan
  /// tombol hapus yang ada di form hanya berlaku untuk modul/bundel. Di sini ketiga jenis baris
  /// (akuisisi, GAP, bundel) dihapus dari simpanan HP sesuai jenisnya, setelah konfirmasi.
  Future<void> _deleteItem(HomeItem i) async {
    final u = widget.user;
    final label = i.bundleId != null ? 'kunjungan bundel' : (i.gap ? 'assessment GAP' : 'draft akuisisi');
    final ok = await showDialog<bool>(
      context: context,
      builder: (c) => AlertDialog(
        title: Text('Hapus $label ini?'),
        content: Text('"${i.title}" dihapus dari perangkat. Tidak bisa dibatalkan.'),
        actions: [
          TextButton(onPressed: () => Navigator.pop(c, false), child: const Text('Batal')),
          TextButton(
            key: const Key('itemConfirmDelete'),
            onPressed: () => Navigator.pop(c, true),
            child: const Text('Hapus'),
          ),
        ],
      ),
    );
    if (ok != true || !mounted) return;
    try {
      if (i.bundleId != null) {
        // Bundel: seluruh kunjungan (semua bagian + evidence modul) hilang dari HP.
        if (u != null) await BundleStore(store: widget.store, userId: u.id).remove(i.bundleId!);
        // Draft modul yang menumpang pada bundel ini ikut dibuang supaya tidak jadi yatim.
        final ms = u == null ? null : MonevStore(widget.store, u.id);
        if (ms != null) {
          final keep = [
            for (final d in await ms.read())
              if (d.kebunId != i.bundleId) d,
          ];
          await ms.write(keep);
        }
      } else if (i.gap) {
        final raw = await widget.store.read('gap:${widget.owner}');
        final next = [for (final d in decodeGapDrafts(raw)) if (d.id != i.id) d];
        await widget.store.write('gap:${widget.owner}', encodeGapDrafts(next));
      } else {
        // Akuisisi: buang berdasarkan indeks draft (id `draft<i>` dipakai untuk draft yang belum
        // punya `clientSubmissionId`, jadi membandingkan id saja tidak cukup).
        final idx = i.draftIndex;
        final next = [
          for (var j = 0; j < _acq.length; j++)
            if (j != idx) _acq[j],
        ];
        await widget.store.write(widget.owner, jsonEncode({
          'drafts': [for (final x in next) x.toJson()],
          'savedAt': DateTime.now().toUtc().toIso8601String(),
        }));
      }
      await _load();
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(content: Text('$label dihapus dari perangkat')),
        );
      }
    } catch (e) {
      if (mounted) setState(() => _loadError = 'Gagal menghapus: $e');
    }
  }

  /// Buka kebun bundel: HUB kunjungan, bukan Monev.
  ///
  /// Kenapa bukan Monev (bug owner 2026-11-23: "draft pengajuan gabisa kehapus, cuma dibawa ke
  /// homepage"): membuka Monev untuk kebun bundel berarti petugas mendarat di form modul, dan satu-
  /// satunya tombol "hapus" di situ hanya menghapus modul — bundelnya tetap ada, jadi kartunya tidak
  /// pernah hilang. Hub juga satu-satunya tempat tombol "Hapus kunjungan ini" dan ringkasan bagian.
  Future<void> _openBundle(KebunBundle b) async {
    if (widget.user == null) return;
    await _openBundleHub(b.localId);
  }

  /// Ajukan satu bundel: SATU kiriman kind BUNDLE (bukan per bagian).
  /// Ajukan satu bundle. Mengembalikan pesan kesalahan bila gagal, `null` bila berhasil.
  ///
  /// Pesan dikembalikan (bukan hanya snackbar) supaya hub kunjungan bisa menampilkannya di layar.
  /// Dulu kegagalan hanya muncul sebagai snackbar di Home, sehingga mengajukan dari hub tampak
  /// "loading terus" tanpa penjelasan apa pun.
  Future<String?> _submitBundle(KebunBundle b) async {
    final u = widget.user, svc = widget.submit;
    if (u == null || svc == null) return 'Belum login';
    final filled = bundleFilledSections(b);
    final ok = await showDialog<bool>(context: context, builder: (c) => AlertDialog(
      title: const Text('Ajukan bundle ke server?'),
      content: Text('${b.petaniNama} · ${b.kampungNama}\n'
          '${filled.isEmpty ? 'Hanya akuisisi' : '${filled.length} bagian: ${filled.join(', ')}'}\n\n'
          'Bundle diajukan sebagai SATU pengajuan. Setelah di-ACC, kebun + semua bagiannya masuk sekaligus.'),
      actions: [
        TextButton(onPressed: () => Navigator.pop(c, false), child: const Text('Batal')),
        TextButton(key: const Key('bundleConfirmSubmit'), onPressed: () => Navigator.pop(c, true),
            child: const Text('Ajukan')),
      ],
    ));
    if (ok != true || !mounted) return null; // dibatalkan user, bukan kegagalan
    try {
      final cid = bundleClientId(b);
      // Urutan wajib: unggah berkas → tukar placeholder jadi id server → susun payload → kirim
      // (doc 205). Dulu jalur ini langsung create, jadi semua `attachment_id` tetap null/LOCAL_ONLY
      // dan lampiran petugas tidak pernah sampai ke NocoBase (doc 208 §M4).
      //
      // Kalau unggah gagal (offline/putus), bundel TIDAK dikirim dan tetap LOKAL — lebih baik
      // petugas mencoba lagi daripada bundel masuk tanpa lampiran.
      final byPlaceholder = await bundleUploadAll(b,
          upload: (refs, store) => svc.uploadAll(refs, AppDirEvidenceStore(folder: store)));
      // Dokumen petani (KTP/KK/foto) jalurnya BEDA: `petani_dokumen_files`, bukan `attachments`
      // (doc 213). Dulu berkas ini sengaja ditinggal di HP — akibatnya tidak ada salinan di server
      // sama sekali dan tabel `petani_dokumen_files` selalu kosong. Sekarang ikut terunggah dan
      // langsung ditautkan ke id pengajuan ini (`cid` sudah diketahui sebelum create).
      final petani = b.acquisition['petani'] is Map ? b.acquisition['petani'] as Map : const {};
      final petaniIds = await bundleUploadPetaniDocs(b,
          upload: (refs) => svc.uploadPetaniDocs(refs, const AppDirEvidenceStore(),
              submissionId: cid, beneficiaryId: '${petani['beneficiary_id'] ?? ''}'));
      final payload = bundleResolveAttachments(
        bundlePayload(b, clientSubmissionId: cid, userId: u.id, username: u.username, app: appMeta()),
        {...byPlaceholder, ...petaniIds},
      );
      // Pagar terakhir: jangan pernah kirim payload yang masih menunjuk placeholder (angka negatif).
      // Tanpa ini, kegagalan unggah bisa lolos sebagai "lampiran ada" padahal berkasnya di HP.
      final sisa = bundleUnresolvedRefs(payload);
      if (sisa.isNotEmpty) {
        throw ApiException(0, '${sisa.length} lampiran belum terunggah (${sisa.take(3).join(', ')})');
      }
      await svc.submit(id: cid, kind: 'BUNDLE', payload: payload,
          capturedAt: DateTime.now().toUtc().toIso8601String());
      bundleMarkSubmitted(b, cid, now: DateTime.now().toUtc().toIso8601String());
      // Server SUDAH menerima pengajuan di titik ini. Menandai bundle terkirim di HP adalah
      // pekerjaan tambahan: kalau penyimpanan perangkat gagal/menggantung, pengajuan tetap
      // berhasil dan petugas TIDAK boleh melihat "loading terus" untuk sesuatu yang sudah masuk.
      var simpanGagal = '';
      try {
        await BundleStore(store: widget.store, userId: u.id).put(b);
      } catch (e) {
        simpanGagal = ' Pengajuan sudah masuk server, tetapi tanda terkirim di HP gagal disimpan '
            '($e). Jangan ajukan ulang bundle ini.';
      }
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
            SnackBar(content: Text('Bundle terkirim · menunggu ACC$simpanGagal')));
      }
      return simpanGagal.isEmpty ? null : simpanGagal.trim();
    } on ApiException catch (e) {
      // Gagal kirim: bundle TIDAK diubah, tetap LOKAL supaya bisa dicoba lagi.
      final msg = e is ApiOffline
          ? 'Belum terkirim: ${e.message}. Bundle aman di HP, coba lagi saat ada sinyal.'
          : 'Belum terkirim: ${e.message}';
      if (mounted) ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text(msg)));
      return msg;
    } catch (e) {
      return 'Belum terkirim: $e';
    } finally {
      await _load();
    }
  }

  /// Sheet "Buat baru" — pintu modul (pengganti kartu MODUL di beranda; doc 188).
  /// Kunci lama (menuAkuisisi / menuGap / menuMonev / menuSl) tetap dipakai di dalam sheet.
  Future<void> _openModulSheet() => showKSheet<void>(
    context,
    (ctx) => SafeArea(
      child: Padding(
        padding: const EdgeInsets.fromLTRB(16, 4, 16, 18),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            const Text('Buat data baru',
                style: TextStyle(fontSize: 16, fontWeight: FontWeight.w800, color: KC.text)),
            const SizedBox(height: 3),
            const Text('Pilih modul — formnya tetap sama seperti sebelumnya.',
                style: TextStyle(fontSize: 12, color: KC.text2)),
            const SizedBox(height: 6),
            _modulRow(
              const Key('menuAkuisisi'),
              Icons.pentagon_outlined,
              'Akuisisi kebun',
              'Petani, data, batas kebun',
              _canAcq,
              () => _modulPick(ctx, () => _openAcq(fresh: true)),
            ),
            _modulRow(
              const Key('menuGap'),
              Icons.assignment_outlined,
              'Assessment GAP',
              widget.data != null && widget.data!.gapPackage == null ? 'Paket GAP belum aktif' : 'Pilih kebun lalu nilai',
              _canGap,
              () => _modulPick(ctx, () => _openGap()),
              blue: true,
            ),
            _modulRow(
              const Key('menuMonev'),
              Icons.agriculture_outlined,
              'Monev',
              'GAP, bantuan, panen',
              widget.user != null,
              () => _modulPick(ctx, () => _openMonev()),
              blue: true,
            ),
            if (_canSl)
              _modulRow(
                const Key('menuSl'),
                Icons.school_outlined,
                'Sekolah Lapang',
                'Peserta & nilai',
                true,
                () => _modulPick(ctx, () => _openSl()),
              ),
          ],
        ),
      ),
    ),
  );

  /// Satu baris modul di sheet "Buat data baru" (list ke bawah, seperti prototipe).
  Widget _modulRow(Key key, IconData icon, String title, String sub, bool on, VoidCallback onTap,
      {bool blue = false}) {
    final c = on ? (blue ? KC.blue : KC.green) : KC.muted;
    return ListTile(
      key: key,
      enabled: on,
      onTap: on ? onTap : null,
      dense: true,
      contentPadding: const EdgeInsets.symmetric(horizontal: 4),
      leading: Container(
        width: 40,
        height: 40,
        decoration: BoxDecoration(color: c.withAlpha(26), borderRadius: BorderRadius.circular(12)),
        child: Icon(icon, color: c, size: 21),
      ),
      title: Text(title, style: const TextStyle(fontSize: 14, fontWeight: FontWeight.w700, color: KC.text)),
      subtitle: Text(sub, style: const TextStyle(fontSize: 11.5, color: KC.text2)),
      trailing: on
          ? const Icon(Icons.chevron_right, size: 18, color: KC.text2)
          : const Text('belum bisa', style: TextStyle(fontSize: 11, color: KC.text2)),
    );
  }

  /// Tutup sheet dulu, baru jalankan aksinya (hindari dua route bertumpuk).
  void _modulPick(BuildContext sheetCtx, VoidCallback go) {
    Navigator.of(sheetCtx).pop();
    go();
  }

  Future<void> _openMonev({({String kebunId, List<String> sections, String date, String taskId})? task, String? kebunId, String? section}) async {
    final u = widget.user;
    if (u == null) return;
    final b = widget.data;
    GapPackage? pkg;
    try {
      pkg = b?.gapPackage == null ? null : GapPackage.fromJson(b!.gapPackage!);
    } catch (_) {
      pkg = null;
    }
    await Navigator.push(context, MaterialPageRoute(builder: (_) => MonevPage(
      store: widget.store, user: u, api: widget.api, submit: widget.submit, gap: pkg,
      enableInspection:_canInspect,
      kebun: monevKebunFrom(_kebunRows()), task: task, kebunId: kebunId, section: section,
      userId: u.id, onBundleAbsorbed: (_) => _load(),
    )));
    if (mounted) _load();
  }

  Future<void> _openDop({String? kebunId}) async {
    final u = widget.user;
    if (u == null) return;
    final b = widget.data;
    final petaniLabels = {for (final p in b?.petani ?? const <Map<String, dynamic>>[])
      '${p['id']}': '${p['nama_lengkap'] ?? 'Petani'}'};
    final kampungLabels = {for (final k in b?.kampung ?? const <Map<String, dynamic>>[])
      '${k['id']}': '${k['name'] ?? 'Kampung'}'};
    await Navigator.push(context, MaterialPageRoute(builder: (_) => DopPage(
      store: widget.store, user: u, api: widget.api, submit: widget.submit,
      kebunLabels: {for (final k in b?.kebun ?? const <Map<String, dynamic>>[]) '${k['id']}': '${k['label']}'},
      petaniLabels: petaniLabels,
      onWork: (t, kid) => _openMonev(task: (kebunId: kid, sections: t.sections, date: t.day, taskId: t.id)),
      onSl: (t) => _openSl(date: t.day),
      // Task Akuisisi: buka form akuisisi dengan petani/kampung target task sudah terisi.
      // Petugas lapangan (PFF/Pemandu) memang mengajukan kebun baru lewat app, bukan lewat web.
      onAcq: (t) => _openAcq(fresh: true,
          taskPetaniId: t.targetPetaniId, taskPetani: petaniLabels[t.targetPetaniId] ?? '',
          taskKampungId: t.targetKampungId, taskKampung: kampungLabels[t.targetKampungId] ?? '',
          taskId: t.id),
      kebunId: kebunId,
    )));
    if (mounted) await _load();
  }

  Future<void> _openSl({String? date}) async {
    final u = widget.user;
    if (u == null) return;
    final b = widget.data;
    await Navigator.push(context, MaterialPageRoute(builder: (_) => SlPage(
      store: widget.store, user: u, api: widget.api, submit: widget.submit, date: date,
      kampungs: [for (final k in b?.kampung ?? const <Map<String, dynamic>>[]) '${k['name'] ?? ''}'],
    )));
    if (mounted) _load();
  }

  /// Kartu section: kepala berikon + isi, supaya batas antar bagian kelihatan jelas.
  Widget _section(String title, IconData icon, {Widget? trailing, Key? key, required List<Widget> children}) => Container(
    key: key,
    margin: const EdgeInsets.fromLTRB(16, 16, 16, 0),
    decoration: const BoxDecoration(color: Colors.white, borderRadius: FieldUI.panel),
    clipBehavior: Clip.antiAlias,
    child: Column(
      children: [
        Padding(
          padding: const EdgeInsets.fromLTRB(16, 16, 16, 8),
          child: LayoutBuilder(builder: (context, box) {
            final compact = box.maxWidth < 300 || MediaQuery.textScalerOf(context).scale(16) > 18;
            final heading = Row(children: [
              Icon(icon, size: 20, color: KC.green),
              const SizedBox(width: 12),
              Expanded(child: Semantics(header: true, child: Text(title, style: FieldUI.heading))),
            ]);
            if (trailing == null) return heading;
            if (compact) {
              return Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                heading,
                Padding(padding: const EdgeInsets.only(left: 32, top: 4),
                  child: Row(children: [trailing])),
              ]);
            }
            return Row(children: [Expanded(child: heading), trailing]);
          }),
        ),
        ...children,
      ],
    ),
  );

  /// Jumlah baris per jenis untuk chip filter.
  ///
  /// Sengaja menghitung dari SEMUA baris (bukan yang sudah difilter status) supaya angkanya tidak
  /// berubah-ubah saat petugas berpindah chip status — chip jenis jadi tidak membingungkan.
  Map<ItemKind, int> _kindCounts(List<HomeItem> all) {
    final m = <ItemKind, int>{};
    for (final i in all) {
      m[i.kind] = (m[i.kind] ?? 0) + 1;
    }
    return m;
  }

  /// PENGAJUAN versi ringkas: angka filter + jenis/urutan + 3 item terbaru + jalan ke daftar penuh.
  Widget _pengajuanSection(List<HomeItem> all, DateTime now) {
    final list = sortHomeItems(filterHomeItems(all, _flt, kind: _kind), _sort);
    final preview = list.take(homePreview).toList();
    final rest = list.length - preview.length;
    return _section(
      'Pengajuan',
      Icons.inbox_outlined,
      trailing: Text(
        '${all.length}',
        style: FieldUI.figure,
      ),
      children: [
        Padding(
          padding: const EdgeInsets.fromLTRB(8, 8, 8, 4),
          child: StatFilterCard(all: all, flt: _flt, onPick: (k) => setState(() => _flt = k)),
        ),
        Padding(
          padding: const EdgeInsets.fromLTRB(10, 2, 10, 8),
          child: PengajuanFilterBar(
            kind: _kind,
            sort: _sort,
            counts: _kindCounts(all),
            onKind: (k) => setState(() => _kind = k),
            onSort: (v) => setState(() => _sort = v),
          ),
        ),
        if (preview.isEmpty)
          _empty(
            all.isEmpty ? 'Belum ada pengajuan' : 'Tidak ada di bagian ini',
            all.isEmpty
                ? 'Mulai dari "Akuisisi kebun baru" atau "Assessment GAP" di atas.'
                : 'Ketuk angka lain, atau buka semua pengajuan.',
          )
        else
          for (var k = 0; k < preview.length; k++)
            _row(preview[k], now, last: k == preview.length - 1 && rest == 0),
        InkWell(
          key: const Key('homeMore'),
          onTap: () => _openAll(all, now),
          child: Container(
            padding: const EdgeInsets.fromLTRB(16, 11, 16, 11),
            decoration: const BoxDecoration(border: Border(top: BorderSide(color: KC.border2))),
            child: Row(
              children: [
                Expanded(
                  child: Text(
                    rest > 0 ? 'Lihat semua ${list.length} pengajuan' : 'Buka daftar pengajuan',
                    style: const TextStyle(fontSize: 12.5, fontWeight: FontWeight.w700, color: KC.green),
                  ),
                ),
                const Icon(Icons.chevron_right, size: 18, color: KC.green),
              ],
            ),
          ),
        ),
      ],
    );
  }

  Future<void> _openAll(List<HomeItem> all, DateTime now) async {
    await Navigator.push(
      context,
      MaterialPageRoute(
        builder: (_) => PengajuanPage(
          all: all,
          now: now,
          initialFilter: _flt,
          initialKind: _kind,
          initialSort: _sort,
          rowBuilder: (i, last) => _row(i, now, last: last),
        ),
      ),
    );
    if (mounted) await _load();
  }

  Widget _row(HomeItem i, DateTime now, {bool last = false}) {
    final (label, tone, _) = stInfoFor(i.st, subKind(i));
    return InkWell(
      key: Key('item-${i.id}'),
      onTap: () => _openItem(i),
      child: Container(
        padding: const EdgeInsets.fromLTRB(16, 13, 16, 13),
        decoration: BoxDecoration(
          border: last ? null : const Border(bottom: BorderSide(color: KC.border2)),
        ),
        child: Row(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Container(
              width: 40,
              height: 40,
              decoration: BoxDecoration(
                // Bundel dibedakan dari akuisisi: dulu bundel tampil dengan ikon yang sama persis,
                // jadi saat digabung ke PENGAJUAN petugas tidak bisa membedakan mana kunjungan lengkap.
                color: i.bundleId != null
                    ? const Color(0xFFF3EEFA)
                    : (i.gap ? const Color(0xFFEAF1F8) : KC.greenSoft),
                borderRadius: BorderRadius.circular(12),
              ),
              child: Icon(
                i.bundleId != null
                    ? Icons.inventory_2_outlined
                    : (i.gap ? Icons.assignment_outlined : Icons.pentagon_outlined),
                size: 20,
                color: i.bundleId != null ? const Color(0xFF7A5AA8) : (i.gap ? KC.blue : KC.green),
              ),
            ),
            const SizedBox(width: 12),
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Row(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Expanded(
                        child: Text(
                          i.title,
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          style: const TextStyle(fontSize: 14.5, fontWeight: FontWeight.w700, color: KC.text),
                        ),
                      ),
                      const SizedBox(width: 8),
                      Padding(
                        padding: const EdgeInsets.only(top: 2),
                        child: Text(timeLabel(i.time, now), style: const TextStyle(fontSize: 11.5, color: KC.text2)),
                      ),
                    ],
                  ),
                  const SizedBox(height: 2),
                  Text(
                    '${i.code} · ${i.sub}',
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: const TextStyle(fontSize: 12.5, color: KC.text2),
                  ),
                  const SizedBox(height: 6),
                  Row(
                    children: [
                      Pill(label, tone: tone),
                      if (i.st == SubSt.draft && i.of > 0) ...[
                        const SizedBox(width: 6),
                        SizedBox(
                          width: 56,
                          child: ClipRRect(
                            borderRadius: BorderRadius.circular(3),
                            child: LinearProgressIndicator(
                              value: i.prog / i.of,
                              minHeight: 5,
                              backgroundColor: KC.border2,
                              color: KC.green,
                            ),
                          ),
                        ),
                        const SizedBox(width: 6),
                        Flexible(
                          child: Text(
                            i.gap ? '${i.prog}/${i.of} parameter' : '${i.prog}/${i.of} langkah',
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                            style: const TextStyle(fontSize: 11.5, color: KC.text2),
                          ),
                        ),
                      ],
                    ],
                  ),
                  if (i.note.isNotEmpty)
                    Padding(
                      padding: const EdgeInsets.only(top: 4),
                      child: Text(i.note, style: const TextStyle(fontSize: 12.5, color: KC.error)),
                    ),
                ],
              ),
            ),
          ],
        ),
      ),
    );
  }

  Widget _secTitle(String t, {Widget? trailing, EdgeInsets pad = const EdgeInsets.fromLTRB(18, 14, 18, 6)}) => Padding(
    padding: pad,
    child: Row(
      children: [
        Expanded(
          child: Text(
            t,
            style: const TextStyle(fontSize: 12, fontWeight: FontWeight.w700, color: KC.text2, letterSpacing: .6),
          ),
        ),
        ?trailing,
      ],
    ),
  );

  Widget _card(List<Widget> kids) => Container(
    margin: const EdgeInsets.symmetric(horizontal: 16),
    decoration: BoxDecoration(
      color: Colors.white,
      borderRadius: BorderRadius.circular(16),
      border: Border.all(color: KC.border2),
    ),
    clipBehavior: Clip.antiAlias,
    child: Column(children: kids),
  );

  Widget _alert(String title, String body, {required bool bad, Widget? action, Key? key}) => Container(
    key: key,
    margin: const EdgeInsets.fromLTRB(16, 12, 16, 0),
    padding: const EdgeInsets.fromLTRB(14, 12, 8, 12),
    decoration: BoxDecoration(color: bad ? KC.errorSoft : KC.warnSoft, borderRadius: BorderRadius.circular(14)),
    child: Row(
      children: [
        Icon(Icons.error_outline, size: 20, color: bad ? KC.error : KC.warn),
        const SizedBox(width: 10),
        Expanded(
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              if (title.isNotEmpty)
                Text(
                  title,
                  style: TextStyle(
                    fontSize: 13.5,
                    fontWeight: FontWeight.w700,
                    color: bad ? const Color(0xFF8E1F1B) : const Color(0xFF7A5C00),
                  ),
                ),
              Text(
                body,
                style: TextStyle(fontSize: 13, color: bad ? const Color(0xFF8E1F1B) : const Color(0xFF7A5C00)),
              ),
            ],
          ),
        ),
        ?action,
      ],
    ),
  );

  Widget _empty(String title, String body, {IconData icon = Icons.eco_outlined, Widget? action}) => Padding(
    padding: const EdgeInsets.fromLTRB(30, 40, 30, 30),
    child: Column(
      children: [
        Icon(icon, size: 44, color: const Color(0xFF9FD3B4)),
        const SizedBox(height: 8),
        Text(
          title,
          textAlign: TextAlign.center,
          style: const TextStyle(fontSize: 15, fontWeight: FontWeight.w700, color: KC.text),
        ),
        const SizedBox(height: 6),
        Text(
          body,
          textAlign: TextAlign.center,
          style: const TextStyle(fontSize: 13, color: KC.text2),
        ),
        if (action != null) ...[const SizedBox(height: 12), action],
      ],
    ),
  );

  bool get _canInspect=>cocoInspectionStaging && widget.demo && widget.user!=null &&
      widget.api?.token!=null && inspectionEndpointConfigured &&
      widget.user!.roles.any(submitterRoles.contains);

  void _openInspection(bool camera){
    if(!_canInspect)return;
    Navigator.of(context).push(MaterialPageRoute<void>(
      builder:(_)=>KakaoInspectionPage(api:widget.api!,startCamera:camera,
        pending: PendingInspection(widget.store, widget.user!.id, 'quick'))));
  }

  Widget _home() {
    final now = widget.now ?? DateTime.now();
    final all = buildHomeItems(_acq, _gap, widget.submit, pkg: _pkg, bundles: _bundles);
    return ListView(
      key: const Key('homeList'),
      padding: const EdgeInsets.only(bottom: 26),
      children: [
        _homeSearchBar(),
        if (widget.user != null) _heroCard(),
        if (_canInspect)
          FieldEntry(camera:()=>_openInspection(true),gallery:()=>_openInspection(false)),
        if (widget.error.isNotEmpty)
          _alert(
            '',
            widget.error,
            bad: true,
            key: const Key('homeError'),
            action: widget.error.contains('Login ulang') && widget.onRelogin != null
                ? TextButton(key: const Key('relogin'), onPressed: widget.onRelogin, child: const Text('Login ulang'))
                : null,
          ),
        if (widget.user != null && widget.data == null && !widget.syncing)
          _alert('Data kerja belum terunduh', 'Ketuk tombol perbarui di kanan atas saat ada sinyal.', bad: false),
        if (widget.offlineMap != null) _mapStatus(widget.offlineMap!),
        // Kartu MODUL dipindah ke FAB "Buat baru" (doc 188) — tombol ada di Scaffold.
        if (_loading)
          const Padding(
            padding: EdgeInsets.all(36),
            child: Center(child: CircularProgressIndicator()),
          )
        else if (_loadError.isNotEmpty)
          _empty(
            'Daftar tidak bisa dibaca',
            '$_loadError Draft tidak dihapus.',
            icon: Icons.error_outline,
            action: OutlinedButton(key: const Key('homeRetry'), onPressed: _load, child: const Text('Coba lagi')),
          )
        else
          _pengajuanSection(all, now),
        if (_inst.kind != InstallKind.none && !_instHidden) _installCard(),
      ],
    );
  }

  // ---------------------------------------------------------------- akun

  Widget _kv(IconData ic, String l, String v, {Key? key}) => Container(
    padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 13),
    decoration: const BoxDecoration(
      border: Border(bottom: BorderSide(color: KC.border2)),
    ),
    child: Row(
      children: [
        Icon(ic, size: 20, color: KC.text2),
        const SizedBox(width: 12),
        Expanded(
          child: Text(l, style: const TextStyle(fontSize: 14, color: KC.text)),
        ),
        const SizedBox(width: 12),
        Text(
          v,
          key: key,
          textAlign: TextAlign.right,
          style: const TextStyle(fontSize: 13.5, fontWeight: FontWeight.w600, color: KC.text2),
        ),
      ],
    ),
  );

  String _fmtIso(String iso) {
    final t = DateTime.tryParse(iso);
    return t == null
        ? '-'
        : timeLabel(t.toLocal(), widget.now ?? DateTime.now()).replaceFirst(RegExp(r'^(\d+ \w+)$'), r'$1');
  }

  // Status unduh peta offline (latar belakang) + tombol hentikan.
  Widget _mapStatus(OfflineMapController m) => ListenableBuilder(listenable: m, builder: (_, _) {
    if (!m.running && m.lastResult.isEmpty) return const SizedBox.shrink();
    return Container(
      key: const Key('mapStatus'),
      margin: const EdgeInsets.fromLTRB(14, 12, 14, 0),
      padding: const EdgeInsets.fromLTRB(12, 10, 4, 10),
      decoration: BoxDecoration(color: Colors.white, borderRadius: BorderRadius.circular(14),
          border: Border.all(color: KC.border)),
      child: Row(children: [
        Icon(m.running ? Icons.download_for_offline_outlined : Icons.map_outlined, color: KC.green, size: 22),
        const SizedBox(width: 10),
        Expanded(child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
          Text(m.running ? 'Menyimpan peta offline ${m.done + m.failed}/${m.total}' : m.lastResult,
              style: const TextStyle(fontSize: 12.5, fontWeight: FontWeight.w600, color: KC.text)),
          if (m.running) ...[
            const SizedBox(height: 6),
            LinearProgressIndicator(value: m.total == 0 ? null : (m.done + m.failed) / m.total, minHeight: 4,
                borderRadius: BorderRadius.circular(2)),
          ],
        ])),
        m.running
            ? TextButton(key: const Key('mapStop'), onPressed: m.stop, child: const Text('Hentikan'))
            : IconButton(icon: const Icon(Icons.close, size: 18, color: KC.muted), visualDensity: VisualDensity.compact,
                onPressed: () { m.lastResult = ''; setState(() {}); }),
      ]),
    );
  });

  // Ajakan pasang COCO di layar utama (hanya web dari browser HP).
  Widget _installCard() => Container(
    key: const Key('installCard'),
    margin: const EdgeInsets.fromLTRB(14, 12, 14, 0),
    padding: const EdgeInsets.fromLTRB(12, 10, 4, 10),
    decoration: BoxDecoration(
      color: KC.greenSoft,
      borderRadius: BorderRadius.circular(14),
      border: Border.all(color: const Color(0xFFCFE8D9)),
    ),
    child: Row(
      children: [
        const Icon(Icons.add_to_home_screen, color: KC.green, size: 26),
        const SizedBox(width: 10),
        const Expanded(
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text(
                'Pasang COCO di layar utama',
                style: TextStyle(fontSize: 13.5, fontWeight: FontWeight.w700, color: KC.text),
              ),
              Text(
                'Buka seperti aplikasi, lebih stabil saat tanpa sinyal.',
                style: TextStyle(fontSize: 12, height: 1.25, color: KC.text2),
              ),
            ],
          ),
        ),
        TextButton(key: const Key('installGo'), onPressed: _install, child: const Text('Pasang')),
        IconButton(
          key: const Key('installHide'),
          tooltip: 'Tutup',
          visualDensity: VisualDensity.compact,
          icon: const Icon(Icons.close, size: 18, color: KC.muted),
          onPressed: () {
            _inst.onDismiss?.call();
            setState(() => _instHidden = true);
          },
        ),
      ],
    ),
  );

  Future<void> _install() async {
    if (await installCoco(context, _inst)) {
      _inst.onDismiss?.call();
      if (mounted) setState(() => _instHidden = true);
    }
  }

  Widget _akun() {
    final u = widget.user, b = widget.data, s = widget.submit;
    final all = buildHomeItems(_acq, _gap, s, pkg: _pkg, bundles: _bundles);
    final sent = all.where((i) => i.st != SubSt.draft && i.st != SubSt.fail).length;
    final fail = all.where((i) => i.st == SubSt.fail).length;
    return ListView(
      padding: const EdgeInsets.only(bottom: 22),
      children: [
        const SizedBox(height: 12),
        _card([
          Padding(
            padding: const EdgeInsets.all(16),
            child: Row(
              children: [
                Container(
                  width: 52,
                  height: 52,
                  decoration: const BoxDecoration(color: KC.greenSoft, shape: BoxShape.circle),
                  child: const Icon(Icons.person_outline, size: 26, color: KC.green),
                ),
                const SizedBox(width: 14),
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(
                        u == null ? 'Belum login' : 'Masuk sebagai ${u.display}',
                        key: u == null ? null : const Key('whoami'),
                        style: const TextStyle(fontSize: 15.5, fontWeight: FontWeight.w700, color: KC.text),
                      ),
                      const SizedBox(height: 2),
                      Text(
                        u == null ? 'Mode contoh · data petani/kebun masih contoh' : '$_roleLabel · ${u.username}',
                        style: const TextStyle(fontSize: 13, color: KC.muted),
                      ),
                    ],
                  ),
                ),
              ],
            ),
          ),
        ]),
        _secTitle('PENGIRIMAN'),
        _card([
          _kv(Icons.cloud_done_outlined, 'Terkirim ke server', '$sent'),
          _kv(Icons.cloud_off_outlined, 'Gagal kirim', '$fail'),
          _kv(Icons.sync, 'Terakhir sinkron', b == null ? 'Belum pernah' : _fmtIso(b.fetchedAt)),
          if (s != null)
            _kv(
              Icons.fact_check_outlined,
              'Status review dicek',
              s.reviewCheckedAt.isEmpty ? 'Belum' : _fmtIso(s.reviewCheckedAt),
            ),
          if (widget.onSync != null)
            Padding(
              padding: const EdgeInsets.all(12),
              child: SizedBox(
                width: double.infinity,
                child: OutlinedButton.icon(
                  key: const Key('syncNow'),
                  onPressed: widget.syncing ? null : widget.onSync,
                  icon: const Icon(Icons.sync, size: 18),
                  label: Text(widget.syncing ? 'Memperbarui…' : 'Perbarui data & status'),
                ),
              ),
            ),
        ]),
        _secTitle('DATA DI HP'),
        _card([
          _kv(Icons.people_outline, 'Petani', b == null ? '-' : '${b.petani.length}'),
          _kv(Icons.pentagon_outlined, 'Kebun', b == null ? '-' : '${b.kebun.length}'),
          _kv(
            Icons.assignment_outlined,
            'Paket GAP',
            b == null
                ? '-'
                : b.gapPackage == null
                ? 'Belum aktif'
                : 'v${b.gapPackage!['version_no']}',
          ),
          if (b != null)
            Padding(
              padding: const EdgeInsets.fromLTRB(16, 10, 16, 12),
              child: Text(
                'Data ${b.fetchedAt.length >= 16 ? b.fetchedAt.substring(0, 16).replaceFirst('T', ' ') : b.fetchedAt} · '
                '${b.petani.length} petani · ${b.kebun.length} kebun · '
                '${b.gapPackage == null ? 'GAP belum aktif' : 'GAP v${b.gapPackage!['version_no']}'}',
                key: const Key('dataInfo'),
                style: const TextStyle(fontSize: 12, color: KC.muted),
              ),
            ),
        ]),
        const SizedBox(height: 12),
        if (_inst.kind != InstallKind.none) ...[
          _card([
            InkWell(
              key: const Key('installAkun'),
              onTap: _install,
              child: const Padding(
                padding: EdgeInsets.symmetric(horizontal: 16, vertical: 14),
                child: Row(
                  children: [
                    Icon(Icons.add_to_home_screen, size: 20, color: KC.green),
                    SizedBox(width: 12),
                    Expanded(
                      child: Text(
                        'Pasang COCO di layar utama',
                        style: TextStyle(fontSize: 14, fontWeight: FontWeight.w600, color: KC.text),
                      ),
                    ),
                    Icon(Icons.chevron_right, color: KC.muted),
                  ],
                ),
              ),
            ),
          ]),
          const SizedBox(height: 12),
        ],
        if (widget.onLogout != null)
          _card([
            InkWell(
              key: const Key('logout'),
              onTap: widget.onLogout,
              child: const Padding(
                padding: EdgeInsets.symmetric(horizontal: 16, vertical: 14),
                child: Row(
                  children: [
                    Icon(Icons.logout, size: 20, color: KC.error),
                    SizedBox(width: 12),
                    Text(
                      'Keluar',
                      style: TextStyle(fontSize: 14, fontWeight: FontWeight.w600, color: KC.error),
                    ),
                  ],
                ),
              ),
            ),
          ]),
        const Padding(
          padding: EdgeInsets.only(top: 14),
          child: Text(
            'COCO · draft tersimpan di HP sampai diajukan',
            textAlign: TextAlign.center,
            style: TextStyle(fontSize: 12, color: KC.muted),
          ),
        ),
      ],
    );
  }
}

/// Angka ringkas pengajuan sekaligus filter (ketuk = saring, ketuk lagi = semua).
class StatFilterCard extends StatelessWidget {
  const StatFilterCard({super.key, required this.all, required this.flt, required this.onPick});
  final List<HomeItem> all;
  final String flt;
  final ValueChanged<String> onPick;

  @override
  Widget build(BuildContext context) {
    final na = all.where((i) => _needAct(i.st)).length;
    int cnt(String g) => all.where((i) => _group(i.st) == g).length;
    final s = [
      ('act', 'Tindakan', na),
      ('kirim', 'Antrean', cnt('kirim')),
      ('proses', 'Diproses', cnt('proses')),
      ('selesai', 'Selesai', cnt('selesai')),
    ];
    return Container(
      padding: const EdgeInsets.all(4),
      decoration: BoxDecoration(color: const Color(0xFFFAFBFC), borderRadius: BorderRadius.circular(12)),
      child: IntrinsicHeight(
        child: Row(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            for (final (k, full, n) in s) ...[
              if (k != 'act')
                const VerticalDivider(width: 1, thickness: 1, indent: 6, endIndent: 6, color: KC.border2),
              Expanded(
                child: GestureDetector(
                  key: Key('chip-$k'),
                  behavior: HitTestBehavior.opaque,
                  onTap: () => onPick(flt == k ? 'all' : k),
                  child: Container(
                    key: Key('stat-$k'),
                    padding: const EdgeInsets.symmetric(vertical: 6),
                    decoration: BoxDecoration(
                      color: flt == k ? KC.greenSoft : Colors.transparent,
                      borderRadius: BorderRadius.circular(9),
                    ),
                    child: Column(
                      children: [
                        Text(
                          '$n',
                          style: TextStyle(
                            fontSize: 18,
                            height: 1.05,
                            fontWeight: FontWeight.w800,
                            color: k == 'act' && n > 0 ? KC.error : KC.text,
                          ),
                        ),
                        const SizedBox(height: 1),
                        Text(
                          full,
                          semanticsLabel: full,
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          textAlign: TextAlign.center,
                          style: TextStyle(
                            fontSize: 10,
                            height: 1.2,
                            fontWeight: FontWeight.w600,
                            color: flt == k ? KC.green : KC.muted,
                          ),
                        ),
                      ],
                    ),
                  ),
                ),
              ),
            ],
          ],
        ),
      ),
    );
  }
}

/// Daftar pengajuan penuh — dibuka dari "Lihat semua" di Home.
class PengajuanPage extends StatefulWidget {
  const PengajuanPage({
    super.key,
    required this.all,
    required this.now,
    required this.rowBuilder,
    this.initialFilter = 'all',
    this.initialKind,
    this.initialSort = HomeSort.terbaru,
  });
  final List<HomeItem> all;
  final DateTime now;
  final Widget Function(HomeItem item, bool last) rowBuilder;
  final String initialFilter;

  /// Filter/sort yang dibawa dari beranda supaya daftar penuh tidak "mereset" pilihan petugas.
  final ItemKind? initialKind;
  final HomeSort initialSort;

  @override
  State<PengajuanPage> createState() => _PengajuanPageState();
}

class _PengajuanPageState extends State<PengajuanPage> {
  final _q = TextEditingController();
  late String _flt = widget.initialFilter;
  late ItemKind? _kind = widget.initialKind;
  late HomeSort _sort = widget.initialSort;

  @override
  void initState() {
    super.initState();
    _q.addListener(() => setState(() {}));
  }

  @override
  void dispose() {
    _q.dispose();
    super.dispose();
  }

  Map<ItemKind, int> _kindCounts() {
    final m = <ItemKind, int>{};
    for (final i in widget.all) {
      m[i.kind] = (m[i.kind] ?? 0) + 1;
    }
    return m;
  }

  List<HomeItem> get _list {
    final q = _q.text.trim().toLowerCase();
    final base = [
      for (final i in filterHomeItems(widget.all, _flt, kind: _kind))
        if (q.isEmpty || '${i.title} ${i.code} ${i.sub}'.toLowerCase().contains(q)) i,
    ];
    return sortHomeItems(base, _sort);
  }

  @override
  Widget build(BuildContext context) {
    final list = _list;
    final byDay = <String, List<HomeItem>>{};
    for (final i in list) {
      (byDay[dayGroup(i.time, widget.now)] ??= []).add(i);
    }
    final lbl = _filters.firstWhere((f) => f.$1 == _flt).$2;
    return Scaffold(
      appBar: AppBar(
        title: const Text('Pengajuan'),
        actions: [
          Center(
            child: Text(
              '${list.length}/${widget.all.length}',
              style: const TextStyle(fontSize: 12.5, fontWeight: FontWeight.w700),
            ),
          ),
          const SizedBox(width: 14),
        ],
      ),
      body: ListView(
        key: const Key('pengajuanList'),
        padding: const EdgeInsets.fromLTRB(14, 12, 14, 24),
        children: [
          SizedBox(
            height: 42,
            child: TextField(
              key: const Key('homeSearch'),
              controller: _q,
              decoration: InputDecoration(
                hintText: 'Cari petani, kebun, atau nomor',
                isDense: true,
                contentPadding: const EdgeInsets.symmetric(horizontal: 12, vertical: 10),
                prefixIcon: const Icon(Icons.search, size: 20, color: KC.faint),
                hintStyle: const TextStyle(fontSize: 14, color: KC.faint),
                prefixIconConstraints: const BoxConstraints(minWidth: 40),
                suffixIcon: _q.text.isEmpty
                    ? null
                    : IconButton(icon: const Icon(Icons.close, size: 18), onPressed: _q.clear),
              ),
              style: const TextStyle(fontSize: 14),
            ),
          ),
          const SizedBox(height: 10),
          StatFilterCard(all: widget.all, flt: _flt, onPick: (k) => setState(() => _flt = k)),
          const SizedBox(height: 8),
          PengajuanFilterBar(
            kind: _kind,
            sort: _sort,
            counts: _kindCounts(),
            onKind: (k) => setState(() => _kind = k),
            onSort: (v) => setState(() => _sort = v),
          ),
          if (_flt != 'all' || _kind != null || _q.text.isNotEmpty)
            Padding(
              padding: const EdgeInsets.fromLTRB(2, 12, 2, 0),
              child: Row(
                children: [
                  Expanded(
                    child: Text(
                      '${lbl.toUpperCase()} · ${list.length}',
                      style: const TextStyle(
                        fontSize: 11,
                        fontWeight: FontWeight.w800,
                        letterSpacing: .5,
                        color: KC.muted,
                      ),
                    ),
                  ),
                  GestureDetector(
                    key: const Key('resetFilter'),
                    onTap: () {
                      _q.clear();
                      setState(() {
                        _flt = 'all';
                        _kind = null;
                      });
                    },
                    child: const Text(
                      'Hapus filter',
                      style: TextStyle(fontSize: 12, fontWeight: FontWeight.w700, color: KC.green),
                    ),
                  ),
                ],
              ),
            ),
          if (list.isEmpty)
            Padding(
              padding: const EdgeInsets.symmetric(vertical: 34),
              child: Column(
                children: const [
                  Icon(Icons.search_off, size: 38, color: KC.faint),
                  SizedBox(height: 10),
                  Text('Tidak ada yang cocok', style: TextStyle(fontSize: 14, fontWeight: FontWeight.w700, color: KC.text)),
                  SizedBox(height: 3),
                  Text('Coba kata lain atau hapus filter.', style: TextStyle(fontSize: 12.5, color: KC.muted)),
                ],
              ),
            ),
          for (final e in byDay.entries) ...[
            Padding(
              padding: const EdgeInsets.fromLTRB(4, 14, 4, 6),
              child: Text(
                e.key,
                style: const TextStyle(fontSize: 11, fontWeight: FontWeight.w800, letterSpacing: .5, color: KC.muted),
              ),
            ),
            Container(
              decoration: BoxDecoration(
                color: Colors.white,
                borderRadius: BorderRadius.circular(14),
                border: Border.all(color: KC.border2),
              ),
              clipBehavior: Clip.antiAlias,
              child: Column(
                children: [
                  for (var k = 0; k < e.value.length; k++)
                    widget.rowBuilder(e.value[k], k == e.value.length - 1),
                ],
              ),
            ),
          ],
        ],
      ),
    );
  }
}

/// Detail pengajuan: perjalanan (timeline), ringkasan, aksi.
class SubmissionDetailPage extends StatelessWidget {
  const SubmissionDetailPage({
    super.key,
    required this.item,
    required this.account,
    this.onContinue,
    this.onView,
    this.onDelete,
    this.now,
    this.reviewNote = '',
  });
  final HomeItem item;
  final String account;
  final VoidCallback? onContinue;
  final VoidCallback? onView;

  /// Hapus draft ini dari perangkat. Null = tidak bisa dihapus dari layar ini (sudah terkirim /
  /// sedang direview). Owner 2026-11-23: dari halaman ini tombol hapus dulu hanya membawa petugas
  /// kembali ke beranda tanpa menghapus apa pun.
  final Future<void> Function()? onDelete;
  final DateTime? now;

  /// Alasan/keterangan reviewer (`review_note`) — ditampilkan saat kiriman ditolak.
  final String reviewNote;

  @override
  Widget build(BuildContext context) {
    final i = item;
    final (label, tone, desc) = stInfoFor(i.st, subKind(i));
    final lvl = switch (i.st) {
      SubSt.draft => 0,
      SubSt.fail => 1,
      SubSt.rej || SubSt.ok => 3,
      _ => 2,
    };
    final steps = [
      'Disimpan di HP',
      i.st == SubSt.fail ? 'Gagal kirim' : 'Terkirim ke server',
      'Direview',
      i.st == SubSt.rej
          ? 'Ditolak'
          : i.st == SubSt.ok
          ? statusDiterapkanLabel
          : 'Selesai',
    ];
    Color? dot(int j) {
      if (j < lvl) return KC.green;
      if (j == lvl) {
        return switch (i.st) {
          SubSt.rej || SubSt.fail => KC.error,
          SubSt.ok => KC.green,
          SubSt.sidx || SubSt.conflict => KC.warn,
          _ => KC.blue,
        };
      }
      return null;
    }

    final t = now ?? DateTime.now();
    final msg = switch (i.st) {
      SubSt.fail => (
        'Alasan',
        i.note.isEmpty ? 'Buka pengajuan lalu ketuk Ajukan lagi saat ada sinyal.' : i.note,
        true,
      ),
      SubSt.sidx => (
        'Tertahan · SIDX',
        'Petani belum terdaftar di SIDX. Pengajuan disimpan dan diproses setelah petani terdaftar. Tidak perlu diajukan ulang.',
        false,
      ),
      SubSt.conflict => (
        'Tertahan',
        'Reviewer sedang mengecek atau mengoreksi isinya di NocoBase. Tidak perlu diajukan ulang.',
        false,
      ),
      SubSt.rej => (
        'Ditolak',
        reviewNote.isNotEmpty
            ? reviewNote
            : 'Alasan penolakan bisa ditanyakan ke reviewer. Kalau perlu kunjungan ulang, buat pengajuan baru.',
        true,
      ),
      _ => null,
    };
    return Scaffold(
      appBar: AppBar(
        titleSpacing: 0,
        title: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text(i.code),
            Text(
              i.gap ? 'Pengajuan GAP' : 'Pengajuan akuisisi',
              style: const TextStyle(fontSize: 12, fontWeight: FontWeight.w500, color: Color(0xFFCFE8D9)),
            ),
          ],
        ),
      ),
      body: ListView(
        key: const Key('detail'),
        padding: const EdgeInsets.only(bottom: 24),
        children: [
          Container(
            color: Colors.white,
            padding: const EdgeInsets.fromLTRB(18, 16, 18, 14),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  i.title,
                  style: const TextStyle(fontSize: 16, fontWeight: FontWeight.w700, color: KC.text),
                ),
                const SizedBox(height: 4),
                Text(i.sub, style: const TextStyle(fontSize: 13, color: KC.muted)),
                const SizedBox(height: 8),
                Pill(label, tone: tone),
              ],
            ),
          ),
          if (msg != null)
            Container(
              margin: const EdgeInsets.fromLTRB(14, 12, 14, 0),
              padding: const EdgeInsets.all(14),
              decoration: BoxDecoration(
                color: msg.$3 ? KC.errorSoft : KC.warnSoft,
                borderRadius: BorderRadius.circular(14),
              ),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(
                    msg.$1,
                    style: TextStyle(
                      fontSize: 13.5,
                      fontWeight: FontWeight.w700,
                      color: msg.$3 ? const Color(0xFF8E1F1B) : const Color(0xFF7A5C00),
                    ),
                  ),
                  const SizedBox(height: 3),
                  Text(
                    msg.$2,
                    key: const Key('detailMsg'),
                    style: TextStyle(fontSize: 13, color: msg.$3 ? const Color(0xFF8E1F1B) : const Color(0xFF7A5C00)),
                  ),
                ],
              ),
            ),
          FormCard(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                const Text(
                  'PERJALANAN PENGAJUAN',
                  style: TextStyle(fontSize: 12, fontWeight: FontWeight.w700, color: KC.muted, letterSpacing: .6),
                ),
                const SizedBox(height: 12),
                for (var j = 0; j < 4; j++)
                  IntrinsicHeight(
                    child: Row(
                      key: Key('tl-$j'),
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Column(
                          children: [
                            Container(
                              width: 16,
                              height: 16,
                              margin: const EdgeInsets.only(top: 2),
                              decoration: BoxDecoration(
                                shape: BoxShape.circle,
                                color: j < lvl
                                    ? KC.green
                                    : j == lvl && (i.st == SubSt.ok || i.st == SubSt.rej)
                                    ? dot(j)
                                    : Colors.white,
                                border: Border.all(color: dot(j) ?? KC.line, width: 3),
                              ),
                            ),
                            if (j < 3) Expanded(child: Container(width: 2, color: j < lvl ? KC.green : KC.border2)),
                          ],
                        ),
                        const SizedBox(width: 12),
                        Expanded(
                          child: Padding(
                            padding: const EdgeInsets.only(bottom: 14),
                            child: Column(
                              crossAxisAlignment: CrossAxisAlignment.start,
                              children: [
                                Text(
                                  steps[j],
                                  style: TextStyle(
                                    fontSize: 14,
                                    fontWeight: FontWeight.w700,
                                    color: dot(j) == null ? KC.faint : KC.text,
                                  ),
                                ),
                                if (j == 0 || j == lvl)
                                  Text(
                                    j == 0 && lvl > 0 ? timeLabel(i.time, t) : desc,
                                    style: const TextStyle(fontSize: 12.5, color: KC.muted),
                                  ),
                              ],
                            ),
                          ),
                        ),
                      ],
                    ),
                  ),
              ],
            ),
          ),
          FormCard(
            padding: const EdgeInsets.fromLTRB(16, 4, 16, 4),
            child: Column(
              children: [
                KvRow(
                  'Isi',
                  i.gap
                      ? '${i.of > 0 ? '${i.prog}/${i.of}' : i.prog} parameter dijawab'
                      : '${i.prog}/${i.of} langkah terisi',
                ),
                KvRow('Waktu', timeLabel(i.time, t)),
                KvRow('Akun', account),
                KvRow(
                  'Ubah dari HP',
                  i.st == SubSt.draft || i.st == SubSt.fail ? 'Bisa' : 'Tidak bisa · koreksi oleh reviewer',
                ),
              ],
            ),
          ),
        ],
      ),
      bottomNavigationBar: onContinue == null && onView == null && onDelete == null
          ? null
          : SafeArea(
              child: Container(
                padding: const EdgeInsets.fromLTRB(14, 10, 14, 10),
                decoration: const BoxDecoration(
                  color: Colors.white,
                  border: Border(top: BorderSide(color: KC.border2)),
                ),
                child: Column(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    if (onContinue != null)
                      FilledButton.icon(
                        key: const Key('detailContinue'),
                        onPressed: onContinue,
                        icon: Icon(i.st == SubSt.fail ? Icons.send_outlined : Icons.edit_outlined, size: 18),
                        label: Text(i.st == SubSt.fail ? 'Buka & kirim ulang' : 'Lanjutkan isi'),
                      )
                    else if (onView != null)
                      OutlinedButton(
                        key: const Key('detailView'),
                        onPressed: onView,
                        child: const Text('Lihat isi lengkap'),
                      ),
                    if (onDelete != null) ...[
                      const SizedBox(height: 6),
                      TextButton.icon(
                        key: const Key('detailDelete'),
                        onPressed: () async {
                          final nav = Navigator.of(context);
                          await onDelete!();
                          if (nav.mounted) nav.pop();
                        },
                        icon: const Icon(Icons.delete_outline, size: 18),
                        label: const Text('Hapus draft ini dari perangkat'),
                        style: TextButton.styleFrom(foregroundColor: KC.error),
                      ),
                    ],
                  ],
                ),
              ),
            ),
    );
  }
}

/// Pasang COCO di layar utama: Android Chrome → dialog instal bawaan; selain itu
/// panduan langkah. Kembali true bila pengguna menerima dialog instal.
Future<bool> installCoco(BuildContext context, InstallSupport inst) async {
  final p = inst.prompt;
  if (p != null) {
    try {
      return await p();
    } catch (_) {
      /* jatuh ke panduan manual */
    }
  }
  if (!context.mounted) return false;
  Widget step(int n, IconData ic, String t) => Padding(
    padding: const EdgeInsets.symmetric(vertical: 7),
    child: Row(
      children: [
        Container(
          width: 26,
          height: 26,
          alignment: Alignment.center,
          decoration: const BoxDecoration(color: KC.green, shape: BoxShape.circle),
          child: Text(
            '$n',
            style: const TextStyle(color: Colors.white, fontWeight: FontWeight.w700, fontSize: 13),
          ),
        ),
        const SizedBox(width: 12),
        Icon(ic, size: 22, color: KC.green),
        const SizedBox(width: 10),
        Expanded(
          child: Text(t, style: const TextStyle(fontSize: 14, height: 1.3, color: KC.text)),
        ),
      ],
    ),
  );
  final steps = switch (inst.kind) {
    InstallKind.iosOther => [
      step(1, Icons.content_copy, 'Salin alamat COCO ini, lalu buka di Safari.'),
      step(2, Icons.ios_share, 'Di Safari ketuk tombol Bagikan (kotak dengan panah ke atas).'),
      step(3, Icons.add_box_outlined, 'Pilih "Tambahkan ke Layar Utama", lalu "Tambah".'),
    ],
    InstallKind.android => [
      step(1, Icons.more_vert, 'Ketuk menu titik tiga di kanan atas browser.'),
      step(2, Icons.add_to_home_screen, 'Pilih "Instal aplikasi" atau "Tambahkan ke layar utama".'),
    ],
    _ => [
      step(1, Icons.ios_share, 'Ketuk tombol Bagikan di bawah layar Safari (kotak dengan panah ke atas).'),
      step(2, Icons.add_box_outlined, 'Gulir lalu pilih "Tambahkan ke Layar Utama".'),
      step(3, Icons.check_circle_outline, 'Ketuk "Tambah". Buka COCO dari ikon hijau di layar utama.'),
    ],
  };
  await showKSheet<void>(
    context,
    (c) => SheetFrame(
      title: 'Pasang COCO di layar utama',
      tall: false,
      child: Padding(
        padding: const EdgeInsets.fromLTRB(16, 4, 16, 16),
        child: Column(
          key: const Key('installGuide'),
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            ...steps,
            const SizedBox(height: 8),
            const Text(
              'Setelah terpasang, selalu buka COCO dari ikon itu supaya data offline tetap tersimpan.',
              style: TextStyle(fontSize: 12.5, color: KC.muted),
            ),
            const SizedBox(height: 12),
            FilledButton(onPressed: () => Navigator.pop(c), child: const Text('Mengerti')),
          ],
        ),
      ),
    ),
  );
  return false;
}
