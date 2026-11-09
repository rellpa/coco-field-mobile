import 'package:coco/tile_cache.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  test('tile XY sesuai skema slippy map', () {
    // Berau (2.15, 117.5) zoom 13 → x 6769, y 4047 (rumus OSM, dihitung terpisah di Python).
    expect(lngToTileX(117.5, 13), 6769);
    expect(latToTileY(2.15, 13), 4047);
    expect(lngToTileX(-180, 1), 0);
    expect(lngToTileX(180, 1), 1);
  });

  test('tilesForArea menghitung semua zoom dan URL Esri {z}/{y}/{x}', () {
    final t = tilesForArea(south: 2.149, west: 117.499, north: 2.151, east: 117.501, fromZoom: 16);
    expect(t.map((e) => e.z).toSet(), {16, 17, 18});
    expect(t.length, lessThan(20));
    final u = esriUrlFor((z: 17, x: 10, y: 20));
    expect(u, endsWith('/tile/17/20/10'));
  });

  test('area satu layar zoom 15 muat di batas simpan', () {
    // ±2,4 km × 4 km (layar HP di zoom 15)
    final t = tilesForArea(south: 2.13, west: 117.49, north: 2.17, east: 117.51, fromZoom: 15);
    expect(t.length, lessThanOrEqualTo(maxSavedTiles));
  });
}
