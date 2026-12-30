import 'dart:async';
import 'dart:convert';

import 'package:flutter/foundation.dart' show kIsWeb;
import 'package:flutter/material.dart';

import 'app_env.dart';
import 'app_update.dart' show checkUpdate, updateBaseUrl;
import 'acquisition_rules.dart';
import 'bundle_send.dart' show bundleAttachFiles, bundleAttachPetaniDocs;
import 'bundle_store.dart';
import 'app_shell.dart';
import 'calon_petani.dart';
import 'doc_slots.dart';
import 'draft_store_io.dart' if (dart.library.js_interop) 'draft_store_web.dart';
import 'evidence.dart';
import 'form_kit.dart';
export 'home_page.dart' show HomePage;
import 'lookups.dart';
import 'polygon_editor.dart';
import 'kebun_geo.dart' show KebunGeo, evaluateGeo, geoLabel, mergeGeo, overlapJson, polygonOverlaps, readKebunGeo;
import 'server.dart';
import 'session.dart';
import 'theme.dart';
import 'tile_cache.dart';

/// Prototipe lapangan: login NocoBase staging, data kerja offline, kirim ke
/// `mobile_submission`. Tanpa login, menu tetap jalan dengan data contoh.
void main() => runApp(const CocoaFieldApp());

abstract class DraftStore {
  Future<String?> read(String owner);
  Future<void> write(String owner, String value);
}

/// Parses fixture longitude,latitude lines; not a replacement for server validation.
List<List<double>> parsePolygonVertices(String input) {
  final vertices = <List<double>>[];
  for (final line in input.split('\n')) {
    if (line.trim().isEmpty) continue;
    final parts = line.split(',');
    if (parts.length != 2) throw const FormatException('Gunakan lng,lat per baris');
    final lon = double.tryParse(parts[0].trim());
    final lat = double.tryParse(parts[1].trim());
    if (lon == null || lat == null || !lon.isFinite || !lat.isFinite ||
        lon < -180 || lon > 180 || lat < -90 || lat > 90) {
      throw const FormatException('Koordinat di luar lon/lat EPSG:4326');
    }
    vertices.add([lon, lat]);
  }
  if (vertices.length < 3) throw const FormatException('Minimal 3 titik');
  if (vertices.first[0] != vertices.last[0] ||
      vertices.first[1] != vertices.last[1]) {
    vertices.add([...vertices.first]);
  }
  double twiceArea = 0;
  for (var i = 0; i < vertices.length - 1; i++) {
    twiceArea += vertices[i][0] * vertices[i + 1][1] -
        vertices[i + 1][0] * vertices[i][1];
  }
  if (twiceArea.abs() <= 1e-12) {
    throw const FormatException('Luas polygon nol atau titik segaris');
  }
  return vertices;
}

/// B3b-style strict crossing: intersecting non-adjacent edges need review.
/// This is an early local warning, not full topology validation.
bool polygonNeedsReview(List<List<double>> closedRing) {
  final open = List<List<double>>.of(closedRing);
  if (open.length > 1 && open.first[0] == open.last[0] &&
      open.first[1] == open.last[1]) {
    open.removeLast();
  }
  if (open.length < 4 || open.any((point) => point.length != 2)) return false;
  double orient(List<double> a, List<double> b, List<double> c) =>
      (b[0] - a[0]) * (c[1] - a[1]) -
      (b[1] - a[1]) * (c[0] - a[0]);
  for (var i = 0; i < open.length; i++) {
    for (var j = i + 1; j < open.length; j++) {
      if (j - i <= 1 || (i == 0 && j == open.length - 1)) continue;
      final a = open[i], b = open[(i + 1) % open.length];
      final c = open[j], d = open[(j + 1) % open.length];
      if (orient(a, b, c) * orient(a, b, d) < 0 &&
          orient(c, d, a) * orient(c, d, b) < 0) {
        return true;
      }
    }
  }
  return false;
}

class AcquisitionDraft {
  const AcquisitionDraft({
    this.petani = '', this.kampung = '', this.tahun = '', this.jenis = '',
    this.polygon = const [], this.polygonInput = '',
    this.clientSubmissionId = '', this.evidence = const [],
    this.petaniId = '', this.kampungId = '', this.jenisId = '',
    this.notes = '', this.keterangan = '',
    this.petaniMode = 'sidx', this.calonPetaniId = '', this.savedAt = '', this.geo,
    this.asBundle = false, this.taskId = '',
  });
  /// Owner 2026-11-17: pilihan ini dipindah ke AWAL form (bukan tombol di akhir) supaya petugas
  /// sadar sejak awal. `true` = kebun ini dikumpulkan sebagai bundle (semua bagian, satu ACC).
  final bool asBundle;
  /// Fase C (doc 195, keputusan owner 2026-11-23): `dop_task.id` bila pengajuan ini dibuka DARI task
  /// DOP. Ikut terkirim sebagai `dop_task_id`; server memvalidasi task itu dan menutupnya
  /// otomatis (`DONE_AUTO`) begitu pengajuan diterima. Kosong = pengajuan biasa dari Beranda.
  final String taskId;
  /// Lokasi pengisi saat simpan (validasi kehadiran, owner 2026-11-11), dinilai
  /// terhadap polygon draft ini; dikirim sebagai `geo_check` (kebun_geo.dart).
  final Map<String, dynamic>? geo;
  /// Waktu simpan terakhir (ISO). Draft lama: kosong.
  final String savedAt;
  /// `sidx` = petani terdaftar (lookup); `baru` = calon petani (draft
  /// pendaftaran SIDX, disimpan terpisah, dirujuk lewat [calonPetaniId]).
  final String petaniMode;
  final String calonPetaniId;
  /// ID master yang dipilih (kosong = teks bebas, belum cocok master).
  /// Petani belum cocok SIDX tetap boleh jadi draft/pengajuan (doc 100),
  /// promosi ditahan server. Kampung & jenis lahan wajib dari master (B3b).
  final String petaniId;
  final String kampungId;
  final String jenisId;
  /// B3b `notes` (Catatan kebun) dan `keterangan` (catatan audit akuisisi).
  final String notes;
  final String keterangan;
  final String petani;
  final String kampung;
  /// Tahun (`2023`) atau tanggal (`2023-03-14`), sama seperti B3b.
  final String tahun;
  final String jenis;
  final List<List<double>> polygon;
  /// Raw fixture text only; not GeoJSON and not ready for submission.
  final String polygonInput;
  /// UUID v4 dibuat sekali saat draft pertama disimpan; tidak pernah diganti.
  final String clientSubmissionId;
  /// Manifest evidence (file fisik di [EvidenceStore], per draft).
  final List<EvidenceFile> evidence;

  factory AcquisitionDraft.fromJson(Map<String, dynamic> json) {
    final rawPolygon = json['polygon'];
    final coordinates = <List<double>>[];
    if (rawPolygon is List) {
      for (final point in rawPolygon) {
        if (point is List && point.length == 2 && point.every((x) => x is num)) {
          coordinates.add([...(point.map((x) => (x as num).toDouble()))]);
        }
      }
    }
    return AcquisitionDraft(
      petani: json['petani'] is String ? json['petani'] as String : '',
      kampung: json['kampung'] is String ? json['kampung'] as String : '',
      tahun: json['tahun'] is String ? json['tahun'] as String : '',
      jenis: json['jenis'] is String ? json['jenis'] as String : '',
      polygonInput: json['polygonInput'] is String ? json['polygonInput'] as String : '',
      polygon: coordinates,
      clientSubmissionId: json['clientSubmissionId'] is String &&
              uuidV4Pattern.hasMatch(json['clientSubmissionId'] as String)
          ? json['clientSubmissionId'] as String : '',
      petaniId: _str(json['petaniId']), kampungId: _str(json['kampungId']),
      jenisId: _str(json['jenisId']),
      notes: _str(json['notes']), keterangan: _str(json['keterangan']),
      petaniMode: json['petaniMode'] == 'baru' ? 'baru' : 'sidx',
      asBundle: json['asBundle'] == true,
      taskId: json['taskId'] is String ? json['taskId'] as String : '',
      calonPetaniId: _str(json['calonPetaniId']), savedAt: _str(json['savedAt']),
      geo: json['geo'] is Map ? (json['geo'] as Map).cast<String, dynamic>() : null,
      evidence: json['evidence'] is List
          ? [
              for (final e in json['evidence'] as List)
                ?EvidenceFile.fromJson(e),
            ].where((e) => !docPetaniCategories.contains(e.category)).take(evMaxFiles).toList()
          : const [],
    );
  }

  static String _str(Object? v) => v is String ? v : '';

  Map<String, dynamic> toJson() => {
    'petani': petani, 'kampung': kampung, 'tahun': tahun, 'jenis': jenis,
    'petaniId': petaniId, 'kampungId': kampungId, 'jenisId': jenisId,
    'notes': notes, 'keterangan': keterangan,
    'petaniMode': petaniMode, 'calonPetaniId': calonPetaniId, 'asBundle': asBundle, 'taskId': taskId,
    'polygon': polygon, 'polygonInput': polygonInput,
    'clientSubmissionId': clientSubmissionId, 'savedAt': savedAt,
    'evidence': [for (final e in evidence) e.toJson()],
    'geo': ?geo,
  };

  TanamResult tanam([DateTime? today]) => parseTanam(tahun, today: today);

  StreamCandidate streamCandidate([DateTime? today]) =>
      deriveStream(tanam(today), today: today);

  double? get areaHa => polygon.length >= 4 ? ringAreaHa(polygon) : null;

  bool get readyToSubmit {
    if (petani.trim().isEmpty || kampungId.isEmpty || jenisId.isEmpty ||
        !tanam().filled || (tanam().year ?? tanam().date!.year) < 1900) {
      return false;
    }
    // Polygon OPSIONAL di HP (owner 2026-11-19): kosong = tetap sah diajukan.
    // Kalau ada titiknya, geometri tetap harus sah (server masih mewajibkan).
    if (polygon.isEmpty) return true;
    if (polygon.length < 4) {
      return false;
    }
    if (polygon.any((p) => p.length != 2 || p.any((v) => !v.isFinite) ||
        p[0] < -180 || p[0] > 180 || p[1] < -90 || p[1] > 90)) {
      return false;
    }
    if (polygon.first[0] != polygon.last[0] ||
        polygon.first[1] != polygon.last[1]) {
      return false;
    }
    double twiceArea = 0;
    for (var i = 0; i < polygon.length - 1; i++) {
      twiceArea += polygon[i][0] * polygon[i + 1][1] -
          polygon[i + 1][0] * polygon[i][1];
    }
    // B3b: luas dibulatkan ke hektar harus > 0.
    return twiceArea.abs() > 1e-12 && ringAreaHa(polygon) > 0;
  }
}

/// Akar app: menentukan server (produksi / demo) sebelum shell dibuat.
///
/// Satu APK untuk semua (owner 2026-11-14). Mode demo tidak dipilih lewat
/// dropdown; harus dibuka dengan kode akses di layar login, selalu bergaris
/// peringatan, dan mati sendiri setelah [demoMaxAge] atau bila `version.json`
/// mengirim `demo_allowed: false`.
class CocoaFieldApp extends StatefulWidget {
  const CocoaFieldApp({super.key, this.transport, this.store, this.now, this.demoAllowedCheck});

  /// Transport tetap (tes/e2e). Null = dibuat dari env aktif.
  final ApiTransport? transport;

  /// Store dasar tanpa prefix env. Null = secure storage platform.
  final DraftStore? store;

