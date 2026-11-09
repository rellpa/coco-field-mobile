import 'dart:typed_data';

import 'package:crypto/crypto.dart';
import 'package:file_picker/file_picker.dart';
import 'package:image_picker/image_picker.dart';

import 'acquisition_rules.dart' show newClientSubmissionId, uuidV4Pattern;

export 'evidence_store_io.dart' if (dart.library.js_interop) 'evidence_store_web.dart';

/// Lampiran akuisisi. Ukuran per file sama dengan B3b v26 (5 MB). Jumlah
/// mengikuti keputusan owner 2026-11-03 (mobile baseline): dokumen 1 file per
/// kategori + dokumentasi kegiatan maks 3, total maks 8 per pengajuan.
/// (B3b web masih 5 file — perbedaan dicatat untuk kakao-lead.)
const evMaxFiles = 8;
const evMaxBytes = 5 * 1024 * 1024;
const dokumentasiMax = 3;

class DocCategory {
  const DocCategory(this.code, this.label);
  final String code;
  final String label;
}

/// Dokumen petani (menempel ke calon petani / data baseline petani).
const docPetani = [
  DocCategory('ktp', 'KTP'),
  DocCategory('kk', 'Kartu Keluarga (KK)'),
  DocCategory('foto_petani', 'Foto petani'),
];
/// Dokumen kebun (menempel ke pengajuan kebun).
const docKebun = [
  DocCategory('surat_tanah', 'Surat tanah / SKT'),
  DocCategory('lainnya', 'Dokumen lainnya'),
];
const catDokumentasi = 'dokumentasi';
/// Tanda tangan verifikasi tertanam (PNG dari kanvas) -> diunggah ke `verifikasi_signature_files`, bukan `attachments`.
const catSignature = 'ttd_verifikasi';
final docPetaniCategories = {for (final c in docPetani) c.code};
final docKebunCategories = {for (final c in docKebun) c.code};
String categoryLabel(String code) => [...docPetani, ...docKebun]
    .where((c) => c.code == code).map((c) => c.label).firstOrNull ?? 'Dokumentasi kegiatan';
final evExtPattern = RegExp(r'\.(jpe?g|png|hei[cf]|pdf)$', caseSensitive: false);
const evAllowedExt = ['jpg', 'jpeg', 'png', 'heic', 'heif', 'pdf'];

/// Satu file evidence di manifest draft. File fisik disalin ke folder app,
/// jadi tidak tergantung file asli di galeri/download.
class EvidenceFile {
  const EvidenceFile({
    required this.id, required this.name, required this.sizeBytes,
    required this.sha256, required this.mime, required this.source,
    this.category = catDokumentasi,
  });
  /// Kategori dokumen (`ktp`, `kk`, …) atau `dokumentasi`.
  final String category;
  /// UUID tetap per file (manifest doc 101: ID file tetap, retry tidak dobel).
  final String id;
  /// Nama aman untuk ditampilkan/dikirim (tanpa path).
  final String name;
  final int sizeBytes;
  final String sha256;
  final String mime;
  /// `camera` atau `file`.
  final String source;

  String get ext => name.split('.').last.toLowerCase();
  String get storedName => '$id.$ext';
  bool get isImage => mime.startsWith('image/');

  Map<String, dynamic> toJson() => {
        'id': id, 'name': name, 'sizeBytes': sizeBytes,
        'sha256': sha256, 'mime': mime, 'source': source, 'category': category,
      };

  /// Entri rusak dibuang (null) supaya manifest tidak berisi data palsu.
  static EvidenceFile? fromJson(Object? json) {
    if (json is! Map) return null;
    final id = json['id'], name = json['name'], size = json['sizeBytes'];
    final sha = json['sha256'], mime = json['mime'], source = json['source'];
    if (id is! String || !uuidV4Pattern.hasMatch(id) || name is! String ||
        !evExtPattern.hasMatch(name) || size is! int || size <= 0 ||
        size > evMaxBytes || sha is! String ||
        !RegExp(r'^[0-9a-f]{64}$').hasMatch(sha) || mime is! String ||
        source is! String) {
      return null;
    }
    final cat = json['category'];
    // Draft lama tanpa kategori = dokumentasi kegiatan.
    final category = cat is String &&
            (cat == catDokumentasi || cat == catSignature || docPetaniCategories.contains(cat) || docKebunCategories.contains(cat))
        ? cat : catDokumentasi;
    return EvidenceFile(id: id, name: name, sizeBytes: size, sha256: sha,
        mime: mime, source: source, category: category);
  }
}

