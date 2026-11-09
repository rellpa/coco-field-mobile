// Peta kebun (owner 2026-11-09): satelit + boundary semua kebun aktif dan
// cluster seperti peta kebun di NocoBase (B1a): zoom jauh → lingkaran berangka
// (warna = komposisi stream), zoom dekat → polygon berwarna stream. Bisa offline
// (data dari sinkron terakhir + peta tersimpan).
import 'dart:math' as math;

import 'package:flutter/material.dart';
import 'package:flutter_map/flutter_map.dart';
import 'package:latlong2/latlong.dart';

import 'kebun_geo.dart';
import 'main.dart' show DraftStore;
import 'polygon_editor.dart' show GeolocatorSource, GpsFix, LocationSource, LocationUnavailable;
import 'theme.dart';
import 'tile_cache.dart';

/// Sama dengan B1a v29: zoom ≥ 17 selalu polygon, < 11 selalu cluster; di
/// antaranya kelompok jadi polygon bila ada anggota ≥ 48 px (sendirian ≥ 24 px).
const kbPolyZoom = 17.0, kbClusterZoom = 11.0, kbPolyPx = 48.0, kbGapPx = 14.0;

double kbRadius(int n) => n < 2 ? 8 : math.min(26, 11 + math.log(n) / math.ln2 * 3);

Color streamColor(String s) => Color(streamColorHex[s] ?? 0xFF8490A1);

class KbCluster {
  KbCluster(this.x, this.y, this.members);
  double x, y;
  final List<KebunGeo> members;
  int get n => members.length;
}

/// Gabung lingkaran yang jarak antar tepinya < [gap] px (diulang sampai stabil), seperti kbCluster web.
List<KbCluster> clusterKebun(List<(KebunGeo, Offset)> pts, {double gap = kbGapPx}) {
  var cs = [for (final (k, p) in pts) KbCluster(p.dx, p.dy, [k])];
  for (var pass = 0; pass < 8; pass++) {
    final out = <KbCluster>[];
    var merged = false;
    for (final c in cs) {
      KbCluster? t;
      for (final o in out) {
        if (math.sqrt(math.pow(o.x - c.x, 2) + math.pow(o.y - c.y, 2)) < kbRadius(o.n) + kbRadius(c.n) + gap) {
          t = o;
          break;
        }
      }
      if (t == null) {
        out.add(c);
        continue;
      }
      final n = t.n + c.n;
      t.x = (t.x * t.n + c.x * c.n) / n;
      t.y = (t.y * t.n + c.y * c.n) / n;
      t.members.addAll(c.members);
      merged = true;
    }
    cs = out;
    if (!merged) break;
  }
  return cs;
}

/// Bagi kebun jadi yang digambar polygon/pin dan cluster, hanya tergantung zoom.
({List<KebunGeo> poly, List<KbCluster> cl}) splitKebun(List<KebunGeo> rows, double zoom,
    Offset Function(LatLng, double) project) {
  final withC = [for (final k in rows) if (k.center != null) k];
  if (zoom >= kbPolyZoom) return (poly: withC, cl: <KbCluster>[]);
  final pts = [for (final k in withC) (k, project(LatLng(k.center!.$1, k.center!.$2), zoom))];
  final cs = clusterKebun(pts);
  if (zoom < kbClusterZoom) return (poly: <KebunGeo>[], cl: cs);
  double px(KebunGeo k) {
    final b = k.bounds;
    if (b == null || !k.hasPolygon) return 0;
    final a = project(LatLng(b.$3, b.$2), zoom), c = project(LatLng(b.$1, b.$4), zoom);
    return math.max((c.dx - a.dx).abs(), (c.dy - a.dy).abs());
  }
  final poly = <KebunGeo>[], cl = <KbCluster>[];
  for (final c in cs) {
    if (c.members.any((k) => px(k) >= (c.n == 1 ? kbPolyPx / 2 : kbPolyPx))) {
      poly.addAll(c.members);
    } else {
      cl.add(c);
    }
  }
  return (poly: poly, cl: cl);
}

