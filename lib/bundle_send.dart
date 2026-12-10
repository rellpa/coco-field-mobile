// Penyusun payload bundel + pengelola status (doc 140 langkah 3).
//
// Kenapa dipisah dari UI: bundel itu satu `mobile_submission` berisi banyak bagian. Kalau penyusunan
// payload ditulis di dalam halaman, aturannya tidak bisa diuji dan gampang melenceng dari server
// (p1e_bundle.js). Di sini semuanya fungsi murni: masuk KebunBundle, keluar Map payload.
//
// Bentuk yang dihasilkan HARUS sama dengan yang dibaca p1e_bundle.js:
//   { acquisition: {...}, sections: ['gap','lp'], gap: {...}, lp: {...}, ... }
// Yaitu isi bagian ditaruh SEJAJAR dengan `sections`, bukan bersarang, karena itu bentuk yang sudah
// dibaca p1c_monev.js (`p.gap`, `p.req`, ...). Tidak ada penerjemahan nama.
import 'bundle_store.dart';
import 'evidence.dart';
import 'session.dart' show EvidenceRef;

/// Bagian yang boleh ikut bundel, urut sesuai AVAIL Monev (bukan daftar baru).
/// `gap` dipakai sebagai nama bagian meski di p1c ia dibaca dari `p.gap`.
const bundleSectionKeys = ['gap', 'req', 'yield', 'dmp', 'util', 'lp', 'lt', 'vt'];

/// Susun payload satu bundel untuk dikirim sebagai `mobile_submission` kind `BUNDLE`.
///
/// Hanya bagian yang BENAR-BENAR ada isinya yang ikut. Ini penting: server menolak bagian yang
/// kosong (`'Lengkapi isian persiapan lahan.'`), jadi mengirim bagian kosong = bundel ditolak
/// padahal petugas tidak berniat mengisi bagian itu.
Map<String, dynamic> bundlePayload(
  KebunBundle b, {
  required String clientSubmissionId,
  required int userId,
  required String username,
  Map<String, dynamic> app = const {},
}) {
  final on = <String>[];
  final body = <String, dynamic>{};
  for (final k in bundleSectionKeys) {
    final v = b.sections[k];
    // Yang benar-benar diisi saja. Memakai aturan yang sama dengan ceklis hub supaya tidak ada
    // kemungkinan hub menampilkan "terisi" tapi server menerima bagian kosong, atau sebaliknya.
    if (!bundleSectionFilled(k, v)) continue;
    on.add(k);
    body[k] = v;
  }
  return {
    'kind': 'BUNDLE',
    'client_submission_id': clientSubmissionId,
    'bundle_local_id': b.localId,
    // sengaja TIDAK ada `kebun_id`: bundel hanya untuk kebun yang belum terdaftar.
    // Server menolak bundel yang membawa kebun_id (lihat p1e_bundle.js).
    'acquisition': b.acquisition,
    'sections': on,
    ...body,
    'submitted_by': {'id': userId, 'username': username},
    if (app.isNotEmpty) 'app': app,
  };
}

/// Ada isinya atau tidak. Bagian kosong jangan dikirim (server menolaknya).
bool _hasContent(Object? v) {
  if (v == null) return false;
  if (v is Map) return v.isNotEmpty;
  if (v is List) return v.isNotEmpty;
  if (v is String) return v.trim().isNotEmpty;
  if (v is num || v is bool) return true;
  return true;
}

