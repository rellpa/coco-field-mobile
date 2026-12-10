// Ringkasan kunjungan bundle yang SUDAH diajukan (owner 2026-12-10).
//
// Owner: "pengajuan yang sudah berhasil itu ketika dibuka hanya berupa summary aja bukan berupa form
// lagi yang bisa diresubmit edit dll" + "boleh tampilkan juga detail tiap bagian yang diisi (dibagi
// per section dan hanya tampilkan yang diisi saja), termasuk lampirannya".
//
// Kenapa dari PAYLOAD, bukan dari form: setelah terkirim, satu-satunya kebenaran adalah isi yang
// benar-benar dikirim (`b.acquisition` + `b.sections`). Membaca dari draft modul akan menampilkan isi
// yang mungkin sudah berbeda dari yang diajukan.
//
// Lampiran: berkas yang diserap ke bundel diberi placeholder NEGATIF di payload (lihat
// `bundleAttachFiles`). Ringkasan mencari angka negatif itu per bagian, lalu mencocokkannya dengan
// `attachmentMeta` untuk mendapat nama/ukuran. Jadi tiap bagian menampilkan lampirannya sendiri, dan
// tidak ada berkas yang "hilang" dari pandangan petugas.
import 'package:flutter/material.dart';

import 'bundle_send.dart';
import 'bundle_store.dart';
import 'evidence.dart';
import 'monev.dart' show monevSecLabel;
import 'theme.dart';

/// Satu baris label–nilai di ringkasan.
class SumRow {
  const SumRow(this.label, this.value);
  final String label;
  final String value;
}

/// Satu lampiran di ringkasan. `onDevice` = berkasnya masih ada di HP (bisa dibuka lagi).
class SumFile {
  const SumFile({required this.name, required this.sizeBytes, this.source = '', this.category = ''});
  final String name;
  final int sizeBytes;
  final String source;
  final String category;

  String get sizeLabel {
    if (sizeBytes < 1024) return '$sizeBytes B';
    if (sizeBytes < 1024 * 1024) return '${(sizeBytes / 1024).round()} KB';
    return '${(sizeBytes / (1024 * 1024)).toStringAsFixed(1)} MB';
  }

  String get kindLabel => category.isEmpty || category == catDokumentasi
      ? (source == 'camera' ? 'Kamera' : 'Berkas')
      : categoryLabel(category);
}

/// Satu bagian ringkasan (akuisisi atau satu bagian Monev/GAP).
class SumSection {
  const SumSection({required this.key, required this.title, this.rows = const [], this.files = const []});
  final String key, title;
  final List<SumRow> rows;
  final List<SumFile> files;
}

/// Label teknis payload → kalimat yang dibaca petugas.
const _lbl = {
  'mode': 'Sumber petani', 'nama': 'Nama', 'nik': 'NIK', 'hp': 'No. HP', 'jk': 'Jenis kelamin',
  'beneficiary_id': 'Kode petani', 'calon_id': 'ID calon',
  'kampung': 'Kampung', 'kampung_dari_gps': 'Kampung dari GPS',
  'tahun_tanam': 'Tahun tanam', 'jenis_lahan': 'Jenis lahan', 'stream_candidate': 'Stream',
  'area_ha_hp': 'Luas di HP (ha)', 'notes': 'Catatan', 'keterangan': 'Keterangan',
  'overlap': 'Tumpang tindih', 'polygon': 'Batas kebun',
  'scope': 'Scope', 'answers': 'Jawaban', 'note': 'Catatan', 'version_no': 'Versi paket',
  'item_id': 'Item', 'qty': 'Jumlah', 'reason': 'Alasan', 'reasons': 'Alasan',
  'planting_purpose': 'Tujuan tanam', 'date': 'Tanggal', 'type_id': 'Jenis', 'unit_id': 'Satuan',
  'freq': 'Frekuensi', 'status': 'Status', 'status_id': 'Status', 'line_id': 'Baris',
  'a': 'Aktivitas', 'pests': 'OPT', 'sev': 'Keparahan',
  'pct': 'Lahan siap (%)', 'n': 'Jumlah lubang', 'points': 'Titik', 'lines': 'Baris',
  'signer': 'Penanda tangan', 'signature': 'Tanda tangan', 'lampiran': 'Lampiran',
};

String _l(String k) => _lbl[k] ?? k;

