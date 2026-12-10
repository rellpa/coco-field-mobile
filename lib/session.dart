import 'dart:convert';

import 'package:crypto/crypto.dart';

import 'calon_petani.dart';
import 'evidence.dart';
import 'gap.dart';
import 'lookups.dart';
import 'main.dart' show AcquisitionDraft, DraftStore;
import 'app_env.dart';
import 'bundle_store.dart';
import 'server.dart';

/// Data kerja yang diunduh setelah login (doc 102 §offline: hanya lookup yang
/// dibutuhkan, tanpa dump SIDX). Petani hanya dari kampung user; di luar itu
/// lewat pencarian online. Disimpan lokal per user supaya bisa kerja offline.
class BootstrapData {
  BootstrapData({required this.userId, required this.fetchedAt, required this.kampung,
      required this.jenisLahan, required this.petani, required this.kebun, this.gapPackage});
  final int userId;
  final String fetchedAt;
  final List<Map<String, dynamic>> kampung;
  final List<Map<String, dynamic>> jenisLahan;
  final List<Map<String, dynamic>> petani;
  final List<Map<String, dynamic>> kebun;
  /// Format sama dengan assets/gap_package_fixture.json; null = belum ada versi aktif.
  final Map<String, dynamic>? gapPackage;

  Map<String, dynamic> toJson() => {
    'version': 1, 'userId': userId, 'fetchedAt': fetchedAt, 'kampung': kampung,
    'jenisLahan': jenisLahan, 'petani': petani, 'kebun': kebun, 'gapPackage': gapPackage,
  };

  static BootstrapData? fromJson(Object? j) {
    if (j is! Map || j['version'] != 1 || j['userId'] is! int) return null;
    List<Map<String, dynamic>> rows(String k) =>
        j[k] is List ? [for (final x in j[k] as List) if (x is Map) x.cast<String, dynamic>()] : [];
    return BootstrapData(userId: j['userId'] as int, fetchedAt: '${j['fetchedAt'] ?? ''}',
        kampung: rows('kampung'), jenisLahan: rows('jenisLahan'), petani: rows('petani'),
        kebun: rows('kebun'), gapPackage: j['gapPackage'] is Map ? (j['gapPackage'] as Map).cast<String, dynamic>() : null);
  }
}

const _petaniFields = ['id', 'nama_lengkap', 'individual_beneficiary_code', 'nama_desa', 'kampung_id',
    'latitude', 'longitude'];

LookupItem petaniItem(Map<String, dynamic> p) => LookupItem('${p['id']}', '${p['nama_lengkap'] ?? ''}',
    code: '${p['individual_beneficiary_code'] ?? ''}', hint: '${p['nama_desa'] ?? ''}');

/// Paket GAP aktif = to_version aktivasi terakhir (sama dengan B6/B9).
Future<Map<String, dynamic>?> fetchGapPackage(NocoApi api) async {
  final acts = await api.listAll('gap_formula_activation', fields: ['id', 'to_version', 'createdAt'],
      sort: ['-createdAt'], maxRows: 1, pageSize: 1);
  if (acts.isEmpty) return null;
  final no = acts.first['to_version'];
  final cfgs = await api.listAll('gap_formula_config', filter: {'version_no': {r'$eq': no}},
      fields: ['id', 'version_no', 'config'], maxRows: 1, pageSize: 1);
  if (cfgs.isEmpty) return null;
  final c = cfgs.first['config'];
  if (c is! Map || c['set'] is! Map) return null;
  final set = c['set'] as Map;
  return {
    'source': 'server', 'version_no': cfgs.first['version_no'], 'config_id': cfgs.first['id'],
    'formula': {'aspect': c['aspect'] ?? 'avg', 'final': c['final'] ?? 'param', 'weights': c['weights'] ?? {},
        'min_fill': c['min_fill'] ?? 0, 'round': c['round'] ?? 2},
    'aspects': set['asp'], 'scopes': set['s'], 'params': set['p'],
  };
}

