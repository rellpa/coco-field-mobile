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