/// Tipe dari isi file (bukan dari ekstensi). Null = tidak didukung.
String? sniffMime(Uint8List b) {
  bool at(int o, List<int> sig) {
    if (b.length < o + sig.length) return false;
    for (var i = 0; i < sig.length; i++) {
      if (b[o + i] != sig[i]) return false;
    }
    return true;
  }
  if (at(0, [0xFF, 0xD8, 0xFF])) return 'image/jpeg';
  if (at(0, [0x89, 0x50, 0x4E, 0x47, 0x0D, 0x0A, 0x1A, 0x0A])) return 'image/png';
  if (at(0, [0x25, 0x50, 0x44, 0x46, 0x2D])) return 'application/pdf'; // %PDF-
  if (at(4, [0x66, 0x74, 0x79, 0x70])) { // ....ftyp
    final brand = String.fromCharCodes(b.sublist(8, 12));
    if (const {'heic', 'heix', 'hevc', 'hevx', 'heim', 'heis'}.contains(brand)) {
      return 'image/heic';
    }
    if (const {'mif1', 'msf1', 'heif'}.contains(brand)) return 'image/heif';
  }
  return null;
}

bool _extMatchesMime(String ext, String mime) => switch (mime) {
      'image/jpeg' => ext == 'jpg' || ext == 'jpeg',
      'image/png' => ext == 'png',
      'application/pdf' => ext == 'pdf',
      // HEIC/HEIF sering bertukar ekstensi; terima keduanya.
      'image/heic' || 'image/heif' => ext == 'heic' || ext == 'heif',
      _ => false,
    };

/// Hapus path & karakter aneh; pertahankan ekstensi.
String safeFileName(String raw) {
  var n = raw.split(RegExp(r'[\\/]')).last.trim();
  n = n.replaceAll(RegExp(r'[^A-Za-z0-9._ -]'), '_').replaceAll(RegExp(r'\s+'), ' ');
  if (n.length > 80) {
    final dot = n.lastIndexOf('.');
    final ext = dot > 0 ? n.substring(dot) : '';
    n = n.substring(0, 80 - ext.length) + ext;
  }
  return n.isEmpty ? 'file' : n;
}

class EvidenceRejected implements Exception {
  const EvidenceRejected(this.message);
  final String message;
  @override
  String toString() => message;
}

/// Validasi satu file baru terhadap daftar yang sudah ada. Melempar
/// [EvidenceRejected] dengan pesan untuk user.
EvidenceFile validateEvidence({
  required String rawName,
  required Uint8List bytes,
  required List<EvidenceFile> existing,
  required String source,
  String? id,
  String category = catDokumentasi,
  int maxFiles = evMaxFiles,
  int maxDokumentasi = dokumentasiMax,
}) {
  final name = safeFileName(rawName);
  if (existing.length >= maxFiles) {
    throw EvidenceRejected('Maksimal $maxFiles file per pengajuan');
  }
  if (category == catDokumentasi &&
      existing.where((e) => e.category == catDokumentasi).length >= maxDokumentasi) {
    throw EvidenceRejected('Maksimal $maxDokumentasi file dokumentasi kegiatan');
  }
  if (category != catDokumentasi && existing.any((e) => e.category == category)) {
    throw EvidenceRejected('${categoryLabel(category)} sudah ada · lepas dulu untuk mengganti');
  }
  if (!evExtPattern.hasMatch(name)) {
    throw EvidenceRejected('$name: tipe tidak didukung (JPG, PNG, HEIC/HEIF, PDF)');
  }
  if (bytes.isEmpty) throw EvidenceRejected('$name: file kosong');
  if (bytes.length > evMaxBytes) {
    throw EvidenceRejected('$name: lebih dari 5 MB');
  }
  final mime = sniffMime(bytes);
  final ext = name.split('.').last.toLowerCase();
  if (mime == null || !_extMatchesMime(ext, mime)) {
    throw EvidenceRejected('$name: isi file tidak cocok dengan tipenya');
  }
  final hash = sha256.convert(bytes).toString();
  if (existing.any((e) => e.sha256 == hash)) {
    throw EvidenceRejected('$name: file yang sama sudah dilampirkan');
  }
  return EvidenceFile(
    id: id ?? newClientSubmissionId(), name: name, sizeBytes: bytes.length,
    sha256: hash, mime: mime, source: source, category: category,
  );
}

