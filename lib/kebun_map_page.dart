// Peta kebun (owner 2026-11-09): satelit + boundary semua kebun aktif dan
// cluster seperti peta kebun di NocoBase (B1a): zoom jauh → lingkaran berangka
// (warna = komposisi stream), zoom dekat → polygon berwarna stream. Bisa offline
// (data dari sinkron terakhir + peta tersimpan).
import 'dart:math' as math;

import 'package:flutter/material.dart';
import 'package:flutter/services.dart' show Clipboard, ClipboardData;
import 'package:flutter_map/flutter_map.dart';
import 'package:latlong2/latlong.dart';
import 'package:url_launcher/url_launcher.dart' show LaunchMode, launchUrl;

import 'acquisition_rules.dart' show ringAreaM2;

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
      this.kampungNames = const {}, this.embedded = false,
      this.location = const GeolocatorSource(timeLimit: Duration(seconds: 20)), this.showTiles = true,
      this.openUrl = _launch, this.onWork, this.onNewHere, this.canGap = true});
  /// Farm-centric (owner 2026-11-11): isi form dari kebun yang dipilih di peta.
  /// [action] = `monev` | `gap` | `dop`. null = bagian "Kerjakan" disembunyikan.
  final Future<void> Function(KebunGeo k, String action)? onWork;
  /// "Ajukan kebun baru di lokasi ini" (draft akuisisi baru).
  final Future<void> Function()? onNewHere;
  final bool canGap;
  final DraftStore store;
  final int userId;
  final String kampungId;
  /// id kampung → nama (dari data unduhan).
  final Map<String, String> kampungNames;
  /// Dipakai sebagai tab menu bawah (tanpa tombol kembali).
  final bool embedded;
  final LocationSource location;
  final bool showTiles;
  /// Buka link (Google Maps). Tes menggantinya.
  final Future<bool> Function(Uri) openUrl;
  @override
  State<KebunMapPage> createState() => _KebunMapPageState();
}

Future<bool> _launch(Uri u) => launchUrl(u, mode: LaunchMode.externalApplication);

/// Link Google Maps sama dengan web (B1a): `https://www.google.com/maps?q=lat,lng` (6 desimal).
String mapsLink(double lat, double lng) => 'https://www.google.com/maps?q=${lat.toStringAsFixed(6)},${lng.toStringAsFixed(6)}';
String mapsRouteLink(double lat, double lng) =>
    'https://www.google.com/maps/dir/?api=1&destination=${lat.toStringAsFixed(6)},${lng.toStringAsFixed(6)}';

/// Arah mata angin dari a ke b.
String compassDir(double lat1, double lng1, double lat2, double lng2) {
  const d2r = math.pi / 180;
  final y = math.sin((lng2 - lng1) * d2r) * math.cos(lat2 * d2r);
  final x = math.cos(lat1 * d2r) * math.sin(lat2 * d2r) - math.sin(lat1 * d2r) * math.cos(lat2 * d2r) * math.cos((lng2 - lng1) * d2r);
  final b = (math.atan2(y, x) / d2r + 360) % 360;
  const n = ['utara', 'timur laut', 'timur', 'tenggara', 'selatan', 'barat daya', 'barat', 'barat laut'];
  return n[((b + 22.5) ~/ 45) % 8];
}

String fmtDist(double m) => m >= 1000 ? '${(m / 1000).toStringAsFixed(m >= 10000 ? 0 : 1)} km' : '${m.round()} m';

String streamLabel(String s) => s == 'UNKNOWN' || s.isEmpty || !streamColorHex.containsKey(s) ? 'Lainnya' : s[0] + s.substring(1).toLowerCase();

class _KebunMapPageState extends State<KebunMapPage> {
  final _map = MapController();
  List<KebunGeo> _kebun = const [];
  String _at = '';
  bool _loading = true, _locating = false, _mine = false;
  GpsFix? _me;
  String _msg = '';
  KebunGeo? _sel;
  final Set<String> _streams = {'DEVELOPMENT', 'PRESERVATION', 'REHABILITATION', 'UNKNOWN'};

  @override
  void initState() {
    super.initState();
    _load();
  }

  Future<void> _load() async {
    final (k, at) = await readKebunGeo(widget.store, widget.userId);
    if (!mounted) return;
    setState(() {
      _kebun = k; _at = at; _loading = false;
      _mine = widget.kampungId.isNotEmpty && k.any((x) => x.kampungId == widget.kampungId);
    });
    // Lokasi diam-diam untuk jarak/arah (peta tidak dipindah).
    if (k.isNotEmpty) _locate(move: false, auto: true);
  }

