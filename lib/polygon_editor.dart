import 'dart:async';

import 'package:flutter/foundation.dart' show defaultTargetPlatform, kIsWeb;
import 'package:flutter/material.dart';
import 'package:flutter_map/flutter_map.dart';
import 'package:geolocator/geolocator.dart';
import 'package:latlong2/latlong.dart';

import 'acquisition_rules.dart';
import 'main.dart' show DraftStore, parsePolygonVertices, polygonNeedsReview;
import 'form_kit.dart';
import 'kebun_geo.dart' show KebunGeo, fmtM2, overlapLabel, polygonOverlaps;
import 'kebun_map_page.dart' show KbCluster, KebunLayer;
import 'offline_map.dart' show SavedMapArea, writeSavedMapArea;
import 'theme.dart';
import 'tile_cache.dart';

/// One GPS reading. Accuracy in metres (radius, 68%).
class GpsFix {
  const GpsFix(this.lat, this.lng, this.accuracyM, {this.mocked = false});
  final double lat;
  final double lng;
  final double accuracyM;
  /// Android: lokasi dari aplikasi fake GPS / mock provider.
  final bool mocked;
}

/// Abstraction so widget tests never touch the platform plugin.
abstract class LocationSource {
  /// Throws [LocationUnavailable] with a user-facing message.
  Future<GpsFix> current();
}

class LocationUnavailable implements Exception {
  const LocationUnavailable(this.message);
  final String message;
  @override
  String toString() => message;
}

/// Batas waktu yang dipakai lapisan kita sendiri, bukan `timeLimit` plugin.
///
/// **Jangan dihapus.** `geolocator_web` 4.1.4 (`html_geolocation_manager.dart:36`) meneruskan
/// `timeLimit` ke `PositionOptions.timeout` dalam **mikrodetik**, padahal API browser mengharapkan
/// **milidetik**: `timeLimit: 30 detik` menjadi 30.000.000 ms ≈ 8,3 jam. Akibatnya, saat browser
/// belum mendapat fix GPS (atau prompt izin tidak dijawab), panggilan menggantung berjam-jam dan
/// `_saving` di form tetap `true` — tombol Ajukan mati terus, baik online maupun offline.
/// `timeout` di bawah membuat perilaku sama di Android, iOS, dan web.
class GeolocatorSource implements LocationSource {
  const GeolocatorSource({this.timeLimit = const Duration(seconds: 30)});
  final Duration timeLimit;

  static const _noFix = LocationUnavailable('Lokasi belum didapat · coba lagi di tempat terbuka');

  /// Jalankan [f] dengan batas waktu; lewat batas = [LocationUnavailable], bukan hang.
  Future<T> _guard<T>(Future<T> Function() f) async {
    try {
      return await f().timeout(timeLimit);
    } on TimeoutException {
      throw _noFix;
    } on LocationUnavailable {
      rethrow;
    } catch (_) {
      throw _noFix;
    }
  }

  @override
  Future<GpsFix> current() async {
    if (!await _guard(Geolocator.isLocationServiceEnabled)) {
      throw const LocationUnavailable('GPS mati · nyalakan lokasi di HP');
    }
    var perm = await _guard(Geolocator.checkPermission);
    if (perm == LocationPermission.denied) {
      perm = await _guard(Geolocator.requestPermission);
    }
    if (perm == LocationPermission.denied ||
        perm == LocationPermission.deniedForever) {
      throw const LocationUnavailable('Izin lokasi ditolak');
    }
    try {
      final p = await _guard(() => Geolocator.getCurrentPosition(
        // Titik sudut harus posisi sekarang, bukan cache/hasil smoothing
        // fused provider (terlihat di emulator API 24 saat pindah cepat).
        locationSettings: !kIsWeb && defaultTargetPlatform == TargetPlatform.android
            ? AndroidSettings(
                accuracy: LocationAccuracy.best,
                timeLimit: timeLimit,
                maxUpdateAge: Duration.zero,
              )
            : LocationSettings(
                accuracy: LocationAccuracy.best,
                timeLimit: timeLimit,
              ),
      ));
      return GpsFix(p.latitude, p.longitude, p.accuracy, mocked: p.isMocked);
    } on LocationUnavailable {
      rethrow;
    } catch (_) {
      throw _noFix;
    }
  }
}