/// Apakah bagian ini benar-benar DIISI petugas — bukan sekadar punya kerangka payload.
///
/// Kenapa perlu dipisah dari [_hasContent]: payload tiap bagian selalu membawa kunci bawaan
/// (`date`, `points`, `lampiran`, `lines`), jadi Map-nya tidak pernah kosong walaupun modul baru
/// dibuka lalu langsung disimpan. Akibatnya hub menyalakan ceklis untuk modul yang tidak diisi —
/// owner 2026-11-18: "ceklis kunjungan yg diisi ga kecentang" dan sebaliknya ceklis menyala padahal
/// kosong. `_hasContent` tetap dipakai untuk memutuskan apa yang dikirim ke server.
bool bundleSectionFilled(String key, Object? v) {
  if (!_hasContent(v)) return false;
  if (v is! Map) return true;
  bool has(Object? x) => switch (x) {
        null => false,
        String s => s.trim().isNotEmpty,
        List l => l.isNotEmpty,
        Map m => m.isNotEmpty,
        num n => n != 0,
        _ => true,
      };
  switch (key) {
    case 'gap':
      final a = v['answers'];
      return a is Map && a.isNotEmpty;
    case 'req':
      return v is List
          ? v.isNotEmpty
          : [v['item_id'], v['qty'], v['reason']].any(has);
    case 'yield':
      return v is List ? v.isNotEmpty : [v['date'], v['qty'], v['type_id']].any(has);
    case 'dmp':
      final a = v['a'], p = v['pests'];
      final anyAct = a is Map && a.values.any((x) => has(x));
      return anyAct || (p is List && p.isNotEmpty) || has(v['note']);
    case 'util':
      return v is List ? v.isNotEmpty : [v['status'], v['qty'], v['reason']].any(has);
    case 'lp':
      // `date` sengaja TIDAK dihitung: tanggal LP terisi otomatis saat draft dibuat, jadi modul yang
      // baru dibuka pun sudah punya tanggal. Yang menandakan petugas benar-benar mengisi: persentase,
      // catatan, atau lampiran. `pct` 0 = belum ada yang disiapkan, tetap dianggap kosong.
      final pct = v['pct'];
      return (pct is num && pct > 0) || has(v['notes']) || has(v['lampiran']);
    case 'lt':
      return has(v['n']) || has(v['points']) || has(v['reason']) || has(v['notes']) || has(v['lampiran']);
    case 'vt':
      return has(v['lines']) || has(v['notes']) || has(v['signer']) || has(v['signature']) || has(v['lampiran']);
    default:
      return true;
  }
}

/// Bagian yang tercatat di bundel ini, urut AVAIL.
List<String> bundleFilledSections(KebunBundle b) =>
    [for (final k in bundleSectionKeys) if (bundleSectionFilled(k, b.sections[k])) k];

/// Bundel siap diajukan? Akuisisi wajib ada; bagian lain opsional.
///
/// Yang TIDAK dicek di sini: kelengkapan akuisisi (petani, kampung, tahun tanam, polygon). Itu
/// sudah divalidasi form akuisisi dan akan divalidasi ulang server. Mengulang di sini hanya membuat
/// dua sumber kebenaran yang bisa melenceng.
String? bundleSubmitBlocker(KebunBundle b, {DateTime? today}) {
  if (b.acquisition.isEmpty) return 'Akuisisi belum diisi';
  if (b.status == BundleStatus.ditolak) return null; // justru boleh diajukan ulang setelah dikoreksi
  if (b.status == BundleStatus.menungguAcc) return 'Bundle sudah diajukan, menunggu ACC';
  return null;
}

/// Terapkan hasil kirim ke bundel: status + id kiriman.
///
/// Dipisah dari UI supaya aturan "kapan jadi MENUNGGU_ACC" ada di satu tempat. Kalau kirim gagal,
/// bundel TIDAK berubah — tetap LOKAL supaya bisa dicoba lagi (draft tidak hilang).
KebunBundle bundleMarkSubmitted(KebunBundle b, String submissionId, {required String now}) {
  b
    ..status = BundleStatus.menungguAcc
    ..submissionId = submissionId
    ..updatedAt = now;
  return b;
}

/// Terapkan status review dari server. `null`/kosong = belum ada kabar, jangan ubah apa pun.
KebunBundle bundleApplyReview(KebunBundle b, String reviewStatus, {required String now}) {
  switch (reviewStatus.trim().toUpperCase()) {
    case 'APPROVED':
      // Sudah dipromosikan: kebunnya kini ada di server, jadi bundel lokal tidak dipakai lagi
      // sebagai baris kebun. Statusnya tetap disimpan untuk jejak.
      b
        ..status = BundleStatus.menungguAcc
        ..updatedAt = now;
    case 'REJECTED':
      b
        ..status = BundleStatus.ditolak
        ..updatedAt = now;
    default:
      break; // PENDING_REVIEW / kosong: tidak ada perubahan
  }
  return b;
}