class KebunMapPage extends StatefulWidget {
  const KebunMapPage({super.key, required this.store, required this.userId, this.kampungId = '',
      this.location = const GeolocatorSource(timeLimit: Duration(seconds: 20)), this.showTiles = true});
  final DraftStore store;
  final int userId;
  final String kampungId;
  final LocationSource location;
  final bool showTiles;
  @override
  State<KebunMapPage> createState() => _KebunMapPageState();
}

class _KebunMapPageState extends State<KebunMapPage> {
  final _map = MapController();
  List<KebunGeo> _kebun = const [];
  String _at = '';
  bool _loading = true, _locating = false;
  GpsFix? _me;
  String _msg = '';
  final Set<String> _streams = {'DEVELOPMENT', 'PRESERVATION', 'REHABILITATION', 'UNKNOWN'};

  @override
  void initState() {
    super.initState();
    _load();
  }

  Future<void> _load() async {
    final (k, at) = await readKebunGeo(widget.store, widget.userId);
    if (!mounted) return;
    setState(() { _kebun = k; _at = at; _loading = false; });
  }

  List<KebunGeo> get _shown => [for (final k in _kebun) if (_streams.contains(k.stream) || !streamColorHex.containsKey(k.stream) && _streams.contains('UNKNOWN')) k];

  CameraFit? _initialFit() {
    final own = [for (final k in _kebun) if (widget.kampungId.isNotEmpty && k.kampungId == widget.kampungId) k];
    final pts = <LatLng>[
      for (final k in own.isNotEmpty ? own : _kebun)
        if (k.bounds != null) ...[LatLng(k.bounds!.$1, k.bounds!.$2), LatLng(k.bounds!.$3, k.bounds!.$4)],
    ];
    return pts.length >= 2 ? CameraFit.coordinates(coordinates: pts, padding: const EdgeInsets.all(40), maxZoom: 17) : null;
  }

  Future<void> _locate() async {
    if (_locating) return;
    setState(() { _locating = true; _msg = 'Mencari lokasi…'; });
    try {
      final f = await widget.location.current();
      if (!mounted) return;
      setState(() { _me = f; _msg = 'Akurasi ±${f.accuracyM.round()} m${f.mocked ? ' · lokasi palsu terdeteksi' : ''}'; });
      _map.move(LatLng(f.lat, f.lng), math.max(_map.camera.zoom, 17));
    } on LocationUnavailable catch (e) {
      if (mounted) setState(() => _msg = e.message);
    } finally {
      if (mounted) setState(() => _locating = false);
    }
  }

  KebunGeo? _hit(LatLng p) {
    KebunGeo? best;
    double? bd;
    for (final k in _shown) {
      final d = distanceToKebun(p.latitude, p.longitude, k);
      if (d == null) continue;
      if (d == 0) return k;
      if (!k.hasPolygon && d < 30 && (bd == null || d < bd)) { best = k; bd = d; }
    }
    return best;
  }