/// Above this the point is still allowed but flagged (field reality).
const gpsWarnAccuracyM = 10.0;

/// Convert editor points to the draft's `lng,lat` text (7 decimals like B3b).
String pointsToPolygonInput(List<LatLng> points) => points
    .map((p) => '${p.longitude.toStringAsFixed(7)},${p.latitude.toStringAsFixed(7)}')
    .join('\n');

/// Parse the draft text back to editor points; open ring, bad lines skipped.
List<LatLng> polygonInputToPoints(String input) {
  final out = <LatLng>[];
  for (final line in input.split('\n')) {
    final parts = line.split(',');
    if (parts.length != 2) continue;
    final lng = double.tryParse(parts[0].trim());
    final lat = double.tryParse(parts[1].trim());
    if (lng == null || lat == null || !lng.isFinite || !lat.isFinite ||
        lng.abs() > 180 || lat.abs() > 90) {
      continue;
    }
    out.add(LatLng(lat, lng));
  }
  if (out.length > 1 && out.first == out.last) out.removeLast();
  return out;
}

/// Default view: Berau (same area as B3b Nominatim viewbox).
const _berau = LatLng(2.15, 117.5);


/// Editor polygon tanpa kerangka: peta + panel status/tombol. Dipakai
/// langsung di langkah "Batas kebun" dan di halaman layar penuh.
/// [onChanged] dipanggil dengan teks `lng,lat` setiap titik berubah.
class PolygonEditorView extends StatefulWidget {
  const PolygonEditorView({
    super.key,
    required this.input,
    required this.onChanged,
    this.location = const GeolocatorSource(),
    this.showTiles = true,
    this.footer,
    this.neighbors = const [],
    this.store,
    this.userId,
    this.areaName = '',
  });
  final String input;
  final ValueChanged<String> onChanged;
  /// Boundary kebun lain (sinkron terakhir) untuk cek overlap.
  final List<KebunGeo> neighbors;
  final LocationSource location;
  /// Tests disable network tiles.
  final bool showTiles;
  /// Isi tambahan di bawah tombol (mis. koordinat manual).
  final Widget? footer;
  /// Penyimpanan + pemilik catatan wilayah peta (doc 189). Bila null, area tidak dicatat.
  final DraftStore? store;
  final int? userId;
  /// Nama wilayah yang dicatat (mis. nama petani). Kosong = pakai koordinat area.
  final String areaName;

  @override
  State<PolygonEditorView> createState() => _PolygonEditorViewState();
}

class _PolygonEditorViewState extends State<PolygonEditorView> {
  final _map = MapController();
  late List<LatLng> _points = polygonInputToPoints(widget.input);
  /// Accuracy per point when it came from GPS (null = tapped on map).
  late List<double?> _accuracy = List.filled(_points.length, null, growable: true);
  bool _locating = false, _finding = false;
  String _message = '';
  /// Lokasi HP terakhir (titik biru); bukan titik polygon.
  GpsFix? _me;

  @override
  void initState() {
    super.initState();
    // Polygon baru: langsung zoom ke lokasi HP (tes mematikan tile → tidak otomatis).
    if (_points.isEmpty && widget.showTiles) WidgetsBinding.instance.addPostFrameCallback((_) => _goMe());
  }

  /// Pindah ke lokasi HP saat ini (zoom 18) tanpa menambah titik.
  Future<void> _goMe() async {
    if (_finding || !mounted) return;
    setState(() => _finding = true);
    try {
      final f = await widget.location.current();
      if (!mounted) return;
      setState(() => _me = f);
      _map.move(LatLng(f.lat, f.lng), 18);
    } on LocationUnavailable catch (e) {
      if (mounted) setState(() => _message = e.message);
    } catch (_) {
      // peta belum siap: abaikan
    } finally {
      if (mounted) setState(() => _finding = false);
    }
  }

  @override
  void didUpdateWidget(covariant PolygonEditorView old) {
    super.didUpdateWidget(old);
    // Teks diubah dari luar (koordinat manual / draft lain): muat ulang.
    if (widget.input != pointsToPolygonInput(_points)) {
      _points = polygonInputToPoints(widget.input);
      _accuracy = List.filled(_points.length, null, growable: true);
    }
  }

