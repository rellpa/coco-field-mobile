// Entry dev: buka form akuisisi dengan data contoh tanpa login, untuk cek
// visual di emulator/web. Bukan bagian build rilis.
//   flutter build apk --debug -t tool/preview_form_main.dart
import 'package:flutter/material.dart';
import 'package:coco/main.dart';
import 'package:coco/theme.dart';

class _Mem implements DraftStore {
  final v = <String, String>{};
  @override Future<String?> read(String o) async => v[o];
  @override Future<void> write(String o, String s) async { v[o] = s; }
}

void main() => runApp(MaterialApp(
      debugShowCheckedModeBanner: false,
      theme: kakaoTheme(),
      home: AcquisitionDraftPage(owner: 'preview', store: _Mem()),
    ));