// --- Penyerapan bagian ke bundel ---------------------------------------------------------------
//
// Kebun bundel (id berawalan `bd-`) belum ada di server, jadi kiriman per bagian TIDAK BISA
// dikirim: `kebun_id`-nya tidak dikenal dan akan ditolak. Yang benar: bagian itu diserap ke bundel,
// lalu ikut terkirim saat `Ajukan bundel`.
//
// Bentuk yang diserap sengaja dibuat SAMA dengan yang dibaca p1c_monev.js (bukan bentuk payload
// GAP/MONEV sendiri), supaya server tidak perlu tahu bagian itu berasal dari layar mana:
//   GAP    : payload GAP  -> {version_no, scope, answers, note}      (p.gap)
//   MONEV  : payload MONEV-> tiap bagian dipisah sesuai p.sections   (p.req, p.lp, ...)

/// Nomor placeholder untuk lampiran yang belum terunggah.
///
/// Sengaja NEGATIF: id server selalu positif, jadi kalau ada placeholder yang lolos ke server,
/// `p1c_monev.js` menolaknya (`'Daftar evidence tidak valid.'`) alih-alih menyimpan rujukan palsu.
/// Tiap bundel mulai dari -1 supaya deterministik dan bisa diuji.
int _placeholderStart(KebunBundle b) => -1;

/// Daftar file yang perlu diunggah saat "Ajukan bundel": `(folder HP, metadata file)`.
///
/// `dir` adalah folder tempat byte-nya benar-benar ada (id draft/modul/bundel), bukan folder bundel.
List<EvidenceRef> bundleUploadRefs(KebunBundle b) => [
      for (final m in b.attachmentMeta)
        if (m['dir'] is String && m['file'] is Map)
          (m['dir'] as String, EvidenceFile.fromJson(m['file'])),
    ].where((r) => r.$2 != null).map((r) => (r.$1, r.$2!)).toList();

/// Daftar file per ruang lampiran: `{'evidence': [...], 'evidence_monev': [...], ...}`.
///
/// Tiap halaman menyimpan lampiran di folder berbeda (`AppDirEvidenceStore(folder:)`), dan
/// `uploadAll` membaca dari SATU store. Jadi pengunggahan bundel harus dikelompokkan per ruang.
Map<String, List<EvidenceRef>> bundleUploadRefsByStore(KebunBundle b) {
  final out = <String, List<EvidenceRef>>{};
  for (final m in b.attachmentMeta) {
    final dir = m['dir'];
    final file = EvidenceFile.fromJson(m['file']);
    if (dir is! String || file == null) continue;
    // Dokumen petani punya jalur sendiri (`petani_dokumen_files`), bukan `attachments`.
    if (m['petani'] == true) continue;
    final store = m['store'] is String ? m['store'] as String : 'evidence';
    (out[store] ??= []).add((dir, file));
  }
  return out;
}

/// Dokumen petani (KTP/KK/foto) yang tercatat di bundel: `placeholder -> (folder HP, file)`.
///
/// Dipisah dari `bundleUploadRefsByStore` karena tujuan unggahnya beda: `petani_dokumen_files`
/// (UUID, lifecyclenya diurus workflow `PD1`) bukan `attachments` (id angka).
Map<int, EvidenceRef> bundlePetaniRefs(KebunBundle b) {
  final out = <int, EvidenceRef>{};
  for (final m in b.attachmentMeta) {
    final p = m['p'], dir = m['dir'];
    final file = EvidenceFile.fromJson(m['file']);
    if (p is! int || dir is! String || file == null || m['petani'] != true) continue;
    out[p] = (dir, file);
  }
  return out;
}