  void _emit() => widget.onChanged(pointsToPolygonInput(_points));

  void _add(LatLng p, [double? accuracy]) {
    setState(() {
      _points = [..._points, p];
      _accuracy = [..._accuracy, accuracy];
      _message = '';
    });
    _emit();
  }

  void _undo() {
    if (_points.isEmpty) return;
    setState(() {
      _points = _points.sublist(0, _points.length - 1);
      _accuracy = _accuracy.sublist(0, _accuracy.length - 1);
    });
    _emit();
  }

  Future<void> _clear() async {
    if (_points.isEmpty) return;
    final ok = await showDialog<bool>(
      context: context,
      builder: (c) => AlertDialog(
        title: const Text('Hapus semua titik?'),
        actions: [
          TextButton(onPressed: () => Navigator.pop(c, false), child: const Text('Batal')),
          TextButton(onPressed: () => Navigator.pop(c, true), child: const Text('Hapus')),
        ],
      ),
    );
    if (ok == true && mounted) {
      setState(() { _points = []; _accuracy = []; });
      _emit();
    }
  }

  Future<void> _gpsPoint() async {
    if (_locating) return;
    setState(() { _locating = true; _message = 'Mencari lokasi…'; });
    try {
      final fix = await widget.location.current();
      if (!mounted) return;
      final p = LatLng(fix.lat, fix.lng);
      _me = fix;
      _add(p, fix.accuracyM);
      setState(() => _message = fix.accuracyM > gpsWarnAccuracyM
          ? 'Titik GPS ditambah · akurasi ±${fix.accuracyM.toStringAsFixed(0)} m (kurang akurat)'
          : 'Titik GPS ditambah · akurasi ±${fix.accuracyM.toStringAsFixed(0)} m');
      if (widget.showTiles) _map.move(p, _map.camera.zoom < 17 ? 17 : _map.camera.zoom);
    } on LocationUnavailable catch (e) {
      if (mounted) setState(() => _message = e.message);
    } finally {
      if (mounted) setState(() => _locating = false);
    }
  }

  /// Live status for the current points (same rules as saving the draft).
  ({String text, bool ok, double? ha, bool review, String overlap, double overlapM2}) get _status {
    if (_points.isEmpty) {
      // Polygon opsional di HP (owner 2026-11-19): belum digambar bukan kesalahan.
      return (text: 'Polygon opsional · belum ada titik', ok: true, ha: null, review: false, overlap: '', overlapM2: 0.0);
    }
    if (_points.length < 3) {
      return (text: '${_points.length} titik · minimal 3 titik', ok: false, ha: null, review: false, overlap: '', overlapM2: 0.0);
    }
    try {
      final ring = parsePolygonVertices(pointsToPolygonInput(_points));
      final ha = ringAreaHa(ring);
      if (ha <= 0) return (text: 'Luas terlalu kecil (0 ha)', ok: false, ha: null, review: false, overlap: '', overlapM2: 0.0);
      final o = polygonOverlaps(ring, widget.neighbors);
      final ov = overlapLabel(o, areaM2: ringAreaM2(ring));
      final review = polygonNeedsReview(ring) || ov.isNotEmpty;
      final parts = ['${_points.length} titik', '${ha.toStringAsFixed(2)} ha'];
      if (polygonNeedsReview(ring)) parts.add('garis berpotongan · perlu review');
      if (ov.isNotEmpty) parts.add('overlap dengan $ov · perlu review');
      if (ha > luasWarnHa) parts.add('luas > ${luasWarnHa.toStringAsFixed(0)} ha');
      return (text: parts.join(' · '), ok: true, ha: ha, review: review, overlap: ov,
          overlapM2: o.fold<double>(0, (a, x) => a + x.m2));
    } on FormatException catch (e) {
      return (text: e.message, ok: false, ha: null, review: false, overlap: '', overlapM2: 0.0);
    }
  }

  int get _weakGps =>
      _accuracy.where((a) => a != null && a > gpsWarnAccuracyM).length;

