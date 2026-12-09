// Bundel kebun baru (doc 140): satu kunjungan ke kebun yang BELUM punya baris `kebun` di server
// dicatat sebagai satu kesatuan lokal, lalu diajukan sekali sebagai satu `mobile_submission`
// kind `BUNDLE` dan di-ACC sekali.
//
// Kenapa lapisan ini ada: `fetchKebun` (session.dart) hanya membaca tabel `kebun` dari server,
// sedangkan baris kebun baru lahir setelah ACC + promosi (rv1_promote.js). Akibatnya petugas yang
// baru selesai mengisi akuisisi kembali ke daftar kosong dan tidak bisa mengisi GAP/Monev.
//
// Modul ini SENGAJA tidak menyentuh jaringan dan tidak menyentuh server:
//   - hanya menyimpan bundel di perangkat pembuatnya (keputusan owner: "lokalan aja"),
//   - hanya menggabungkan bundel ke daftar kebun yang sudah ada.
// Kiriman ke server dikerjakan di lapisan lain (langkah 3 dok 140).
//
// Stream kebun bisa dihitung sebelum kebun lahir karena deriveStream (acquisition_rules.dart)
// adalah fungsi murni dari tahun tanam — sama dengan deriveStream server (rv1_promote.js:112).
import 'dart:convert';

import 'acquisition_rules.dart' as rules;
import 'acquisition_rules.dart' show newClientSubmissionId, uuidV4Pattern;
import 'main.dart' show DraftStore;
import 'monev.dart' show monevAvail;

/// Status bundel. `LOKAL` = masih di perangkat, belum diajukan.
enum BundleStatus { lokal, menungguAcc, ditolak }

/// Boleh dihapus dari HP?
///
/// Owner 2026-11-19: "untuk yg statusnya sudah 'menunggu review' tidak bisa dihapus karena sudah
/// masuk di Nocobase". Bundel yang sudah diajukan punya baris `mobile_submission` di server —
/// menghapusnya dari HP hanya membuat petugas mengira pengajuannya hilang, padahal reviewer masih
/// memprosesnya. Bundel DITOLAK masih boleh dihapus: isinya tidak dipakai lagi di server.
bool bundleCanDelete(KebunBundle b) => b.status != BundleStatus.menungguAcc;

/// Alasan tombol hapus dimatikan (`null` = boleh dihapus).
String? bundleDeleteBlocker(KebunBundle b) => b.status == BundleStatus.menungguAcc
    ? 'Sudah masuk NocoBase dan sedang direview. Tidak bisa dihapus dari HP.'
    : null;


const _statusCode = {
  BundleStatus.lokal: 'LOKAL',
  BundleStatus.menungguAcc: 'MENUNGGU_ACC',
  BundleStatus.ditolak: 'DITOLAK',
};

const _codeStatus = {
  'LOKAL': BundleStatus.lokal,
  'MENUNGGU_ACC': BundleStatus.menungguAcc,
  'DITOLAK': BundleStatus.ditolak,
};

/// Label yang tampil di daftar pilih kebun (doc 140 §6.2).
const _statusLabel = {
  BundleStatus.lokal: 'BUNDLE · belum diajukan',
  BundleStatus.menungguAcc: 'MENUNGGU ACC',
  BundleStatus.ditolak: 'DITOLAK · perbaiki',
};

/// Kata pertama label = kode yang ditampilkan tebal di pemilih kebun.
String bundleCode(BundleStatus s) => _statusLabel[s]!;

/// Satu bundel = satu kunjungan ke kebun yang belum terdaftar.
class KebunBundle {
  KebunBundle({
    required this.localId,
    this.status = BundleStatus.lokal,
    this.submissionId = '',
    required this.createdAt,
    required this.acquisition,
    Map<String, dynamic>? sections,
    List<String>? evidenceDirs,
    List<Map<String, dynamic>>? attachmentMeta,
    this.updatedAt = '',
  })  : sections = sections ?? <String, dynamic>{},
        evidenceDirs = evidenceDirs ?? <String>[],
        attachmentMeta = attachmentMeta ?? <Map<String, dynamic>>[];

  /// Id lokal yang tetap sejak bundel dibuat (dipakai sebagai id kebun di HP).
  /// Selalu berawalan `bd-` supaya tidak pernah bentrok dengan id kebun server (uuid).
  final String localId;
  BundleStatus status;
  /// Id `mobile_submission` setelah diajukan (kosong selama masih LOKAL).
  String submissionId;
  final String createdAt;
  String updatedAt;