  void _info(KebunGeo k) {
    final me = _me;
    final d = me == null ? null : distanceToKebun(me.lat, me.lng, k);
    showModalBottomSheet<void>(context: context, builder: (c) => SafeArea(child: Padding(
      padding: const EdgeInsets.fromLTRB(20, 16, 20, 20),
      child: Column(key: const Key('kebunInfo'), mainAxisSize: MainAxisSize.min, crossAxisAlignment: CrossAxisAlignment.start, children: [
        Row(children: [
          Container(width: 12, height: 12, decoration: BoxDecoration(color: streamColor(k.stream), shape: BoxShape.circle)),
          const SizedBox(width: 8),
          Text(k.code, style: const TextStyle(fontSize: 17, fontWeight: FontWeight.w800, color: KC.text)),
        ]),
        const SizedBox(height: 6),
        if (k.petani.isNotEmpty) Text(k.petani, style: const TextStyle(fontSize: 14.5, color: KC.text)),
        Text('Stream ${k.stream}${k.hasPolygon ? '' : ' · belum ada batas (titik saja)'}', style: const TextStyle(fontSize: 13, color: KC.text2)),
        if (d != null) ...[
          const SizedBox(height: 6),
          Text(d == 0 ? 'Anda di dalam kebun ini' : 'Jarak dari Anda ±${d.round()} m',
              style: TextStyle(fontSize: 13.5, fontWeight: FontWeight.w700, color: d <= geoBaseTolM ? KC.green : KC.text2)),
        ],
      ]),
    )));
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

  @override
  Widget build(BuildContext context) {
    final count = <String, int>{};
    for (final k in _kebun) {
      count[streamColorHex.containsKey(k.stream) ? k.stream : 'UNKNOWN'] = (count[streamColorHex.containsKey(k.stream) ? k.stream : 'UNKNOWN'] ?? 0) + 1;
    }
    return Scaffold(
      appBar: AppBar(title: const Text('Peta kebun')),
      body: _loading
          ? const Center(child: CircularProgressIndicator())
          : _kebun.isEmpty
          ? const Center(child: Padding(padding: EdgeInsets.all(24), child: Text(
              'Data peta kebun belum ada di HP. Kembali ke beranda lalu tarik/perbarui data saat ada sinyal.',
              key: Key('kebunMapEmpty'), textAlign: TextAlign.center)))
          : Column(children: [
              Expanded(child: Stack(children: [
                FlutterMap(
                  mapController: _map,
                  options: MapOptions(
                    initialCenter: const LatLng(2.15, 117.5), initialZoom: 10, initialCameraFit: _initialFit(),
                    maxZoom: mapMaxZoom, minZoom: 6,
                    interactionOptions: const InteractionOptions(flags: InteractiveFlag.all & ~InteractiveFlag.rotate),
                    onTap: (_, p) { final k = _hit(p); if (k != null) _info(k); },
                  ),
                  children: [
                    if (widget.showTiles) esriTileLayer(),
                    _KebunLayer(rows: _shown, onCluster: _zoomTo, onKebun: _info),
                    if (_me != null) ...[
                      CircleLayer(circles: [
                        CircleMarker(point: LatLng(_me!.lat, _me!.lng), radius: _me!.accuracyM, useRadiusInMeter: true,
                            color: const Color(0x332F80ED), borderColor: const Color(0x882F80ED), borderStrokeWidth: 1),
                      ]),
                      MarkerLayer(markers: [
                        Marker(point: LatLng(_me!.lat, _me!.lng), width: 22, height: 22, child: Container(
                            key: const Key('myLocation'),
                            decoration: BoxDecoration(color: const Color(0xFF2F80ED), shape: BoxShape.circle,
                                border: Border.all(color: Colors.white, width: 3), boxShadow: const [BoxShadow(blurRadius: 4, color: Colors.black38)]))),
                      ]),
                    ],
                    if (widget.showTiles) const SimpleAttributionWidget(source: Text('Esri World Imagery')),
                  ],
                ),
                Positioned(right: 10, top: 10, child: FloatingActionButton.small(
                  key: const Key('locateMe'), heroTag: 'locateMe', onPressed: _locate,
                  backgroundColor: Colors.white, foregroundColor: KC.green,
                  child: _locating ? const SizedBox(width: 18, height: 18, child: CircularProgressIndicator(strokeWidth: 2))
                      : const Icon(Icons.my_location),
                )),
              ])),
              Material(color: Colors.white, child: Padding(
                padding: const EdgeInsets.fromLTRB(12, 8, 12, 10),
                child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, mainAxisSize: MainAxisSize.min, children: [
                  Wrap(spacing: 6, runSpacing: 4, children: [
                    for (final s in ['DEVELOPMENT', 'PRESERVATION', 'REHABILITATION', 'UNKNOWN'])
                      if ((count[s] ?? 0) > 0)
                        FilterChip(
                          key: Key('stream_$s'),
                          avatar: CircleAvatar(backgroundColor: streamColor(s), radius: 6),
                          label: Text('${s == 'UNKNOWN' ? 'Lainnya' : s[0] + s.substring(1).toLowerCase()} · ${count[s]}'),
                          selected: _streams.contains(s), showCheckmark: false, visualDensity: VisualDensity.compact,
                          onSelected: (v) => setState(() => v ? _streams.add(s) : _streams.remove(s)),
                        ),
                  ]),
                  Text([if (_msg.isNotEmpty) _msg, if (_at.isNotEmpty) 'Data kebun per ${_at.length >= 16 ? _at.substring(0, 16).replaceFirst('T', ' ') : _at}'].join(' · '),
                      key: const Key('kebunMapStatus'), style: const TextStyle(fontSize: 12, color: KC.text2)),
                ]),
              )),
            ]),
    );
  }
}