  /// Jarak dari peta ke kebun terdekat untuk pusat otomatis (di kantor/kota: tetap tampil semua).
  static const autoCenterM = 20000.0;

  String _sk(KebunGeo k) => streamColorHex.containsKey(k.stream) ? k.stream : 'UNKNOWN';

  List<KebunGeo> get _shown => [
    for (final k in _kebun)
      if (_streams.contains(_sk(k)) && (!_mine || k.kampungId == widget.kampungId)) k,
  ];

  CameraFit? _initialFit() {
    final own = [for (final k in _kebun) if (widget.kampungId.isNotEmpty && k.kampungId == widget.kampungId) k];
    final pts = <LatLng>[
      for (final k in own.isNotEmpty ? own : _kebun)
        if (k.bounds != null) ...[LatLng(k.bounds!.$1, k.bounds!.$2), LatLng(k.bounds!.$3, k.bounds!.$4)],
    ];
    return pts.length >= 2 ? CameraFit.coordinates(coordinates: pts, padding: const EdgeInsets.all(40), maxZoom: 17) : null;
  }

  Future<void> _locate({bool move = true, bool auto = false}) async {
    if (_locating) return;
    setState(() { _locating = true; if (move) _msg = 'Mencari lokasi…'; });
    try {
      final f = await widget.location.current();
      if (!mounted) return;
      setState(() { _me = f; _msg = 'Akurasi ±${f.accuracyM.round()} m${f.mocked ? ' · lokasi palsu terdeteksi' : ''}'; });
      var go = move;
      if (auto) {
        final near = _kebun.map((k) => distanceToKebun(f.lat, f.lng, k)).whereType<double>().fold<double?>(null,
            (a, b) => a == null || b < a ? b : a);
        go = near != null && near <= autoCenterM;
      }
      if (go) {
        // Peta mungkin belum ter-render (GPS cepat saat buka): pindah setelah frame.
        void mv() => _map.move(LatLng(f.lat, f.lng), auto ? 16 : math.max(_map.camera.zoom, 17));
        auto ? WidgetsBinding.instance.addPostFrameCallback((_) { if (mounted) mv(); }) : mv();
      }
    } on LocationUnavailable catch (e) {
      if (mounted && move) setState(() => _msg = e.message);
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

  double? _dist(KebunGeo k) => _me == null ? null : distanceToKebun(_me!.lat, _me!.lng, k);

  double? _ha(KebunGeo k) => k.hasPolygon ? k.rings.fold<double>(0, (a, r) => a + ringAreaM2(r)) / 10000 : null;

  void _focus(KebunGeo k) {
    final b = k.bounds;
    if (b == null) return;
    if (k.hasPolygon) {
      _map.fitCamera(CameraFit.coordinates(coordinates: [LatLng(b.$1, b.$2), LatLng(b.$3, b.$4)],
          padding: const EdgeInsets.all(70), maxZoom: 18));
    } else {
      _map.move(LatLng(b.$1, b.$2), 17);
    }
  }

  void _say(String m) => ScaffoldMessenger.maybeOf(context)?.showSnackBar(SnackBar(content: Text(m), duration: const Duration(seconds: 2)));

  Future<void> _open(String url) async {
    var ok = false;
    try {
      ok = await widget.openUrl(Uri.parse(url));
    } catch (_) {
      ok = false;
    }
    if (!ok && mounted) _say('Tidak bisa membuka Google Maps. Link disalin, tempel di browser.');
    if (!ok) await Clipboard.setData(ClipboardData(text: url));
  }

  void _info(KebunGeo k) {
    setState(() => _sel = k);
    final c = k.center;
    final d = _dist(k);
    final ha = _ha(k);
    final kp = widget.kampungNames[k.kampungId] ?? '';
    final link = c == null ? '' : mapsLink(c.$1, c.$2);
    Widget row(String l, String v, {Key? key}) => Padding(
      padding: const EdgeInsets.only(bottom: 6),
      child: Row(crossAxisAlignment: CrossAxisAlignment.start, children: [
        SizedBox(width: 92, child: Text(l, style: const TextStyle(fontSize: 13, color: KC.text2))),
        Expanded(child: Text(v.isEmpty ? '—' : v, key: key, style: const TextStyle(fontSize: 13.5, color: KC.text, fontWeight: FontWeight.w600))),
      ]),
    );
    showModalBottomSheet<void>(context: context, isScrollControlled: true, builder: (c2) => SafeArea(child: Padding(
      padding: const EdgeInsets.fromLTRB(20, 16, 20, 16),
      child: Column(key: const Key('kebunInfo'), mainAxisSize: MainAxisSize.min, crossAxisAlignment: CrossAxisAlignment.stretch, children: [
        Row(children: [
          Container(width: 12, height: 12, decoration: BoxDecoration(color: streamColor(k.stream), shape: BoxShape.circle)),
          const SizedBox(width: 8),
          Expanded(child: Text(k.code, style: const TextStyle(fontSize: 18, fontWeight: FontWeight.w800, color: KC.text))),
          Text(streamLabel(k.stream), style: TextStyle(fontSize: 12.5, fontWeight: FontWeight.w700, color: streamColor(k.stream))),
        ]),
        if (k.petani.isNotEmpty) Padding(padding: const EdgeInsets.only(top: 2),
            child: Text(k.petani, style: const TextStyle(fontSize: 15, color: KC.text))),
        if (d != null)
          Container(
            key: const Key('kebunDist'),
            margin: const EdgeInsets.only(top: 10), padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 8),
            decoration: BoxDecoration(color: d <= geoBaseTolM ? KC.greenSoft : const Color(0xFFEAF1F8), borderRadius: BorderRadius.circular(10)),
            child: Text(d == 0 ? 'Anda di dalam kebun ini'
                : '±${fmtDist(d)} dari Anda, arah ${compassDir(_me!.lat, _me!.lng, c!.$1, c.$2)}',
                style: TextStyle(fontSize: 13.5, fontWeight: FontWeight.w700, color: d <= geoBaseTolM ? KC.green : KC.blue)),
          ),
        const SizedBox(height: 12),
        row('Kampung', kp),
        row('Luas', ha == null ? 'Belum ada batas (titik saja)' : '${ha.toStringAsFixed(2)} ha'),
        if (c != null) row('Koordinat', '${c.$1.toStringAsFixed(6)}, ${c.$2.toStringAsFixed(6)}', key: const Key('kebunCoord')),
        if (c != null) ...[
          const SizedBox(height: 6),
          Row(children: [
            Expanded(child: OutlinedButton.icon(key: const Key('copyMapsLink'), icon: const Icon(Icons.copy, size: 18),
                label: const Text('Salin link'), onPressed: () async {
                  await Clipboard.setData(ClipboardData(text: link));
                  _say('Link Google Maps disalin');
                })),
            const SizedBox(width: 8),
            Expanded(child: OutlinedButton.icon(key: const Key('openMaps'), icon: const Icon(Icons.open_in_new, size: 18),
                label: const Text('Google Maps'), onPressed: () => _open(link))),
          ]),
          const SizedBox(height: 6),
          Row(children: [
            Expanded(child: FilledButton.icon(key: const Key('routeMaps'), icon: const Icon(Icons.directions, size: 18),
                label: const Text('Rute ke sini'), onPressed: () => _open(mapsRouteLink(c.$1, c.$2)))),
            const SizedBox(width: 8),
            Expanded(child: OutlinedButton.icon(key: const Key('zoomKebun'), icon: const Icon(Icons.center_focus_strong, size: 18),
                label: const Text('Lihat di peta'), onPressed: () { Navigator.pop(c2); _focus(k); })),
          ]),
        ],
        if (widget.onWork != null) ..._workSection(k, d, c2),
      ]),
    ))).whenComplete(() { if (mounted) setState(() => _sel = null); });
  }

  /// "Kerjakan di kebun ini": form diisi dengan kebun sudah terpilih (sama dengan alur menu biasa).
  List<Widget> _workSection(KebunGeo k, double? d, BuildContext sheet) {
    void go(String a) {
      Navigator.pop(sheet);
      widget.onWork!(k, a);
    }
    final far = d == null ? 'Lokasi Anda belum terbaca. Tetap bisa isi; lokasi dicatat saat simpan.'
        : d > geoBaseTolM ? 'Anda ±${fmtDist(d)} dari kebun ini. Tetap bisa isi; lokasi dicatat untuk validasi.' : '';
    Widget btn(String key, IconData ic, String l, String a, {bool on = true}) => Expanded(child: OutlinedButton(
      key: Key(key), onPressed: on ? () => go(a) : null,
      style: OutlinedButton.styleFrom(padding: const EdgeInsets.symmetric(vertical: 10, horizontal: 4)),
      child: Column(mainAxisSize: MainAxisSize.min, children: [
        Icon(ic, size: 20), const SizedBox(height: 2),
        Text(l, textAlign: TextAlign.center, style: const TextStyle(fontSize: 12.5)),
      ]),
    ));
    return [
      const SizedBox(height: 14),
      const Divider(height: 1),
      const SizedBox(height: 10),
      const Text('Kerjakan di kebun ini', style: TextStyle(fontSize: 14, fontWeight: FontWeight.w800, color: KC.text)),
      if (far.isNotEmpty) Padding(padding: const EdgeInsets.only(top: 4),
          child: Text(far, key: const Key('kebunFar'), style: const TextStyle(fontSize: 12.5, color: KC.warn))),
      const SizedBox(height: 8),
      Row(children: [
        btn('workMonev', Icons.agriculture_outlined, 'Kunjungan\nkebun', 'monev'),
        const SizedBox(width: 8),
        btn('workGap', Icons.assignment_outlined, 'GAP', 'gap', on: widget.canGap),
        const SizedBox(width: 8),
        btn('workDop', Icons.event_note_outlined, 'Tugas\nkebun ini', 'dop'),
      ]),
    ];
  }

  /// Daftar / cari kebun: urut jarak (bila lokasi ada) atau kode.
  void _list() {
    var q = '';
    showModalBottomSheet<void>(context: context, isScrollControlled: true, builder: (c) => StatefulBuilder(builder: (c, set) {
      final ql = q.trim().toLowerCase();
      final rows = [
        for (final k in _shown)
          if (ql.isEmpty || k.code.toLowerCase().contains(ql) || k.petani.toLowerCase().contains(ql)
              || (widget.kampungNames[k.kampungId] ?? '').toLowerCase().contains(ql)) k,
      ];
      final dist = {for (final k in rows) k.id: _dist(k)};
      rows.sort((a, b) {
        final da = dist[a.id], db = dist[b.id];
        if (da != null && db != null) return da.compareTo(db);
        return a.code.compareTo(b.code);
      });
      return SafeArea(child: SizedBox(height: MediaQuery.of(c).size.height * .8, child: Column(children: [
        Padding(padding: const EdgeInsets.fromLTRB(16, 14, 16, 8), child: TextField(
          key: const Key('kebunQuery'), autofocus: false,
          decoration: const InputDecoration(prefixIcon: Icon(Icons.search), hintText: 'Cari kode kebun, petani, kampung', isDense: true),
          onChanged: (v) => set(() => q = v),
        )),
        Padding(padding: const EdgeInsets.fromLTRB(16, 0, 16, 6), child: Text(
            '${rows.length} kebun${_me == null ? '' : ' · urut dari yang terdekat'}${_mine ? ' · kampung saya' : ''}',
            style: const TextStyle(fontSize: 12, color: KC.text2))),
        Expanded(child: ListView.separated(
          key: const Key('kebunListView'),
          itemCount: rows.length, separatorBuilder: (_, _) => const Divider(height: 1),
          itemBuilder: (_, i) {
            final k = rows[i], d = dist[k.id];
            return ListTile(
              key: Key('kebunRow_${k.id}'), dense: true,
              leading: CircleAvatar(radius: 7, backgroundColor: streamColor(k.stream)),
              title: Text(k.code, style: const TextStyle(fontWeight: FontWeight.w700)),
              subtitle: Text([k.petani, widget.kampungNames[k.kampungId] ?? ''].where((s) => s.isNotEmpty).join(' · ')),
              trailing: d == null ? null : Text(d == 0 ? 'di sini' : fmtDist(d), style: const TextStyle(fontSize: 12.5, fontWeight: FontWeight.w700, color: KC.blue)),
              onTap: () { Navigator.pop(c); _focus(k); _info(k); },
            );
          },
        )),
      ])));
    }));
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

  Widget _fab(String key, String tip, Widget icon, VoidCallback onTap) => Padding(
    padding: const EdgeInsets.only(bottom: 8),
    child: FloatingActionButton.small(key: Key(key), heroTag: key, tooltip: tip, onPressed: onTap,
        backgroundColor: Colors.white, foregroundColor: KC.green, child: icon),
  );

  @override
  Widget build(BuildContext context) {
    final count = <String, int>{};
    for (final k in _kebun) {
      if (_mine && k.kampungId != widget.kampungId) continue;
      count[_sk(k)] = (count[_sk(k)] ?? 0) + 1;
    }
    final hasMine = widget.kampungId.isNotEmpty && _kebun.any((x) => x.kampungId == widget.kampungId);
    return Scaffold(
      appBar: AppBar(
        automaticallyImplyLeading: !widget.embedded,
        title: const Text('Peta kebun'),
        actions: [
          if (_kebun.isNotEmpty)
            IconButton(key: const Key('kebunSearch'), tooltip: 'Cari / daftar kebun', icon: const Icon(Icons.search), onPressed: _list),
        ],
      ),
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
                    KebunLayer(rows: _shown, onCluster: _zoomTo, onKebun: _info),
                    if (_sel != null && _sel!.hasPolygon)
                      PolylineLayer(polylines: [
                        for (final r in _sel!.rings)
                          Polyline(points: [for (final p in [...r, r.first]) LatLng(p[1], p[0])], color: Colors.white, strokeWidth: 4),
                      ]),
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
                Positioned(right: 10, top: 10, child: Column(children: [
                  _fab('locateMe', 'Lokasi saya', _locating
                      ? const SizedBox(width: 18, height: 18, child: CircularProgressIndicator(strokeWidth: 2))
                      : const Icon(Icons.my_location), _locate),
                  _fab('kebunList', 'Kebun terdekat / cari', const Icon(Icons.format_list_bulleted), _list),
                  if (widget.onNewHere != null)
                    _fab('newKebunHere', 'Ajukan kebun baru di lokasi ini', const Icon(Icons.add_location_alt_outlined),
                        () => widget.onNewHere!()),
                  _fab('fitAll', 'Tampilkan semua kebun', const Icon(Icons.zoom_out_map), () {
                    final f = _initialFit();
                    if (f != null) _map.fitCamera(f);
                  }),
                ])),
              ])),
              Material(color: Colors.white, child: Padding(
                padding: const EdgeInsets.fromLTRB(12, 8, 12, 10),
                child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, mainAxisSize: MainAxisSize.min, children: [
                  SingleChildScrollView(scrollDirection: Axis.horizontal, child: Row(children: [
                    if (hasMine) Padding(padding: const EdgeInsets.only(right: 6), child: FilterChip(
                      key: const Key('scopeMine'), label: Text(_mine ? 'Kampung saya' : 'Semua kampung'),
                      avatar: Icon(_mine ? Icons.home_work_outlined : Icons.public, size: 16),
                      selected: _mine, showCheckmark: false, visualDensity: VisualDensity.compact,
                      backgroundColor: Colors.white, selectedColor: const Color(0xFFEAF1F8),
                      labelStyle: TextStyle(fontSize: 13, fontWeight: FontWeight.w600, color: _mine ? KC.blue : KC.text2),
                      side: BorderSide(color: _mine ? KC.blue : KC.border2),
                      onSelected: (v) => setState(() => _mine = v),
                    )),
                    for (final s in ['DEVELOPMENT', 'PRESERVATION', 'REHABILITATION', 'UNKNOWN'])
                      if ((count[s] ?? 0) > 0)
                        Padding(padding: const EdgeInsets.only(right: 6), child: FilterChip(
                          key: Key('stream_$s'),
                          avatar: CircleAvatar(backgroundColor: streamColor(s), radius: 6),
                          label: Text('${streamLabel(s)} · ${count[s]}'),
                          selected: _streams.contains(s), showCheckmark: false, visualDensity: VisualDensity.compact,
                          // Warna stream (bukan hijau header): aktif = tint stream + garis stream, mati = putih abu.
                          backgroundColor: Colors.white, selectedColor: streamColor(s).withAlpha(36),
                          labelStyle: TextStyle(fontSize: 13, fontWeight: FontWeight.w600,
                              color: _streams.contains(s) ? KC.text : KC.muted),
                          side: BorderSide(color: _streams.contains(s) ? streamColor(s) : KC.border2, width: 1.2),
                          onSelected: (v) => setState(() => v ? _streams.add(s) : _streams.remove(s)),
                        )),
                  ])),
                  Text([if (_msg.isNotEmpty) _msg, if (_at.isNotEmpty) 'Data kebun per ${_at.length >= 16 ? _at.substring(0, 16).replaceFirst('T', ' ') : _at}'].join(' · '),
                      key: const Key('kebunMapStatus'), style: const TextStyle(fontSize: 12, color: KC.text2)),
                ]),
              )),
            ]),
    );
  }
}

/// Layer kebun yang ikut berubah saat peta digeser/di-zoom (juga dipakai di peta form).
class KebunLayer extends StatelessWidget {
  const KebunLayer({super.key, required this.rows, required this.onCluster, required this.onKebun});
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
