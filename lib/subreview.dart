/// Sumber tunggal tabel "perlu ditinjau vs langsung" untuk kiriman mobile
/// (doc 191 / 194). Nilai di sini HARUS sama persis dengan `seed/kind_review.json`;
/// dijaga oleh `test/subreview_test.dart` (sisi app) dan tes blok web (sisi JS)
/// supaya tabel tidak terpisah jalan.
///
/// Aturan (doc 194): yang **mengubah master data** (kebun/petani/polygon) perlu
/// ditinjau tim (SUP-AL) dulu; yang **laporan kegiatan rutin** langsung diterapkan.
library;

/// Kind kiriman yang harus ditinjau tim (SUP-AL) dulu sebelum masuk data utama.
/// = `perlu_review` di `seed/kind_review.json`.
const perluReviewKinds = <String>{'ACQUISITION', 'BUNDLE', 'GAP'};

/// Kind kiriman yang langsung diterapkan tanpa antre review.
/// = `langsung` di `seed/kind_review.json`.
const langsungKinds = <String>{'MONEV', 'SL', 'DOP_DONE', 'DOP_REASON', 'DOP_UPDATE'};

/// Keterangan singkat sebelum kirim per kind (kalimat sama dengan `hint` di JSON).
const kindHints = <String, String>{
  'MONEV': 'Laporan monev langsung masuk ke data kebun. Tidak perlu ditinjau.',
  'SL': 'Laporan sekolah lapang langsung masuk. Tidak perlu ditinjau.',
  'DOP_DONE': 'Tugas DOP langsung ditandai selesai. Tidak perlu ditinjau.',
  'DOP_REASON': 'Alasan tidak terlaksana langsung tercatat di tugas. Tidak perlu ditinjau.',
  'DOP_UPDATE': 'Minta perbarui laporan langsung tercatat. Tidak perlu ditinjau.',
  'ACQUISITION': 'Pengajuan petani/kebun baru DITINJAU dulu oleh tim (SUP-AL) sebelum masuk data utama.',
  'BUNDLE': 'Bundel kebun baru DITINJAU dulu oleh tim (SUP-AL) sebelum dipromosikan.',
  'GAP': 'Penilaian gap DITINJAU dulu oleh tim (SUP-AL) sebelum masuk data utama.',
};

/// Kind kiriman ini perlu ditinjau tim (SUP-AL) dulu? (ACQUISITION/BUNDLE/GAP)
bool perluReview(String kind) => perluReviewKinds.contains(kind.toUpperCase());

/// Keterangan singkat sebelum kirim (kalimat sama dengan `seed/kind_review.json`).
/// Kosong bila kind tak dikenal — pemanggil boleh melewatkannya.
String kirimHint(String kind) => kindHints[kind.toUpperCase()] ?? '';

/// Kata status pengaju untuk kiriman yang masih menunggu (doc 194 §App): yang
/// perlu ditinjau berbunyi "Menunggu ditinjau", yang langsung "Menunggu diproses".
/// Makna status (SubSt.review) tidak berubah — hanya katanya.
String statusMenungguLabel(String kind) =>
    perluReview(kind) ? 'Menunggu ditinjau' : 'Menunggu diproses';

/// Kata status pengaju untuk kiriman yang sudah diterapkan (doc 194 §App).
/// Netral untuk semua jenis kiriman (bukan hanya kebun).
const statusDiterapkanLabel = 'Diterapkan';

/// Penanda ringkas di daftar tugas DOP untuk tugas yang hasilnya perlu ditinjau.
const perluDitinjauLabel = 'Perlu ditinjau';

/// Kind kiriman mobile yang dipicu sebuah tugas DOP (doc 194 §Daftar DOP):
/// tugas aktivitas AKUISISI menghasilkan kiriman akuisisi (perlu ditinjau),
/// tugas lain hanya menghasilkan aksi DOP (DOP_DONE/REASON/UPDATE → langsung).
String dopActivityKind(String activityType) =>
    activityType.toUpperCase() == 'AKUISISI' ? 'ACQUISITION' : 'DOP_DONE';