/// Catat lampiran yang diserap ke bundel, lalu kembalikan peta `id file -> placeholder` untuk
/// disisipkan ke payload bagian.
///
/// `dir` = folder HP asal byte (mis. `clientSubmissionId` draft modul). `files` = file yang dirujuk
/// payload bagian tersebut. Placeholder yang sama dipakai ulang kalau file sudah pernah dicatat,
/// supaya serap berulang tidak menumpuk metadata.
///
/// `store` = nama ruang lampiran pemilik file (`evidence` untuk akuisisi, `evidence_monev`,
/// `evidence_gap`). Tiap halaman memakai folder berbeda, jadi tanpa ini saat Ajukan kita membaca
/// folder yang salah dan file dianggap hilang.
Map<String, int> bundleAttachFiles(KebunBundle b, String dir, Iterable<EvidenceFile> files,
        {String store = 'evidence'}) =>
    _attach(b, dir, files, store: store, petani: false);

/// Catat dokumen petani (KTP/KK/foto) di bundel.
///
/// WAJIB lewat helper ini. Flag `petani` sengaja tidak diekspos di `bundleAttachFiles`: kalau
/// pemanggil lupa menandainya, metadata tercatat sebagai lampiran biasa, `bundlePetaniRefs` kosong,
/// dan berkasnya tidak pernah terunggah — persis bug 2026-12-10 (submission a50c4e49) yang lolos
/// karena tesnya menguji flag, bukan pemanggilan yang dipakai produksi.
Map<String, int> bundleAttachPetaniDocs(KebunBundle b, String dir, Iterable<EvidenceFile> files) =>
    _attach(b, dir, files, store: 'evidence', petani: true);

Map<String, int> _attach(KebunBundle b, String dir, Iterable<EvidenceFile> files,
    {required String store, required bool petani}) {
  // Penjaga: dokumen petani tidak boleh masuk jalur lampiran biasa. Tanpa ini, pemanggil yang salah
  // (bug 2026-12-10 di main.dart) tetap "berhasil" — bundel jadi, tapi dokumennya tidak pernah
  // terunggah dan tidak ada yang tahu sampai dicek di server. Lebih baik gagal di sini.
  if (!petani && files.any((f) => docPetaniCategories.contains(f.category))) {
    throw ArgumentError('Dokumen petani (KTP/KK/foto) wajib lewat bundleAttachPetaniDocs(), '
        'bukan bundleAttachFiles() — kalau lewat sini berkasnya tidak ikut terunggah');
  }
  final out = <String, int>{};
  // Mulai dari satu di bawah placeholder terkecil yang sudah dipakai, supaya tidak pernah bentrok.
  var next = _placeholderStart(b);
  for (final m in b.attachmentMeta) {
    final p = m['p'];
    if (p is int && p <= next) next = p - 1;
  }
  for (final f in files) {
    final sudah = b.attachmentMeta.where((m) => m['file'] is Map && (m['file'] as Map)['id'] == f.id).firstOrNull;
    if (sudah != null && sudah['p'] is int) {
      out[f.id] = sudah['p'] as int;
      continue;
    }
    final p = next--;
    b.attachmentMeta.add({'p': p, 'dir': dir, 'store': store, if (petani) 'petani': true, 'file': f.toJson()});
    out[f.id] = p;
  }
  return out;
}

/// Rujukan lampiran yang MASIH placeholder (`attachment_id`/`petani_file_id` negatif) di payload.
///
/// Dipanggil tepat sebelum `submit`: kalau ada sisa, pengajuan dibatalkan. Tanpa ini, berkas yang
/// gagal terunggah tetap tercatat di payload sebagai angka negatif dan tampak "ada lampiran".
/// Hanya dua kunci itu yang diperiksa — angka negatif lain (mis. koordinat) sah.
List<String> bundleUnresolvedRefs(Map<String, dynamic> payload) {
  final out = <String>[];
  // `lampiran` = daftar id polos (bentuk monev `lampiran: [-1]`), jadi angka negatif di dalamnya
  // juga penanda belum terunggah.
  void walk(Object? v, String where, {bool idList = false}) {
    if (v is List) {
      for (var i = 0; i < v.length; i++) {
        final x = v[i];
        if (idList && x is int && x < 0) out.add('$where[$i]');
        walk(x, '$where[$i]');
      }
    } else if (v is Map) {
      for (final e in v.entries) {
        final k = '${e.key}';
        final val = e.value;
        if ((k == 'attachment_id' || k == 'petani_file_id') && val is int && val < 0) {
          out.add('$where.$k');
        }
        walk(val, '$where.$k', idList: k == 'lampiran');
      }
    }
  }

  walk(payload, 'payload');
  return out;
}

