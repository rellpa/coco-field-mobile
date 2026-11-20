import 'dop.dart';

/// Saring + cari tugas DOP **dari data yang sudah ada di HP** (doc 187, fase F2 — opsi B3):
/// daftar padat + baris pencarian + chip status/jenis. Tidak ada permintaan jaringan baru;
/// pemanggil ([DopPage]) yang memasok daftar cache dan aturan aksinya, file ini hanya
/// menyediakan predikat murni supaya mudah diuji.
///
/// Istilah chip mengikuti mockup B3 (`proto/dop_redesign_v1.html`) dan label app
/// ([dopActLabel]): status perlu tindakan/terlambat/hari ini/besok/selesai/semua, jenis
/// Monev/Sekolah Lapang/Akuisisi kebun/Lainnya.

/// Chip status (baris atas). `act` = "Perlu tindakan" (default) — tugas yang aksinya bisa
/// dikerjakan / menunggu kirim / ditolak server.
const dopFltStatuses = <(String key, String label)>[
  ('act', 'Perlu tindakan'),
  ('terlambat', 'Terlambat'),
  ('hari', 'Hari ini'),
  ('besok', 'Besok'),
  ('done', 'Selesai'),
  ('all', 'Semua'),
];

/// Chip jenis aktivitas; '' = semua jenis. Urutannya mengikuti kunci [dopActLabel].
const dopFltKinds = <String>['', 'MONEV', 'SL', 'AKUISISI', 'LAINNYA'];

/// Label chip jenis ('' -> "Semua jenis").
String dopFltKindLabel(String kind) => kind.isEmpty ? 'Semua jenis' : dopActLabel[kind] ?? kind;

/// Tanggal `YYYY-MM-DD` digeser `n` hari (dipakai chip "Besok"). Bekerja pada komponen
/// tanggal saja (UTC) supaya tidak terpengaruh zona waktu HP.
String dopDayPlus(String day, int n) {
  final x = DateTime.tryParse(day);
  if (x == null) return day;
  final y = DateTime.utc(x.year, x.month, x.day).add(Duration(days: n));
  String p(int v) => v.toString().padLeft(2, '0');
  return '${y.year}-${p(y.month)}-${p(y.day)}';
}

/// Cocok dengan chip status? [act]/[queued]/[rejected] diisi pemanggil dari aturan aksi
/// ([dopActions]) dan antrean HP supaya file ini tidak perlu tahu soal itu.
/// `terlambat` = task masih OPEN tapi tanggalnya sudah lewat.
bool dopFltStatusHit(DopTask t, String status, {required String today, required String tomorrow,
    required bool act, required bool queued, required bool rejected}) => switch (status) {
  'act' => act || queued || rejected,
  'terlambat' => t.status == 'OPEN' && t.day.compareTo(today) < 0,
  'hari' => t.day == today,
  'besok' => t.day == tomorrow,
  'done' => t.status != 'OPEN',
  _ => true,
};

/// Cocok dengan chip jenis aktivitas? `kind` kosong = semua jenis lolos.
bool dopFltKindHit(DopTask t, String kind) => kind.isEmpty || t.activityType == kind;

/// Cocok dengan kata kunci pencarian (tanpa lihat huruf besar/kecil): kode tugas,
/// ID/nama kebun, serta ID/nama petani dari label cache. Kosong = semua lolos.
bool dopSearchHit(DopTask t, String query, {Map<String, String> kebunLabels = const {},
    Map<String, String> petaniLabels = const {}}) {
  final q = query.trim().toLowerCase();
  if (q.isEmpty) return true;
  final fields = <String>[
    t.code,
    t.targetPetaniId,
    t.targetKampungId,
    ...t.kebunIds,
    for (final id in t.kebunIds) kebunLabels[id] ?? '',
    petaniLabels[t.targetPetaniId] ?? '',
  ];
  return fields.any((f) => f.toLowerCase().contains(q));
}