/// Layer kebun yang ikut berubah saat peta digeser/di-zoom.
class _KebunLayer extends StatelessWidget {
  const _KebunLayer({required this.rows, required this.onCluster, required this.onKebun});
  final List<KebunGeo> rows;
  final ValueChanged<KbCluster> onCluster;
  final ValueChanged<KebunGeo> onKebun;

  @override
  Widget build(BuildContext context) {
    final cam = MapCamera.of(context);
    final z = cam.zoom.floorToDouble();
    final s = splitKebun(rows, z, (p, zz) => cam.projectAtZoom(p, zz));
    final polys = [for (final k in s.poly) if (k.hasPolygon) k];
    final pins = [for (final k in s.poly) if (!k.hasPolygon) k];
    return Stack(children: [
      PolygonLayer(polygons: [
        for (final k in polys)
          for (final r in k.rings)
            Polygon(points: [for (final p in r) LatLng(p[1], p[0])], color: streamColor(k.stream).withValues(alpha: 0.22),
                borderColor: streamColor(k.stream), borderStrokeWidth: 2.2),
      ]),
      MarkerLayer(markers: [
        if (cam.zoom >= 16)
          for (final k in polys)
            Marker(point: LatLng(k.center!.$1, k.center!.$2), width: 120, height: 22, child: Center(child: Container(
              padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 1),
              decoration: BoxDecoration(color: Colors.white.withValues(alpha: 0.9), borderRadius: BorderRadius.circular(8)),
              child: Text(k.code, maxLines: 1, overflow: TextOverflow.ellipsis,
                  style: const TextStyle(fontSize: 11, fontWeight: FontWeight.w700, color: KC.text)),
            ))),
        for (final k in pins)
          Marker(point: LatLng(k.center!.$1, k.center!.$2), width: 26, height: 26,
              child: GestureDetector(onTap: () => onKebun(k), child: Icon(Icons.location_on, color: streamColor(k.stream), size: 26))),
        for (final c in s.cl)
          Marker(
            point: cam.unprojectAtZoom(Offset(c.x, c.y), z),
            width: kbRadius(c.n) * 2 + 8, height: kbRadius(c.n) * 2 + 8,
            child: GestureDetector(
              key: Key('cluster_${c.n}'),
              onTap: () => c.n == 1 ? onKebun(c.members.first) : onCluster(c),
              child: CustomPaint(painter: _ClusterPainter(c), child: Center(child: c.n > 1
                  ? Text('${c.n}', style: const TextStyle(fontSize: 12.5, fontWeight: FontWeight.w800, color: KC.text))
                  : null)),
            ),
          ),
      ]),
    ]);
  }
}

/// Donut komposisi stream + halo, angka di tengah (seperti web v11).
class _ClusterPainter extends CustomPainter {
  _ClusterPainter(this.c);
  final KbCluster c;
  @override
  void paint(Canvas canvas, Size size) {
    final o = size.center(Offset.zero), r = kbRadius(c.n);
    canvas.drawCircle(o, r + 4, Paint()..color = const Color(0x332F80ED));
    final by = <String, int>{};
    for (final k in c.members) {
      by[k.stream] = (by[k.stream] ?? 0) + 1;
    }
    var a = -math.pi / 2;
    for (final e in by.entries) {
      final sw = e.value / c.n * math.pi * 2;
      canvas.drawArc(Rect.fromCircle(center: o, radius: r), a, sw, true, Paint()..color = streamColor(e.key));
      a += sw;
    }
    canvas.drawCircle(o, r, Paint()..style = PaintingStyle.stroke..strokeWidth = 2..color = Colors.white);
    if (c.n > 1) canvas.drawCircle(o, r * 0.62, Paint()..color = Colors.white);
  }

  @override
  bool shouldRepaint(_ClusterPainter old) => old.c != c;
}
