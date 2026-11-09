
import 'package:flutter/foundation.dart' show defaultTargetPlatform, kIsWeb;
import 'package:flutter/material.dart';
import 'package:flutter_map/flutter_map.dart';
import 'package:geolocator/geolocator.dart';
import 'package:latlong2/latlong.dart';

import 'acquisition_rules.dart';
import 'main.dart' show parsePolygonVertices, polygonNeedsReview;
import 'form_kit.dart';
import 'theme.dart';
import 'tile_cache.dart';

/// One GPS reading. Accuracy in metres (radius, 68%).
class GpsFix {
  const GpsFix(this.lat, this.lng, this.accuracyM);
  final double lat;
  final double lng;
  final double accuracyM;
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

class GeolocatorSource implements LocationSource {
  const GeolocatorSource();
  @override
  Future<GpsFix> current() async {
    if (!await Geolocator.isLocationServiceEnabled()) {
      throw const LocationUnavailable('GPS mati · nyalakan lokasi di HP');
    }
    var perm = await Geolocator.checkPermission();
    if (perm == LocationPermission.denied) {
      perm = await Geolocator.requestPermission();
    }
    if (perm == LocationPermission.denied ||
        perm == LocationPermission.deniedForever) {
      throw const LocationUnavailable('Izin lokasi ditolak');
    }
    try {
      final p = await Geolocator.getCurrentPosition(
        // Titik sudut harus posisi sekarang, bukan cache/hasil smoothing
        // fused provider (terlihat di emulator API 24 saat pindah cepat).
        locationSettings: !kIsWeb && defaultTargetPlatform == TargetPlatform.android
            ? AndroidSettings(
                accuracy: LocationAccuracy.best,
                timeLimit: const Duration(seconds: 30),
                maxUpdateAge: Duration.zero,
              )
            : const LocationSettings(
                accuracy: LocationAccuracy.best,
                timeLimit: Duration(seconds: 30),
              ),
      );
      return GpsFix(p.latitude, p.longitude, p.accuracy);
    } catch (_) {
      throw const LocationUnavailable('Lokasi belum didapat · coba lagi di tempat terbuka');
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

const _osmUrl = 'https://tile.openstreetmap.org/{z}/{x}/{y}.png';
const _esriUrl =
    'https://server.arcgisonline.com/ArcGIS/rest/services/World_Imagery/MapServer/tile/{z}/{y}/{x}';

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
  });
  final String input;
  final ValueChanged<String> onChanged;
  final LocationSource location;
  /// Tests disable network tiles.
  final bool showTiles;
  /// Isi tambahan di bawah tombol (mis. koordinat manual).
  final Widget? footer;

  @override
  State<PolygonEditorView> createState() => _PolygonEditorViewState();
}

class _PolygonEditorViewState extends State<PolygonEditorView> {
  final _map = MapController();
  late List<LatLng> _points = polygonInputToPoints(widget.input);
  /// Accuracy per point when it came from GPS (null = tapped on map).
  late List<double?> _accuracy = List.filled(_points.length, null, growable: true);
  bool _satellite = true;
  bool _locating = false;
  String _message = '';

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
  ({String text, bool ok, double? ha, bool review}) get _status {
    if (_points.length < 3) {
      return (text: '${_points.length} titik · minimal 3 titik', ok: false, ha: null, review: false);
    }
    try {
      final ring = parsePolygonVertices(pointsToPolygonInput(_points));
      final ha = ringAreaHa(ring);
      if (ha <= 0) return (text: 'Luas terlalu kecil (0 ha)', ok: false, ha: null, review: false);
      final review = polygonNeedsReview(ring);
      final parts = ['${_points.length} titik', '${ha.toStringAsFixed(2)} ha'];
      if (review) parts.add('garis berpotongan · perlu review');
      if (ha > luasWarnHa) parts.add('luas > ${luasWarnHa.toStringAsFixed(0)} ha');
      return (text: parts.join(' · '), ok: true, ha: ha, review: review);
    } on FormatException catch (e) {
      return (text: e.message, ok: false, ha: null, review: false);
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
    if (!_satellite) setState(() => _satellite = true);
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
    try {
      final failed = await saveTiles(tiles, cancelled: () => cancel,
          onProgress: (d, f) => progress.value = (d, f));
      msg = cancel ? 'Penyimpanan peta dibatalkan.'
          : failed == 0 ? 'Peta area ini tersimpan. Bisa dibuka tanpa sinyal.'
          : failed == tiles.length ? 'Gagal menyimpan peta. Cek sinyal lalu coba lagi.'
          : 'Peta tersimpan sebagian ($failed potongan gagal). Coba simpan lagi saat sinyal bagus.';
    } on StateError catch (e) {
      msg = e.message;
    }
    if (!mounted) return;
    if (!cancel) Navigator.of(context).pop();
    say(msg);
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
              maxZoom: 19,
              onTap: (_, p) => _add(p),
            ),
            children: [
              if (widget.showTiles)
                TileLayer(
                  urlTemplate: _satellite ? _esriUrl : _osmUrl,
                  userAgentPackageName: 'id.co.beraucoal.cocoa_field_mobile',
                  maxNativeZoom: _satellite ? esriMaxZoom : 19,
                  tileProvider: NetworkTileProvider(cachingProvider: mapCache),
                ),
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
                  source: Text(_satellite ? 'Esri World Imagery' : 'OpenStreetMap contributors'),
                ),
            ],
          )),
          Positioned(right: 10, top: 10, child: Column(children: [
            _mapButton('toggleBasemap', _satellite ? 'Peta jalan' : 'Satelit',
                _satellite ? Icons.map_outlined : Icons.satellite_alt_outlined,
                () => setState(() => _satellite = !_satellite)),
            if (widget.showTiles) ...[
              const SizedBox(height: 8),
              _mapButton('saveMapArea', 'Simpan peta area ini (offline)', Icons.download_for_offline_outlined,
                  _saveArea),
            ],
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