/// Semua kebun + riwayat GAP ringkas untuk auto-scope (B9 loadGapCtx).
/// Owner 2026-11-10: di HP tidak dibatasi kampung akun (dulu filter kampungId) — FF bebas
/// memilih kebun mana pun, verifikasi oleh coordinator. Kebun kampung akun tetap diurutkan duluan.
///
/// Owner 2026-11-16 (doc 140): kebun yang BELUM terdaftar di server ikut ditampilkan sebagai
/// bundel lokal (id `bd-…`, paling atas), supaya petugas bisa langsung mengisi GAP/Monev di
/// kunjungan yang sama tanpa menunggu ACC. Tanpa bundel, hasilnya persis seperti sebelumnya.
Future<List<Map<String, dynamic>>> fetchKebun(NocoApi api, String kampungId,
    {List<KebunBundle> bundles = const [], DateTime? today}) async {
  final kb = await api.listAll('kebun',
      fields: ['id', 'kode_kebun', 'kebun_label', 'stream_source', 'kampungId'],
      appends: ['petani', 'kampung', 'stream_current', 'stream_override'], maxRows: 5000);
  kb.sort((a, b) {
    final ma = a['kampungId'] == kampungId && kampungId.isNotEmpty ? 0 : 1;
    final mb = b['kampungId'] == kampungId && kampungId.isNotEmpty ? 0 : 1;
    return ma != mb ? ma - mb : '${a['kode_kebun'] ?? ''}'.compareTo('${b['kode_kebun'] ?? ''}');
  });
  final server = await _kebunRowsWithGap(api, kb);
  return mergeKebunWithBundles(server, bundles, today: today);
}

/// Baris daftar kebun dari baris server + ringkasan riwayat GAP.
Future<List<Map<String, dynamic>>> _kebunRowsWithGap(
    NocoApi api, List<Map<String, dynamic>> kb) async {
  if (kb.isEmpty) return [];
  final ids = [for (final k in kb) k['id']];
  // Dipecah per 40 id: WAF menolak URL filter $in yang panjang (403, terbaca "Tidak ada akses").
  final ga = <Map<String, dynamic>>[];
  for (var i = 0; i < ids.length; i += 40) {
    ga.addAll(await api.listAll('gap_assessment',
        filter: {'kebunId': {r'$in': ids.sublist(i, (i + 40).clamp(0, ids.length))}, 'status': {r'$in': ['FINAL', 'SAVED']}},
        fields: ['id', 'kebunId', 'scope_code', 'status'], maxRows: 5000));
  }
  return [
    for (final k in kb)
      {
        'id': k['id'],
        'label': [k['kode_kebun'] ?? k['kebun_label'] ?? 'Kebun',
            if (k['petani'] is Map) (k['petani'] as Map)['nama_lengkap'],
            if (k['kampung'] is Map) (k['kampung'] as Map)['name']].whereType<Object>().where((x) => '$x'.isNotEmpty).join(' · '),
        'stream': (k['stream_source'] == 'OVERRIDE' && k['stream_override'] is Map
                ? (k['stream_override'] as Map)['stream_code']
                : k['stream_current'] is Map ? (k['stream_current'] as Map)['stream_code'] : null) ?? 'UNKNOWN',
        // stream_current: cek stream tim Monev (web k74ok(streamCurrentId)).
        'streamCurrent': k['stream_current'] is Map ? (k['stream_current'] as Map)['stream_code'] ?? 'UNKNOWN' : 'UNKNOWN',
        'devFinal': ga.any((g) => g['kebunId'] == k['id'] && g['scope_code'] == 'DEV' && g['status'] == 'FINAL'),
        'contDone': ga.any((g) => g['kebunId'] == k['id'] && g['scope_code'] == 'PRES_CONT'),
      },
  ];
}

Future<BootstrapData> fetchBootstrap(NocoApi api, SessionUser user, {DateTime? now, List<KebunBundle> bundles = const []}) async {
  final kampung = await api.listAll('kampung', fields: ['id', 'name', 'code', 'kecamatan'], maxRows: 2000);
  final jenis = await api.listAll('master_jenis_lahan',
      fields: ['id', 'jenis_lahan_code', 'jenis_lahan_label', 'is_active', 'sort_order'], sort: ['sort_order']);
  // Semua petani terdaftar (owner 2026-11-04: master_beneficiary sudah terfilter
  // program Agribisnis Komoditi Unggulan, ±9.300 baris). Field minim, tanpa NIK/HP.
  final petani = await api.listAll('master_beneficiary', fields: _petaniFields, pageSize: 1000, maxRows: 30000);
  return BootstrapData(
    userId: user.id, fetchedAt: (now ?? DateTime.now()).toIso8601String(),
    kampung: kampung, jenisLahan: [for (final j in jenis) if (j['is_active'] != false) j],
    petani: petani,
    kebun: await fetchKebun(api, user.kampungId, bundles: bundles, today: now),
    gapPackage: await fetchGapPackage(api),
  );
}