  /// Payload akuisisi apa adanya (bentuk yang sudah diterima rv1_promote.js).
  Map<String, dynamic> acquisition;

  /// Bagian lain yang dicatat saat kunjungan: `gap`, `req`, `yield`, `util`, `dmp`, `lp`, `lt`, `vt`.
  /// Bentuknya identik dengan yang dibaca p1c_monev.js, jadi tidak ada penerjemahan.
  final Map<String, dynamic> sections;

  /// Folder lampiran HP yang masih dirujuk bundel ini: `clientSubmissionId` draft akuisisi/modul yang
  /// isinya sudah diserap, dan `localId` bundel untuk evidence milik bundel sendiri.
  ///
  /// Kenapa harus disimpan: begitu draft akuisisi dihapus (`_makeBundle`), `removeOrphans` tidak lagi
  /// melihat id-nya dan akan menghapus folder evidence-nya — padahal bundel belum terkirim dan
  /// lampirannya belum diunggah. Akibatnya "Ajukan bundel" gagal dengan
  /// `File ... hilang dari perangkat` (doc 208 §M4).
  final List<String> evidenceDirs;

  /// Lampiran yang sudah DISERAP ke bundel tetapi belum diunggah. Tiap entri berisi `p`
  /// (placeholder angka negatif), `dir` (folder HP), dan `file` (metadata `EvidenceFile`).
  ///
  /// Bundel harus bisa dibuat tanpa sinyal, jadi saat serap tiap file diberi id sementara (angka
  /// negatif) yang ditaruh di payload bagian. Saat "Ajukan bundel", file diunggah lalu placeholder
  /// itu ditukar dengan id server — jadi urutannya benar: unggah → id → payload → hash → create
  /// (doc 205). Tanpa ini, `lampiran` selalu `[]` karena id server belum ada (doc 208 §M2).
  final List<Map<String, dynamic>> attachmentMeta;

  bool get isLocal => localId.startsWith(bundleIdPrefix);

  /// Tahun tanam dari payload akuisisi, mis. `2026` atau `2026-03-14`.
  String get tahunTanam {
    final k = acquisition['kebun'];
    if (k is Map) return '${k['tahun_tanam'] ?? ''}'.trim();
    return '';
  }

  /// Nama petani untuk baris kedua daftar (payload akuisisi: SIDX atau calon baru).
  String get petaniNama {
    final p = acquisition['petani'];
    if (p is! Map) return '';
    return '${p['nama'] ?? ''}'.trim();
  }

  String get kampungNama {
    final k = acquisition['kebun'];
    if (k is! Map) return '';
    return '${k['kampung'] ?? ''}'.trim();
  }

  bool get punyaIsi => acquisition.isNotEmpty || sections.isNotEmpty;

  /// Nama bagian yang sudah terisi (dipakai untuk ringkasan UI).
  List<String> get filledSections => [
        for (final e in sections.entries)
          if (_notEmpty(e.value)) e.key,
      ];

  static bool _notEmpty(Object? v) {
    if (v == null) return false;
    if (v is Map) return v.isNotEmpty;
    if (v is List) return v.isNotEmpty;
    if (v is String) return v.trim().isNotEmpty;
    return true;
  }

  /// Stream kebun hasil turunan tahun tanam — dipakai untuk AVAIL bagian Monev & scope GAP.
  /// Sama dengan server (rv1_promote.js deriveStream), jadi bundel divalidasi terhadap stream
  /// yang sama seperti nanti setelah kebun lahir.
  rules.StreamCandidate stream({DateTime? today}) => bundleStreamOf(tahunTanam, today: today);

  /// Apakah stream pasti dari tahun tanam yang diisi? `false` bila hanya tahun berjalan
  /// (presisi tahun) — lihat acquisition_rules.streamIsCertain.
  bool streamIsCertain({DateTime? today}) {
    final t = rules.parseTanam(tahunTanam);
    return t.ok && t.filled && rules.streamIsCertain(t, today: today);
  }

  Map<String, dynamic> toJson() => {
        'version': 1,
        'localId': localId,
        'status': _statusCode[status],
        'submissionId': submissionId,
        'createdAt': createdAt,
        'updatedAt': updatedAt,
        'acquisition': acquisition,
        'sections': sections,
        'evidenceDirs': evidenceDirs,
        'attachmentMeta': attachmentMeta,
      };

