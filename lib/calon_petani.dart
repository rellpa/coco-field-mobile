import 'dart:convert';

import 'acquisition_rules.dart' show newClientSubmissionId, uuidV4Pattern;
import 'evidence.dart';

/// Calon petani yang belum terdaftar di SIDX: data baseline lapangan yang
/// kelak diajukan untuk didaftarkan ke SIDX (keputusan owner 2026-11-03).
/// Disimpan terpisah dari draft kebun supaya satu petani bisa dipakai di
/// beberapa kebun tanpa input ulang.
class CalonPetani {
  CalonPetani({String? id, this.nama = '', this.hp = '', this.nik = '', this.jk = '',
      this.kampung = '', this.kampungId = '', this.kampungDariGps = false,
      this.dokumen = const [], String? createdAt})
      : id = id ?? newClientSubmissionId(),
        createdAt = createdAt ?? DateTime.now().toIso8601String();
  final String id;
  final String nama;
  final String hp;
  final String nik;
  /// `L`, `P`, atau kosong.
  final String jk;
  /// Kampung tempat tinggal (default saran GPS, bisa diganti).
  final String kampung;
  final String kampungId;
  final bool kampungDariGps;
  /// Dokumen petani (KTP/KK/foto petani), maks 1 per kategori.
  final List<EvidenceFile> dokumen;
  final String createdAt;

  Map<String, dynamic> toJson() => {
    'id': id, 'nama': nama, 'hp': hp, 'nik': nik, 'jk': jk, 'kampung': kampung,
    'kampungId': kampungId, 'kampungDariGps': kampungDariGps,
    'dokumen': [for (final d in dokumen) d.toJson()], 'createdAt': createdAt,
  };

  static CalonPetani? fromJson(Object? j) {
    if (j is! Map || j['id'] is! String || !uuidV4Pattern.hasMatch(j['id'] as String)) return null;
    String s(String k) => j[k] is String ? j[k] as String : '';
    return CalonPetani(
      id: j['id'] as String, nama: s('nama'), hp: s('hp'), nik: s('nik'),
      jk: const {'L', 'P'}.contains(j['jk']) ? j['jk'] as String : '',
      kampung: s('kampung'), kampungId: s('kampungId'), kampungDariGps: j['kampungDariGps'] == true,
      dokumen: j['dokumen'] is List
          ? [for (final e in j['dokumen'] as List) ?EvidenceFile.fromJson(e)]
              .where((e) => docPetaniCategories.contains(e.category)).toList()
          : const [],
      createdAt: j['createdAt'] is String ? j['createdAt'] as String : null,
    );
  }
}

String encodeCalon(List<CalonPetani> list) =>
    jsonEncode({'calon': [for (final c in list) c.toJson()]});

List<CalonPetani> decodeCalon(String? raw) {
  if (raw == null) return [];
  try {
    final j = jsonDecode(raw);
    if (j is! Map || j['calon'] is! List) return [];
    return [for (final e in j['calon'] as List) ?CalonPetani.fromJson(e)];
  } catch (_) {
    return [];
  }
}

/// Nomor HP Indonesia → bentuk `08…`. Null bila bukan nomor seluler.
String? normalizeHp(String raw) {
  var d = raw.replaceAll(RegExp(r'[\s\-().]'), '');
  if (d.startsWith('+62')) d = '0${d.substring(3)}';
  if (d.startsWith('62')) d = '0${d.substring(2)}';
  return RegExp(r'^08\d{7,11}$').hasMatch(d) ? d : null;
}

String? hpError(String raw) =>
    raw.trim().isEmpty || normalizeHp(raw) != null ? null : 'Nomor HP tidak valid (mis. 0812xxxxxxx)';

String? nikError(String raw) {
  final t = raw.trim();
  if (t.isEmpty) return null;
  return RegExp(r'^\d{16}$').hasMatch(t) ? null : 'NIK harus 16 digit angka';
}

/// Yang kurang supaya calon petani bisa ikut diajukan.
List<String> calonPetaniMissing({required String nama, required String hp, required String nik}) => [
  if (nama.trim().length < 3) 'Nama lengkap petani',
  if (hp.trim().isEmpty) 'Nomor HP petani'
  else if (hpError(hp) != null) 'Nomor HP petani (format salah)',
  if (nikError(nik) != null) 'NIK petani (16 digit)',
];