/// Lookup dari data unduhan. Titik acuan kampung = rata-rata koordinat petani
/// yang terunduh (master kampung tidak punya koordinat).
class ServerLookups implements LookupSource {
  ServerLookups(BootstrapData b, {this.api})
      : _jenis = [
          for (final j in b.jenisLahan)
            LookupItem('${j['id']}', '${j['jenis_lahan_label'] ?? ''}', code: '${j['jenis_lahan_code'] ?? ''}'),
        ],
        _petani = [for (final p in b.petani) petaniItem(p)],
        _kampung = _withCentroids(b) {
    _byId = {for (final p in _petani) p.id: p};
  }
  final NocoApi? api;
  final List<LookupItem> _jenis;
  final List<LookupItem> _petani;
  final List<LookupItem> _kampung;
  late final Map<String, LookupItem> _byId;

  static List<LookupItem> _withCentroids(BootstrapData b) {
    final sum = <String, List<double>>{};
    for (final p in b.petani) {
      final la = p['latitude'], lo = p['longitude'], k = p['kampung_id'];
      if (la is num && lo is num && k is String && la != 0 && lo != 0) {
        final s = sum.putIfAbsent(k, () => [0, 0, 0]);
        s[0] += la.toDouble(); s[1] += lo.toDouble(); s[2] += 1;
      }
    }
    return [
      for (final k in b.kampung)
        LookupItem('${k['id']}', '${k['name'] ?? ''}', code: '${k['code'] ?? ''}' == '${k['name'] ?? ''}' ? '' : '${k['code'] ?? ''}',
            hint: k['kecamatan'] is String ? 'Kec. ${k['kecamatan']}' : '',
            lat: sum[k['id']] == null ? null : sum[k['id']]![0] / sum[k['id']]![2],
            lng: sum[k['id']] == null ? null : sum[k['id']]![1] / sum[k['id']]![2]),
    ];
  }

  @override
  List<LookupItem> get jenisLahan => _jenis;
  @override
  List<LookupItem> get kampung => _kampung;
  @override
  List<LookupItem> searchPetani(String query, {int limit = 20}) =>
      _petani.where((p) => p.matches(query)).take(limit).toList();
  @override
  LookupItem? jenisById(String id) => _jenis.where((j) => j.id == id).firstOrNull;

  /// Petani di luar kampung user: cari langsung ke server (nama atau NIK persis).
  /// NIK tidak disimpan di HP.
  Future<List<LookupItem>> searchPetaniOnline(String query, {int limit = 20}) async {
    final q = query.trim();
    if (api == null || q.length < 3) return [];
    final (rows, _) = await api!.list('master_beneficiary', fields: _petaniFields, pageSize: limit, filter: {
      r'$or': [
        {'nama_lengkap': {r'$includes': q}},
        if (RegExp(r'^\d{16}$').hasMatch(q)) {'nomor_nik': {r'$eq': q}},
        {'individual_beneficiary_code': {r'$eq': q}},
      ],
    });
    return [for (final r in rows) _byId[r['id'].toString()] ?? petaniItem(r)];
  }
}

List<GapKebunContext> gapKebunFrom(BootstrapData b) => [
  for (final k in b.kebun)
    GapKebunContext(id: '${k['id']}', label: '${k['label']}', stream: '${k['stream']}',
        devFinal: k['devFinal'] == true, contDone: k['contDone'] == true,
        hint: '${k['stream']}'.isEmpty ? '' : '${k['stream']}'[0] + '${k['stream']}'.substring(1).toLowerCase()),
];

// ---------------------------------------------------------------------------
// Pengiriman (outbox). Satu draft = satu record mobile_submission; id record =
// client_submission_id, jadi kirim ulang tidak membuat dobel.

/// JSON kanonik: key terurut, tanpa spasi → hash stabil di HP dan server.
String canonicalJson(Object? v) {
  if (v is Map) {
    final keys = v.keys.map((k) => '$k').toList()..sort();
    return '{${keys.map((k) => '${jsonEncode(k)}:${canonicalJson(v[k])}').join(',')}}';
  }
  if (v is List) return '[${v.map(canonicalJson).join(',')}]';
  return jsonEncode(v);
}

