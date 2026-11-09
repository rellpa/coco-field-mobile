// Web/PWA: minta service worker mengunduh & menyimpan tile ke cache
// 'coco-tiles-saved' (penanda ?coco_save=1, lihat web_sw/sw.template.js).
import 'dart:js_interop';

import 'package:flutter_map/flutter_map.dart';
import 'package:web/web.dart' as web;

void ensureReady() {
  if (web.window.navigator.serviceWorker.controller == null) {
    throw StateError('Penyimpanan offline belum siap. Tutup lalu buka lagi COCO, kemudian coba lagi.');
  }
}

Future<bool> saveTile(String url, MapCachingProvider cache) async {
  final res = await web.window.fetch('$url?coco_save=1'.toJS).toDart;
  return res.ok;
}
