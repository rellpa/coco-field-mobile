import 'dart:typed_data';
import 'dart:ui' as ui;

import 'package:flutter/material.dart';
import 'package:flutter_map/flutter_map.dart';
import 'package:latlong2/latlong.dart' show LatLng;

import 'doc_slots.dart';
import 'evidence.dart';
import 'form_kit.dart';
import 'kebun_geo.dart' show KebunGeo;
import 'kebun_map_page.dart' show KebunLayer;
import 'monev.dart';
import 'monev_dev.dart';
import 'polygon_editor.dart' show GeolocatorSource, LocationSource, LocationUnavailable;
import 'theme.dart';
import 'tile_cache.dart';

/// Kartu P1d di form Kunjungan kebun: Persiapan lahan, Lubang tanam (titik opsional di peta / GPS), Verifikasi tertanam
/// (per penerimaan bibit + tanda tangan). Port UI `kebun_dev_host_v14.js` (LpSection / LtSection / VtSection).
class DevSections extends StatefulWidget {
  const DevSections({super.key, required this.draft, required this.meta, required this.today, required this.errs, required this.ro,
      required this.onChanged, required this.addFiles, required this.evidenceStore, this.location = const GeolocatorSource(),
      this.showTiles = true, this.neighbors = const [], this.only});
  /// Hanya bagian ini (langkah Kunjungan kebun); null = semua yang aktif.
  final String? only;
  final MonevDraft draft;
  final DevMeta? meta;
  final String today;
  final Map<String, String> errs;
  final bool ro;
  /// Bungkus perubahan isian (setState + status draft).
  final void Function(VoidCallback) onChanged;
  /// Pilih file (kamera / file) ke daftar [into], maks [max]. Return pesan (kosong = OK).
  final Future<void> Function(List<EvidenceFile> Function() get, void Function(List<EvidenceFile>) set, {required bool camera, required int max}) addFiles;
  final EvidenceStore evidenceStore;
  final LocationSource location;
  final bool showTiles;
  /// Boundary kebun lain (sinkron terakhir), digambar + cluster di peta lubang tanam.
  final List<KebunGeo> neighbors;
  @override
  State<DevSections> createState() => _DevSectionsState();
}

class _DevSectionsState extends State<DevSections> {
  MonevDraft get d => widget.draft;
  DevMeta? get m => widget.meta;
  Map<String, String> get e => widget.errs;
  bool get ro => widget.ro;
  void _set(VoidCallback f) => widget.onChanged(f);
  bool _gps = false, _map = false;
  String _gpsMsg = '';
  /// Halaman daftar titik LT (10 per halaman, sama dengan web PTS_PAGE).
  int _ptPage = 1;
  /// Filter daftar titik: hanya yang di luar polygon.
  bool _ptOutOnly = false;

  @override
  Widget build(BuildContext context) {
    final on = widget.only == null ? d.activeSections : {widget.only!}.intersection(d.activeSections.toSet());
    // urutan bus web: vt, lt, lp
    return Column(children: [
      if (on.contains('vt')) _vt(),
      if (on.contains('lt')) _lt(),
      if (on.contains('lp')) _lp(),
    ]);
  }

  /* ---------------- umum ---------------- */