String payloadHash(Map<String, dynamic> payload) => sha256.convert(utf8.encode(canonicalJson(payload))).toString();

const payloadSchemaVersion = 'mobile-p1-v1';

class OutboxEntry {
  const OutboxEntry({required this.id, required this.kind, required this.status, required this.at,
      this.hash = '', this.error = ''});
  final String id;
  final String kind;
  /// `SENT` (diterima server) atau `FAILED` (bisa dicoba lagi).
  final String status;
  final String at;
  final String hash;
  final String error;
  bool get sent => status == 'SENT';

  Map<String, dynamic> toJson() => {'id': id, 'kind': kind, 'status': status, 'at': at, 'hash': hash, 'error': error};
  static OutboxEntry? fromJson(Object? j) => j is Map && j['id'] is String && j['status'] is String
      ? OutboxEntry(id: j['id'] as String, kind: '${j['kind'] ?? ''}', status: j['status'] as String,
          at: '${j['at'] ?? ''}', hash: '${j['hash'] ?? ''}', error: '${j['error'] ?? ''}')
      : null;
}

Map<String, OutboxEntry> decodeOutbox(String? raw) {
  if (raw == null || raw.isEmpty) return {};
  try {
    final j = jsonDecode(raw);
    if (j is! Map || j['entries'] is! List) return {};
    return {for (final x in [for (final e in j['entries'] as List) ?OutboxEntry.fromJson(e)]) x.id: x};
  } on FormatException {
    return {};
  }
}

String encodeOutbox(Map<String, OutboxEntry> m) =>
    jsonEncode({'version': 1, 'entries': [for (final e in m.values) e.toJson()]});

/// Kirim satu pengajuan. Return entri SENT, atau lempar ApiException
/// (ApiOffline = aman diulang; ApiUnauthorized = login ulang).
Future<OutboxEntry> submitToServer(NocoApi api, {required String id, required String kind,
    required Map<String, dynamic> payload, required String capturedAt, DateTime? now}) async {
  final hash = payloadHash(payload);
  final at = (now ?? DateTime.now()).toIso8601String();
  try {
    await api.create('mobile_submission', {
      'id': id, 'client_submission_id': id, 'kind': kind, 'payload_schema_version': payloadSchemaVersion,
      'payload_original': payload, 'payload_hash': hash, 'captured_at': capturedAt,
    });
  } on ApiException catch (e) {
    if (e is ApiOffline || e is ApiUnauthorized || e is ApiForbidden) rethrow;
    // Kemungkinan sudah pernah diterima (kirim ulang setelah jaringan putus):
    // cek record milik sendiri dengan id yang sama.
    final (rows, _) = await api.list('mobile_submission', filter: {'client_submission_id': {r'$eq': id}},
        fields: ['id', 'payload_hash'], pageSize: 1);
    if (rows.isEmpty) rethrow;
    if (rows.first['payload_hash'] != hash) {
      throw const ApiException(409, 'Pengajuan ini sudah pernah terkirim dengan isi berbeda');
    }
  }
  return OutboxEntry(id: id, kind: kind, status: 'SENT', at: at, hash: hash);
}

/// Dokumen identitas petani (KTP/KK/foto) TIDAK lewat `attachments`: tempatnya koleksi
/// `petani_dokumen_files` (doc 213). Karena itu `uploadAll` melewatinya, dan berkasnya diunggah
/// terpisah lewat `SubmitService.uploadPetaniDocs` saat pengajuan dikirim.
bool evidenceUploadAllowed(EvidenceFile f) => !docPetaniCategories.contains(f.category);

/// Kategori dokumen di HP → nilai `select` `petani_dokumen_files` (KTP / KK / FOTO).
String petaniDocKategori(String category) => switch (category) {
      'ktp' => 'KTP',
      'kk' => 'KK',
      _ => 'FOTO',
    };

Map<String, dynamic> evJson(EvidenceFile f, Map<String, dynamic>? att) => {
  ...f.toJson(),
  if (att != null) 'attachment_id': att['id'],
  if (att == null) 'upload': 'LOCAL_ONLY',
};

