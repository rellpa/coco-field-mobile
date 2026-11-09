import 'dart:async';

import 'dart:ui' show Size;

import 'package:flutter_test/flutter_test.dart';

/// Layar tes tinggi (800×2400 logical) supaya seluruh form akuisisi ter-render
/// di ListView lazy; tes scroll khusus tetap memakai scrollTo/skipOffstage.
Future<void> testExecutable(FutureOr<void> Function() testMain) async {
  final binding = TestWidgetsFlutterBinding.ensureInitialized();
  binding.platformDispatcher.implicitView!
    ..physicalSize = const Size(800, 2400)
    ..devicePixelRatio = 1.0;
  await testMain();
}