String _fmt(Object? v) {
  if (v == null) return '';
  if (v is String) return v.trim();
  if (v is num) return v % 1 == 0 ? '${v.toInt()}' : '$v';
  if (v is bool) return v ? 'Ya' : 'Tidak';
  if (v is List) return '${v.length}';
  if (v is Map) return '${v.length}';
  return '$v';
}

/// Semua angka negatif (= placeholder lampiran) di dalam satu bagian.
Set<int> _placeholders(Object? v) {
  final out = <int>{};
  void walk(Object? x) {
    if (x is List) {
      for (final e in x) {
        walk(e);
      }
    } else if (x is Map) {
      for (final e in x.values) {
        walk(e);
      }
    } else if (x is int && x < 0) {
      out.add(x);
    }
  }

  walk(v);
  return out;
}

/// Peta placeholder → metadata berkas (dari `attachmentMeta` bundel).
Map<int, EvidenceFile> _filesByPlaceholder(KebunBundle b) {
  final out = <int, EvidenceFile>{};
  for (final m in b.attachmentMeta) {
    final p = m['p'], f = EvidenceFile.fromJson(m['file']);
    if (p is int && f != null) out[p] = f;
  }
  return out;
}

/// Lampiran satu bagian.
///
/// Dua sumber, karena bentuk payload tiap modul beda: entri map yang membawa `attachment_id`
/// (akuisisi: `{name, attachment_id}`) dan angka polos (monev: `lampiran: [-1]`). `attachmentMeta`
/// dipakai untuk nama/ukuran yang lebih lengkap; kalau meta hilang (bundel lama / sesudah dipangkas),
/// nama dari payload tetap ditampilkan supaya berkas tidak "menghilang" dari ringkasan.
List<SumFile> _filesOf(Object? payload, Map<int, EvidenceFile> byPlaceholder) {
  final out = <SumFile>[];
  final seen = <int>{};

  SumFile fromMetaOrMap(int p, Map? m) {
    final meta = byPlaceholder[p];
    if (meta != null) {
      return SumFile(
          name: meta.name, sizeBytes: meta.sizeBytes, source: meta.source, category: meta.category);
    }
    final name = m?['name'];
    if (name is String && name.trim().isNotEmpty) {
      return SumFile(
        name: name,
        sizeBytes: m?['sizeBytes'] is num ? (m!['sizeBytes'] as num).toInt() : 0,
        source: '${m?['source'] ?? ''}',
        category: '${m?['category'] ?? ''}',
      );
    }
    return const SumFile(name: 'Lampiran', sizeBytes: 0);
  }

  void walk(Object? x) {
    if (x is List) {
      for (final e in x) {
        walk(e);
      }
    } else if (x is Map) {
      final aid = x['attachment_id'];
      if (aid is int && aid < 0 && seen.add(aid)) out.add(fromMetaOrMap(aid, x));
      for (final v in x.values) {
        walk(v);
      }
    }
  }

  walk(payload);
  for (final p in _placeholders(payload)) {
    if (seen.add(p)) out.add(fromMetaOrMap(p, null));
  }
  return out;
}

/// Baris ringkasan untuk satu map payload sederhana (tanpa daftar bersarang).
List<SumRow> _flatRows(Map p, {Set<String> skip = const {}}) => [
      for (final e in p.entries)
        if (!skip.contains('${e.key}') &&
            e.value != null &&
            !(e.value is String && (e.value as String).trim().isEmpty) &&
            e.value is! List &&
            e.value is! Map)
          SumRow(_l('${e.key}'), _fmt(e.value)),
    ];