/// Dokumen petani: id-nya UUID dari `petani_dokumen_files`, BUKAN angka `attachments`.
/// Ditaruh di kunci sendiri (`petani_file_id`) supaya tidak tertukar dengan lampiran biasa —
/// `rv1_promote.js:199` menolak `attachment_id` non-angka dan akan membatalkan seluruh apply.
Map<String, dynamic> evJsonPetani(EvidenceFile f, Map<String, dynamic>? att) {
  // `att` bisa berisi placeholder negatif (belum diunggah). Baris `petani_dokumen_files` ber-id UUID,
  // jadi 'UPLOADED' hanya kalau id-nya String — kalau tidak, laporan bakal bilang "sudah terunggah"
  // padahal berkasnya masih di HP.
  final id = att?['id'];
  final siap = id is String && id.isNotEmpty; // baris `petani_dokumen_files` ber-id UUID
  final pending = id is int && id < 0; // placeholder lokal, belum diunggah
  return {
    ...f.toJson(),
    // Placeholder tetap dibawa supaya bisa ditukar saat Ajukan; yang tidak boleh adalah mengaku
    // sudah terunggah.
    if (siap || pending) 'petani_file_id': id,
    'upload': siap ? 'UPLOADED' : 'LOCAL_ONLY',
  };
}

Map<String, dynamic> acquisitionPayload(AcquisitionDraft d, CalonPetani? cp,
    Map<String, Map<String, dynamic>> uploaded, {required SessionUser user,
    List<Map<String, dynamic>> overlap = const []}) => {
  'kind': 'ACQUISITION',
  'client_submission_id': d.clientSubmissionId,
  // Fase C (doc 195): hanya ada kalau pengajuan dibuka dari task DOP. Server memvalidasi task-nya
  // (ada, milik pengirim, masih terbuka, aktivitas AKUISISI) dan menutupnya DONE_AUTO.
  if (d.taskId.isNotEmpty) 'dop_task_id': d.taskId,
  'petani': d.petaniMode == 'baru' && cp != null
      ? {'mode': 'BARU', 'calon_id': cp.id, 'nama': cp.nama, 'hp': cp.hp, 'nik': cp.nik, 'jk': cp.jk,
          'kampung_id': cp.kampungId, 'kampung': cp.kampung, 'kampung_dari_gps': cp.kampungDariGps,
          'dokumen': [for (final f in cp.dokumen) evJsonPetani(f, uploaded[f.id])]}
      : {'mode': 'SIDX', 'beneficiary_id': d.petaniId, 'nama': d.petani},
  'kebun': {
    'kampung_id': d.kampungId, 'kampung': d.kampung, 'tahun_tanam': d.tahun,
    'jenis_lahan_id': d.jenisId, 'jenis_lahan': d.jenis,
    'stream_candidate': d.streamCandidate().name,
    'polygon': {'type': 'Polygon', 'coordinates': [d.polygon]}, 'area_ha_hp': d.areaHa,
    'notes': d.notes, 'keterangan': d.keterangan,
    // Overlap dengan kebun lain saat digambar di HP → perlu review (tidak memblokir).
    if (overlap.isNotEmpty) 'overlap': overlap,
  },
  'evidence': [for (final f in d.evidence) evJson(f, uploaded[f.id])],
  'submitted_by': {'id': user.id, 'username': user.username},
  'app': appMeta(),
  // Lokasi pengisi saat simpan (validasi kehadiran oleh coordinator).
  'geo_check': ?d.geo,
};

Map<String, dynamic> gapPayload(GapDraft d, GapPackage pkg, Map<String, Map<String, dynamic>> uploaded,
    {required SessionUser user}) {
  final params = pkg.paramsFor(d.scope);
  final pv = gapCalc(pkg.formula, d.scope, params, d.scores(pkg));
  return {
    'kind': 'GAP',
    'client_submission_id': d.id,
    'kebun_id': d.kebunId, 'kebun_label': d.kebunLabel, 'scope_code': d.scope,
    // Paket dipilih sendiri atau ikut stream: reviewer perlu tahu (owner 2026-11-20).
    'scope_source': d.scopeSource, 'scope_reason': d.scopeReason,
    'formula_version': d.packageVersion, 'config_id': d.configId,
    'assessment_date': d.date, 'notes': d.notes,
    'geo_check': ?d.geo,
    'answers': [for (final e in d.answers.entries) {'parameter_id': e.key, 'rubric_id': e.value}],
    'preview': {'answered': pv.answered, 'expected': pv.expected, 'final_score_hp': pv.finalScore},
    'evidence': [for (final f in d.evidence) evJson(f, uploaded[f.id])],
    'submitted_by': {'id': user.id, 'username': user.username},
    'app': appMeta(),
  };
}

