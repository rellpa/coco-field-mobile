import 'dart:io';

import 'package:coco/app_update.dart';
import 'package:coco/server.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

class _T implements ApiTransport {
  _T(this.res, {this.fail = false});
  final ApiResponse res;
  final bool fail;
  final paths = <String>[];
  @override
  Future<ApiResponse> send(String method, String path,
      {Map<String, String> query = const {}, Object? body, String? token, Map<String, String> headers = const {}}) async {
    paths.add('$method $path');
    if (fail) throw const ApiOffline('offline');
    return res;
  }

  @override
  Future<ApiResponse> upload(String path, {required String filename, required String mime, required List<int> bytes, String? token}) =>
      throw UnimplementedError();
}

const base = 'https://github.com/x/coco-release/releases/latest/download';

void main() {
  test('appVersion/appBuild sama dengan pubspec.yaml', () {
    final v = RegExp(r'^version:\s*(\S+)\+(\d+)', multiLine: true).firstMatch(File('pubspec.yaml').readAsStringSync())!;
    expect('$appVersion+$appBuild', '${v.group(1)}+${v.group(2)}');
  });

  test('cek update: lebih baru -> info; sama/lebih lama/rusak/offline -> null', () async {
    final t = _T(const ApiResponse(200, {'version': '1.2.8', 'build': 11, 'min_build': 10, 'apk_url': '$base/coco.apk', 'notes': 'Perbaikan'}));
    final u = await checkUpdate(t, current: 10, base: base);
    expect(t.paths, ['GET version.json']);
    expect(u!.version, '1.2.8');
    expect(u.requiredFor(10), isFalse);
    expect(u.requiredFor(9), isTrue);
    expect(await checkUpdate(t, current: 11), isNull);
    expect(await checkUpdate(t, current: 12), isNull);
    // GitHub mengirim version.json sebagai octet-stream -> transport bisa memberi String
    expect(await checkUpdate(_T(const ApiResponse(200, '{"build":"11"}')), current: 10, base: base), isNotNull);
    expect((await checkUpdate(_T(const ApiResponse(200, '{"build":11}')), current: 10, base: base))!.apkUrl, '$base/coco.apk');
    expect(await checkUpdate(_T(const ApiResponse(200, '<html>')), current: 10), isNull);
    expect(await checkUpdate(_T(const ApiResponse(404, null)), current: 10), isNull);
    expect(await checkUpdate(_T(const ApiResponse(200, {'build': 11, 'apk_url': 'http://x/coco.apk'})), current: 10), isNull);
    expect(await checkUpdate(_T(const ApiResponse(200, null), fail: true), current: 10), isNull);
  });

  Future<List<Uri>> dialog(WidgetTester tester, UpdateInfo u, int current) async {
    final opened = <Uri>[];
    await tester.pumpWidget(MaterialApp(home: Builder(builder: (c) => TextButton(
        onPressed: () => showUpdateDialog(c, u, current: current, open: (x) async { opened.add(x); return true; }),
        child: const Text('buka')))));
    await tester.tap(find.text('buka'));
    await tester.pumpAndSettle();
    return opened;
  }

  testWidgets('dialog update biasa: bisa Nanti, Update buka link APK', (tester) async {
    const u = UpdateInfo(version: '1.2.8', build: 11, minBuild: 10, apkUrl: '$base/coco.apk', notes: 'Perbaikan peta');
    final opened = await dialog(tester, u, 10);
    expect(find.text('Update tersedia'), findsOneWidget);
    expect(find.text('Perbaikan peta'), findsOneWidget);
    await tester.tap(find.byKey(const Key('updateGo')));
    expect(opened, [Uri.parse('$base/coco.apk')]);
    await tester.tap(find.text('Nanti'));
    await tester.pumpAndSettle();
    expect(find.byKey(const Key('updateDialog')), findsNothing);
  });

  testWidgets('dialog update wajib: tanpa Nanti, tidak bisa ditutup', (tester) async {
    const u = UpdateInfo(version: '1.3.0', build: 20, minBuild: 15, apkUrl: '$base/coco.apk');
    await dialog(tester, u, 10);
    expect(find.text('Update wajib'), findsOneWidget);
    expect(find.text('Nanti'), findsNothing);
    await tester.tapAt(const Offset(5, 5));
    await tester.pumpAndSettle();
    expect(find.byKey(const Key('updateDialog')), findsOneWidget);
  });
}