  static KebunBundle? fromJson(Object? j) {
    if (j is! Map || j['version'] != 1) return null;
    final id = '${j['localId'] ?? ''}';
    if (!id.startsWith(bundleIdPrefix)) return null;
    Map<String, dynamic> m(Object? v) => v is Map ? v.cast<String, dynamic>() : <String, dynamic>{};
    return KebunBundle(
      localId: id,
      status: _codeStatus['${j['status']}'] ?? BundleStatus.lokal,
      submissionId: '${j['submissionId'] ?? ''}',
      createdAt: '${j['createdAt'] ?? ''}',
      updatedAt: '${j['updatedAt'] ?? ''}',
      acquisition: m(j['acquisition']),
      sections: m(j['sections']),
      evidenceDirs: [for (final d in (j['evidenceDirs'] as List? ?? const [])) if (d is String) d],
      attachmentMeta: [
        for (final m in (j['attachmentMeta'] as List? ?? const []))
          if (m is Map) m.cast<String, dynamic>(),
      ],
    );
  }
}

const bundleIdPrefix = 'bd-';

/// Stream dari teks tahun tanam. Kosong/keliru → `unknown` (perilaku server: `UNKNOWN`).
rules.StreamCandidate bundleStreamOf(String tahunTanam, {DateTime? today}) {
  if (tahunTanam.trim().isEmpty) return rules.StreamCandidate.unknown;
  final t = rules.parseTanam(tahunTanam);
  if (!t.ok || !t.filled) return rules.StreamCandidate.unknown; // kosong/keliru = UNKNOWN, sama dengan server
  return rules.deriveStream(t, today: today);
}

/// Bagian Monev yang tersedia untuk SEMUA stream — aman diisi walau stream belum pasti.
///
/// Kenapa perlu: untuk bundel, stream menentukan bagian mana yang boleh diisi. Kalau petugas memilih
/// "Hanya tahun" pada tahun berjalan, stream bisa terbaca lebih tua (DEV→PRES, lihat
/// acquisition_rules.streamIsCertain). Jadi bagian yang hanya ada di sebagian stream ditahan dulu.
/// Datanya diambil dari [monevAvail] — bukan daftar kedua yang bisa melenceng.
const bundleSafeSections = ['dmp', 'lp', 'lt', 'util', 'vt'];

/// Bagian yang HANYA tersedia di sebagian stream: bergantung presisi tahun tanam.
/// Saat ini `gap`, `req`, `yield` (tidak ada di DEVELOPMENT).
List<String> bundleRiskySections() {
  final all = <String>{for (final v in monevAvail.values) ...v};
  return [for (final s in all) if (!bundleSafeSections.contains(s)) s];
}

/// Bagian GAP di hub bundel.
///
/// Kenapa terpisah dari `monevAvail`: untuk stream DEVELOPMENT bagian GAP **tidak ada** di Monev
/// (`monevAvail['DEVELOPMENT']` = lp/lt/vt/util/dmp) karena penilaian GAP Awal adalah modul berdiri
/// sendiri. Akibatnya hub bundel kebun baru (tanam tahun ini → DEVELOPMENT) kehilangan bagian GAP,
/// padahal hub sudah menyambungkan kunci `gap` ke form GAP. GAP sendiri tersedia untuk semua stream
/// (paket DEV/FULL/PRES_CONT), tetapi paketnya bergantung stream → ikut ditahan saat stream belum
/// pasti, sama seperti bagian lain yang hanya ada di sebagian stream (doc 142).
const bundleGapSection = 'gap';

/// Bagian yang boleh diisi untuk bundel ini.
///
/// `certain == true` → semua bagian stream hasil turunan tahun tanam + GAP.
/// `certain == false` → hanya bagian yang ada di semua stream; sisanya ditahan sampai tanggal lengkap.
List<String> bundleAllowedSections(KebunBundle b, {DateTime? today}) {
  final avail = monevAvail[bundleStreamCode(b.tahunTanam, today: today)] ?? const <String>[];
  if (!b.streamIsCertain(today: today)) {
    return [for (final s in avail) if (bundleSafeSections.contains(s)) s];
  }
  return avail.contains(bundleGapSection)
      ? List<String>.from(avail)
      : <String>[bundleGapSection, ...avail];
}