/// File yang perlu di-upload untuk satu pengajuan: (folder draft, file).
typedef EvidenceRef = (String dir, EvidenceFile file);

/// Status kirim per draft, disimpan per user (`outbox:<userId>`).
class SubmitService {
  SubmitService({required this.api, required this.store, required this.userId, this.onUnauthorized});
  final NocoApi api;
  final DraftStore store;
  final int userId;
  final void Function()? onUnauthorized;
  Map<String, OutboxEntry> _entries = {};
  /// evidence id -> record attachment (supaya retry tidak upload dobel).
  Map<String, Map<String, dynamic>> _uploads = {};
  String get _key => 'outbox:$userId';
  String get _upKey => 'uploads:$userId';

  Future<void> load() async {
    _entries = decodeOutbox(await store.read(_key));
    try {
      final r = jsonDecode(await store.read(_reviewKey) ?? '{}');
      if (r is Map && r['s'] is Map) {
        _review = {for (final e in (r['s'] as Map).entries) if (e.value is String) '${e.key}': e.value as String};
        _reviewAt = '${r['at'] ?? ''}';
        _reviewNote = r['n'] is Map
            ? {for (final e in (r['n'] as Map).entries) if (e.value is String) '${e.key}': e.value as String}
            : <String, String>{};
      }
    } on FormatException {
      _review = {};
      _reviewNote = {};
    }
    try {
      final u = jsonDecode(await store.read(_upKey) ?? '{}');
      _uploads = u is Map ? {for (final e in u.entries) if (e.value is Map) '${e.key}': (e.value as Map).cast<String, dynamic>()} : {};
    } on FormatException {
      _uploads = {};
    }
  }

  /// Upload file yang boleh di-upload dan belum pernah ter-upload.
  Future<Map<String, Map<String, dynamic>>> uploadAll(List<EvidenceRef> files, EvidenceStore ev,
      {void Function(int done, int total)? progress}) async {
    final todo = [for (final r in files) if (evidenceUploadAllowed(r.$2)) r];
    var done = 0;
    for (final (dir, f) in todo) {
      if (!_uploads.containsKey(f.id)) {
        final bytes = await ev.read(dir, f);
        if (bytes == null) throw ApiException(0, 'File ${f.name} hilang dari perangkat, lepas lalu lampirkan ulang');
        try {
          final att = await api.upload(f.name, f.mime, bytes,
              resource: f.category == catSignature ? 'verifikasi_signature_files' : 'attachments');
          _uploads = {..._uploads, f.id: {'id': att['id'], 'url': att['url'], 'filename': att['filename']}};
          await store.write(_upKey, jsonEncode(_uploads));
        } on ApiUnauthorized {
          onUnauthorized?.call();
          rethrow;
        }
      }
      progress?.call(++done, todo.length);
    }
    return {for (final (_, f) in todo) f.id: _uploads[f.id]!};
  }