/// Tukar placeholder dengan id server di seluruh payload bundel.
///
/// Dipanggil setelah unggah berhasil, tepat sebelum `submit`. Angka negatif yang tidak ada padanannya
/// dibiarkan — server akan menolaknya, dan itu memang yang diinginkan: lebih baik ditolak jelas
/// daripada tersimpan sebagai lampiran palsu.
Map<String, dynamic> bundleResolveAttachments(Map<String, dynamic> payload, Map<int, Object> byPlaceholder) {
  Object? walk(Object? v) {
    if (v is List) return [for (final x in v) walk(x)];
    if (v is Map) return {for (final e in v.entries) '${e.key}': walk(e.value)};
    if (v is int && v < 0 && byPlaceholder.containsKey(v)) return byPlaceholder[v];
    return v;
  }

  return walk(payload) as Map<String, dynamic>;
}

/// Unggah semua lampiran bundel, kembalikan peta `placeholder -> id server`.
///
/// `upload(refs, store)` disuntikkan supaya jalur ini bisa diuji tanpa jaringan. Home memakai
/// `SubmitService.uploadAll` dengan `AppDirEvidenceStore(folder: store)`.
///
/// Kalau salah satu unggahan gagal, exception-nya dibiarkan naik: bundel TIDAK boleh terkirim tanpa
/// lampiran.
Future<Map<int, int>> bundleUploadAll(
  KebunBundle b, {
  required Future<Map<String, Map<String, dynamic>>> Function(List<EvidenceRef> refs, String store) upload,
}) async {
  final byPlaceholder = <int, int>{};
  for (final e in bundleUploadRefsByStore(b).entries) {
    final up = await upload(e.value, e.key);
    for (final m in b.attachmentMeta) {
      final p = m['p'], f = m['file'];
      if (p is! int || f is! Map) continue;
      final att = up[f['id']];
      if (att != null && att['id'] is int) byPlaceholder[p] = att['id'] as int;
    }
  }
  return byPlaceholder;
}

/// Unggah dokumen petani bundel ke `petani_dokumen_files`, kembalikan peta `placeholder -> id baris`.
///
/// `upload(refs)` disuntikkan (di home: `svc.uploadPetaniDocs(..., submissionId: cid)`) supaya jalur
/// ini bisa diuji tanpa jaringan. Id-nya UUID dari `petani_dokumen_files`, karena itu petanya
/// `Object` (bukan `int` seperti lampiran biasa) — keduanya digabung sebelum payload dikirim.
Future<Map<int, Object>> bundleUploadPetaniDocs(
  KebunBundle b, {
  required Future<Map<String, Map<String, dynamic>>> Function(List<EvidenceRef> refs) upload,
}) async {
  final refs = bundlePetaniRefs(b);
  if (refs.isEmpty) return {};
  final up = await upload([for (final e in refs.values) e]);
  return {
    for (final e in refs.entries)
      if (up[e.value.$2.id]?['id'] != null) e.key: up[e.value.$2.id]!['id'] as Object,
  };
}

/// Buang metadata lampiran yang sudah TIDAK dirujuk payload bundel mana pun.
///
/// Dipanggil setelah bagian dihapus (`bundleRemoveSection`) atau setelah serap ulang. Tanpa ini,
/// file milik bagian yang sudah dibuang tetap diunggah saat Ajukan dan jadi lampiran yatim di server.
void bundlePruneAttachments(KebunBundle b) {
  final dipakai = <int>{};
  void walk(Object? v) {
    if (v is List) {
      for (final x in v) {
        walk(x);
      }
    } else if (v is Map) {
      for (final x in v.values) {
        walk(x);
      }
    } else if (v is int && v < 0) {
      dipakai.add(v);
    }
  }

  walk(b.acquisition);
  walk(b.sections);
  b.attachmentMeta.removeWhere((m) => m['p'] is int && !dipakai.contains(m['p'] as int));
}

