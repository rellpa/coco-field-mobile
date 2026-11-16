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
    if (!_hasContent(v)) continue;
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

/// Bagian yang tercatat di bundel ini, urut AVAIL.
List<String> bundleFilledSections(KebunBundle b) =>
    [for (final k in bundleSectionKeys) if (_hasContent(b.sections[k])) k];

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