SumSection _acquisitionSection(KebunBundle b, Map<int, EvidenceFile> byPlaceholder) {
  final acq = b.acquisition;
  final petani = acq['petani'] is Map ? (acq['petani'] as Map) : const {};
  final kebun = acq['kebun'] is Map ? (acq['kebun'] as Map) : const {};
  final rows = <SumRow>[];

  // Petani: hanya yang ada isinya, urut yang dibaca petugas.
  final nama = _fmt(petani['nama']).isEmpty ? b.petaniNama : _fmt(petani['nama']);
  if (nama.isNotEmpty) rows.add(SumRow('Petani', nama));
  final umurNik = _fmt(petani['nik']);
  if (umurNik.isNotEmpty) rows.add(SumRow('NIK', umurNik));
  final hp = _fmt(petani['hp']);
  if (hp.isNotEmpty) rows.add(SumRow('No. HP', hp));
  final mode = _fmt(petani['mode']);
  if (mode.isNotEmpty) rows.add(SumRow('Sumber petani', mode == 'SIDX' ? 'Data master (SIDX)' : 'Calon baru'));

  if (_fmt(kebun['kampung']).isNotEmpty) rows.add(SumRow('Kampung', _fmt(kebun['kampung'])));
  if (_fmt(kebun['tahun_tanam']).isNotEmpty) rows.add(SumRow('Tahun tanam', _fmt(kebun['tahun_tanam'])));
  if (_fmt(kebun['jenis_lahan']).isNotEmpty) rows.add(SumRow('Jenis lahan', _fmt(kebun['jenis_lahan'])));
  if (_fmt(kebun['stream_candidate']).isNotEmpty) rows.add(SumRow('Stream', _fmt(kebun['stream_candidate'])));
  if (_fmt(kebun['area_ha_hp']).isNotEmpty) rows.add(SumRow('Luas di HP (ha)', _fmt(kebun['area_ha_hp'])));
  final poly = kebun['polygon'];
  if (poly is Map) {
    final coords = poly['coordinates'];
    final ring = coords is List && coords.isNotEmpty && coords.first is List ? coords.first as List : const [];
    if (ring.isNotEmpty) rows.add(SumRow('Batas kebun', '${ring.length} titik'));
  }
  if (_fmt(kebun['notes']).isNotEmpty) rows.add(SumRow('Catatan', _fmt(kebun['notes'])));
  if (_fmt(kebun['keterangan']).isNotEmpty) rows.add(SumRow('Keterangan', _fmt(kebun['keterangan'])));
  final ov = kebun['overlap'];
  if (ov is List && ov.isNotEmpty) rows.add(SumRow('Tumpang tindih', '${ov.length} kebun lain'));

  // Berkas: dokumen petani (jalurnya `petani_dokumen_files`, id-nya tidak masuk sini) + evidence kebun.
  final files = <SumFile>[
    for (final d in (petani['dokumen'] is List ? petani['dokumen'] as List : const []))
      if (d is Map)
        SumFile(
          name: '${d['name'] ?? ''}',
          sizeBytes: d['sizeBytes'] is num ? (d['sizeBytes'] as num).toInt() : 0,
          source: '${d['source'] ?? ''}',
          category: '${d['category'] ?? ''}',
        ),
    ..._filesOf([acq['evidence'], acq['dokumen']], byPlaceholder),
  ];

  return SumSection(key: 'acquisition', title: 'Akuisisi kebun', rows: rows, files: files);
}

SumSection? _sectionOf(String key, KebunBundle b, Map<int, EvidenceFile> byPlaceholder) {
  final v = b.sections[key];
  if (!bundleSectionFilled(key, v)) return null;
  final title = monevSecLabel[key] ?? key;
  final rows = <SumRow>[];

  if (v is List) {
    // Bagian berbentuk daftar baris (bantuan, panen, pemanfaatan).
    final nama = key == 'yield' ? 'Panen' : key == 'util' ? 'Pemanfaatan' : 'Baris';
    var i = 0;
    for (final x in v) {
      i++;
      if (x is! Map) continue;
      final isi = [
        for (final e in _flatRows(x))
          if (e.value.isNotEmpty) '${e.label} ${e.value}',
      ].join(' · ');
      rows.add(SumRow('$nama $i', isi.isEmpty ? 'terisi' : isi));
    }
  } else if (v is Map) {
    if (key == 'gap') {
      final ans = v['answers'];
      if (ans is Map && ans.isNotEmpty) rows.add(SumRow('Jawaban', '${ans.length} parameter dinilai'));
      if (_fmt(v['scope']).isNotEmpty) rows.add(SumRow('Scope', _fmt(v['scope'])));
      if (_fmt(v['note']).isNotEmpty) rows.add(SumRow('Catatan', _fmt(v['note'])));
      if (_fmt(v['version_no']).isNotEmpty) rows.add(SumRow('Versi paket', _fmt(v['version_no'])));
    } else if (key == 'dmp') {
      final a = v['a'];
      if (a is Map && a.isNotEmpty) rows.add(SumRow('Aktivitas', '${a.length} jenis dicatat'));
      final pests = v['pests'];
      if (pests is List && pests.isNotEmpty) rows.add(SumRow('OPT', '${pests.length} jenis'));
      if (_fmt(v['note']).isNotEmpty) rows.add(SumRow('Catatan', _fmt(v['note'])));
    } else if (key == 'vt') {
      final lines = v['lines'];
      if (lines is List && lines.isNotEmpty) rows.add(SumRow('Baris tertanam', '${lines.length} baris'));
      if (_fmt(v['signer']).isNotEmpty) rows.add(SumRow('Penanda tangan', _fmt(v['signer'])));
      rows.addAll(_flatRows(v, skip: {'lines', 'signature', 'lampiran'}));
    } else {
      rows.addAll(_flatRows(v, skip: {'lampiran', 'evidence'}));
      if (key == 'lt') {
        final pts = v['points'];
        if (pts is List && pts.isNotEmpty) rows.add(SumRow('Titik lubang', '${pts.length} titik'));
      }
    }
  }

  return SumSection(
    key: key,
    title: title,
    rows: rows,
    files: _filesOf(v, byPlaceholder),
  );
}

