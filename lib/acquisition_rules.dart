import 'dart:math' as math;

/// Local mirror of selected B3b v26 rules (kbParseTanam/kbCheckTanam,
/// kbDeriveStream, kbRingAreaSigned). Preview only: the server must
/// recompute everything at review/promotion (doc 101 §2).

enum TanamPrecision { exactDate, yearOnly, unknown }

enum StreamCandidate { development, preservation, rehabilitation, unknown }

const luasWarnHa = 10.0; // B3b KB.LUAS_WARN_HA
const _earthRadius = 6378137.0; // B3b KB.R_EARTH

class TanamResult {
  const TanamResult._(this.ok, this.precision, this.date, this.year, this.error);
  const TanamResult.empty() : this._(true, TanamPrecision.unknown, null, null, null);
  const TanamResult.year(int y) : this._(true, TanamPrecision.yearOnly, null, y, null);
  const TanamResult.date(DateTime d)
      : this._(true, TanamPrecision.exactDate, d, null, null);
  const TanamResult.error(String message)
      : this._(false, TanamPrecision.unknown, null, null, message);

  final bool ok;
  final TanamPrecision precision;
  final DateTime? date; // UTC midnight
  final int? year;
  final String? error;

  bool get filled => ok && precision != TanamPrecision.unknown;
}

/// Tahun (`2023`) atau tanggal (`2023-03-14`); kosong = belum diisi.
/// Masa depan ditolak seperti kbCheckTanam.
TanamResult parseTanam(String text, {DateTime? today}) {
  final s = text.trim();
  if (s.isEmpty) return const TanamResult.empty();
  final now = (today ?? DateTime.now()).toUtc();
  if (RegExp(r'^\d{4}$').hasMatch(s)) {
    final y = int.parse(s);
    if (y > now.year) return const TanamResult.error('Tahun Tanam tidak boleh di masa depan');
    return TanamResult.year(y);
  }
  final m = RegExp(r'^(\d{4})-(\d{2})-(\d{2})$').firstMatch(s);
  if (m != null) {
    final y = int.parse(m[1]!), mo = int.parse(m[2]!), d = int.parse(m[3]!);
    final date = DateTime.utc(y, mo, d);
    if (date.year == y && date.month == mo && date.day == d) {
      if (date.isAfter(DateTime.utc(now.year, now.month, now.day))) {
        return const TanamResult.error('Tahun Tanam tidak boleh di masa depan');
      }
      return TanamResult.date(date);
    }
  }
  return const TanamResult.error('Isi tahun (2026) atau tanggal (2026-03-14)');
}

/// kbDeriveStream: <6 bulan DEV, <36 PRES, selebihnya REHAB.
/// Tahun saja dihitung dari 1 Januari (umur perkiraan).
StreamCandidate deriveStream(TanamResult t, {DateTime? today}) {
  if (!t.filled) return StreamCandidate.unknown;
  final start = t.date ?? DateTime.utc(t.year!, 1, 1);
  final now = (today ?? DateTime.now()).toUtc();
  var months = (now.year - start.year) * 12 + (now.month - start.month);
  if (now.day < start.day) months -= 1;
  if (months < 0) return StreamCandidate.unknown;
  if (months < 6) return StreamCandidate.development;
  if (months < 36) return StreamCandidate.preservation;
  return StreamCandidate.rehabilitation;
}

String streamLabel(StreamCandidate s) => switch (s) {
      StreamCandidate.development => 'Development',
      StreamCandidate.preservation => 'Preservation',
      StreamCandidate.rehabilitation => 'Rehabilitation',
      StreamCandidate.unknown => 'Belum diketahui',
    };

/// Bisakah stream ditentukan PASTI dari pilihan ini?
///
/// Kenapa perlu: kalender tanam menawarkan "Hanya tahun" (presisi tahun). Tahun saja dihitung dari
/// 1 Januari, jadi kebun yang baru ditanam bulan ini pun terlihat berumur 10 bulan. Untuk tahun
/// berjalan itu berarti DEVELOPMENT bisa terbaca PRESERVATION — dan stream menentukan bagian mana
/// yang boleh diisi (AVAIL). Tahun-tahun lampau tidak terpengaruh karena selisihnya sudah > 12 bulan
/// sehingga selalu jatuh di stream yang sama (PRESERVATION / REHABILITATION).
///
/// Dipakai untuk menaruh peringatan di UI, bukan untuk memblokir: owner 2026-11-16 memutuskan
/// opsi "Hanya tahun" tetap ada, cukup diberi warning agar petugas sadar.
bool streamIsCertain(TanamResult t, {DateTime? today}) {
  if (!t.filled) return false;
  if (t.precision == TanamPrecision.exactDate) return true;
  final now = (today ?? DateTime.now()).toUtc();
  // Tahun lampau: umur sudah lewat 12 bulan, tidak ada batas stream di rentang itu.
  return t.year! < now.year;
}

/// Peringatan singkat saat stream belum pasti (dipakai di bawah input tahun tanam).
String? streamWarn(TanamResult t, {DateTime? today}) {
  if (!t.filled || streamIsCertain(t, today: today)) return null;
  return 'Hanya tahun: stream dihitung dari 1 Januari, jadi bisa lebih tua dari sebenarnya. '
      'Isi tanggal lengkap kalau tahu.';
}

/// Spherical ring area in m² (same formula as kbRingAreaSigned), rounded
/// like B3b to 0.01 m². Accepts closed or open [lng, lat] rings.
double ringAreaM2(List<List<double>> ring) {
  final open = List<List<double>>.of(ring);
  if (open.length > 1 &&
      open.first[0] == open.last[0] &&
      open.first[1] == open.last[1]) {
    open.removeLast();
  }
  if (open.length < 3) return 0;
  const d2r = math.pi / 180;
  var a = 0.0;
  for (var i = 0; i < open.length; i++) {
    final p1 = open[i], p2 = open[(i + 1) % open.length];
    a += (p2[0] - p1[0]) * d2r *
        (2 + math.sin(p1[1] * d2r) + math.sin(p2[1] * d2r));
  }
  final m2 = (a * _earthRadius * _earthRadius / 2).abs();
  return (m2 * 100).round() / 100;
}

/// Hektar dibulatkan 2 desimal seperti B3b (area_ha).
double ringAreaHa(List<List<double>> ring) =>
    (ringAreaM2(ring) / 100).round() / 100;

/// UUID v4 for `client_submission_id` (doc 101 §2): created once per draft,
/// never regenerated. No extra dependency.
String newClientSubmissionId([math.Random? random]) {
  final r = random ?? math.Random.secure();
  final b = List<int>.generate(16, (_) => r.nextInt(256));
  b[6] = (b[6] & 0x0f) | 0x40;
  b[8] = (b[8] & 0x3f) | 0x80;
  final h = b.map((x) => x.toRadixString(16).padLeft(2, '0')).join();
  return '${h.substring(0, 8)}-${h.substring(8, 12)}-${h.substring(12, 16)}-'
      '${h.substring(16, 20)}-${h.substring(20)}';
}

final uuidV4Pattern = RegExp(
    r'^[0-9a-f]{8}-[0-9a-f]{4}-4[0-9a-f]{3}-[89ab][0-9a-f]{3}-[0-9a-f]{12}$');