/// Ambil satu dokumen untuk satu kategori (kamera atau file), validasi, dan
/// salin ke folder draft. [existing] = semua lampiran pengajuan (petani +
/// kebun) supaya batas total & cek duplikat berlaku lintas bagian.
Future<({EvidenceFile? file, String message})> pickOneDocument({
  required EvidencePicker picker, required EvidenceStore store, required String draftId,
  required String category, required List<EvidenceFile> existing, required bool camera,
}) async {
  try {
    final picked = camera ? [?await picker.camera()] : await picker.files(max: 1);
    if (picked.isEmpty) return (file: null, message: '');
    final p = picked.first;
    final f = validateEvidence(rawName: p.name, bytes: p.bytes, existing: existing,
        source: camera ? 'camera' : 'file', category: category);
    await store.put(draftId, f, p.bytes);
    final extra = picked.length > 1 ? ' · hanya 1 file per dokumen, sisanya diabaikan' : '';
    return (file: f, message: '${categoryLabel(category)} ditambah$extra · simpan supaya tersimpan');
  } on EvidenceRejected catch (e) {
    return (file: null, message: e.message);
  } catch (_) {
    return (file: null, message: camera ? 'Kamera tidak bisa dibuka' : 'File tidak bisa dibuka');
  }
}

/// Hasil pilih file sebelum divalidasi.
class PickedBytes {
  const PickedBytes(this.name, this.bytes);
  final String name;
  final Uint8List bytes;
}

/// Sumber file (kamera/galeri/file). Dipisah supaya tes tidak memanggil plugin.
abstract class EvidencePicker {
  Future<PickedBytes?> camera();
  Future<List<PickedBytes>> files({required int max});
}

class PlatformEvidencePicker implements EvidencePicker {
  const PlatformEvidencePicker();

  @override
  Future<PickedBytes?> camera() async {
    // Resize + kompres supaya foto kamera modern muat di batas 5 MB.
    final x = await ImagePicker().pickImage(
        source: ImageSource.camera, maxWidth: 2560, maxHeight: 2560, imageQuality: 85);
    if (x == null) return null;
    // Nama dari image_picker internal (scaled_<uuid>…); ganti nama yang terbaca.
    final t = DateTime.now();
    String two(int v) => v.toString().padLeft(2, '0');
    final ext = x.name.contains('.') ? x.name.split('.').last.toLowerCase() : 'jpg';
    final name = 'foto_${t.year}${two(t.month)}${two(t.day)}_'
        '${two(t.hour)}${two(t.minute)}${two(t.second)}.$ext';
    return PickedBytes(name, await x.readAsBytes());
  }

  @override
  Future<List<PickedBytes>> files({required int max}) async {
    // file_picker 13: selalu multi-pilih, isi dibaca lewat readAsBytes().
    final r = await FilePicker.pickFiles(
      type: FileType.custom,
      allowedExtensions: evAllowedExt,
    );
    // Jangan potong diam-diam: kelebihan ditolak validateEvidence dengan pesan.
    return [
      for (final f in r) PickedBytes(f.name, await f.readAsBytes()),
    ];
  }
}

/// Penyimpanan file evidence per draft di folder privat app.
abstract class EvidenceStore {
  Future<void> put(String draftId, EvidenceFile f, Uint8List bytes);
  Future<Uint8List?> read(String draftId, EvidenceFile f);
  /// Hapus file di folder draft yang tidak ada di [keepIds].
  Future<void> prune(String draftId, Set<String> keepIds);
  /// Hapus folder draft yang tidak ada lagi di [liveIds] (draft dihapus,
  /// atau file dari draft baru yang tak pernah disimpan).
  Future<void> removeOrphans(Set<String> liveIds);
}
