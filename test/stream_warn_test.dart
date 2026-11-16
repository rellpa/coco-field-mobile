// Uji peringatan "Hanya tahun" (owner 2026-11-16: opsi tetap ada, tapi user harus sadar).
//
// Inti aturan: tahun saja dihitung dari 1 Januari, jadi untuk TAHUN BERJALAN stream bisa terbaca
// lebih tua (DEVELOPMENT -> PRESERVATION). Tahun lampau aman: selisihnya sudah > 12 bulan sehingga
// tidak ada batas stream di rentang itu.
import 'package:coco/acquisition_rules.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  final now = DateTime.utc(2026, 11, 16); // tanggal owner sekarang

  test('tanggal lengkap = pasti, tanpa warning', () {
    for (final s in ['2026-11-10', '2025-02-01', '2018-05-20']) {
      final t = parseTanam(s, today: now);
      expect(t.filled, isTrue);
      expect(streamIsCertain(t, today: now), isTrue, reason: s);
      expect(streamWarn(t, today: now), isNull, reason: s);
    }
  });

  test('tahun berjalan = belum pasti, ada warning', () {
    final t = parseTanam('2026', today: now);
    expect(t.filled, isTrue);
    expect(t.precision, TanamPrecision.yearOnly);
    expect(streamIsCertain(t, today: now), isFalse);
    final w = streamWarn(t, today: now);
    expect(w, isNotNull);
    expect(w, contains('1 Januari'));
    expect(w, contains('tanggal lengkap'));
  });

  test('tahun lampau = pasti, tanpa warning (tidak ada batas stream > 12 bulan)', () {
    for (final y in ['2025', '2024', '2023', '2018']) {
      final t = parseTanam(y, today: now);
      expect(t.filled, isTrue);
      expect(streamIsCertain(t, today: now), isTrue, reason: y);
      expect(streamWarn(t, today: now), isNull, reason: y);
    }
  });

  test('kosong / salah format = belum pasti, tanpa warning (biar error yang tampil)', () {
    for (final s in ['', 'bukan tahun', '2030', '2026-13-45']) {
      final t = parseTanam(s, today: now);
      expect(streamWarn(t, today: now), isNull, reason: s);
    }
    expect(streamIsCertain(parseTanam('', today: now), today: now), isFalse);
  });

  test('tahun berjalan berbahaya memang: 2026 saja bisa jadi PRESERVATION', () {
    // Bukti kenapa warning ini perlu: kebun yang baru ditanam bulan ini kehilangan stream Development.
    final onlyYear = deriveStream(parseTanam('2026', today: now), today: now);
    final exact = deriveStream(parseTanam('2026-11-10', today: now), today: now);
    expect(exact, StreamCandidate.development);
    expect(onlyYear, StreamCandidate.preservation);
    expect(onlyYear, isNot(exact));
    // ...dan justru di kasus itu warning muncul, jadi petugas diberi tahu.
    expect(streamWarn(parseTanam('2026', today: now), today: now), isNotNull);
  });

  test('tahun lampau: presisi tidak mengubah stream sama sekali', () {
    for (final s in ['2025', '2025-12-01', '2025-02-01', '2018', '2018-05-20']) {
      final t = parseTanam(s, today: now);
      // semua varian tahun 2025 -> PRESERVATION, 2018 -> REHABILITATION
      final want = int.parse(s.substring(0, 4)) == 2025
          ? StreamCandidate.preservation
          : StreamCandidate.rehabilitation;
      expect(deriveStream(t, today: now), want, reason: s);
    }
  });
}