  /// Unggah dokumen petani (KTP/KK/foto) ke `petani_dokumen_files`, lalu tautkan ke pengajuan.
  ///
  /// Kenapa koleksi sendiri: `attachments` hanya untuk lampiran kegiatan, sedangkan dokumen
  /// identitas punya lifecycle sendiri (dihapus workflow `PD1` setelah SIDX konfirmasi — doc 213).
  /// Urutannya: `:create` (multipart) → `:update` {kategori, submissionId, beneficiaryId, meta},
  /// karena create multipart mengabaikan field tambahan.
  ///
  /// `submissionId` sudah diketahui sebelum `submit` (id pengajuan = client id dari HP), jadi berkas
  /// bisa langsung tertaut. Kalau pengajuan nanti gagal dibuat, baris itu menunggu submission yang
  /// sama saat petugas mencoba lagi — id pengajuan tidak berubah.
  ///
  /// Gagal unggah = exception naik: pengajuan TIDAK dikirim tanpa dokumen petani.
  Future<Map<String, Map<String, dynamic>>> uploadPetaniDocs(List<EvidenceRef> files, EvidenceStore ev,
      {required String submissionId, String beneficiaryId = '',
      void Function(int done, int total)? progress}) async {
    var done = 0;
    for (final (dir, f) in files) {
      if (!_uploads.containsKey(f.id)) {
        final bytes = await ev.read(dir, f);
        if (bytes == null) throw ApiException(0, 'Dokumen ${f.name} hilang dari perangkat, lampirkan ulang');
        try {
          final row = await api.upload(f.name, f.mime, bytes, resource: 'petani_dokumen_files');
          _uploads = {..._uploads, f.id: {'id': row['id'], 'url': row['url'], 'filename': row['filename']}};
          await store.write(_upKey, jsonEncode(_uploads));
        } on ApiUnauthorized {
          onUnauthorized?.call();
          rethrow;
        }
      }
      final row = _uploads[f.id]!;
      // Tautan + keterangan. Field di luar daftar ACL memang tidak akan tersimpan, jadi yang
      // dikirim hanya field yang memang diizinkan (doc 213).
      await api.update('petani_dokumen_files', row['id']!, {
        'kategori': petaniDocKategori(f.category),
        'submissionId': submissionId,
        'beneficiaryId': beneficiaryId,
        'meta': {
          'name': f.name, 'sizeBytes': f.sizeBytes, 'category': f.category,
          'source': f.source, 'sha256': f.sha256,
        },
      });
      progress?.call(++done, files.length);
    }
    return {for (final (_, f) in files) f.id: _uploads[f.id]!};
  }
  OutboxEntry? status(String id) => _entries[id];

  /// `review_status` terakhir dari server per pengajuan terkirim (view own).
  Map<String, String> _review = {};
  /// `review_note` terakhir dari server (alasan ditolak/dikoreksi reviewer).
  Map<String, String> _reviewNote = {};
  String _reviewAt = '';
  String get _reviewKey => 'review:$userId';
  String reviewOf(String id) => _review[id] ?? 'PENDING_REVIEW';

  /// Alasan/keterangan reviewer untuk kiriman ini (kosong bila belum ada).
  String reviewNoteOf(String id) => _reviewNote[id] ?? '';
  String get reviewCheckedAt => _reviewAt;

  /// Ambil status + alasan review pengajuan milik sendiri. Gagal jaringan dibiarkan
  /// (status lama tetap dipakai); token habis memicu [onUnauthorized].
  Future<void> refreshReview() async {
    final ids = [for (final e in _entries.values) if (e.sent) e.id];
    if (ids.isEmpty) return;
    final next = Map.of(_review);
    final nextNote = Map.of(_reviewNote);
    try {
      for (var i = 0; i < ids.length; i += 100) {
        final (rows, _) = await api.list('mobile_submission', filter: {'id': {r'$in': ids.sublist(i, (i + 100).clamp(0, ids.length))}},
            fields: ['id', 'review_status', 'review_note'], pageSize: 100);
        for (final r in rows) {
          final id = r['id'];
          if (id is! String) continue;
          if (r['review_status'] is String) next[id] = r['review_status'] as String;
          nextNote[id] = '${r['review_note'] ?? ''}';
        }
      }
    } on ApiUnauthorized {
      onUnauthorized?.call();
      rethrow;
    }
    _review = next;
    _reviewNote = nextNote;
    _reviewAt = DateTime.now().toIso8601String();
    await store.write(_reviewKey, jsonEncode({'at': _reviewAt, 's': _review, 'n': _reviewNote}));
  }
  bool isSent(String id) => _entries[id]?.sent ?? false;
  int get sentCount => _entries.values.where((e) => e.sent).length;

  /// Kirim lalu catat hasilnya. Gagal → entri FAILED + pesan, lalu lempar ulang.
  Future<OutboxEntry> submit({required String id, required String kind, required Map<String, dynamic> payload,
      required String capturedAt}) async {
    if (isSent(id)) return _entries[id]!;
    OutboxEntry e;
    try {
      e = await submitToServer(api, id: id, kind: kind, payload: payload, capturedAt: capturedAt);
    } on ApiException catch (x) {
      _entries = {..._entries, id: OutboxEntry(id: id, kind: kind, status: 'FAILED',
          at: DateTime.now().toIso8601String(), error: x.message)};
      await store.write(_key, encodeOutbox(_entries));
      if (x is ApiUnauthorized) onUnauthorized?.call();
      rethrow;
    }
    _entries = {..._entries, id: e};
    await store.write(_key, encodeOutbox(_entries));
    return e;
  }
}