  Widget _title(String t, [String sub = '']) => Padding(
    padding: const EdgeInsets.only(bottom: 8),
    child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
      Text(t, style: const TextStyle(fontSize: 15, fontWeight: FontWeight.w700, color: KC.text)),
      if (sub.isNotEmpty) Text(sub, style: const TextStyle(fontSize: 12, color: KC.muted)),
    ]),
  );

  Widget _err(String? k) => e[k] == null ? const SizedBox.shrink() : Hint(e[k]!, color: KC.error);

  Widget _noData(String key, String title, String text) => FormCard(key: Key(key), child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
    _title(title), Text(text, key: Key('${key}NoData'), style: const TextStyle(fontSize: 13, color: KC.error)), const SizedBox(height: 12),
  ]));

  Widget _date(String key, String label, String value, ValueChanged<String> f) => Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
    FieldLabel(label, required: true),
    InkWell(
      key: Key(key),
      onTap: ro ? null : () async {
        final l = DateTime.parse(widget.today);
        final init = DateTime.tryParse(value) ?? l;
        final p = await showDatePicker(context: context, initialDate: init.isAfter(l) ? l : init, firstDate: DateTime(l.year - 3), lastDate: l);
        if (p != null) {
          String two(int v) => v.toString().padLeft(2, '0');
          _set(() => f('${p.year}-${two(p.month)}-${two(p.day)}'));
        }
      },
      child: InputDecorator(decoration: const InputDecoration(suffixIcon: Icon(Icons.calendar_today_outlined)),
          child: Text(value.isEmpty ? 'Pilih tanggal' : value, style: TextStyle(color: value.isEmpty ? KC.faint : KC.text))),
    ),
  ]);

  Widget _int(String key, String label, int? v, ValueChanged<int?> f, {String hint = '', bool required = false, int min = 0}) =>
      TextFormField(key: Key(key), initialValue: v?.toString() ?? '', enabled: !ro, keyboardType: TextInputType.number,
          decoration: InputDecoration(labelText: '$label${required ? ' *' : ''}', hintText: hint),
          onChanged: (x) => _set(() { final n = int.tryParse(x.trim()); f(n == null || n < min ? (x.trim().isEmpty ? null : -1) : n); }));

  Widget _text(String key, String label, String v, int max, ValueChanged<String> f, {bool required = false, String hint = '', int lines = 3}) =>
      TextFormField(key: Key(key), initialValue: v, enabled: !ro, maxLength: max, minLines: 1, maxLines: lines,
          decoration: InputDecoration(labelText: '$label${required ? ' *' : ' · opsional'}', hintText: hint.isEmpty ? null : hint),
          onChanged: (x) => _set(() => f(x)));

  Widget _files(String key, String label, List<EvidenceFile> Function() get, void Function(List<EvidenceFile>) put, {bool required = false}) {
    final fs = get();
    return Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
      FieldLabel('$label (maks $devEvMax file × 5 MB)', required: required, optional: !required),
      for (final f in fs)
        ListTile(
          key: Key('${key}_${f.id}'), dense: true, contentPadding: EdgeInsets.zero,
          leading: Icon(f.isImage ? Icons.image_outlined : Icons.picture_as_pdf_outlined),
          title: Text(f.name, overflow: TextOverflow.ellipsis), subtitle: Text(DocSlot.sizeLabel(f.sizeBytes)),
          onTap: () => showEvidencePreview(context, f, widget.evidenceStore.read(d.id, f).catchError((_) => null)),
          trailing: ro ? null : IconButton(tooltip: 'Lepas ${f.name}', icon: const Icon(Icons.close),
              onPressed: () => _set(() => put([for (final x in get()) if (x.id != f.id) x]))),
        ),
      if (!ro)
        Wrap(spacing: 8, children: [
          OutlinedButton.icon(key: Key('${key}Cam'), onPressed: fs.length >= devEvMax ? null : () => widget.addFiles(get, put, camera: true, max: devEvMax),
              icon: const Icon(Icons.photo_camera_outlined), label: const Text('Foto')),
          OutlinedButton.icon(key: Key('${key}File'), onPressed: fs.length >= devEvMax ? null : () => widget.addFiles(get, put, camera: false, max: devEvMax),
              icon: const Icon(Icons.attach_file), label: const Text('File')),
        ]),
    ]);
  }

  /* ---------------- LP ---------------- */

  Widget _lp() {
    final u = d.lp;
    final last = m?.lpLastPct;
    final down = u.pct != null && last != null && u.pct! < last;
    return FormCard(key: const Key('monevLp'), child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
      _title('Persiapan lahan'),
      _err('lp'),
      Container(
        width: double.infinity, margin: const EdgeInsets.only(bottom: 12), padding: const EdgeInsets.all(10),
        decoration: BoxDecoration(color: const Color(0xFFF4F6F9), borderRadius: BorderRadius.circular(8)),
        child: Text(m == null ? 'Progres sebelumnya belum terunduh (isian tetap bisa dikirim).' : m!.lpSummary(widget.today),
            key: const Key('monevLpSum'), style: const TextStyle(fontSize: 12.5, color: KC.text2)),
      ),
      _date('monevLpDate', 'Tanggal kegiatan', u.date, (v) => u.date = v),
      _err('lp_date'),
      const SizedBox(height: 12),
      FieldLabel('Perkiraan progres (%)', required: true),
      Row(children: [
        Expanded(child: Slider(key: const Key('monevLpPct'), value: (u.pct ?? 0).clamp(0, 100).toDouble(), min: 0, max: 100, divisions: 20,
            onChanged: ro ? null : (v) => _set(() => u.pct = v.round()))),
        SizedBox(width: 48, child: Text(u.pct == null ? '—' : '${u.pct}%', textAlign: TextAlign.right, style: const TextStyle(fontWeight: FontWeight.w700))),
      ]),
      if (u.pct != null && u.pct! >= 0 && u.pct! <= 100)
        Text('Status tercatat: ${lpStatusLabel[lpStatusOf(u.pct!)]}${down ? ' · lebih rendah dari progres terakhir ($last%), pastikan sudah benar.' : ''}',
            style: TextStyle(fontSize: 12, color: down ? KC.error : KC.muted)),
      _err('lp_pct'),
      const SizedBox(height: 8),
      _text('monevLpNotes', 'Kegiatan yang dikerjakan', u.notes, devLen.notes, (v) => u.notes = v, required: true,
          hint: 'mis. pembersihan lahan blok depan, pembuatan jalur tanam', lines: 5),
      _err('lp_notes'),
      _files('monevLpEv', 'Evidence kegiatan', () => d.lp.files, (f) => d.lp.files = f),
      _err('lp_files'),
      if (u.files.isNotEmpty) _text('monevLpEvNote', 'Keterangan evidence', u.evNote, devLen.ev, (v) => u.evNote = v, lines: 1),
      const SizedBox(height: 8),
    ]));
  }

  /* ---------------- LT ---------------- */

  Future<void> _addGps() async {
    setState(() { _gps = true; _gpsMsg = ''; });
    try {
      final f = await widget.location.current();
      double r6(double x) => (x * 1e6).round() / 1e6;
      _set(() => d.lt.pts = [...d.lt.pts, [r6(f.lng), r6(f.lat)]]);
      if (mounted) setState(() => _gpsMsg = 'Titik ditambah (akurasi ±${f.accuracyM.toStringAsFixed(0)} m)');
    } on LocationUnavailable catch (x) {
      if (mounted) setState(() => _gpsMsg = 'Lokasi tidak didapat: ${x.message}');
    } finally {
      if (mounted) setState(() => _gps = false);
    }
  }

  Widget _lt() {
    final meta = m;
    if (meta == null) {
      return _noData('monevLt', 'Lubang tanam', 'Data lubang tanam kebun ini (ukuran, polygon, tanda terima) belum terunduh. Buka kunjungan ini lagi saat ada sinyal.');
    }
    final u = d.lt;
    final rings = meta.rings;
    final out = devOutCount(u.pts, rings);
    final sizes = [for (final s in meta.specs) if (s.type == 'SIZE') (s.id, s.label)];
    final dists = [for (final s in meta.specs) if (s.type == 'DISTANCE') (s.id, s.label)];
    final n = u.n != null && u.n! > 0 ? u.n! : null;
    return FormCard(key: const Key('monevLt'), child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
      _title('Lubang tanam'),
      _err('lt'),
      _err('lt_meta'),
      if (meta.ltLastNNow != null)
        Padding(padding: const EdgeInsets.only(bottom: 8), child: Text(
            'LT tercatat terakhir: ${devFmtNum(meta.ltLastNNow!)} lubang (${devFmtDate(meta.ltLastDate)}). Catatan baru menggantikan hitungan kebutuhan dari LT lama.',
            style: const TextStyle(fontSize: 12, color: KC.muted))),
      // Koreksi (opsi A): catatan lama TIDAK diubah. Nilai terakhir ditampilkan supaya petugas
      // bisa langsung menyalinnya, lalu memperbaiki bagian yang salah (jumlah / koordinat).
      if (meta.ltLast != null && !ro) _ltLastBox(meta.ltLast!),
      if (meta.ltHist.length > 1) _ltHistList(meta),
      if (meta.need)
        Container(key: const Key('monevLtNeed'), margin: const EdgeInsets.only(bottom: 10), padding: const EdgeInsets.all(10),
            decoration: BoxDecoration(color: KC.warnSoft, borderRadius: BorderRadius.circular(8)),
            child: const Text('Kebun ini sudah punya plan atau tanda terima distribusi. Jelaskan alasan pencatatan lubang tanam ini.',
                style: TextStyle(fontSize: 12.5))),
      _date('monevLtDate', 'Tanggal lubang tanam', u.date, (v) => u.date = v),
      _err('lt_date'),
      const SizedBox(height: 8),
      _int('monevLtN', 'Jumlah lubang tanam', u.n, (v) => u.n = v, hint: 'mis. 816', required: true, min: 1),
      _err('lt_n'),
      const SizedBox(height: 8),
      const FieldLabel('Ukuran lubang', optional: true),
      KDropdown<String>(key: const Key('monevLtSize'), value: sizes.any((x) => x.$1 == u.size) ? u.size : null, enabled: !ro, hint: 'Pilih ukuran',
          items: sizes, onChanged: (v) => _set(() => u.size = v)),
      const SizedBox(height: 8),
      const FieldLabel('Jarak tanam', optional: true),
      KDropdown<String>(key: const Key('monevLtDist'), value: dists.any((x) => x.$1 == u.dist) ? u.dist : null, enabled: !ro, hint: 'Pilih jarak',
          items: dists, onChanged: (v) => _set(() => u.dist = v)),
      const SizedBox(height: 8),
      if (meta.need || u.reason.trim().isNotEmpty)
        _text('monevLtReason', 'Alasan pencatatan', u.reason, devLen.reason, (v) => u.reason = v, required: meta.need,
            hint: 'mis. hitung ulang setelah lahan diperluas'),
      _err('lt_reason'),
      _text('monevLtNotes', 'Catatan', u.notes, devLen.notes, (v) => u.notes = v),
      FieldLabel('Titik lubang tanam (${d.lt.pts.isEmpty ? 'belum ada' : '${d.lt.pts.length} titik'})', optional: true),
      const Padding(padding: EdgeInsets.only(bottom: 8), child: Text(
          'Isi dengan berjalan ke tiap lubang lalu tekan "Lokasi saya", atau ketuk peta. Nomor titik mengikuti urutan penandaan; angka lintang/bujur hanya tampilan (tidak bisa diketik).',
          style: TextStyle(fontSize: 11.5, color: KC.muted))),
      Wrap(spacing: 8, runSpacing: 6, crossAxisAlignment: WrapCrossAlignment.center, children: [
        OutlinedButton.icon(key: const Key('monevLtMap'), onPressed: () => setState(() => _map = !_map),
            icon: const Icon(Icons.map_outlined), label: Text(_map ? 'Tutup peta' : 'Tandai di peta')),
        if (!ro)
          OutlinedButton.icon(key: const Key('monevLtGps'), onPressed: _gps ? null : _addGps,
              icon: _gps ? const SizedBox(width: 16, height: 16, child: CircularProgressIndicator(strokeWidth: 2)) : const Icon(Icons.my_location),
              label: const Text('Lokasi saya')),
        Text(n != null ? '${u.pts.length} / $n titik · ${n > u.pts.length ? 'sisa ${n - u.pts.length}' : n < u.pts.length ? 'lebih ${u.pts.length - n}' : 'lengkap'}'
            : '${u.pts.length} titik', key: const Key('monevLtPtsN'), style: const TextStyle(fontSize: 12, color: KC.text2)),
        if (rings != null && u.pts.isNotEmpty) Text('${u.pts.length - out} di dalam', style: const TextStyle(fontSize: 12, color: KC.green)),
        if (out > 0) Text('$out di luar', style: const TextStyle(fontSize: 12, color: KC.error)),
      ]),
      if (_gpsMsg.isNotEmpty) Hint(_gpsMsg),
      if (_map) ...[
        const SizedBox(height: 6),
        Text(rings != null ? 'Ketuk peta = tambah titik, ketuk titik = hapus. Merah = di luar polygon.'
            : 'Kebun belum punya polygon; titik tidak bisa dicek terhadap batas kebun.', style: const TextStyle(fontSize: 12, color: KC.muted)),
        const SizedBox(height: 6),
        SizedBox(height: 300, child: ClipRRect(borderRadius: BorderRadius.circular(10), child: _ptMap(meta, rings))),
      ],
      if (u.pts.isNotEmpty) _ptList(rings),
      _err('lt_pts'),
      const SizedBox(height: 8),
      _files('monevLtEv', 'Evidence lubang tanam', () => d.lt.files, (f) => d.lt.files = f),
      _err('lt_files'),
      if (u.files.isNotEmpty) _text('monevLtEvNote', 'Keterangan evidence', u.evNote, devLen.ev, (v) => u.evNote = v, lines: 1),
      const Padding(padding: EdgeInsets.only(bottom: 12), child: Text(
          'Setelah terkirim, kebutuhan kompos, dolomit, bibit penaung, dan bibit kakao dihitung otomatis dari jumlah lubang tanam.',
          style: TextStyle(fontSize: 12, color: KC.muted))),
    ]));
  }

  /// Kotak "nilai terakhir" + tombol salin. Inti jalur koreksi opsi A: petugas menyalin dulu,
  /// lalu hanya memperbaiki yang salah, dan saat Ajukan terbentuk catatan BARU (data lama utuh).
  Widget _ltLastBox(LtHist h) {
    final u = d.lt;
    final pts = h.pts.length;
    return Container(key: const Key('monevLtLast'), margin: const EdgeInsets.only(bottom: 10), padding: const EdgeInsets.all(10),
        decoration: BoxDecoration(color: KC.greenSoft, borderRadius: BorderRadius.circular(8)),
        child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
          Text('Catatan terakhir · ${devFmtDate(h.date)}${h.code.isEmpty ? '' : ' · ${h.code}'}',
              style: const TextStyle(fontSize: 12.5, fontWeight: FontWeight.w600)),
          const SizedBox(height: 2),
          Text('${h.n == null ? 'jumlah belum diisi' : '${devFmtNum(h.n!)} lubang'} · '
              '${pts == 0 ? 'tanpa titik koordinat' : '$pts titik'}',
              style: const TextStyle(fontSize: 12, color: KC.text2)),
          if (h.reason.trim().isNotEmpty)
            Padding(padding: const EdgeInsets.only(top: 2), child: Text('Alasan terakhir: ${h.reason}',
                style: const TextStyle(fontSize: 11.5, color: KC.muted))),
          const SizedBox(height: 8),
          Wrap(spacing: 8, runSpacing: 6, children: [
            OutlinedButton.icon(key: const Key('monevLtCopyLast'), icon: const Icon(Icons.copy_all_outlined),
                label: const Text('Salin nilai terakhir'),
                onPressed: () => _set(() {
                  if (h.n != null) u.n = h.n;
                  if (h.size != null) u.size = h.size;
                  if (h.dist != null) u.dist = h.dist;
                  if (h.pts.isNotEmpty) u.pts = [for (final p in h.pts) [p[0], p[1]]];
                })),
            if (pts > 0)
              OutlinedButton.icon(key: const Key('monevLtCopyPts'), icon: const Icon(Icons.place_outlined),
                  label: Text('Salin $pts titik saja'),
                  onPressed: () => _set(() => u.pts = [for (final p in h.pts) [p[0], p[1]]])),
          ]),
          const Padding(padding: EdgeInsets.only(top: 6), child: Text(
              'Data lama tidak diubah. Saat diajukan, isian ini tersimpan sebagai catatan baru yang menggantikan hitungan lama.',
              style: TextStyle(fontSize: 11.5, color: KC.muted))),
        ]));
  }

  /// Riwayat catatan LT: catatan yang sudah digantikan tetap terlihat sebagai jejak.
  Widget _ltHistList(DevMeta meta) {
    final rows = meta.ltHist;
    return Padding(padding: const EdgeInsets.only(bottom: 10), child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
      Text('Riwayat lubang tanam (${rows.length})',
          key: const Key('monevLtHist'), style: const TextStyle(fontSize: 12.5, fontWeight: FontWeight.w600)),
      const SizedBox(height: 4),
      for (final h in rows.take(6))
        Padding(padding: const EdgeInsets.only(bottom: 2), child: Text(
            '${devFmtDate(h.date)} · ${h.n == null ? '—' : devFmtNum(h.n!)} lubang · ${h.pts.length} titik'
            '${h.alive ? '' : ' · dibatalkan'}',
            style: TextStyle(fontSize: 11.5, color: h.alive ? KC.text2 : KC.muted,
                decoration: h.alive ? null : TextDecoration.lineThrough))),
      if (rows.length > 6) Text('dan ${rows.length - 6} catatan lain', style: const TextStyle(fontSize: 11.5, color: KC.muted)),
    ]));
  }

  Widget _ptMap(DevMeta meta, List<List<List<List<double>>>>? rings) {
    final u = d.lt;
    final poly = [for (final p in rings ?? const <List<List<List<double>>>>[]) if (p.isNotEmpty) [for (final c in p[0]) LatLng(c[1], c[0])]];
    final all = [for (final p in poly) ...p, for (final c in u.pts) LatLng(c[1], c[0])];
    final fit = all.length >= 2 ? CameraFit.coordinates(coordinates: all, padding: const EdgeInsets.all(24), maxZoom: mapMaxZoom) : null;
    return FlutterMap(
      key: const Key('monevLtMapView'),
      options: MapOptions(
        initialCenter: all.isNotEmpty ? all.first : const LatLng(2.15, 117.5),
        initialZoom: all.isNotEmpty ? 17 : 9, initialCameraFit: fit, maxZoom: mapMaxZoom,
        onTap: ro ? null : (_, p) {
          double r6(double x) => (x * 1e6).round() / 1e6;
          _set(() => u.pts = [...u.pts, [r6(p.longitude), r6(p.latitude)]]);
        },
      ),
      children: [
        if (widget.showTiles)
          esriTileLayer(),
        if (widget.neighbors.isNotEmpty)
          KebunLayer(rows: [for (final k in widget.neighbors) if (k.id != d.kebunId) k],
              onCluster: (_) {}, onKebun: (_) {}),
        if (poly.isNotEmpty)
          PolygonLayer(polygons: [for (final p in poly) Polygon(points: p, color: const Color(0x3317BA5E), borderColor: const Color(0xff17BA5E), borderStrokeWidth: 2)]),
        MarkerLayer(markers: [
          for (var i = 0; i < u.pts.length; i++)
            Marker(
              point: LatLng(u.pts[i][1], u.pts[i][0]), width: i + 1 > 99 ? 30 : 22, height: 22,
              child: GestureDetector(
                key: Key('monevLtPt_$i'),
                onTap: ro ? null : () => _delPt(i),
                child: Container(
                    alignment: Alignment.center,
                    decoration: BoxDecoration(borderRadius: BorderRadius.circular(11), border: Border.all(color: Colors.white, width: 2),
                        color: rings != null && !devInGeo(u.pts[i], rings) ? KC.error : const Color(0xFF6B4FBB)),
                    child: Text('${i + 1}', style: const TextStyle(color: Colors.white, fontSize: 11, fontWeight: FontWeight.w700))),
              ),
            ),
        ]),
      ],
    );
  }

  /// Hapus satu titik (nomor halaman ikut dijaga).
  void _delPt(int i) => _set(() {
    d.lt.pts = [for (var j = 0; j < d.lt.pts.length; j++) if (j != i) d.lt.pts[j]];
    final pages = _ptPages;
    if (_ptPage > pages) _ptPage = pages;
  });

  int get _ptPages {
    final n = _ptIdx.length;
    return n <= devPtsPage ? 1 : ((n + devPtsPage - 1) ~/ devPtsPage);
  }

  /// Indeks titik yang ditampilkan (semua, atau hanya yang di luar polygon).
  List<int> get _ptIdx {
    final pts = d.lt.pts;
    final rings = m?.rings;
    return [
      for (var i = 0; i < pts.length; i++)
        if (!_ptOutOnly || (rings != null && !devInGeo(pts[i], rings))) i
    ];
  }

  /// Daftar titik: 10 per halaman + nomor · lintang · bujur (baca saja) · status · hapus.
  Widget _ptList(List<List<List<List<double>>>>? rings) {
    final outN = devOutCount(d.lt.pts, rings);
    final idx = _ptIdx;
    final pages = _ptPages;
    final pg = _ptPage > pages ? pages : _ptPage;
    final from = (pg - 1) * devPtsPage;
    final view = idx.skip(from).take(devPtsPage).toList();
    const mono = TextStyle(fontSize: 12, fontFamily: 'monospace');
    Widget head(String t, {int? w, bool right = false}) => SizedBox(width: w?.toDouble(),
        child: Text(t, textAlign: right ? TextAlign.right : TextAlign.left, style: const TextStyle(fontSize: 11, fontWeight: FontWeight.w700, color: KC.muted)));
    return Container(
      key: const Key('monevLtPtList'),
      margin: const EdgeInsets.only(top: 8),
      decoration: BoxDecoration(border: Border.all(color: KC.line), borderRadius: BorderRadius.circular(8)),
      child: Column(children: [
        Container(padding: const EdgeInsets.fromLTRB(10, 7, 10, 7), decoration: const BoxDecoration(color: Color(0xFFFAFBFC), borderRadius: BorderRadius.vertical(top: Radius.circular(8))),
            child: Row(children: [head('#', w: 34), const SizedBox(width: 6), Expanded(child: Row(children: [
              head('Lintang'), const Spacer(), head('Bujur'), const SizedBox(width: 8), head('Status', w: 52), const SizedBox(width: 34)])),
            ])),
        for (final i in view) Builder(builder: (_) {
          final p = d.lt.pts[i];
          final bad = rings != null && !devInGeo(p, rings);
          return Container(
            padding: const EdgeInsets.fromLTRB(10, 3, 4, 3),
            decoration: const BoxDecoration(border: Border(top: BorderSide(color: Color(0xFFEEF1F5)))),
            child: Row(children: [
              Container(width: 30, height: 20, alignment: Alignment.center,
                  decoration: BoxDecoration(color: bad ? KC.error : const Color(0xFF6B4FBB), borderRadius: BorderRadius.circular(10)),
                  child: Text('${i + 1}', style: const TextStyle(color: Colors.white, fontSize: 10.5, fontWeight: FontWeight.w700))),
              const SizedBox(width: 6),
              Expanded(child: Text('${p[1].toStringAsFixed(6)}   ${p[0].toStringAsFixed(6)}', style: mono, maxLines: 1, overflow: TextOverflow.ellipsis)),
              if (rings != null)
                SizedBox(width: 52, child: Text(bad ? 'Di luar' : 'Di dalam', style: TextStyle(fontSize: 11, color: bad ? KC.error : KC.green))),
              SizedBox(width: 34, child: ro ? const SizedBox() : IconButton(key: Key('monevLtPtDel_$i'), tooltip: 'Hapus titik ${i + 1}',
                  iconSize: 17, visualDensity: VisualDensity.compact, padding: EdgeInsets.zero, constraints: const BoxConstraints(),
                  onPressed: () => _delPt(i), icon: const Icon(Icons.close))),
            ]),
          );
        }),
        Container(padding: const EdgeInsets.fromLTRB(10, 5, 6, 5), decoration: const BoxDecoration(color: Color(0xFFFAFBFC), borderRadius: BorderRadius.vertical(bottom: Radius.circular(8))),
            child: Row(children: [
          if (outN > 0)
            GestureDetector(key: const Key('monevLtPtFilter'), onTap: () => setState(() { _ptOutOnly = !_ptOutOnly; _ptPage = 1; }),
                child: Container(padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 4), decoration: BoxDecoration(
                    color: _ptOutOnly ? KC.errorSoft : Colors.white, borderRadius: BorderRadius.circular(12), border: Border.all(color: _ptOutOnly ? KC.error : KC.line)),
                    child: Text(_ptOutOnly ? 'Di luar ($outN)' : 'Semua titik', style: TextStyle(fontSize: 11, color: _ptOutOnly ? KC.error : KC.text2)))),
          const Spacer(),
          Text(idx.isEmpty ? 'tidak ada' : '${from + 1}–${(from + view.length)} dari ${idx.length}', style: const TextStyle(fontSize: 11, color: KC.muted)),
          IconButton(key: const Key('monevLtPtPrev'), iconSize: 18, visualDensity: VisualDensity.compact, tooltip: 'Halaman sebelumnya',
              onPressed: pg <= 1 ? null : () => setState(() => _ptPage = pg - 1), icon: const Icon(Icons.chevron_left)),
          Text('$pg/$pages', style: const TextStyle(fontSize: 11, color: KC.text2)),
          IconButton(key: const Key('monevLtPtNext'), iconSize: 18, visualDensity: VisualDensity.compact, tooltip: 'Halaman berikutnya',
              onPressed: pg >= pages ? null : () => setState(() => _ptPage = pg + 1), icon: const Icon(Icons.chevron_right)),
          if (!ro) TextButton(key: const Key('monevLtPtClear'), style: TextButton.styleFrom(padding: const EdgeInsets.symmetric(horizontal: 8), minimumSize: Size.zero),
              onPressed: () => _clearPts(), child: const Text('Hapus semua', style: TextStyle(fontSize: 11.5, color: KC.error))),
        ])),
      ]),
    );
  }

  Future<void> _clearPts() async {
    final n = d.lt.pts.length;
    if (n == 0) return;
    final ok = await showDialog<bool>(context: context, builder: (c) => AlertDialog(
      title: Text('Hapus semua $n titik?'), content: const Text('Titik yang sudah ditandai akan dihapus dari isian ini.'),
      actions: [TextButton(onPressed: () => Navigator.pop(c, false), child: const Text('Batal')),
        TextButton(onPressed: () => Navigator.pop(c, true), child: const Text('Hapus semua', style: TextStyle(color: KC.error)))]));
    if (ok != true) return;
    _set(() { d.lt.pts = []; _ptPage = 1; _ptOutOnly = false; });
  }

  /* ---------------- VT ---------------- */

  Widget _vt() {
    final meta = m;
    if (meta == null) {
      return _noData('monevVt', 'Verifikasi tertanam', 'Data tanda terima bibit kebun ini belum terunduh. Buka kunjungan ini lagi saat ada sinyal.');
    }
    final u = d.vt;
    if (!u.init && !ro) {
      u.init = true;
      if (meta.open.length == 1 && u.q.isEmpty) u.q[meta.open.first.id] = VtQ();
    }
    final rows = u.picked(meta);
    var h = 0, mt = 0, t = 0;
    for (final (_, x) in rows) { h += x.h ?? 0; mt += x.m ?? 0; t += x.t ?? 0; }
    final gone = [for (final k in u.q.keys) if (u.q[k]!.on && !meta.open.any((l) => l.id == k)) k];
    return FormCard(key: const Key('monevVt'), child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
      _title('Verifikasi tertanam', 'Catat per penerimaan bibit. Boleh dicicil: yang belum ditanam biarkan jadi sisa.'),
      _err('vt'),
      _err('vt_meta'),
      _date('monevVtDate', 'Tanggal verifikasi', u.date, (v) => u.date = v),
      _err('vt_date'),
      const SizedBox(height: 8),
      const FieldLabel('Kondisi tanaman', optional: true),
      KDropdown<String>(key: const Key('monevVtCond'), value: u.cond, enabled: !ro, items: vtCond, onChanged: (v) => _set(() => u.cond = v)),
      const SizedBox(height: 12),
      const FieldLabel('Penerimaan bibit yang belum selesai dicatat', required: true),
      if (meta.open.isEmpty)
        const Text('Semua bibit yang diterima sudah tercatat.', key: Key('monevVtNone'), style: TextStyle(fontSize: 13, color: KC.muted)),
      for (final l in meta.open) _vtLine(l, u),
      for (final k in gone)
        Container(key: Key('monevVtGone_$k'), margin: const EdgeInsets.only(bottom: 8), padding: const EdgeInsets.all(10),
            decoration: BoxDecoration(border: Border.all(color: KC.line), borderRadius: BorderRadius.circular(10)),
            child: Row(children: [
              const Expanded(child: Text('Penerimaan ini tidak ada lagi / sudah habis di data kebun. Server akan melewatinya.',
                  style: TextStyle(fontSize: 12, color: KC.muted))),
              if (!ro) IconButton(tooltip: 'Lepas', icon: const Icon(Icons.close), onPressed: () => _set(() => u.q.remove(k))),
            ])),
      _err('vt_links'),
      if (h + mt + t > 0)
        Padding(padding: const EdgeInsets.only(top: 4, bottom: 8), child: Wrap(spacing: 14, runSpacing: 4, children: [
          _kv('Tertanam (hidup + mati)', devFmtNum(h + mt)), _kv('Hidup', devFmtNum(h)), _kv('Mati', devFmtNum(mt)), _kv('Tidak ditanam', devFmtNum(t)),
          _kv('Lubang tanam (LT terakhir)', meta.ltLastN == null ? 'belum ada' : devFmtNum(meta.ltLastN!)),
        ])),
      _text('monevVtNotes', 'Catatan', u.notes, devLen.notes, (v) => u.notes = v),
      _files('monevVtEv', 'Evidence tanam', () => d.vt.files, (f) => d.vt.files = f, required: true),
      _err('vt_files'),
      const SizedBox(height: 8),
      _text('monevVtSigner', 'Nama penanda tangan', u.signer, devLen.signer, (v) => u.signer = v, hint: 'Nama petani / wakil', lines: 1),
      const FieldLabel('Tanda tangan', required: true),
      _sig(u),
      _err('vt_sig'),
      const SizedBox(height: 12),
    ]));
  }

  Widget _kv(String k, String v) => Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
    Text(k, style: const TextStyle(fontSize: 11, color: KC.muted)), Text(v, style: const TextStyle(fontWeight: FontWeight.w700)),
  ]);

  Widget _vtLine(VtLine l, VtDraft u) {
    final x = u.q[l.id];
    final on = x?.on == true;
    final err = e['vt_q${l.id}'];
    return Container(
      key: Key('monevVtLine_${l.id}'),
      margin: const EdgeInsets.only(bottom: 8), padding: const EdgeInsets.fromLTRB(10, 4, 10, 8),
      decoration: BoxDecoration(color: err != null ? const Color(0xFFFFF8F7) : on ? const Color(0xFFFBFEFC) : Colors.white,
          border: Border.all(color: err != null ? const Color(0xFFF3C2C0) : on ? const Color(0xFFBFE3CC) : KC.line), borderRadius: BorderRadius.circular(10)),
      child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
        CheckboxListTile(key: Key('monevVtChk_${l.id}'), dense: true, contentPadding: EdgeInsets.zero, value: on,
            controlAffinity: ListTileControlAffinity.leading,
            title: Text(l.label, style: const TextStyle(fontWeight: FontWeight.w600)),
            subtitle: Text('${l.code} · diterima ${devFmtNum(l.qty)}${l.ret > 0 ? ' · retur ${devFmtNum(l.ret)}' : ''}'
                '${l.used > 0 ? ' · sudah dicatat ${devFmtNum(l.used)}' : ''} · sisa ${devFmtNum(l.sisa)}${l.date.isNotEmpty ? ' · ${devFmtDate(l.date)}' : ''}',
                style: const TextStyle(fontSize: 12, color: KC.muted)),
            onChanged: ro ? null : (v) => _set(() { if (v == true) { u.q[l.id] = (u.q[l.id] ?? VtQ())..on = true; } else { u.q.remove(l.id); } })),
        if (on && x != null) ...[
          Row(children: [
            Expanded(child: _int('monevVtH_${l.id}', 'Hidup', x.h, (v) => x.h = v)),
            const SizedBox(width: 8),
            Expanded(child: _int('monevVtM_${l.id}', 'Mati', x.m, (v) => x.m = v)),
            const SizedBox(width: 8),
            Expanded(child: _int('monevVtT_${l.id}', 'Tidak ditanam', x.t, (v) => x.t = v)),
          ]),
          if ((x.t ?? 0) > 0) ...[
            const SizedBox(height: 8),
            KDropdown<String>(key: Key('monevVtWhy_${l.id}'), value: x.why, enabled: !ro, hint: 'Alasan tidak ditanam *', items: vtWhy,
                onChanged: (v) => _set(() => x.why = v)),
            _text('monevVtWhyNote_${l.id}', 'Keterangan', x.note, devLen.why, (v) => x.note = v, required: x.why == 'OTHER', lines: 1),
          ],
          Padding(padding: const EdgeInsets.only(top: 4), child: Text(
              'Dicatat ${devFmtNum(x.sum)} dari sisa ${devFmtNum(l.sisa)}${x.sum <= l.sisa ? ' · sisa setelah ini ${devFmtNum(l.sisa - x.sum)}' : ''}',
              style: const TextStyle(fontSize: 12, color: KC.muted))),
        ],
        if (err != null) Hint(err, color: KC.error),
      ]),
    );
  }

  Widget _sig(VtDraft u) {
    final f = u.sig;
    if (f != null) {
      return Row(children: [
        const Icon(Icons.check_circle, color: KC.green, size: 18),
        const SizedBox(width: 6),
        Expanded(child: InkWell(onTap: () => showEvidencePreview(context, f, widget.evidenceStore.read(d.id, f).catchError((_) => null)),
            child: const Text('Tanda tangan tersimpan · ketuk untuk lihat', key: Key('monevVtSigOk'), style: TextStyle(fontSize: 13)))),
        if (!ro) TextButton(key: const Key('monevVtSigClear'), onPressed: () => _set(() => u.sig = null), child: const Text('Ulang')),
      ]);
    }
    if (ro) return const Text('—');
    return SignaturePad(key: const Key('monevVtSigPad'), onDone: (png) async {
      final sig = validateEvidence(rawName: 'ttd-verifikasi.png', bytes: png, existing: const [], source: 'signature', category: catSignature,
          maxFiles: 1, maxDokumentasi: 1);
      await widget.evidenceStore.put(d.id, sig, png);
      _set(() => u.sig = sig);
    });
  }
}