/// Bagian yang ditahan karena stream belum pasti, urut sesuai AVAIL stream-nya (GAP paling depan).
List<String> bundleLockedSections(KebunBundle b, {DateTime? today}) {
  if (b.streamIsCertain(today: today)) return const <String>[];
  final avail = monevAvail[bundleStreamCode(b.tahunTanam, today: today)] ?? const <String>[];
  final risky = [for (final s in avail) if (!bundleSafeSections.contains(s)) s];
  return risky.contains(bundleGapSection) ? risky : <String>[bundleGapSection, ...risky];
}

/// Kode stream untuk daftar kebun & AVAIL Monev (`DEVELOPMENT`, `PRESERVATION`, ...).
String bundleStreamCode(String tahunTanam, {DateTime? today}) =>
    bundleStreamOf(tahunTanam, today: today).name.toUpperCase();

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

/// Simpanan bundel per user di perangkat (kunci `bundle:<userId>`), pola sama dengan
/// `bootstrap:<userId>` dan draft lain: satu entri JSON utuh, ditulis lewat [DraftStore].
class BundleStore {
  BundleStore({required this.store, required this.userId});
  final DraftStore store;
  final int userId;

  String get _key => 'bundle:$userId';

  Future<List<KebunBundle>> load() async {
    String? raw;
    try {
      raw = await store.read(_key);
    } catch (_) {
      return <KebunBundle>[];
    }
    if (raw == null || raw.trim().isEmpty) return <KebunBundle>[];
    Object? j;
    try {
      j = jsonDecode(raw);
    } on FormatException {
      return <KebunBundle>[]; // data rusak jangan mematikan daftar kebun
    }
    if (j is! List) return <KebunBundle>[];
    return [for (final x in j) ?KebunBundle.fromJson(x)];
  }

  Future<void> save(List<KebunBundle> all) =>
      store.write(_key, jsonEncode([for (final b in all) b.toJson()]));

  /// Tambah atau ganti bundel dengan `localId` yang sama.
  Future<List<KebunBundle>> put(KebunBundle b) async {
    final all = await load();
    final i = all.indexWhere((x) => x.localId == b.localId);
    if (i < 0) {
      all.add(b);
    } else {
      all[i] = b;
    }
    await save(all);
    return all;
  }

  Future<List<KebunBundle>> remove(String localId) async {
    final all = await load()..removeWhere((x) => x.localId == localId);
    await save(all);
    return all;
  }

  Future<KebunBundle?> get(String localId) async {
    for (final b in await load()) {
      if (b.localId == localId) return b;
    }
    return null;
  }
}

/// Satu baris daftar kebun untuk bundel — bentuknya SAMA dengan entri `kebun` hasil
/// `fetchKebun` (session.dart), supaya semua pemakai daftar tidak perlu tahu soal bundel.
Map<String, dynamic> bundleKebunRow(KebunBundle b, {DateTime? today}) {
  final petani = b.petaniNama;
  final kampung = b.kampungNama;
  final code = bundleCode(b.status);
  final stream = bundleStreamCode(b.tahunTanam, today: today);
  return {
    'id': b.localId,
    'label': [code, if (petani.isNotEmpty) petani, if (kampung.isNotEmpty) kampung].join(' · '),
    'stream': stream,
    'streamCurrent': stream,
    'devFinal': false,
    'contDone': false,
    // Penanda khusus bundel; pemakai lama boleh mengabaikannya.
    'bundle': true,
    'bundleStatus': b.status.name,
    'bundleSubmissionId': b.submissionId,
  };
}

/// Gabungkan bundel ke daftar kebun server.
///
/// Aturan (doc 140 §6.2):
///  - bundel tampil PALING ATAS, urut yang terbaru dulu;
///  - daftar server tidak diubah sama sekali (urutan & isinya tetap);
///  - tidak ada bundel → hasilnya persis daftar server (perilaku lama tidak berubah).
List<Map<String, dynamic>> mergeKebunWithBundles(
  List<Map<String, dynamic>> serverKebun,
  List<KebunBundle> bundles, {
  DateTime? today,
}) {
  if (bundles.isEmpty) return List<Map<String, dynamic>>.of(serverKebun);
  // Yang belum di-ACC dulu (paling perlu perhatian), lalu yang terbaru.
  final order = {
    BundleStatus.ditolak: 0,
    BundleStatus.lokal: 1,
    BundleStatus.menungguAcc: 2,
  };
  final sorted = [...bundles]
    ..sort((a, b) {
      final c = (order[a.status] ?? 9).compareTo(order[b.status] ?? 9);
      return c != 0 ? c : b.createdAt.compareTo(a.createdAt);
    });
  return [
    for (final b in sorted) bundleKebunRow(b, today: today),
    ...serverKebun,
  ];
}

