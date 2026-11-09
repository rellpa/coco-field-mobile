import 'dart:math' as math;

/// Data referensi form akuisisi (petani, kampung, jenis lahan).
///
/// Nanti diisi dari paket bootstrap setelah login NocoBase (doc 102 §offline:
/// hanya lookup yang diizinkan, tanpa dump seluruh SIDX). Sekarang belum ada
/// login, jadi [FixtureLookups] memakai data contoh lokal.
class LookupItem {
  const LookupItem(this.id, this.label, {this.code = '', this.hint = '', this.lat, this.lng});
  /// Titik acuan kampung (kelak: centroid koordinat petani SIDX per kampung,
  /// karena master kampung tidak punya koordinat). Null = tidak bisa disarankan.
  final double? lat;
  final double? lng;
  final String id;
  final String label;
  /// Kode master (mis. `KBK`) atau NIK fixture; ikut dicari.
  final String code;
  /// Teks kecil di bawah label (mis. kampung asal petani).
  final String hint;

  bool matches(String query) {
    final q = query.trim().toLowerCase();
    if (q.isEmpty) return true;
    return label.toLowerCase().contains(q) || code.toLowerCase().contains(q);
  }
}

abstract class LookupSource {
  List<LookupItem> get jenisLahan;
  List<LookupItem> get kampung;
  /// Pencarian petani (B3b: nama atau NIK). Batasi hasil supaya ringan.
  List<LookupItem> searchPetani(String query, {int limit = 20});
  LookupItem? jenisById(String id);
}

class KampungSuggestion {
  const KampungSuggestion(this.item, this.km);
  final LookupItem item;
  final double km;
}

double haversineKm(double lat1, double lng1, double lat2, double lng2) {
  const r = 6371.0;
  double rad(double d) => d * math.pi / 180;
  final dLat = rad(lat2 - lat1), dLng = rad(lng2 - lng1);
  final a = math.pow(math.sin(dLat / 2), 2) +
      math.cos(rad(lat1)) * math.cos(rad(lat2)) * math.pow(math.sin(dLng / 2), 2);
  return 2 * r * math.asin(math.sqrt(a.toDouble()));
}

/// Kampung terdekat dari posisi; null bila tidak ada titik acuan dalam
/// [maxKm] (lebih jauh = saran tidak bisa dipercaya, pilih manual).
KampungSuggestion? nearestKampung(List<LookupItem> kampung, double lat, double lng,
    {double maxKm = 10}) {
  KampungSuggestion? best;
  for (final k in kampung) {
    if (k.lat == null || k.lng == null) continue;
    final d = haversineKm(lat, lng, k.lat!, k.lng!);
    if (d <= maxKm && (best == null || d < best.km)) best = KampungSuggestion(k, d);
  }
  return best;
}

class FixtureLookups implements LookupSource {
  const FixtureLookups();

  // Label/kode sama dengan master_jenis_lahan staging (aktif, urut sort_order);
  // ID lokal, bukan UUID server.
  static const _jenis = [
    LookupItem('fx-jl-kbk', 'Lahan KBK', code: 'KBK', hint: 'Kawasan Budidaya Kehutanan'),
    LookupItem('fx-jl-buffer', 'Buffer', code: 'BUFFER'),
    LookupItem('fx-jl-masyarakat', 'Masyarakat', code: 'MASYARAKAT'),
  ];
  static const _kampung = [
    // Titik fixture di sekitar koordinat uji emulator (117.60, 2.20).
    LookupItem('fx-kp-1', 'Kampung Contoh Satu', hint: 'Kec. Fixture A', lat: 2.205, lng: 117.605),
    LookupItem('fx-kp-2', 'Kampung Contoh Dua', hint: 'Kec. Fixture A', lat: 2.150, lng: 117.500),
    LookupItem('fx-kp-3', 'Kampung Contoh Tiga', hint: 'Kec. Fixture B', lat: 2.300, lng: 117.700),
    LookupItem('fx-kp-4', 'Kampung Uji Hulu', hint: 'Kec. Fixture B'),
  ];
  static const _petani = [
    LookupItem('fx-pt-1', 'Petani Contoh A', code: '0000000000000001', hint: 'Kampung Contoh Satu'),
    LookupItem('fx-pt-2', 'Petani Contoh B', code: '0000000000000002', hint: 'Kampung Contoh Dua'),
    LookupItem('fx-pt-3', 'Petani Uji C', code: '0000000000000003', hint: 'Kampung Uji Hulu'),
  ];

  @override
  List<LookupItem> get jenisLahan => _jenis;
  @override
  List<LookupItem> get kampung => _kampung;
  @override
  List<LookupItem> searchPetani(String query, {int limit = 20}) =>
      _petani.where((p) => p.matches(query)).take(limit).toList();
  @override
  LookupItem? jenisById(String id) {
    for (final j in _jenis) {
      if (j.id == id) return j;
    }
    return null;
  }
}