/// Kanvas tanda tangan sederhana (tanpa package baru). [onDone] menerima PNG.
class SignaturePad extends StatefulWidget {
  const SignaturePad({super.key, required this.onDone, this.height = 160});
  final Future<void> Function(Uint8List png) onDone;
  final double height;
  @override
  State<SignaturePad> createState() => _SignaturePadState();
}

class _SignaturePadState extends State<SignaturePad> {
  final List<List<Offset>> _strokes = [];
  Size _size = Size.zero;
  bool _busy = false;
  String _msg = '';

  bool get _empty => _strokes.every((s) => s.length < 2);

  Future<Uint8List?> _png() async {
    if (_size.isEmpty) return null;
    final rec = ui.PictureRecorder();
    final c = Canvas(rec);
    c.drawRect(Offset.zero & _size, Paint()..color = Colors.white);
    _SigPainter(_strokes).paint(c, _size);
    final img = await rec.endRecording().toImage(_size.width.ceil(), _size.height.ceil());
    final b = await img.toByteData(format: ui.ImageByteFormat.png);
    return b?.buffer.asUint8List();
  }

  Future<void> _save() async {
    if (_empty) { setState(() => _msg = 'Tanda tangan masih kosong'); return; }
    setState(() { _busy = true; _msg = ''; });
    try {
      final png = await _png();
      if (png == null) throw StateError('kanvas kosong');
      await widget.onDone(png);
    } catch (x) {
      if (mounted) setState(() => _msg = 'Tanda tangan gagal disimpan: $x');
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  @override
  Widget build(BuildContext context) => Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
    Container(
      height: widget.height,
      decoration: BoxDecoration(color: Colors.white, border: Border.all(color: KC.line), borderRadius: BorderRadius.circular(10)),
      child: ClipRRect(borderRadius: BorderRadius.circular(10), child: LayoutBuilder(builder: (_, box) {
        _size = Size(box.maxWidth, box.maxHeight);
        return GestureDetector(
          key: const Key('sigCanvas'),
          onPanStart: (d) => setState(() => _strokes.add([d.localPosition])),
          onPanUpdate: (d) => setState(() => _strokes.last.add(d.localPosition)),
          child: CustomPaint(painter: _SigPainter(_strokes), size: Size.infinite),
        );
      })),
    ),
    Row(children: [
      const Expanded(child: Text('Tanda tangan petani / wakil di kotak.', style: TextStyle(fontSize: 12, color: KC.muted))),
      TextButton(key: const Key('sigClear'), onPressed: _busy ? null : () => setState(() { _strokes.clear(); _msg = ''; }), child: const Text('Hapus')),
      FilledButton(key: const Key('sigDone'), onPressed: _busy ? null : _save, child: const Text('Pakai')),
    ]),
    if (_msg.isNotEmpty) Hint(_msg, color: KC.error),
  ]);
}

class _SigPainter extends CustomPainter {
  _SigPainter(this.strokes);
  final List<List<Offset>> strokes;
  @override
  void paint(Canvas canvas, Size size) {
    final p = Paint()..color = const Color(0xFF1F2933)..strokeWidth = 2.6..strokeCap = StrokeCap.round..style = PaintingStyle.stroke;
    for (final s in strokes) {
      if (s.length < 2) continue;
      final path = Path()..moveTo(s.first.dx, s.first.dy);
      for (final o in s.skip(1)) {
        path.lineTo(o.dx, o.dy);
      }
      canvas.drawPath(path, p);
    }
  }

  @override
  bool shouldRepaint(_SigPainter old) => true;
}