/// Serap payload GAP ke bundel. Mengembalikan bundel yang sudah diubah.
///
/// `version_no` & `scope` diambil dari payload GAP apa adanya, karena p1c_monev.js membacanya dari
/// sana. `answers` diubah dari daftar {parameter_id, rubric_id} menjadi peta, bentuk yang dipakai
/// `gap` di Monev.
KebunBundle bundleAbsorbGap(KebunBundle b, Map<String, dynamic> gapPayload, {required String now}) {
  final answers = <String, dynamic>{};
  final raw = gapPayload['answers'];
  if (raw is List) {
    for (final a in raw) {
      if (a is Map && a['parameter_id'] != null) answers['${a['parameter_id']}'] = a['rubric_id'];
    }
  }
  b.sections['gap'] = {
    'version_no': gapPayload['formula_version'],
    'scope': gapPayload['scope_code'],
    'answers': answers,
    'note': '${gapPayload['notes'] ?? ''}'.trim(),
    // Foto GAP ikut dicatat. p1c_monev.js memang belum membaca `gap.evidence`, jadi server tidak
    // menolaknya dan id-nya tetap tersimpan di `payload_original` untuk audit. Yang penting: rujukan
    // ke file di HP tidak hilang, jadi tidak dihapus `removeOrphans` sebelum bundel terkirim
    // (doc 208 §M3 — dulu bagian ini dibuang total).
    if (gapPayload['evidence'] is List && (gapPayload['evidence'] as List).isNotEmpty)
      'evidence': gapPayload['evidence'],
  };
  b.updatedAt = now;
  return b;
}

/// Hapus satu bagian dari bundel. `false` = bagian itu memang tidak ada isinya.
///
/// Kenapa perlu: "Hapus draft" di form modul dulu hanya menghapus draft Monev/GAP di HP, sedangkan
/// isinya sudah diserap ke bundel (doc 156). Petugas menekan hapus, kembali ke hub, dan bagian itu
/// masih tercentang — terlihat seperti tombolnya tidak bekerja (owner 2026-11-19).
bool bundleRemoveSection(KebunBundle b, String key) {
  if (!bundleSectionKeys.contains(key)) return false;
  final had = b.sections.containsKey(key);
  b.sections.remove(key);
  // Tanggal kunjungan ikut dibuang kalau tidak ada bagian lain yang tersisa, supaya bundel kembali
  // seperti baru dibuat dan tidak muncul sebagai "kunjungan kosong bertanggal".
  final masihAda = [for (final k in bundleSectionKeys) if (b.sections.containsKey(k)) k];
  if (masihAda.isEmpty) b.sections.remove('_tanggal_monev');
  // Lampiran milik bagian yang baru dibuang tidak boleh ikut terunggah saat Ajukan.
  bundlePruneAttachments(b);
  b.updatedAt = DateTime.now().toUtc().toIso8601String();
  return had;
}

/// Serap payload Monev ke bundel: hanya bagian yang dicantumkan `sections` yang diserap.
///
/// Satu Monev bisa memuat beberapa bagian sekaligus. Masing-masing ditaruh sebagai kunci tersendiri
/// (`lp`, `lt`, `gap`, ...) — persis tempat p1c_monev.js membacanya.
KebunBundle bundleAbsorbMonev(KebunBundle b, Map<String, dynamic> monevPayload, {required String now}) {
  final secs = monevPayload['sections'];
  final on = secs is List ? [for (final s in secs) '$s'] : const <String>[];
  for (final k in on) {
    if (!bundleSectionKeys.contains(k)) continue;
    final v = monevPayload[k];
    if (!_hasContent(v)) continue;
    b.sections[k] = v;
  }
  // Tanggal kunjungan: pakai yang pertama tercatat, jangan ditimpa tiap bagian.
  final tgl = '${monevPayload['tanggal_monev'] ?? ''}'.trim();
  if (tgl.isNotEmpty && !b.sections.containsKey('_tanggal_monev')) {
    b.sections['_tanggal_monev'] = tgl;
  }
  b.updatedAt = now;
  return b;
}