  /// Simpan peta satelit area yang tampil (zoom sekarang s.d. 17) untuk
  /// dipakai tanpa sinyal. Hanya Esri; maks [maxSavedTiles] potongan.
  Future<void> _saveArea() async {
    final b = _map.camera.visibleBounds;
    final from = _map.camera.zoom.floor().clamp(10, esriMaxZoom);
    final tiles = tilesForArea(south: b.south, west: b.west, north: b.north, east: b.east, fromZoom: from);
    void say(String m) => ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text(m)));
    if (tiles.length > maxSavedTiles) {
      say('Area terlalu luas (${tiles.length} potongan, maks $maxSavedTiles). Perbesar peta ke area kebun lalu coba lagi.');
      return;
    }
    final mb = (tiles.length * 25 / 1024).toStringAsFixed(1);
    final ok = await showDialog<bool>(context: context, builder: (c) => AlertDialog(
      title: const Text('Simpan peta area ini?'),
      content: Text('Peta satelit area yang tampil (zoom $from–$esriMaxZoom) disimpan di HP supaya tetap tampil '
          'tanpa sinyal. ${tiles.length} potongan, sekitar $mb MB. Perlu sinyal saat menyimpan.'),
      actions: [
        TextButton(onPressed: () => Navigator.pop(c, false), child: const Text('Batal')),
        FilledButton(key: const Key('saveMapGo'), onPressed: () => Navigator.pop(c, true), child: const Text('Simpan')),
      ],
    ));
    if (ok != true || !mounted) return;
    final progress = ValueNotifier<(int, int)>((0, 0));
    var cancel = false;
    showDialog<void>(context: context, barrierDismissible: false, builder: (c) => AlertDialog(
      title: const Text('Menyimpan peta…'),
      content: ValueListenableBuilder<(int, int)>(valueListenable: progress, builder: (_, v, _) => Column(
        mainAxisSize: MainAxisSize.min, crossAxisAlignment: CrossAxisAlignment.stretch, children: [
          LinearProgressIndicator(value: (v.$1 + v.$2) / tiles.length),
          const SizedBox(height: 10),
          Text('${v.$1 + v.$2} / ${tiles.length}${v.$2 > 0 ? ' · ${v.$2} gagal' : ''}'),
        ])),
      actions: [TextButton(onPressed: () { cancel = true; Navigator.pop(c); }, child: const Text('Batal'))],
    ));
    String msg;
    var failed = 0;
    var gagalSimpan = false;
    try {
      failed = await saveTiles(tiles, cancelled: () => cancel,
          onProgress: (d, f) => progress.value = (d, f));
      msg = cancel ? 'Penyimpanan peta dibatalkan.'
          : failed == 0 ? 'Peta area ini tersimpan. Bisa dibuka tanpa sinyal.'
          : failed == tiles.length ? 'Gagal menyimpan peta. Cek sinyal lalu coba lagi.'
          : 'Peta tersimpan sebagian ($failed potongan gagal). Coba simpan lagi saat sinyal bagus.';
    } on StateError catch (e) {
      msg = e.message;
      gagalSimpan = true;
    }
    // Catat wilayah ini supaya layar "Data & unduh" (doc 189) bisa menampilkan daftar peta
    // tersimpan per wilayah. Id dari batas area (4 desimal) -> menyimpan area yang sama menimpa
    // catatan lama, bukan menumpuk. Gagal mencatat tidak boleh menggagalkan pesan unduhan.
    final savedTiles = cancel || gagalSimpan ? 0 : tiles.length - failed;
    if (savedTiles > 0) {
      final st = widget.store, uid = widget.userId;
      if (st != null && uid != null) {
        final nama = widget.areaName.trim().isNotEmpty
            ? widget.areaName.trim()
            : 'Area ${b.south.toStringAsFixed(3)}, ${b.east.toStringAsFixed(3)}';
        try {
          await writeSavedMapArea(st, uid, SavedMapArea(
            id: '${b.south.toStringAsFixed(4)},${b.west.toStringAsFixed(4)},'
                '${b.north.toStringAsFixed(4)},${b.east.toStringAsFixed(4)}',
            name: nama,
            tiles: savedTiles,
          ));
        } catch (_) {
          /* catatan wilayah bersifat informasi; unduhan tetap dianggap berhasil */
        }
      }
    }
    if (!mounted) return;
    if (!cancel) Navigator.of(context).pop();
    say(msg);
  }

  void _zoomTo(KbCluster c) {
    final pts = [
      for (final k in c.members)
        if (k.bounds != null) ...[LatLng(k.bounds!.$1, k.bounds!.$2), LatLng(k.bounds!.$3, k.bounds!.$4)],
    ];
    if (pts.length >= 2) {
      _map.fitCamera(CameraFit.coordinates(coordinates: pts, padding: const EdgeInsets.all(60), maxZoom: 18));
    }
  }

  Widget _mapButton(String key, String tip, IconData icon, VoidCallback onTap) => Material(
        color: Colors.white, shape: const CircleBorder(), elevation: 2,
        child: IconButton(key: Key(key), tooltip: tip, icon: Icon(icon, color: KC.text), onPressed: onTap),
      );

  @override
  Widget build(BuildContext context) {
    final status = _status;
    final center = _points.isNotEmpty ? _points.last : _berau;
    final need = 3 - _points.length;
    return Column(children: [
      Expanded(
        child: Stack(children: [
          Positioned.fill(child: FlutterMap(
            mapController: _map,
            options: MapOptions(
              initialCenter: center,
              initialZoom: _points.isNotEmpty ? 17 : 9,
              maxZoom: mapMaxZoom,
              onTap: (_, p) => _add(p),
            ),
            children: [
              if (widget.showTiles)
                esriTileLayer(),
              if (widget.neighbors.isNotEmpty)
                KebunLayer(rows: widget.neighbors, onCluster: _zoomTo,
                    onKebun: (k) => ScaffoldMessenger.maybeOf(context)
                        ?.showSnackBar(SnackBar(content: Text('${k.code} · ${k.petani}')))),
              if (_me != null)
                MarkerLayer(markers: [
                  Marker(point: LatLng(_me!.lat, _me!.lng), width: 18, height: 18, child: Container(
                      key: const Key('editorMe'),
                      decoration: BoxDecoration(color: const Color(0xFF2F80ED), shape: BoxShape.circle,
                          border: Border.all(color: Colors.white, width: 3),
                          boxShadow: const [BoxShadow(blurRadius: 4, color: Colors.black38)]))),
                ]),
              if (_points.length >= 3)
                PolygonLayer(polygons: [
                  Polygon(
                    points: _points,
                    color: const Color(0x5517BA5E),
                    borderColor: const Color(0xff17BA5E),
                    borderStrokeWidth: 2,
                  ),
                ])
              else if (_points.length == 2)
                PolylineLayer(polylines: [
                  Polyline(points: _points, color: const Color(0xff17BA5E), strokeWidth: 2),
                ]),
              MarkerLayer(markers: [
                for (var i = 0; i < _points.length; i++)
                  Marker(
                    point: _points[i],
                    width: 22,
                    height: 22,
                    child: Container(
                      decoration: BoxDecoration(
                        shape: BoxShape.circle,
                        color: (_accuracy[i] ?? 0) > gpsWarnAccuracyM
                            ? Colors.orange : Colors.white,
                        border: Border.all(color: const Color(0xff17BA5E), width: 2),
                      ),
                      alignment: Alignment.center,
                      child: Text('${i + 1}', style: const TextStyle(fontSize: 10)),
                    ),
                  ),
              ]),
              if (widget.showTiles)
                SimpleAttributionWidget(
                  source: const Text('Esri World Imagery'),
                ),
            ],
          )),
          Positioned(right: 10, top: 10, child: Column(children: [
            _mapButton('editorLocateMe', 'Ke lokasi saya', Icons.my_location, _goMe),
            const SizedBox(height: 8),
            if (widget.showTiles)
              _mapButton('saveMapArea', 'Simpan peta area ini (offline)', Icons.download_for_offline_outlined,
                  _saveArea),
          ])),
        ]),
      ),
      Material(
        color: Colors.white,
        child: Padding(
          padding: const EdgeInsets.fromLTRB(14, 12, 14, 10),
          child: Column(mainAxisSize: MainAxisSize.min, crossAxisAlignment: CrossAxisAlignment.stretch, children: [
            Wrap(spacing: 8, runSpacing: 6, children: [
              if (_points.isNotEmpty) Pill('${_points.length} titik'),
              if (status.ha != null) Pill('${status.ha!.toStringAsFixed(2)} ha', tone: PillTone.ok)
              else Pill(_points.isEmpty ? 'belum ada titik' : need > 0 ? 'butuh $need titik lagi' : 'belum valid',
                  tone: PillTone.warn),
              if (status.review) const Pill('perlu review', tone: PillTone.warn),
              if (status.overlapM2 > 0)
                Pill('overlap ±${fmtM2(status.overlapM2)}', tone: PillTone.warn, key: const Key('overlapPill')),
              if (_weakGps > 0) Pill('$_weakGps titik GPS kurang akurat', tone: PillTone.warn, key: const Key('weakGps')),
            ]),
            // Teks status lengkap tetap ada (dibaca tes & pembaca layar).
            Padding(
              padding: const EdgeInsets.only(top: 6),
              child: Text(status.text, key: const Key('polygonStatus'),
                  style: TextStyle(fontSize: 12, color: status.ok ? KC.text2 : KC.error)),
            ),
            if (_message.isNotEmpty)
              Text(_message, key: const Key('polygonMessage'), style: const TextStyle(fontSize: 12, color: KC.text2)),
            const SizedBox(height: 10),
            Row(children: [
              Expanded(
                child: FilledButton.icon(
                  key: const Key('gpsPoint'),
                  onPressed: _locating ? null : _gpsPoint,
                  icon: const Icon(Icons.my_location),
                  label: Text(_locating ? 'Mencari…' : 'Titik GPS di sini'),
                ),
              ),
              const SizedBox(width: 8),
              OutlinedButton(key: const Key('undoPoint'),
                  onPressed: _points.isEmpty ? null : _undo,
                  style: OutlinedButton.styleFrom(minimumSize: const Size(52, 48), padding: EdgeInsets.zero),
                  child: const Icon(Icons.undo)),
              const SizedBox(width: 8),
              OutlinedButton(key: const Key('clearPoints'),
                  onPressed: _points.isEmpty ? null : _clear, child: const Text('Hapus')),
            ]),
            const SizedBox(height: 8),
            if (widget.neighbors.isNotEmpty)
              const Padding(padding: EdgeInsets.only(bottom: 4), child: Text(
                  'Garis berwarna di peta = batas kebun lain. Hindari menimpa kebun tetangga.',
                  style: TextStyle(fontSize: 12, color: KC.text2))),
            const Text('Berdiri di tiap sudut kebun lalu tekan Titik GPS, atau ketuk peta. '
                'Tanpa sinyal peta bisa kosong kecuali area sudah disimpan (tombol unduh di peta). Titik GPS tetap tercatat.',
                style: TextStyle(fontSize: 12, color: KC.text2)),
            ?widget.footer,
          ]),
        ),
      ),
    ]);
  }
}

/// Halaman layar penuh. Pops with the new `lng,lat` text, or null.
class PolygonEditorPage extends StatefulWidget {
  const PolygonEditorPage({
    super.key,
    required this.initialInput,
    this.location = const GeolocatorSource(),
    this.showTiles = true,
  });
  final String initialInput;
  final LocationSource location;
  /// Tests disable network tiles.
  final bool showTiles;

  @override
  State<PolygonEditorPage> createState() => _PolygonEditorPageState();
}

class _PolygonEditorPageState extends State<PolygonEditorPage> {
  late String _text = pointsToPolygonInput(polygonInputToPoints(widget.initialInput));

  @override
  Widget build(BuildContext context) => Scaffold(
        appBar: AppBar(
          title: const Text('Batas kebun'),
          actions: [
            TextButton(
              key: const Key('polygonDone'),
              style: TextButton.styleFrom(foregroundColor: Colors.white),
              onPressed: () => Navigator.pop(context, _text),
              child: const Text('Selesai'),
            ),
          ],
        ),
        body: SafeArea(top: false, child: PolygonEditorView(
          input: _text, location: widget.location, showTiles: widget.showTiles,
          onChanged: (t) => setState(() => _text = t),
        )),
      );
}