/// Ringkasan lengkap: akuisisi + setiap bagian yang DIISI saja, urut AVAIL bundle.
List<SumSection> bundleSummarySections(KebunBundle b) {
  final byPh = _filesByPlaceholder(b);
  return [
    _acquisitionSection(b, byPh),
    for (final k in bundleSectionKeys) ?_sectionOf(k, b, byPh),
  ];
}

/// Total lampiran yang ikut diajukan.
int bundleSummaryFileCount(List<SumSection> s) => s.fold(0, (n, x) => n + x.files.length);

/// Tampilan ringkasan. Dipakai hub dalam mode baca-saja.
class BundleSummaryView extends StatelessWidget {
  const BundleSummaryView({super.key, required this.bundle, this.today});
  final KebunBundle bundle;
  final DateTime? today;

  @override
  Widget build(BuildContext context) {
    final sections = bundleSummarySections(bundle);
    final nFiles = bundleSummaryFileCount(sections);
    return Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
      for (final s in sections) _card(s),
      if (nFiles > 0)
        Padding(
          padding: const EdgeInsets.only(top: 4, bottom: 2),
          child: Text('Total lampiran: $nFiles berkas',
              key: const Key('sumFileTotal'),
              style: const TextStyle(fontSize: 12, color: KC.muted)),
        ),
    ]);
  }

  Widget _card(SumSection s) => Container(
        key: Key('sum-${s.key}'),
        margin: const EdgeInsets.only(bottom: 10),
        padding: const EdgeInsets.fromLTRB(14, 12, 14, 12),
        decoration: BoxDecoration(
          color: Colors.white,
          borderRadius: BorderRadius.circular(12),
          border: Border.all(color: KC.border),
        ),
        child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
          Row(children: [
            const Icon(Icons.check_circle, size: 16, color: KC.green),
            const SizedBox(width: 6),
            Expanded(
              child: Text(s.title,
                  style: const TextStyle(fontSize: 13.5, fontWeight: FontWeight.w700, color: KC.text)),
            ),
            if (s.files.isNotEmpty)
              Text('${s.files.length} lampiran',
                  style: const TextStyle(fontSize: 11, color: KC.muted)),
          ]),
          if (s.rows.isNotEmpty) const SizedBox(height: 6),
          for (final r in s.rows)
            Padding(
              padding: const EdgeInsets.only(top: 2),
              child: Row(crossAxisAlignment: CrossAxisAlignment.start, children: [
                SizedBox(
                  width: 108,
                  child: Text(r.label,
                      style: const TextStyle(fontSize: 12, color: KC.muted)),
                ),
                Expanded(
                  child: Text(r.value,
                      style: const TextStyle(fontSize: 12.5, color: KC.text)),
                ),
              ]),
            ),
          if (s.files.isNotEmpty) ...[
            const SizedBox(height: 8),
            for (final f in s.files)
              Padding(
                padding: const EdgeInsets.only(top: 3),
                child: Row(children: [
                  Icon(f.name.toLowerCase().endsWith('.pdf') ? Icons.picture_as_pdf_outlined : Icons.image_outlined,
                      size: 15, color: KC.muted),
                  const SizedBox(width: 6),
                  Expanded(
                    child: Text(f.name,
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: const TextStyle(fontSize: 12, color: KC.text2)),
                  ),
                  Text('${f.kindLabel} · ${f.sizeLabel}',
                      style: const TextStyle(fontSize: 10.5, color: KC.muted)),
                ]),
              ),
          ],
        ]),
      );
}