/// Tanggal kunjungan yang tercatat di bundel (dari Monev pertama), kosong bila belum ada.
String bundleVisitDate(KebunBundle b) => '${b.sections['_tanggal_monev'] ?? ''}'.trim();

/// Urutan daftar bundel di beranda.
///
/// Owner 2026-11-18: "urutannya by latest (mungkin bisa ditambahin sort date juga)". Dua urutan
/// yang masuk akal untuk petugas: yang terbaru dibuat, atau menurut tanggal kunjungan.
enum BundleSort { terbaru, tanggal }

/// Tanggal acuan urutan menurut pilihan petugas.
///  - [BundleSort.terbaru]  → waktu bundel dibuat (kunjungan terbaru di HP).
///  - [BundleSort.tanggal]  → tanggal kunjungan yang tercatat (tanggal kerja di lapangan).
DateTime? bundleSortTime(KebunBundle b, BundleSort sort) => switch (sort) {
      BundleSort.terbaru => DateTime.tryParse(b.createdAt) ??
          DateTime.tryParse(bundleVisitDate(b)),
      BundleSort.tanggal => DateTime.tryParse(bundleVisitDate(b)) ??
          DateTime.tryParse(b.createdAt),
    };

/// Urutkan bundel untuk ditampilkan, terbaru dulu. Yang tanggalnya tidak bisa dibaca ditaruh di
/// belakang supaya bundel yang datanya belum lengkap tidak menutupi bundel yang sudah diisi.
List<KebunBundle> bundleSorted(List<KebunBundle> all, BundleSort sort) => [...all]..sort((a, b) {
      final x = bundleSortTime(a, sort), y = bundleSortTime(b, sort);
      if (x == null && y == null) return b.createdAt.compareTo(a.createdAt);
      if (x == null) return 1;
      if (y == null) return -1;
      final c = y.compareTo(x);
      return c != 0 ? c : b.createdAt.compareTo(a.createdAt);
    });

/// Id kiriman (`client_submission_id`) untuk bundel ini.
///
/// WAJIB stabil antar percobaan: `submitToServer` memakai id ini sebagai kunci idempoten. Kalau id
/// dibuat baru setiap kali tombol ditekan, kirim ulang setelah gagal akan membuat pengajuan ganda di
/// server. Karena itu: pakai `submissionId` kalau sudah ada, kalau belum turunkan UUID v4 yang
/// disimpan sekali di `sections` — bukan dibuat ulang tiap panggilan.
String bundleClientId(KebunBundle b) {
  if (b.submissionId.trim().isNotEmpty) return b.submissionId.trim();
  final saved = '${b.sections[bundleClientIdKey] ?? ''}'.trim();
  if (uuidV4Pattern.hasMatch(saved)) return saved;
  final id = newClientSubmissionId();
  b.sections[bundleClientIdKey] = id;
  return id;
}

/// Kunci penyimpanan `client_submission_id` di dalam `sections`.
/// Berawalan `_` supaya tidak pernah dianggap nama bagian Monev.
const bundleClientIdKey = '_client_submission_id';

/// Apakah id ini id bundel lokal (belum ada di server).
bool isBundleKebunId(String id) => id.startsWith(bundleIdPrefix);

/// Bangun bundel baru dari draft akuisisi yang sedang diisi.
KebunBundle newBundle({
  required String localId,
  required Map<String, dynamic> acquisition,
  required String now,
  Map<String, dynamic>? sections,
  List<String>? evidenceDirs,
  List<Map<String, dynamic>>? attachmentMeta,
}) {
  assert(localId.startsWith(bundleIdPrefix), 'localId bundel harus berawalan $bundleIdPrefix');
  return KebunBundle(
    localId: localId,
    createdAt: now,
    updatedAt: now,
    acquisition: acquisition,
    sections: sections,
    evidenceDirs: evidenceDirs,
    attachmentMeta: attachmentMeta,
  );
}