  final DateTime Function()? now;

  /// Cek kill switch (`version.json` → `demo_allowed`). Null = baca file rilis.
  final Future<bool> Function()? demoAllowedCheck;

  @override
  State<CocoaFieldApp> createState() => _CocoaFieldAppState();
}

class _CocoaFieldAppState extends State<CocoaFieldApp> {
  late final DraftStore _base = widget.store ?? platformDraftStore();
  CocoEnv? _env;
  DateTime Function() get _now => widget.now ?? DateTime.now;

  @override
  void initState() {
    super.initState();
    _boot();
  }

  Future<void> _boot() async {
    var env = envSwitchable ? await readEnv(_base) : CocoEnv.prod;
    if (env == CocoEnv.demo) {
      // Auto-exit: HP jangan "kelupaan" di server demo.
      final since = await readEnvSince(_base);
      if (since != null && demoExpired(since, _now().toUtc())) env = CocoEnv.prod;
      // Kill switch rilis (offline / file rusak = tetap boleh).
      if (env == CocoEnv.demo && !await _demoAllowed()) env = CocoEnv.prod;
      if (env == CocoEnv.prod) await writeEnv(_base, CocoEnv.prod);
    }
    if (!mounted) return;
    setState(() => _env = env);
  }

  /// `demo_allowed` dibaca dari `version.json` yang sama dengan cek update.
  Future<bool> _demoAllowed() async {
    final cek = widget.demoAllowedCheck;
    if (cek != null) return cek();
    if (updateBaseUrl.isEmpty) return true;
    try {
      final r = await HttpApiTransport(updateBaseUrl, timeout: const Duration(seconds: 8)).send('GET', 'version.json');
      if (r.status != 200) return true;
      return demoAllowedFrom(r.body);
    } catch (_) {
      return true;
    }
  }

  Future<bool> _unlockDemo(String code) async {
    if (!envSwitchable || !demoCodeOk(code)) return false;
    await writeEnv(_base, CocoEnv.demo, now: _now());
    if (!mounted) return true;
    setState(() => _env = CocoEnv.demo);
    return true;
  }

  Future<void> _exitDemo() async {
    await writeEnv(_base, CocoEnv.prod);
    if (!mounted) return;
    setState(() => _env = CocoEnv.prod);
  }

  @override
  Widget build(BuildContext context) {
    final env = _env;
    final base = cocoInspectionStaging ? CocoEnv.demo : (env ?? CocoEnv.prod);
    appEnvTag = base.id;
    return MaterialApp(
      title: 'COCO',
      theme: kakaoTheme(),
      home: env == null
          ? const Scaffold(body: Center(child: CircularProgressIndicator()))
          : EnvScopedHost(
              key: ValueKey(base),
              env: base,
              store: EnvScopedStore(_base, base),
              transport: widget.transport ?? HttpApiTransport(baseFor(base)),
              onUnlockDemo: cocoInspectionStaging ? null : _unlockDemo,
              onExitDemo: cocoInspectionStaging ? null : _exitDemo),
    );
  }
}

/// Shell + fitur update. Dipisah supaya `key` per env benar-benar membuat ulang
/// AppShell (transport & store ikut berganti saat mode demo dibuka/ditutup).
class EnvScopedHost extends StatelessWidget {
  const EnvScopedHost({super.key, required this.env, required this.store, required this.transport,
      this.onUnlockDemo, this.onExitDemo});

  final CocoEnv env;
  final DraftStore store;
  final ApiTransport transport;
  final Future<bool> Function(String code)? onUnlockDemo;
  final Future<void> Function()? onExitDemo;

  @override
  Widget build(BuildContext context) => AppShell(
        store: store,
        transport: transport,
        mapSaver: saveEsriTile,
        mapReady: offlineTilesReady,
        env: env,
        onUnlockDemo: onUnlockDemo,
        onExitDemo: onExitDemo,
        // PWA update sendiri lewat service worker; cek APK hanya di Android & bila URL rilis diisi.
        updateCheck: cocoInspectionStaging || kIsWeb || updateBaseUrl.isEmpty
            ? null
            : () => checkUpdate(HttpApiTransport(updateBaseUrl, timeout: const Duration(seconds: 10)), base: updateBaseUrl),
      );
}

/// Folder lampiran yang masih dirujuk draft akuisisi tersimpan.
///
/// Dulu fungsi ini ada di dalam halaman sebagai `_liveIds`. Dinaikkan ke top-level supaya bisa
/// diuji langsung dan supaya aturan "folder mana yang boleh dihapus" terbaca jelas.
///
/// PENTING: daftar ini TIDAK memuat folder milik bundel — lihat [bundleEvidenceIds]. Pemanggil
/// harus menggabungkan keduanya, kalau tidak lampiran yang sudah pindah ke bundel akan dihapus
/// sebelum sempat diunggah saat "Ajukan bundel" (doc 208 §M2/M3/M4).
Set<String> acquisitionLiveIds(List<AcquisitionDraft> drafts, List<CalonPetani> calon) => {
  for (final d in drafts) if (d.clientSubmissionId.isNotEmpty) d.clientSubmissionId,
  for (final c in calon) c.id,
};

/// Folder lampiran yang masih dirujuk bundel yang belum terkirim.
///
/// Bundel LOKAL/ditolak masih menyimpan lampiran di HP (belum pernah diunggah), jadi folder-folder
/// itu harus tetap dianggap hidup sampai bundel benar-benar terkirim. Setelah terkirim
/// (`MENUNGGU_ACC`), isinya sudah ada di server — rujukan lokalnya boleh dilepas.
Set<String> bundleEvidenceIds(List<KebunBundle> bundles) => {
  for (final b in bundles)
    if (b.status != BundleStatus.menungguAcc) ...[
      ...b.evidenceDirs,
      // Evidence milik bundel sendiri disimpan di folder id bundel (mis. saat Monev diisi dari hub
      // bundel). Dulu ini tidak pernah disebut, jadi serap Monev/GAP pun kehilangan filenya.
      b.localId,
    ],
};

/// Semua folder lampiran yang tidak boleh dibersihkan.
Set<String> liveEvidenceIds(List<AcquisitionDraft> drafts, List<CalonPetani> calon,
        List<KebunBundle> bundles) =>
    {...acquisitionLiveIds(drafts, calon), ...bundleEvidenceIds(bundles)};

class AcquisitionDraftPage extends StatefulWidget {
  const AcquisitionDraftPage({
    super.key, required this.owner, required this.store,
    this.location = const GeolocatorSource(), this.mapTiles = true,
    this.picker = const PlatformEvidencePicker(),
    this.evidenceStore = const AppDirEvidenceStore(),
    this.lookups = const FixtureLookups(),
    this.submit, this.user, this.openIndex, this.startNew = false, this.startHere = false,
    this.initialBundle = false,
    this.initialPetaniId = '', this.initialPetani = '', this.initialKampungId = '', this.initialKampung = '',
    this.initialTaskId = '',
  });
  /// Target task DOP Akuisisi (doc/owner 2026-11-20): draft baru langsung terisi petani & kampung
  /// dari task, supaya "Kerjakan" dari Tugas saya tidak minta petugas memilih ulang.
  final String initialPetaniId, initialPetani, initialKampungId, initialKampung;
  /// Fase C (doc 195): task DOP yang membuka form ini — diteruskan ke draft (`taskId`) lalu ke
  /// payload sebagai `dop_task_id`. Kosong = dibuka dari Beranda.
  final String initialTaskId;
  /// Mode yang sudah dipilih di layar awal ([AcqModePage]). Form menyesuaikan tombolnya, jadi
  /// pilihan tidak ditanyakan dua kali.
  final bool initialBundle;
  /// Dari Peta kebun "Ajukan kebun baru di lokasi ini": draft baru + saran kampung dari GPS.
  final bool startHere;
  /// Dari beranda: buka draft ke-[openIndex], atau mulai draft baru.
  final int? openIndex;
  final bool startNew;
  final String owner;
  final DraftStore store;
  final LocationSource location;
  /// Tests disable network tiles.
  final bool mapTiles;
  final EvidencePicker picker;
  final EvidenceStore evidenceStore;
  final LookupSource lookups;
  /// Null = belum login, tombol ajukan tidak muncul.
  final SubmitService? submit;
  final SessionUser? user;
  @override
  State<AcquisitionDraftPage> createState() => _AcquisitionDraftPageState();
}

class _AcquisitionDraftPageState extends State<AcquisitionDraftPage> {
  final _petani = TextEditingController();
  final _kampung = TextEditingController();
  final _tahun = TextEditingController();
  final _jenis = TextEditingController();
  final _polygonInput = TextEditingController();
  final _notes = TextEditingController();
  final _keterangan = TextEditingController();
  String _petaniId = '', _kampungId = '', _jenisId = '';
  String _petaniMode = 'sidx';
  /// Pilihan di step awal: kebun ini bundle atau pengajuan biasa.
  bool _asBundle = false;
  bool _modePinned = false;
  // Calon petani (petani baru) yang sedang diedit di form.
  final _cpNama = TextEditingController();
  final _cpHp = TextEditingController();
  final _cpNik = TextEditingController();
  final _cpKampung = TextEditingController();
  String _cpId = '', _cpJk = '', _cpKampungId = '';
  bool _cpKampungGps = false;
  String _cpKampungHint = '', _kampungHint = '';
  List<EvidenceFile> _cpDocs = [];
  List<CalonPetani> _calon = [];
  bool _locating = false;
  /// Boundary kebun lain dari sinkron terakhir (cek overlap).
  List<KebunGeo> _neighbors = const [];
  /// Evidence di form (belum tentu tersimpan). File fisik sudah disalin.
  List<EvidenceFile> _evidence = [];
  /// ID draft di form; dibuat saat evidence pertama / simpan pertama.
  String _draftId = '';
  bool _picking = false;
  List<AcquisitionDraft> _drafts = [];
  int? _activeIndex;
  String _message = '';
  bool _loading = true;
  bool _saving = false;
  int _step = 0;
  final _visited = <int>{};
  bool _showCoords = false;

  @override
  void initState() {
    super.initState();
    // Kartu kelengkapan ikut teks yang diketik.
    _polygonInput.addListener(_refresh);
    _petani.addListener(_refresh);
    for (final c in [_cpNama, _cpHp, _cpNik]) { c.addListener(_refresh); }
    // Mode yang dipilih di layar awal (AcqModePage) mengikat sejak form dibuka — jangan menunggu
    // `_showDraft`, karena form baru tidak selalu melewatinya.
    _modePinned = widget.initialBundle;
    _asBundle = widget.initialBundle;
    _load();
  }

