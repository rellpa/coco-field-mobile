// Android: unduh tile lalu simpan ke cache flutter_map (lihat tile_cache.dart).
import 'dart:io';
import 'dart:typed_data';

import 'package:flutter_map/flutter_map.dart';

void ensureReady() {}

Future<bool> saveTile(String url, MapCachingProvider cache) async {
  if (!cache.isSupported) return false;
  final client = HttpClient()..connectionTimeout = const Duration(seconds: 15);
  try {
    final req = await client.getUrl(Uri.parse(url));
    req.headers.set(HttpHeaders.userAgentHeader, 'flutter_map (id.co.beraucoal.cocoa_field_mobile)');
    final res = await req.close().timeout(const Duration(seconds: 30));
    if (res.statusCode != 200) return false;
    final b = BytesBuilder(copy: false);
    await for (final chunk in res) {
      b.add(chunk);
    }
    await cache.putTile(
      url: url,
      metadata: CachedMapTileMetadata(
          staleAt: DateTime.timestamp().add(const Duration(days: 365)), lastModified: null, etag: null),
      bytes: b.takeBytes(),
    );
    return true;
  } finally {
    client.close();
  }
}