  @override
  void didUpdateWidget(covariant AcquisitionDraftPage oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.owner != widget.owner || oldWidget.store != widget.store) {
      _clear();
      _load();
    }
  }

  void _refresh() { if (mounted) setState(() {}); }

  void _clear() {
    _petani.clear(); _kampung.clear(); _tahun.clear(); _jenis.clear();
    _polygonInput.clear(); _notes.clear(); _keterangan.clear();
    _petaniId = ''; _kampungId = ''; _jenisId = '';
    _evidence = [];
    _draftId = '';
    _calon = [];
    _fillCalon(null);
    _petaniMode = 'sidx';
    _asBundle = false;
    _drafts = [];
    _activeIndex = null;
    _message = '';
    _loading = true;
  }

  Future<void> _load() async {
    final owner = widget.owner;
    final u = widget.user;
    if (u != null) {
      try {
        final (k, _) = await readKebunGeo(widget.store, u.id);
        if (mounted) _neighbors = k;
      } catch (_) { /* tanpa boundary: tetap bisa menggambar */ }
    }
    try {
      _calon = decodeCalon(await widget.store.read('calon:$owner'));
      final value = await widget.store.read(owner);
      if (!mounted || widget.owner != owner) return;
      if (value != null) {
        final data = jsonDecode(value) as Map<String, dynamic>;
        if (data['drafts'] is List) {
          _drafts = (data['drafts'] as List)
              .map((item) => AcquisitionDraft.fromJson(item as Map<String, dynamic>))
              .toList();
          final selected = data['activeIndex'];
          _activeIndex = selected is int && selected >= 0 && selected < _drafts.length
              ? selected : (_drafts.isEmpty ? null : 0);
        } else {
          // Draft lama sebelum daftar multi-draft tetap dapat dibaca.
          _drafts = [AcquisitionDraft.fromJson(data)];
          _activeIndex = 0;
        }
        if (_activeIndex != null) _showDraft(_drafts[_activeIndex!]);
      }
      final oi = widget.openIndex;
      if (widget.startNew || widget.startHere) {
        _activeIndex = null;
        _showDraft(widget.startNew && (widget.initialPetaniId.isNotEmpty || widget.initialTaskId.isNotEmpty)
            ? AcquisitionDraft(petaniId: widget.initialPetaniId, petani: widget.initialPetani,
                kampungId: widget.initialKampungId, kampung: widget.initialKampung,
                taskId: widget.initialTaskId)
            : const AcquisitionDraft());
        if (widget.startHere) {
          _message = 'Draft baru di lokasi Anda · belum disimpan';
          WidgetsBinding.instance.addPostFrameCallback((_) { if (mounted) _suggestKampung(petani: false); });
        }
      } else if (oi != null && oi >= 0 && oi < _drafts.length) {
        _activeIndex = oi;
        _showDraft(_drafts[oi]);
      }
      // Hanya setelah baca sukses: buang folder lampiran yatim (draft baru
      // yang tak pernah disimpan / sisa hapus yang gagal).
      // Bundel yang belum terkirim ikut menyebut foldernya — kalau tidak, lampiran yang sudah
      // pindah ke bundel terhapus sebelum sempat diunggah saat "Ajukan bundel".
      List<KebunBundle> bundles = const [];
      if (u != null) {
        try {
          bundles = await BundleStore(store: widget.store, userId: u.id).load();
        } catch (_) { /* tanpa daftar bundel: tetap bersihkan yang jelas yatim */ }
      }
      widget.evidenceStore.removeOrphans(_liveIds(_drafts, _calon, bundles)).catchError((_) {});
    } catch (_) {
      if (mounted && widget.owner == owner) _message = 'Draft tidak bisa dibaca di perangkat ini';
    } finally {
      if (mounted && widget.owner == owner) setState(() => _loading = false);
    }
  }

  void _showDraft(AcquisitionDraft draft) {
    _petani.text = draft.petani;
    _kampung.text = draft.kampung;
    _tahun.text = draft.tahun;
    _jenis.text = draft.jenis;
    _polygonInput.text = draft.polygonInput;
    _notes.text = draft.notes; _keterangan.text = draft.keterangan;
    _petaniId = draft.petaniId; _kampungId = draft.kampungId; _jenisId = draft.jenisId;
    _evidence = List.of(draft.evidence);
    _draftId = draft.clientSubmissionId;
    _petaniMode = draft.petaniMode;
    // Mode yang sudah dipilih di layar awal mengikat isi form: kalau petugas memilih bundle, form
    // langsung dalam keadaan bundle dan pilihannya tidak ditanyakan lagi.
    _modePinned = widget.initialBundle;
    _asBundle = _modePinned ? true : draft.asBundle;
    _kampungHint = '';
    _fillCalon(draft.petaniMode == 'baru'
        ? _calon.where((c) => c.id == draft.calonPetaniId).firstOrNull : null);
  }

  void _fillCalon(CalonPetani? c) {
    _cpId = c?.id ?? '';
    _cpNama.text = c?.nama ?? ''; _cpHp.text = c?.hp ?? ''; _cpNik.text = c?.nik ?? '';
    _cpJk = c?.jk ?? '';
    _cpKampung.text = c?.kampung ?? ''; _cpKampungId = c?.kampungId ?? '';
    _cpKampungGps = c?.kampungDariGps ?? false; _cpKampungHint = '';
    _cpDocs = List.of(c?.dokumen ?? const []);
  }

  CalonPetani get _formCalon => CalonPetani(
    id: _cpId.isEmpty ? null : _cpId,
    nama: _cpNama.text.trim(), hp: normalizeHp(_cpHp.text) ?? _cpHp.text.trim(),
    nik: _cpNik.text.trim(), jk: _cpJk,
    kampung: _cpKampung.text.trim(), kampungId: _cpKampungId, kampungDariGps: _cpKampungGps,
    dokumen: List.of(_cpDocs),
    createdAt: _calon.where((c) => c.id == _cpId).firstOrNull?.createdAt,
  );

  bool get _cpEmpty => _cpNama.text.trim().isEmpty && _cpHp.text.trim().isEmpty &&
      _cpNik.text.trim().isEmpty && _cpDocs.isEmpty;

  /// Semua lampiran pengajuan ini (batas total 8 berlaku lintas bagian).
  List<EvidenceFile> get _allFiles => [..._evidence, if (_petaniMode == 'baru') ..._cpDocs];

  Future<void> _suggestKampung({required bool petani, GpsFix? at}) async {
    if (_locating) return;
    setState(() { _locating = true; _message = at == null ? 'Membaca lokasi…' : ''; });
    try {
      final fix = at ?? await widget.location.current();
      final s = nearestKampung(widget.lookups.kampung, fix.lat, fix.lng);
      if (!mounted) return;
      setState(() {
        if (s == null) {
          _message = 'Tidak ada kampung terdekat (≤10 km) di data · pilih manual';
          return;
        }
        final hint = 'Saran dari ${at == null ? 'lokasi sekarang' : 'polygon'} '
            '(±${s.km.toStringAsFixed(1)} km) · bisa diganti';
        if (petani) {
          _cpKampung.text = s.item.label; _cpKampungId = s.item.id;
          _cpKampungGps = true; _cpKampungHint = hint;
        } else {
          _kampung.text = s.item.label; _kampungId = s.item.id; _kampungHint = hint;
        }
        _message = '';
      });
    } on LocationUnavailable catch (e) {
      if (mounted) setState(() => _message = '${e.message} · pilih kampung manual');
    } catch (_) {
      if (mounted) setState(() => _message = 'Lokasi tidak terbaca · pilih kampung manual');
    } finally {
      if (mounted) setState(() => _locating = false);
    }
  }

  void _setPetaniMode(String m) {
    setState(() => _petaniMode = m);
    if (m == 'baru' && _cpKampungId.isEmpty) _suggestKampung(petani: true);
  }

  Future<void> _pickDoc(String category, {required bool camera, required bool petani}) async {
    if (_picking || _saving) return;
    setState(() { _picking = true; _message = ''; });
    if (petani && _cpId.isEmpty) _cpId = newClientSubmissionId();
    if (!petani && _draftId.isEmpty) _draftId = newClientSubmissionId();
    final r = await pickOneDocument(picker: widget.picker, store: widget.evidenceStore,
        draftId: petani ? _cpId : _draftId, category: category, existing: _allFiles, camera: camera);
    if (!mounted) return;
    setState(() {
      _picking = false;
      _message = r.message;
      if (r.file != null) {
        if (petani) { _cpDocs = [..._cpDocs, r.file!]; } else { _evidence = [..._evidence, r.file!]; }
      }
    });
  }

  void _removeDoc(EvidenceFile f) => setState(() {
    _cpDocs = _cpDocs.where((e) => e.id != f.id).toList();
    _evidence = _evidence.where((e) => e.id != f.id).toList();
    _message = '${categoryLabel(f.category)} dilepas · simpan draft supaya tersimpan';
  });

  AcquisitionDraft get _formDraft => AcquisitionDraft(
    petani: _petani.text.trim(), kampung: _kampung.text.trim(),
    tahun: _tahun.text.trim(), jenis: _jenis.text.trim(),
    polygonInput: _polygonInput.text,
    petaniId: _petaniId, kampungId: _kampungId, jenisId: _jenisId,
    notes: _notes.text.trim(), keterangan: _keterangan.text.trim(),
    petaniMode: _petaniMode, asBundle: _asBundle,
  );

  /// Apa yang masih kurang supaya draft bisa diajukan (cerminan B3b
  /// kbValidateAcq). Polygon dibaca dari teks form, belum tentu tersimpan.
  List<String> get _missingItems {
    final tanam = parseTanam(_tahun.text);
    // Polygon opsional di HP (owner 2026-11-19): kosong BUKAN kekurangan.
    // Kalau petugas sudah mengisi tapi belum sah, tetap ditandai supaya bisa diperbaiki.
    var polyOk = true;
    if (_polygonInput.text.trim().isNotEmpty) {
      try {
        final ring = parsePolygonVertices(_polygonInput.text);
        polyOk = ringAreaHa(ring) > 0;
      } on FormatException {
        polyOk = false;
      }
    }
    return [
      if (_petaniMode == 'sidx' && _petani.text.trim().isEmpty) 'Petani',
      if (_petaniMode == 'baru')
        ...calonPetaniMissing(nama: _cpNama.text, hp: _cpHp.text, nik: _cpNik.text),
      if (_kampungId.isEmpty) 'Kampung kebun (pilih dari daftar)',
      if (!tanam.filled) 'Tahun tanam${tanam.error == null ? '' : ' (format salah)'}',
      if (_jenisId.isEmpty) 'Jenis lahan (pilih dari daftar)',
      if (!polyOk) 'Polygon kebun (isi belum sah)',
    ];
  }

  double? get _activeArea =>
      _activeIndex == null ? null : _drafts[_activeIndex!].areaHa;

  bool get _activeNeedsReview => _activeIndex != null &&
      (polygonNeedsReview(_drafts[_activeIndex!].polygon) ||
          polygonOverlaps(_drafts[_activeIndex!].polygon, _neighbors).isNotEmpty);

  bool get _hasUnsavedChanges {
    final saved = _activeIndex == null
        ? const AcquisitionDraft() : _drafts[_activeIndex!];
    if (_asBundle != saved.asBundle) return true;
    if (_petaniMode != saved.petaniMode) return true;
    if (_petaniMode == 'baru') {
      final sc = _calon.where((c) => c.id == saved.calonPetaniId).firstOrNull;
      final f = _formCalon;
      if (sc == null ? !_cpEmpty
          : f.id != sc.id || f.nama != sc.nama || f.hp != sc.hp || f.nik != sc.nik || f.jk != sc.jk ||
            f.kampungId != sc.kampungId || f.kampung != sc.kampung ||
            f.dokumen.map((e) => e.id).join(',') != sc.dokumen.map((e) => e.id).join(',')) {
        return true;
      }
    }
    return (_petaniMode == 'sidx' && _formDraft.petani != saved.petani) ||
        _formDraft.kampung != saved.kampung ||
        _formDraft.tahun != saved.tahun ||
        _formDraft.jenis != saved.jenis ||
        _formDraft.polygonInput != saved.polygonInput ||
        _formDraft.petaniId != saved.petaniId ||
        _formDraft.kampungId != saved.kampungId ||
        _formDraft.jenisId != saved.jenisId ||
        _formDraft.notes != saved.notes.trim() ||
        _formDraft.keterangan != saved.keterangan.trim() ||
        _evidence.map((e) => e.id).join(',') !=
            saved.evidence.map((e) => e.id).join(',');
  }

  Future<bool> _confirmDiscard() async {
    if (!_hasUnsavedChanges) return true;
    return await showDialog<bool>(
      context: context,
      builder: (context) => AlertDialog(
        title: const Text('Perubahan belum disimpan'),
        content: const Text('Buang perubahan pada form saat ini?'),
        actions: [
          TextButton(onPressed: () => Navigator.pop(context, false),
              child: const Text('Batal')),
          TextButton(onPressed: () => Navigator.pop(context, true),
              child: const Text('Buang perubahan')),
        ],
      ),
    ) ?? false;
  }

  Future<void> _newDraft() async {
    if (_saving || !await _confirmDiscard() || !mounted) return;
    setState(() {
      _activeIndex = null;
      _showDraft(const AcquisitionDraft());
      _message = 'Draft baru · belum disimpan';
    });
  }

  void _preview(EvidenceFile f, {required bool petani}) => showEvidencePreview(context, f,
      widget.evidenceStore.read(petani ? _cpId : _draftId, f).catchError((_) => null));

  /// Folder lampiran yang masih dirujuk draft & bundel tersimpan.
  static Set<String> _liveIds(List<AcquisitionDraft> drafts, List<CalonPetani> calon,
          [List<KebunBundle> bundles = const []]) =>
      liveEvidenceIds(drafts, calon, bundles);

  Future<void> _deleteDraft() async {
    final i = _activeIndex;
    if (i == null || _saving) return;
    final d = _drafts[i];
    final cp = d.petaniMode == 'baru'
        ? _calon.where((c) => c.id == d.calonPetaniId).firstOrNull : null;
    // Petani baru ikut dihapus hanya kalau tidak dipakai draft kebun lain.
    final cpShared = cp != null && _drafts.any((x) => x != d && x.calonPetaniId == cp.id);
    final files = d.evidence.length + (cp != null && !cpShared ? cp.dokumen.length : 0);
    final ok = await showDialog<bool>(context: context, builder: (c) => AlertDialog(
      title: const Text('Hapus draft?'),
      content: Text([
        '"${d.petani.trim().isEmpty ? 'Draft ${i + 1}' : d.petani}" dihapus dari perangkat'
            '${files > 0 ? ' beserta $files lampiran' : ''}.',
        if (cp != null) cpShared
            ? 'Data petani baru tetap disimpan karena dipakai draft kebun lain.'
            : 'Data petani baru ${cp.nama} ikut dihapus.',
        'Tidak bisa dibatalkan.',
      ].join('\n\n')),
      actions: [
        TextButton(onPressed: () => Navigator.pop(c, false), child: const Text('Batal')),
        TextButton(key: const Key('confirmDelete'), onPressed: () => Navigator.pop(c, true),
            child: const Text('Hapus')),
      ],
    ));
    if (ok != true || !mounted) return;
    final owner = widget.owner;
    final nextDrafts = [..._drafts]..removeAt(i);
    final nextCalon = cp == null || cpShared ? _calon : _calon.where((c) => c.id != cp.id).toList();
    setState(() => _saving = true);
    try {
      // Draft kebun dulu, baru calon: tidak pernah ada rujukan ke calon hilang.
      await widget.store.write(owner, jsonEncode({
        'drafts': nextDrafts.map((x) => x.toJson()).toList(),
        'activeIndex': -1,
      }));
      if (!identical(nextCalon, _calon)) await widget.store.write('calon:$owner', encodeCalon(nextCalon));
      widget.evidenceStore.removeOrphans(_liveIds(nextDrafts, nextCalon)).catchError((_) {});
      if (mounted && widget.owner == owner) {
        setState(() {
          _drafts = nextDrafts; _calon = nextCalon; _activeIndex = null;
          _showDraft(const AcquisitionDraft());
          _message = 'Draft dihapus';
        });
      }
    } catch (_) {
      if (mounted) setState(() => _message = 'Gagal menghapus draft');
    } finally {
      if (mounted) setState(() => _saving = false);
    }
  }

  Future<void> _selectDraft(int index) async {
    if (_saving || !await _confirmDiscard() || !mounted) return;
    setState(() {
      _activeIndex = index;
      _showDraft(_drafts[index]);
      _message = '';
    });
  }

  bool get _activeSent => _activeIndex != null && widget.submit != null &&
      widget.submit!.isSent(_drafts[_activeIndex!].clientSubmissionId);

  /// Jadikan draft ini bundel kebun baru: kebun + bagian lain diajukan SEKALI.
  ///
  /// Bedanya dengan "Ajukan": jalur biasa mengirim akuisisi saja, dan petugas harus menunggu ACC
  /// sebelum bisa mengisi GAP/Monev. Bundel membiarkan semuanya diisi dulu (bahkan offline), lalu
  /// dikirim sebagai satu pengajuan.
  Future<void> _makeBundle() async {
    final u = widget.user;
    if (u == null || _saving) return;
    // Simpan dulu supaya isian terbaru ikut.
    if (_activeIndex == null || _hasUnsavedChanges) {
      await _save();
      if (!mounted || _activeIndex == null || _hasUnsavedChanges) return;
    }
    final miss = _missingItems;
    if (miss.isNotEmpty) {
      setState(() => _message = 'Belum lengkap: ${miss.join(', ')}');
      return;
    }
    final d = _drafts[_activeIndex!];
    final cp = d.petaniMode == 'baru' ? _calon.where((c) => c.id == d.calonPetaniId).firstOrNull : null;
    final now = DateTime.now().toUtc().toIso8601String();
    // Akuisisi disusun dengan penyusun payload yang SAMA dengan jalur biasa; evidence belum
    // di-upload (bundel harus bisa dibuat offline). Supaya tidak hilang, tiap file dicatat di bundel
    // dan diberi placeholder yang nanti ditukar jadi id server saat "Ajukan bundel" (doc 208 §M2).
    final localId = '$bundleIdPrefix${newClientSubmissionId()}';
    final kerangka = newBundle(
      localId: localId,
      acquisition: const {},
      now: now,
      // Folder evidence draft ini diserahkan ke bundel. Draft-nya dihapus di bawah, jadi tanpa
      // rujukan ini `removeOrphans` akan menghapus foto kebun sebelum sempat diunggah.
      evidenceDirs: [if (d.clientSubmissionId.isNotEmpty) d.clientSubmissionId, if (cp != null) cp.id],
    );
    final ph = <String, int>{
      ...bundleAttachFiles(kerangka, d.clientSubmissionId, d.evidence),
      // Dokumen petani (KTP/KK/foto) dicatat lewat `bundleAttachPetaniDocs` — helper ini yang
      // menandai metadata sebagai dokumen petani, syarat `bundlePetaniRefs` menemukannya saat Ajukan
      // (berkas diunggah ke `petani_dokumen_files`, bukan `attachments`, doc 213). Placeholder-nya
      // masuk ke kunci `petani_file_id` lewat `evJsonPetani`, jadi `attachment_id` tetap angka.
      if (cp != null) ...bundleAttachPetaniDocs(kerangka, cp.id, cp.dokumen),
    };
    final up = {
      for (final f in [...d.evidence, if (cp != null) ...cp.dokumen])
        if (ph.containsKey(f.id)) f.id: {'id': ph[f.id]},
    };
    final acq = acquisitionPayload(d, cp, up, user: u,
        overlap: overlapJson(polygonOverlaps(d.polygon, _neighbors)));
    final b = newBundle(
      localId: localId,
      acquisition: acq,
      now: now,
      evidenceDirs: kerangka.evidenceDirs,
      attachmentMeta: kerangka.attachmentMeta,
    );
    await BundleStore(store: widget.store, userId: u.id).put(b);
    // Draft akuisisi dihapus: isinya sudah pindah ke bundel, dan draft akuisisi yatim akan
    // memunculkan dua jalur untuk kebun yang sama.
    final next = [for (final x in _drafts) if (x.clientSubmissionId != d.clientSubmissionId) x];
    await widget.store.write(widget.owner, jsonEncode({
      'drafts': [for (final x in next) x.toJson()], 'savedAt': now,
    }));
    if (!mounted) return;
    setState(() {
      _drafts = next;
      _activeIndex = null;
      _showDraft(next.isEmpty ? AcquisitionDraft() : next.first);
    });
    // Owner 2026-11-17: setelah bundle dibuat, LANGSUNG lanjut ke hub kunjungan — bukan kembali ke
    // Home lalu petugas disuruh mencari sendiri. Yang dikembalikan adalah id bundle supaya pemanggil
    // (Home) yang membuka hub: di sana sudah ada paket GAP, daftar kebun, dan jalur Monev/GAP.
    Navigator.pop(context, b.localId);
  }

  Future<void> _submitDraft() async {
    final svc = widget.submit, user = widget.user;
    if (svc == null || user == null || _saving) return;
    // Ajukan langsung dari langkah terakhir: simpan dulu kalau ada perubahan.
    if (_activeIndex == null || _hasUnsavedChanges) {
      await _save();
      if (!mounted || _activeIndex == null || _hasUnsavedChanges) return;
    }
    final i = _activeIndex!;
    if (_missingItems.isNotEmpty) {
      setState(() => _message = 'Belum lengkap: ${_missingItems.join(', ')}');
      return;
    }
    final d = _drafts[i];
    final cp = d.petaniMode == 'baru' ? _calon.where((c) => c.id == d.calonPetaniId).firstOrNull : null;
    final ok = await showDialog<bool>(context: context, builder: (c) => AlertDialog(
      title: const Text('Ajukan ke server?'),
      content: Text('${d.petani} · ${d.kampung}\n${d.evidence.length} evidence kebun akan di-upload. '
      '${cp == null || cp.dokumen.isEmpty ? '' : '${cp.dokumen.length} dokumen petani (KTP/KK/foto) juga ikut di-upload. '}'
      'Setelah terkirim draft tidak bisa diubah.'),
      actions: [
        TextButton(onPressed: () => Navigator.pop(c, false), child: const Text('Batal')),
        TextButton(key: const Key('confirmSubmit'), onPressed: () => Navigator.pop(c, true), child: const Text('Ajukan')),
      ],
    ));
    if (ok != true || !mounted) return;
    setState(() { _saving = true; _message = 'Mengirim…'; });
    try {
      final up = await svc.uploadAll([
        for (final f in d.evidence) (d.clientSubmissionId, f),
      ], widget.evidenceStore, progress: (a, n) {
        if (mounted) setState(() => _message = 'Upload evidence $a/$n…');
      });
      // Dokumen petani lewat jalurnya sendiri; gagal unggah = pengajuan tidak dikirim.
      if (cp != null && cp.dokumen.isNotEmpty) {
        if (mounted) setState(() => _message = 'Upload dokumen petani…');
        up.addAll(await svc.uploadPetaniDocs([
          for (final f in cp.dokumen) (cp.id, f),
        ], widget.evidenceStore, submissionId: d.clientSubmissionId));
      }
      await svc.submit(id: d.clientSubmissionId, kind: 'ACQUISITION',
          payload: acquisitionPayload(d, cp, up, user: user,
              overlap: overlapJson(polygonOverlaps(d.polygon, _neighbors))), capturedAt: DateTime.now().toUtc().toIso8601String());
      if (mounted) setState(() => _message = 'Terkirim · menunggu review');
    } on ApiException catch (e) {
      if (mounted) {
        setState(() => _message = e is ApiOffline
            ? 'Belum terkirim: ${e.message}. Draft aman, coba lagi saat ada sinyal.'
            : 'Belum terkirim: ${e.message}');
      }
    } finally {
      if (mounted) setState(() => _saving = false);
    }
  }

  Future<void> _searchOnline(String query) async {
    final lk = widget.lookups;
    if (lk is! ServerLookups) return;
    final q = query.trim();
    if (q.length < 3) {
      setState(() => _message = 'Ketik minimal 3 huruf nama, atau NIK lengkap');
      return;
    }
    setState(() => _message = 'Mencari di server…');
    List<LookupItem> rows;
    try {
      rows = await lk.searchPetaniOnline(q);
    } on ApiException catch (e) {
      if (mounted) setState(() => _message = 'Cari online gagal: ${e.message}');
      return;
    }
    if (!mounted) return;
    setState(() => _message = rows.isEmpty ? 'Tidak ditemukan di server' : '');
    if (rows.isEmpty) return;
    final it = await showDialog<LookupItem>(context: context, builder: (c) => SimpleDialog(
      title: Text('Hasil server (${rows.length})'),
      children: [for (final r in rows) SimpleDialogOption(key: Key('online-${r.id}'),
          onPressed: () => Navigator.pop(c, r),
          child: ListTile(contentPadding: EdgeInsets.zero, title: Text(r.label),
              subtitle: Text([if (r.hint.isNotEmpty) r.hint, if (r.code.isNotEmpty) r.code].join(' · '))))],
    ));
    if (it == null || !mounted) return;
    setState(() { _petani.text = it.label; _petaniId = it.id; _petaniMode = 'sidx'; });
  }

  /// GPS saat simpan → `geo_check` (status relatif ke polygon draft; tanpa polygon = NO_BOUNDARY).
  /// Lokasi TIDAK boleh menahan penyimpanan/pengajuan.
  ///
  /// Batas waktu dipasang di sini juga — bukan hanya di [GeolocatorSource] — supaya sumber lokasi
  /// apa pun (termasuk plugin yang salah satuan waktu) tidak bisa membuat form menggantung dengan
  /// `_saving = true`, yang membuat tombol Ajukan mati tanpa penjelasan.
  static const _locTimeout = Duration(seconds: 30);

  Future<Map<String, dynamic>> _captureHere(List<List<double>> polygon) async {
    GpsFix? fix;
    var err = '';
    try {
      fix = await widget.location.current().timeout(_locTimeout);
    } on LocationUnavailable catch (e) {
      err = e.message;
    } on TimeoutException {
      err = 'Lokasi belum didapat · coba lagi di tempat terbuka';
    } catch (_) {
      err = 'Lokasi tidak didapat';
    }
    final t = polygon.length >= 4
        ? [KebunGeo(id: '', code: 'kebun baru', petani: '', stream: '', kampungId: '', rings: [polygon])]
        : const <KebunGeo>[];
    return evaluateGeo(fix: fix, err: err, targets: t, now: DateTime.now());
  }

  static String _geoText(Map<String, dynamic>? g) =>
      g?['status'] == 'NO_BOUNDARY' ? 'Lokasi Anda tercatat' : geoLabel(g).text.replaceFirst('kebun', 'polygon kebun');

  Future<void> _save() async {
    if (_saving || _loading) return;
    if (_activeSent) {
      setState(() => _message = 'Draft ini sudah diajukan, tidak bisa diubah');
      return;
    }
    final owner = widget.owner;
    List<List<double>> polygon = const [];
    var invalidPolygon = false;
    if (_polygonInput.text.trim().isNotEmpty) {
      try {
        polygon = parsePolygonVertices(_polygonInput.text);
      } on FormatException {
        // Simpan teks draft apa adanya, tetapi jangan bentuk geometri palsu.
        invalidPolygon = true;
      }
    }
    if (_draftId.isEmpty) _draftId = newClientSubmissionId();
    CalonPetani? calon;
    if (_petaniMode == 'baru' && !_cpEmpty) {
      if (_cpId.isEmpty) _cpId = newClientSubmissionId();
      calon = _formCalon;
    }
    // Lokasi pengisi (tidak memblokir): dinilai terhadap polygon draft ini.
    final prevGeo = _activeIndex == null ? null : _drafts[_activeIndex!].geo;
    var geo = prevGeo;
    if (widget.user != null) {
      setState(() { _saving = true; _message = 'Menyimpan & mengecek lokasi…'; });
      geo = mergeGeo(prevGeo, await _captureHere(polygon));
      // Reset dulu: `return` di sini keluar sebelum blok try/finally di bawah, dan dulu
      // meninggalkan `_saving = true` selamanya (tombol mati, form seperti loading terus).
      if (!mounted || widget.owner != owner) {
        if (mounted) setState(() => _saving = false);
        return;
      }
    }
    final draft = AcquisitionDraft(
      geo: geo,
      petani: calon?.nama ?? (_petaniMode == 'baru' ? '' : _petani.text), kampung: _kampung.text,
      petaniMode: _petaniMode, calonPetaniId: calon?.id ?? '',
      asBundle: _asBundle,
      tahun: _tahun.text, jenis: _jenis.text,
      polygonInput: _polygonInput.text, polygon: polygon,
      clientSubmissionId: _draftId, evidence: List.of(_evidence),
      petaniId: _petaniId, kampungId: _kampungId, jenisId: _jenisId,
      notes: _notes.text, keterangan: _keterangan.text,
      savedAt: DateTime.now().toIso8601String(),
    );
    final tanamError = draft.tanam().error;
    setState(() { _saving = true; _message = ''; });
    try {
      final nextDrafts = List<AcquisitionDraft>.of(_drafts);
      final nextIndex = _activeIndex ?? nextDrafts.length;
      if (nextIndex == nextDrafts.length) {
        nextDrafts.add(draft);
      } else {
        nextDrafts[nextIndex] = draft;
      }
      final nextCalon = calon == null ? _calon
          : [for (final c in _calon) if (c.id != calon.id) c, calon];
      // Calon petani ditulis dulu: draft kebun tidak pernah merujuk ID yang
      // belum tersimpan.
      if (calon != null) await widget.store.write('calon:$owner', encodeCalon(nextCalon));
      await widget.store.write(owner, jsonEncode({
        'drafts': nextDrafts.map((item) => item.toJson()).toList(),
        'activeIndex': nextIndex,
      }));
      // Manifest sudah tersimpan; bersihkan file yang tidak dipakai di
      // belakang. Gagal = hanya sisa file yatim, draft tetap benar.
      widget.evidenceStore
          .prune(draft.clientSubmissionId, {for (final e in draft.evidence) e.id})
          .catchError((_) {});
      if (calon != null) {
        widget.evidenceStore.prune(calon.id, {for (final e in calon.dokumen) e.id}).catchError((_) {});
      }
      if (mounted && widget.owner == owner) {
        setState(() {
          _calon = nextCalon;
          if (_petaniMode == 'sidx') _fillCalon(null);
          _drafts = nextDrafts;
          _activeIndex = nextIndex;
          final notes = <String>[
            if (invalidPolygon) 'titik polygon belum valid'
            else if (polygonNeedsReview(polygon)) 'polygon perlu review',
            if (tanamError != null) 'tahun tanam: $tanamError',
          ];
          _message = '${notes.isEmpty
              ? 'Draft tersimpan di perangkat'
              : 'Draft tersimpan di perangkat · ${notes.join(' · ')}'}${geo == null ? '' : '\n${_geoText(geo)}'}';
        });
      }
    } catch (_) {
      if (mounted && widget.owner == owner) {
        setState(() => _message = 'Gagal menyimpan draft di perangkat');
      }
    } finally {
      if (mounted && widget.owner == owner) setState(() => _saving = false);
    }
  }

  Future<void> _addEvidence({required bool camera}) async {
    if (_picking || _saving) return;
    final docs = _evidence.where((e) => e.category == catDokumentasi).length;
    final room = [dokumentasiMax - docs, evMaxFiles - _allFiles.length].reduce((a, b) => a < b ? a : b);
    if (room <= 0) {
      setState(() => _message = docs >= dokumentasiMax
          ? 'Maksimal $dokumentasiMax file dokumentasi kegiatan'
          : 'Maksimal $evMaxFiles file per pengajuan');
      return;
    }
    setState(() { _picking = true; _message = ''; });
    final rejected = <String>[];
    var added = 0;
    try {
      final picked = camera
          ? [?await widget.picker.camera()]
          : await widget.picker.files(max: room);
      if (_draftId.isEmpty) _draftId = newClientSubmissionId();
      for (final p in picked) {
        try {
          final f = validateEvidence(rawName: p.name, bytes: p.bytes,
              existing: _allFiles, source: camera ? 'camera' : 'file');
          await widget.evidenceStore.put(_draftId, f, p.bytes);
          _evidence = [..._evidence, f];
          added++;
        } on EvidenceRejected catch (e) {
          rejected.add(e.message);
        }
      }
    } catch (_) {
      rejected.add(camera ? 'Kamera tidak bisa dibuka' : 'File tidak bisa dibuka');
    } finally {
      if (mounted) {
        setState(() {
          _picking = false;
          _message = [
            if (added > 0) '$added dokumentasi ditambah · simpan draft supaya tersimpan',
            ...rejected,
          ].join('\n');
        });
      }
    }
  }

  void _removeEvidence(EvidenceFile f) => setState(() {
        _evidence = _evidence.where((e) => e.id != f.id).toList();
        _message = '${f.name} dilepas · simpan draft supaya tersimpan';
      });


  @override
  void dispose() {
    _petani.dispose(); _kampung.dispose(); _tahun.dispose(); _jenis.dispose();
    _notes.dispose(); _keterangan.dispose();
    _polygonInput.dispose();
    for (final c in [_cpNama, _cpHp, _cpNik, _cpKampung]) { c.dispose(); }
    super.dispose();
  }

  bool get _canAddDokumentasi =>
      _evidence.where((e) => e.category == catDokumentasi).length < dokumentasiMax &&
      _allFiles.length < evMaxFiles;

  // ---------------- form 5 langkah (mockup s1, opsi B) ----------------

  static const _stepLabels = ['Petani', 'Kebun', 'Batas', 'Foto', 'Ajukan'];
  static const _stepTitles = ['Petani & lokasi', 'Data kebun', 'Batas kebun (opsional)', 'Foto & dokumen', 'Periksa & ajukan'];

  /// Kekurangan per langkah (0 petani, 1 kebun, 2 batas). Teks sama dengan
  /// [_missingItems].
  int _stepOf(String m) => m.startsWith('Tahun') || m.startsWith('Jenis') ? 1
      : m.startsWith('Polygon') ? 2 : 0;
  List<String> _missingAt(int step) => _missingItems.where((m) => _stepOf(m) == step).toList();

  StepState2 _stepState(int j) {
    if (j == 4) return StepState2.none;
    if (j == 3) return _visited.contains(3) ? StepState2.ok : StepState2.none;
    if (_missingAt(j).isEmpty) return StepState2.ok;
    return _visited.contains(j) && j != _step ? StepState2.warn : StepState2.none;
  }

  void _go(int j) {
    FocusScope.of(context).unfocus();
    setState(() { _visited.add(_step); _step = j; _message = ''; });
  }

  Future<void> _openDrafts() async {
    final pick = await showKSheet<int>(context, (c) => SheetFrame(
      title: 'Draft akuisisi di HP',
      tall: false,
      child: ListView(shrinkWrap: true, children: [
        ListTile(
          key: const Key('newDraft'),
          leading: const Icon(Icons.add, color: KC.green),
          title: const Text('Draft baru', style: TextStyle(color: KC.green, fontWeight: FontWeight.w600)),
          onTap: () => Navigator.pop(c, -1),
        ),
        if (_drafts.isEmpty)
          const Padding(padding: EdgeInsets.fromLTRB(18, 8, 18, 20),
              child: Text('Belum ada draft tersimpan.', key: Key('draftsEmpty'), style: TextStyle(color: KC.text2))),
        for (var i = 0; i < _drafts.length; i++)
          ListTile(
            key: Key('draft-$i'),
            selected: i == _activeIndex,
            selectedTileColor: KC.greenSoft,
            title: Text(_drafts[i].petani.trim().isEmpty
                ? 'Draft ${i + 1} (belum bernama)'
                : _drafts[i].petaniMode == 'baru' ? '${_drafts[i].petani} · petani baru' : _drafts[i].petani),
            subtitle: Text([
              if (_drafts[i].kampung.isNotEmpty) _drafts[i].kampung,
              if (_drafts[i].areaHa != null) '${_drafts[i].areaHa!.toStringAsFixed(2)} ha',
            ].join(' · ')),
            trailing: widget.submit?.isSent(_drafts[i].clientSubmissionId) ?? false
                ? const Pill('terkirim', tone: PillTone.info) : const Pill('draft'),
            onTap: () => Navigator.pop(c, i),
          ),
        const SizedBox(height: 12),
      ]),
    ));
    if (pick == null || !mounted) return;
    if (pick < 0) {
      await _newDraft();
    } else {
      await _selectDraft(pick);
    }
    if (mounted) setState(() { _step = 0; _visited.clear(); });
  }

  Future<void> _pickPetani() async {
    final it = await showKSheet<LookupItem>(context, (c) => PickSheet(
      title: 'Pilih petani',
      hintText: 'Cari nama atau NIK',
      keyPrefix: 'opt',
      selectedId: _petaniId,
      emptyText: widget.lookups is ServerLookups
          ? 'Tidak ada di data kampung kamu. Coba cari di server, atau tambah petani baru.'
          : 'Tidak ada petani dengan nama/NIK itu di daftar.',
      search: (q) => widget.lookups.searchPetani(q),
      footer: (c, q) => Column(mainAxisSize: MainAxisSize.min, crossAxisAlignment: CrossAxisAlignment.stretch, children: [
        if (widget.lookups is ServerLookups && q.trim().length >= 3) ...[
          TextButton.icon(key: const Key('searchOnline'),
              onPressed: () => Navigator.pop(c, LookupItem('__server__', q.trim())),
              icon: const Icon(Icons.cloud_outlined), label: Text('Cari "${q.trim()}" di server')),
          const SizedBox(height: 6),
        ],
        OutlinedButton.icon(
          key: const Key('addPetaniBaru'),
          style: OutlinedButton.styleFrom(foregroundColor: KC.green, side: const BorderSide(color: KC.green, width: 1.5)),
          onPressed: () => Navigator.pop(c, LookupItem('__new__', q.trim())),
          icon: const Icon(Icons.person_add_alt),
          label: Text(q.trim().isEmpty ? 'Tambah petani baru' : 'Tambah petani baru "${q.trim()}"',
              overflow: TextOverflow.ellipsis),
        ),
      ]),
    ));
    if (it == null || !mounted) return;
    if (it.id == '__server__') return _searchOnline(it.label);
    if (it.id == '__new__') {
      if (_cpNama.text.trim().isEmpty && it.label.isNotEmpty && !RegExp(r'^\d+$').hasMatch(it.label)) {
        _cpNama.text = it.label;
      }
      _setPetaniMode('baru');
      return;
    }
    setState(() { _petani.text = it.label; _petaniId = it.id; _petaniMode = 'sidx'; });
  }

  Future<void> _pickKampung({required bool petani}) async {
    final it = await showKSheet<LookupItem>(context, (c) => PickSheet(
      title: petani ? 'Kampung tempat tinggal' : 'Kampung kebun',
      hintText: 'Cari kampung',
      selectedId: petani ? _cpKampungId : _kampungId,
      emptyText: 'Kampung tidak ada di daftar',
      search: (q) => widget.lookups.kampung.where((k) => k.matches(q)).toList(),
    ));
    if (it == null || !mounted) return;
    setState(() {
      if (petani) {
        _cpKampung.text = it.label; _cpKampungId = it.id; _cpKampungGps = false; _cpKampungHint = '';
      } else {
        _kampung.text = it.label; _kampungId = it.id; _kampungHint = '';
      }
    });
  }

  Future<void> _pickTanam() async {
    final v = await showKSheet<String>(context, (_) => TanamSheet(value: _tahun.text, today: DateTime.now()));
    if (v != null && mounted) setState(() => _tahun.text = v);
  }

  Widget _kampungField({required bool petani}) {
    final label = petani ? _cpKampung.text : _kampung.text;
    final id = petani ? _cpKampungId : _kampungId;
    final hint = petani ? _cpKampungHint : _kampungHint;
    final pt = !petani && _petaniMode == 'sidx' && _petaniId.isNotEmpty
        ? widget.lookups.searchPetani(_petani.text, limit: 50).where((p) => p.id == _petaniId).firstOrNull : null;
    return FieldBlock(children: [
      FieldLabel(petani ? 'Kampung tempat tinggal' : 'Kampung kebun', required: !petani, optional: petani),
      PickTile(key: Key(petani ? 'cpKampung' : 'kampung'), placeholder: 'Pilih kampung',
          value: label, ok: id.isNotEmpty, error: label.isNotEmpty && id.isEmpty,
          onTap: () => _pickKampung(petani: petani)),
      Row(children: [
        Expanded(child: Text(
          hint.isNotEmpty ? hint
              : label.isNotEmpty && id.isEmpty ? 'Pilih kampung dari daftar'
              : pt != null && pt.hint.isNotEmpty && id.isEmpty ? 'Petani terdaftar di ${pt.hint}. Kampung kebun boleh berbeda.'
              : '',
          key: Key(petani ? 'cpKampungHint' : 'kampungHint'),
          style: TextStyle(fontSize: 12, color: label.isNotEmpty && id.isEmpty ? KC.error : KC.muted))),
        TextButton.icon(
          key: Key(petani ? 'cpKampungGps' : 'kampungGps'),
          onPressed: _locating ? null : () {
            // Kampung kebun: pakai titik polygon pertama bila ada, supaya
            // saran mengikuti lokasi kebun, bukan posisi petugas.
            GpsFix? at;
            if (!petani) {
              try {
                final ring = parsePolygonVertices(_polygonInput.text);
                if (ring.isNotEmpty) at = GpsFix(ring.first[1], ring.first[0], 0);
              } on FormatException { at = null; }
            }
            _suggestKampung(petani: petani, at: at);
          },
          icon: const Icon(Icons.my_location, size: 18),
          label: const Text('Dari lokasi'),
        ),
      ]),
    ]);
  }

  Widget _docTiles(List<DocCategory> cats, List<EvidenceFile> files, {required bool petani}) =>
      Column(children: [
        for (final (n, c) in cats.indexed)
          DocSlotRow(
            code: c.code, label: c.label, busy: _picking || _saving, last: n == cats.length - 1,
            icon: c.code == 'ktp' ? Icons.badge_outlined : c.code == 'foto_petani'
                ? Icons.face_outlined : Icons.description_outlined,
            file: files.where((e) => e.category == c.code).firstOrNull,
            bytes: () => widget.evidenceStore.read(petani ? _cpId : _draftId,
                files.firstWhere((e) => e.category == c.code)).catchError((_) => null),
            onTap: () => _preview(files.firstWhere((e) => e.category == c.code), petani: petani),
            onRemove: _saving ? null : () => _removeDoc(files.firstWhere((e) => e.category == c.code)),
            onPick: (cam) => _pickDoc(c.code, camera: cam, petani: petani),
          ),
      ]);

  /// Satu tombol tambah dokumentasi → pilih kamera atau file (F1).
  Future<void> _addEvidenceMenu() async {
    final cam = await showKSheet<bool>(context, (c) => SheetFrame(title: 'Tambah dokumentasi', tall: false,
        child: Column(mainAxisSize: MainAxisSize.min, children: [
          ListTile(key: const Key('evCamera'), leading: const Icon(Icons.photo_camera_outlined, color: KC.green),
              title: const Text('Ambil foto'), onTap: () => Navigator.pop(c, true)),
          ListTile(key: const Key('evFile'), leading: const Icon(Icons.attach_file, color: KC.green),
              title: const Text('Pilih file (foto / PDF)'), onTap: () => Navigator.pop(c, false)),
          const SizedBox(height: 12),
        ])));
    if (cam != null) await _addEvidence(camera: cam);
  }

  Widget _petaniBaru() {
    final dup = _cpNama.text.trim().length >= 3
        ? widget.lookups.searchPetani(_cpNama.text.trim(), limit: 5)
            .where((p) => p.label.toLowerCase() == _cpNama.text.trim().toLowerCase()).firstOrNull
        : null;
    return Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
      Row(children: [
        const Icon(Icons.person_add_alt, color: KC.green),
        const SizedBox(width: 8),
        const Expanded(child: Text('Petani baru', style: TextStyle(fontSize: 15, fontWeight: FontWeight.w700))),
        TextButton(key: const Key('cpCancel'), onPressed: () => _setPetaniMode('sidx'),
            child: const Text('Pilih dari daftar')),
      ]),
      const Padding(
        padding: EdgeInsets.only(bottom: 12),
        child: Text('Belum ada di data SIDX. Pengajuan tetap bisa dikirim, kebun diproses setelah petani terdaftar.',
            style: TextStyle(fontSize: 12, color: KC.warn)),
      ),
      if (_calon.isNotEmpty && _cpId.isEmpty)
        Align(alignment: Alignment.centerLeft, child: TextButton.icon(
          key: const Key('cpPakai'),
          icon: const Icon(Icons.history),
          label: Text('Pakai petani baru yang sudah diisi (${_calon.length})'),
          onPressed: () async {
            final c = await showKSheet<CalonPetani>(context, (ctx) => SheetFrame(
              title: 'Petani baru tersimpan', tall: false,
              child: ListView(shrinkWrap: true, children: [
                for (final c in _calon.reversed)
                  ListTile(key: Key('cp-${c.id}'), onTap: () => Navigator.pop(ctx, c),
                      title: Text(c.nama), subtitle: Text('${c.hp}${c.kampung.isEmpty ? '' : ' · ${c.kampung}'}')),
                const SizedBox(height: 12),
              ]),
            ));
            if (c != null && mounted) setState(() => _fillCalon(c));
          },
        )),
      FieldBlock(children: [
        const FieldLabel('Nama lengkap', required: true),
        TextFormField(key: const Key('cpNama'), controller: _cpNama,
            textCapitalization: TextCapitalization.words,
            decoration: InputDecoration(hintText: 'Sesuai KTP',
                errorText: _cpNama.text.isNotEmpty && _cpNama.text.trim().length < 3 ? 'Minimal 3 huruf' : null)),
        if (dup != null)
          Hint('Ada petani bernama sama di daftar${dup.hint.isEmpty ? '' : ' (${dup.hint})'}. Pakai yang terdaftar kalau orangnya sama.',
              color: KC.warn),
      ]),
      FieldBlock(children: [
        const FieldLabel('Nomor HP', required: true),
        TextFormField(key: const Key('cpHp'), controller: _cpHp, keyboardType: TextInputType.phone,
            decoration: InputDecoration(hintText: '0812…', errorText: hpError(_cpHp.text))),
      ]),
      FieldBlock(children: [
        const FieldLabel('NIK', optional: true),
        TextFormField(key: const Key('cpNik'), controller: _cpNik, keyboardType: TextInputType.number,
            maxLength: 16,
            decoration: InputDecoration(hintText: '16 angka', counterText: '', errorText: nikError(_cpNik.text))),
        if (nikError(_cpNik.text) == null) const Hint('Kalau ada, mempercepat pencocokan ke SIDX.'),
      ]),
      FieldBlock(children: [
        const FieldLabel('Jenis kelamin', optional: true),
        KDropdown<String>(key: const Key('cpJk'), value: _cpJk.isEmpty ? null : _cpJk, hint: 'Pilih',
            items: const [('L', 'Laki-laki'), ('P', 'Perempuan')],
            onChanged: (v) => setState(() => _cpJk = v)),
      ]),
      _kampungField(petani: true),
      FieldBlock(children: [
        const FieldLabel('Dokumen identitas', optional: true),
        _docTiles(docPetani, _cpDocs, petani: true),
        const Hint('Terpisah dari foto kebun. Hanya terlihat oleh reviewer.'),
      ]),
    ]);
  }

  /// Pilihan di AWAL form (owner 2026-11-17): bundle atau pengajuan biasa.
  ///
  /// Ditaruh di atas, bukan sebagai tombol di akhir, karena pilihannya mengubah alur:
  /// - biasa  : akuisisi diajukan sendiri; GAP/Monev baru bisa diisi setelah kebun di-ACC.
  /// - bundle : semua bagian diisi dulu (termasuk offline), lalu SATU pengajuan, satu ACC.
  /// Kalau pilihan ini tersembunyi di akhir, petugas baru sadar setelah terlanjur mengisi.
  Widget _bundleChoice() => Column(
    key: const Key('bundleChoice'),
    crossAxisAlignment: CrossAxisAlignment.stretch,
    children: [
      const Text('Kebun ini untuk apa?', style: TextStyle(fontSize: 15, fontWeight: FontWeight.w700)),
      const Padding(
        padding: EdgeInsets.only(top: 4, bottom: 10),
        child: Text('Menentukan cara pengajuannya, bukan isinya.', style: TextStyle(fontSize: 12, color: KC.muted)),
      ),
      _bundleOption(
        key: const Key('bundleChoiceNo'), on: !_asBundle,
        onTap: () => setState(() => _asBundle = false),
        title: 'Pengajuan biasa',
        sub: 'Kebun sudah ada / akan didaftarkan dulu. GAP & Monev diisi setelah kebun di-ACC.',
      ),
      const SizedBox(height: 8),
      _bundleOption(
        key: const Key('bundleChoiceYes'), on: _asBundle,
        onTap: () => setState(() => _asBundle = true),
        title: 'Bundle — kunjungan lengkap',
        sub: 'Belum ada di sistem. Isi akuisisi + GAP + Monev + foto di kunjungan ini, '
            'diajukan SEKALI, satu kali ACC. Bisa dikerjakan offline.',
      ),
    ]);

  Widget _bundleOption({required Key key, required bool on, required VoidCallback onTap,
      required String title, required String sub}) =>
    InkWell(
      key: key, onTap: onTap, borderRadius: BorderRadius.circular(12),
      child: Container(
        padding: const EdgeInsets.fromLTRB(12, 10, 12, 10),
        decoration: BoxDecoration(
          color: on ? KC.green.withValues(alpha: 0.07) : Colors.white,
          border: Border.all(color: on ? KC.green : KC.border2, width: on ? 1.6 : 1),
          borderRadius: BorderRadius.circular(12),
        ),
        child: Row(crossAxisAlignment: CrossAxisAlignment.start, children: [
          Icon(on ? Icons.radio_button_checked : Icons.radio_button_off,
              size: 20, color: on ? KC.green : KC.muted),
          const SizedBox(width: 10),
          Expanded(child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
            Text(title, style: TextStyle(fontSize: 13.5, fontWeight: FontWeight.w700,
                color: on ? KC.green : KC.text)),
            const SizedBox(height: 2),
            Text(sub, style: const TextStyle(fontSize: 11.5, color: KC.muted, height: 1.35)),
          ])),
        ]),
      ));

  Widget _stepPetani() => FormCard(child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
    // Pilihan mode sudah diambil di layar awal (AcqModePage), jadi tidak ditanyakan dua kali.
    if (!_modePinned) ...[
      _bundleChoice(),
      const SizedBox(height: 12),
    ],
    if (_petaniMode == 'baru')
      _petaniBaru()
    else
      FieldBlock(children: [
        const FieldLabel('Petani', required: true),
        PickTile(key: const Key('petani'), placeholder: 'Pilih petani',
            value: _petani.text, ok: _petaniId.isNotEmpty,
            sub: _petaniId.isNotEmpty ? 'cocok data SIDX' : _petani.text.isNotEmpty ? 'belum dicocokkan ke data SIDX' : '',
            subColor: _petaniId.isNotEmpty ? KC.muted : KC.warn,
            onTap: _pickPetani),
        const Hint('Cari nama/NIK. Tidak ketemu? Pilih "Tambah petani baru" di bagian bawah daftar.'),
      ]),
    _kampungField(petani: false),
  ]));

  Widget _stepKebun() {
    final t = parseTanam(_tahun.text);
    final st = deriveStream(t);
    return FormCard(child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
      FieldBlock(children: [
        const FieldLabel('Tahun tanam', required: true),
        PickTile(key: const Key('tahun'), placeholder: 'Pilih tanggal tanam',
            value: _tahun.text.trim().isEmpty ? '' : tanamDisplay(_tahun.text),
            icon: Icons.calendar_today_outlined, ok: t.filled, error: t.error != null,
            onTap: _activeSent ? null : _pickTanam),
        if (t.error != null)
          Hint(t.error!, color: KC.error)
        else if (t.filled && st != StreamCandidate.unknown) ...[
          Padding(padding: const EdgeInsets.only(top: 6), child: Wrap(
            key: const Key('streamHint'),
            crossAxisAlignment: WrapCrossAlignment.center, spacing: 6, children: [
              const Text('Perkiraan stream:', style: TextStyle(fontSize: 12, color: KC.muted)),
              Pill(streamLabel(st), color: streamColors[streamLabel(st)]),
              const Text('· ditetapkan saat review', style: TextStyle(fontSize: 12, color: KC.muted)),
            ])),
          // Owner 2026-11-16: opsi "Hanya tahun" tetap ada, tetapi user harus sadar dampaknya.
          if (streamWarn(t) case final w?) Padding(
            key: const Key('streamWarn'),
            padding: const EdgeInsets.only(top: 6),
            child: Hint(w, color: KC.warn)),
        ]
        else
          const Hint('Kalau tanggal pastinya tidak diketahui, pilih "Hanya tahun" di kalender.'),
      ]),
      FieldBlock(children: [
        const FieldLabel('Jenis lahan', required: true),
        KDropdown<String>(key: const Key('jenis'), value: _jenisId.isEmpty ? null : _jenisId,
            hint: 'Pilih jenis lahan',
            items: [for (final j in widget.lookups.jenisLahan) (j.id, j.label)],
            onChanged: (id) => setState(() {
              _jenisId = id;
              _jenis.text = widget.lookups.jenisById(id)?.label ?? '';
            })),
        if (_jenisId.isEmpty && _jenis.text.isNotEmpty) Hint('Tersimpan "${_jenis.text}" · pilih ulang dari daftar', color: KC.error),
      ]),
      FieldBlock(children: [
        const FieldLabel('Catatan kebun', optional: true),
        TextFormField(key: const Key('notes'), controller: _notes, maxLines: 3, minLines: 2,
            decoration: const InputDecoration(hintText: 'mis. berbatasan dengan sungai di sisi timur')),
      ]),
    ]));
  }

  Widget _stepBatas() => PolygonEditorView(
    input: _polygonInput.text,
    location: widget.location,
    showTiles: widget.mapTiles,
    onChanged: (t) => setState(() => _polygonInput.text = t),
    neighbors: _neighbors,
    // Catatan wilayah peta untuk layar "Data & unduh" (doc 189): nama = petani/kampung draft.
    store: widget.store,
    userId: widget.user?.id,
    areaName: _petani.text.trim().isNotEmpty ? _petani.text.trim() : _kampung.text.trim(),
    footer: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
      if (_activeArea != null) ...[
        const SizedBox(height: 6),
        Text('Luas polygon tersimpan: ${_activeArea!.toStringAsFixed(2)} ha', key: const Key('areaInfo'),
            style: const TextStyle(fontSize: 12, color: KC.text2)),
        if (_activeArea! > luasWarnHa)
          Text('Luas melebihi ${luasWarnHa.toStringAsFixed(0)} ha · tidak wajar untuk kebun petani, cek lagi',
              key: const Key('areaWarn'), style: const TextStyle(fontSize: 12, color: KC.warn)),
      ],
      if (_activeNeedsReview)
        const Text('Polygon tersimpan · perlu review geometri', style: TextStyle(fontSize: 12, color: KC.warn)),
      Align(alignment: Alignment.centerLeft, child: TextButton.icon(
        key: const Key('toggleCoords'),
        onPressed: () => setState(() => _showCoords = !_showCoords),
        icon: Icon(_showCoords ? Icons.expand_less : Icons.edit_note),
        label: Text(_showCoords ? 'Tutup koordinat manual' : 'Ketik koordinat manual'),
      )),
      if (_showCoords)
        TextFormField(key: const Key('polygonInput'), controller: _polygonInput,
            keyboardType: TextInputType.multiline, maxLines: 4, minLines: 3,
            onChanged: (_) => setState(() {}),
            decoration: const InputDecoration(hintText: 'lng,lat per baris', isDense: true)),
    ]),
  );

  Widget _stepFoto() {
    final dok = _evidence.where((e) => e.category == catDokumentasi).toList();
    Widget sub(String s) => Padding(padding: const EdgeInsets.only(top: 1, bottom: 2),
        child: Text(s, style: const TextStyle(fontSize: 12, color: KC.muted)));
    return FormCard(child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
      FieldBlock(children: [
        FilesMeter(key: const Key('filesMeter'), used: _allFiles.length, max: evMaxFiles),
        const Hint('Foto atau PDF, maks 5 MB per file', key: Key('filesTotal')),
      ]),
      FieldBlock(children: [
        const FieldLabel('Dokumen kebun', optional: true),
        sub('1 file per jenis · ketuk gambar untuk melihat'),
        _docTiles(docKebun, _evidence, petani: false),
      ]),
      FieldBlock(children: [
        Text.rich(key: const Key('evidenceHeader'), TextSpan(
            text: 'Dokumentasi kegiatan', style: const TextStyle(fontSize: 13, fontWeight: FontWeight.w600, color: KC.text),
            children: [TextSpan(text: ' (opsional) · ${dok.length}/$dokumentasiMax',
                style: const TextStyle(fontWeight: FontWeight.w400, color: KC.muted))])),
        sub('Foto kunjungan, kebun, atau kegiatan'),
        const SizedBox(height: 4),
        TileGrid(children: [
          for (final f in dok)
            FileTile(key: Key('ev-${f.id}'), file: f, caption: f.name,
                removeTooltip: 'Lepas ${f.name}',
                bytes: () => widget.evidenceStore.read(_draftId, f).catchError((_) => null),
                onTap: () => _preview(f, petani: false),
                onRemove: _saving ? null : () => _removeEvidence(f)),
          if (_canAddDokumentasi)
            AddTile(key: const Key('evAdd'), icon: Icons.add_a_photo_outlined, label: 'Tambah',
                onPressed: _picking ? null : _addEvidenceMenu),
        ]),
      ]),
      FieldBlock(children: [
        const FieldLabel('Keterangan', optional: true),
        TextFormField(key: const Key('keterangan'), controller: _keterangan, maxLines: 3, minLines: 2,
            decoration: const InputDecoration(hintText: 'mis. akuisisi saat kunjungan lapangan')),
      ]),
    ]));
  }

  Widget _summaryCard(int step, List<Widget> rows) => FormCard(
    padding: const EdgeInsets.fromLTRB(16, 10, 8, 6),
    child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
      Row(children: [
        Expanded(child: Text(_stepTitles[step], style: const TextStyle(fontSize: 14, fontWeight: FontWeight.w700))),
        TextButton(key: Key('edit-$step'), onPressed: () => _go(step), child: const Text('Ubah')),
      ]),
      Padding(padding: const EdgeInsets.only(right: 8), child: Column(children: rows)),
    ]),
  );

  Widget _stepAjukan() {
    final missing = _missingItems;
    final t = parseTanam(_tahun.text);
    final st = deriveStream(t);
    double? ha;
    var pts = 0;
    try {
      final ring = parsePolygonVertices(_polygonInput.text);
      ha = ringAreaHa(ring);
      pts = ring.length - 1;
    } on FormatException { ha = null; }
    final baru = _petaniMode == 'baru';
    final nikTail = _cpNik.text.trim().length >= 4 ? '••••${_cpNik.text.trim().substring(_cpNik.text.trim().length - 4)}' : 'tanpa NIK';
    return ListView(padding: const EdgeInsets.only(bottom: 16), children: [
      Container(
        key: const Key('readiness'),
        margin: const EdgeInsets.fromLTRB(14, 12, 14, 0),
        padding: const EdgeInsets.all(14),
        decoration: BoxDecoration(
          color: missing.isEmpty ? KC.greenSoft : KC.warnSoft,
          borderRadius: BorderRadius.circular(14),
          border: Border.all(color: missing.isEmpty ? const Color(0xFFBFE3CC) : const Color(0xFFF0D88C)),
        ),
        child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
          Text(missing.isEmpty ? 'Lengkap · siap diajukan' : 'Belum lengkap untuk diajukan',
              style: TextStyle(fontWeight: FontWeight.w700, color: missing.isEmpty ? KC.greenDark : KC.warn)),
          for (final m in missing)
            InkWell(
              onTap: () => _go(_stepOf(m)),
              child: Padding(padding: const EdgeInsets.only(top: 6), child: Row(children: [
                Expanded(child: Text(m, style: const TextStyle(fontSize: 13.5, color: KC.text))),
                const Text('Isi', style: TextStyle(fontSize: 13, fontWeight: FontWeight.w700, color: KC.warn)),
                const Icon(Icons.chevron_right, size: 18, color: KC.warn),
              ])),
            ),
          if (missing.isNotEmpty)
            const Padding(padding: EdgeInsets.only(top: 6),
                child: Text('Draft tetap bisa disimpan.', style: TextStyle(fontSize: 12, color: KC.text2))),
        ]),
      ),
      _summaryCard(0, [
        KvRow('Petani', baru ? (_cpNama.text.trim().isEmpty ? '–' : _cpNama.text.trim()) : (_petani.text.isEmpty ? '–' : _petani.text),
            trailing: baru ? const Pill('baru', tone: PillTone.warn) : null),
        if (baru) KvRow('HP · NIK', '${_cpHp.text.trim().isEmpty ? '–' : _cpHp.text.trim()} · $nikTail'),
        if (baru) KvRow('Dokumen identitas', '${_cpDocs.length} file'),
        KvRow('Kampung kebun', _kampung.text.isEmpty ? '–' : _kampung.text),
      ]),
      _summaryCard(1, [
        KvRow('Tahun tanam', _tahun.text.trim().isEmpty ? '–' : tanamDisplay(_tahun.text),
            trailing: t.filled && st != StreamCandidate.unknown
                ? Pill(streamLabel(st), color: streamColors[streamLabel(st)]) : null),
        KvRow('Jenis lahan', _jenis.text.isEmpty ? '–' : _jenis.text),
      ]),
      _summaryCard(2, [
        KvRow('Polygon', ha == null || ha <= 0 ? '– (opsional)' : '${ha.toStringAsFixed(2)} ha · $pts titik',
            trailing: _activeNeedsReview ? const Pill('perlu review', tone: PillTone.warn) : null),
      ]),
      _summaryCard(3, [
        KvRow('Foto & dokumen', '${_evidence.length} file'),
      ]),
      Padding(
        padding: const EdgeInsets.fromLTRB(20, 12, 20, 0),
        child: Text('${widget.submit == null ? 'Login dulu untuk bisa mengajukan. ' : ''}'
            'Setelah diajukan, isi tidak bisa diubah dari HP. Koreksi dilakukan reviewer. '
            'Polygon opsional di HP; overlap dan validasi akhir tetap dilakukan server.',
            style: const TextStyle(fontSize: 12.5, color: KC.muted)),
      ),
    ]);
  }

  Widget _footer() {
    final last = _step == _stepLabels.length - 1;
    final canSubmit = widget.submit != null && widget.user != null && _missingItems.isEmpty && !_saving;
    return Material(
      color: Colors.white,
      child: SafeArea(top: false, child: Container(
        decoration: const BoxDecoration(border: Border(top: BorderSide(color: KC.border2))),
        padding: const EdgeInsets.fromLTRB(14, 10, 14, 10),
        child: Column(mainAxisSize: MainAxisSize.min, crossAxisAlignment: CrossAxisAlignment.stretch, children: [
          if (_message.isNotEmpty)
            Container(
              margin: const EdgeInsets.only(bottom: 8),
              padding: const EdgeInsets.fromLTRB(12, 6, 2, 6),
              decoration: BoxDecoration(color: const Color(0xFF1F2733), borderRadius: BorderRadius.circular(10)),
              child: Row(crossAxisAlignment: CrossAxisAlignment.start, children: [
                Expanded(child: ConstrainedBox(
                  // Pesan panjang (mis. beberapa file ditolak) bisa di-scroll.
                  constraints: const BoxConstraints(maxHeight: 64),
                  child: SingleChildScrollView(key: const Key('messageBox'), child: Padding(
                    padding: const EdgeInsets.only(top: 6),
                    child: Text(_message, style: const TextStyle(color: Colors.white, fontSize: 13)))),
                )),
                IconButton(key: const Key('closeMessage'), tooltip: 'Tutup pesan',
                    visualDensity: VisualDensity.compact, color: Colors.white70,
                    icon: const Icon(Icons.close, size: 18),
                    onPressed: () => setState(() => _message = '')),
              ]),
            ),
          if (_activeSent)
            const Padding(padding: EdgeInsets.symmetric(vertical: 12),
                child: Text('Sudah diajukan · menunggu review', key: Key('sentBanner'), textAlign: TextAlign.center,
                    style: TextStyle(fontWeight: FontWeight.w700, color: KC.blue)))
          else Row(children: [
            if (_step == 0)
              TextButton(key: const Key('saveDraft'), onPressed: _saving ? null : _save, child: const Text('Simpan draft'))
            else
              OutlinedButton.icon(key: const Key('stepBack'), onPressed: () => _go(_step - 1),
                  icon: const Icon(Icons.chevron_left), label: const Text('Kembali')),
            const Spacer(),
            if (!last)
              FilledButton(
                key: const Key('stepNext'),
                onPressed: () => _go(_step + 1),
                child: Row(mainAxisSize: MainAxisSize.min, children: [
                  Text('Lanjut · ${_stepLabels[_step + 1]}'),
                  const SizedBox(width: 4),
                  const Icon(Icons.chevron_right, size: 18),
                ]),
              )
            else if (_asBundle && widget.user != null)
              // Pilihan "bundle" sudah diambil di step awal, jadi tombolnya juga satu — tidak ada
              // dua tombol yang membuat petugas ragu mana yang benar.
              FilledButton.icon(key: const Key('makeBundle'), onPressed: canSubmit ? _makeBundle : null,
                  style: FilledButton.styleFrom(minimumSize: const Size(190, 48)),
                  icon: const Icon(Icons.inventory_2_outlined, size: 18),
                  label: const Text('Ajukan bundle'))
            else
              FilledButton(key: const Key('submitDraft'), onPressed: canSubmit ? _submitDraft : null,
                  style: FilledButton.styleFrom(minimumSize: const Size(140, 48)),
                  child: const Text('Ajukan')),
          ]),
        ]),
      )),
    );
  }

  @override
  Widget build(BuildContext context) {
    final title = _petaniMode == 'baru' && _cpNama.text.trim().isNotEmpty ? _cpNama.text.trim()
        : _petani.text.trim().isNotEmpty ? _petani.text.trim() : 'Akuisisi kebun baru';
    final sub = widget.user == null ? 'Belum login · data contoh'
        : _activeIndex == null ? 'Draft baru · belum disimpan' : 'Draft ${_activeIndex! + 1} dari ${_drafts.length}';
    return Scaffold(
      appBar: AppBar(
        titleSpacing: Navigator.canPop(context) ? 0 : 16,
        title: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
          Text(title, overflow: TextOverflow.ellipsis),
          Text(sub, key: const Key('formSub'),
              style: const TextStyle(fontSize: 12, fontWeight: FontWeight.w400, color: Color(0xD9FFFFFF))),
        ]),
        actions: [
          if (!_loading && !_activeSent && _step != 0)
            IconButton(key: const Key('saveIcon'), tooltip: 'Simpan draft',
                onPressed: _saving ? null : _save, icon: const Icon(Icons.save_outlined)),
          if (_activeIndex != null)
            IconButton(key: const Key('deleteDraft'), tooltip: 'Hapus draft ini',
                onPressed: _saving ? null : _deleteDraft, icon: const Icon(Icons.delete_outline)),
          IconButton(key: const Key('draftsMenu'), tooltip: 'Daftar draft',
              onPressed: _loading ? null : _openDrafts, icon: const Icon(Icons.folder_open_outlined)),
        ],
      ),
      bottomNavigationBar: _loading ? null : _footer(),
      body: _loading ? const Center(child: CircularProgressIndicator()) : withNetBanner(widget.submit?.api,
        Column(children: [
          KStepper(labels: _stepLabels, current: _step, onTap: _go,
              states: [for (var j = 0; j < _stepLabels.length; j++) _stepState(j)]),
          const Divider(height: 1, color: KC.border2),
          Expanded(child: switch (_step) {
            2 => _stepBatas(),
            4 => _stepAjukan(),
            _ => ListView(key: ValueKey('stepBody-$_step'), padding: const EdgeInsets.only(bottom: 16), children: [
                Padding(padding: const EdgeInsets.fromLTRB(16, 16, 16, 0), child: Text(_stepTitles[_step],
                    style: const TextStyle(fontSize: 17, fontWeight: FontWeight.w700))),
                if (_step == 0) _stepPetani() else if (_step == 1) _stepKebun() else _stepFoto(),
                if (widget.user != null && _step == 0)
                  const Padding(padding: EdgeInsets.fromLTRB(20, 12, 20, 0),
                      child: Text('Staging · jangan isi data pribadi asli', style: TextStyle(fontSize: 12, color: KC.muted))),
              ]),
          }),
        ])),
    );
  }
}
