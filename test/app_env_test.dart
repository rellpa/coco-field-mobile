import 'package:coco/app_env.dart';
import 'package:coco/app_shell.dart';
import 'package:coco/dop.dart';
import 'package:coco/main.dart' show CocoaFieldApp, DraftStore;
import 'package:coco/server.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

class _Store implements DraftStore {
  final v = <String, String>{};
  @override
  Future<String?> read(String o) async => v[o];
  @override
  Future<void> write(String o, String s) async => v[o] = s;
}

class _Srv implements ApiTransport {
  final calls = <String>[];
  @override
  Future<ApiResponse> send(String method, String path,
      {Map<String, String> query = const {}, Object? body, String? token, Map<String, String> headers = const {}}) async {
    calls.add('$method $path');
    return const ApiResponse(200, {'data': {}});
  }

  @override
  Future<ApiResponse> upload(String path,
          {required String filename, required String mime, required List<int> bytes, String? token}) async =>
      const ApiResponse(200, {'data': {'id': 1}});
}

void main() {
  group('data lokal dipisah per env', () {
    test('prod tanpa prefix, demo pakai prefix demo:', () async {
      final base = _Store();
      final prod = EnvScopedStore(base, CocoEnv.prod);
      final demo = EnvScopedStore(base, CocoEnv.demo);
      await prod.write('session', 'p');
      await demo.write('session', 'd');
      expect(base.v['session'], 'p', reason: 'produksi tetap tanpa prefix (instalasi lama aman)');
      expect(base.v['demo:session'], 'd');
      expect(await prod.read('session'), 'p');
      expect(await demo.read('session'), 'd');
    });

    test('semua kunci kerja ikut terpisah (outbox, draft, master, peta)', () async {
      final base = _Store();
      final demo = EnvScopedStore(base, CocoEnv.demo);
      for (final k in ['outbox:7', 'draft:7', 'slm:7', 'slk:7', 'maptiles', 'bootstrap:7']) {
        await demo.write(k, 'x');
      }
      expect(base.v.keys.where((k) => k.startsWith('demo:')).length, 6);
      expect(base.v.containsKey('outbox:7'), isFalse, reason: 'kunci prod tidak boleh ketularan');
    });
  });

  group('buka mode demo', () {
    test('kode akses: spasi & huruf besar tidak jadi masalah, kode lain ditolak', () {
      expect(demoCodeOk('  ${demoUnlockCode.toLowerCase()} '), isTrue);
      expect(demoCodeOk('salah'), isFalse);
      expect(demoCodeOk(''), isFalse);
    });

    test('demo mati sendiri setelah 3 hari', () {
      final t0 = DateTime.utc(2026, 11, 14, 8);
      expect(demoExpired(t0, t0.add(const Duration(days: 2, hours: 23))), isFalse);
      expect(demoExpired(t0, t0.add(const Duration(days: 3, minutes: 1))), isTrue);
    });

    test('kill switch version.json', () {
      expect(demoAllowedFrom({'demo_allowed': false}), isFalse);
      expect(demoAllowedFrom('{"demo_allowed": "false"}'), isFalse);
      expect(demoAllowedFrom({'demo_allowed': true}), isTrue);
      expect(demoAllowedFrom({'version': '1.2.11'}), isTrue, reason: 'field tidak ada = boleh');
      expect(demoAllowedFrom('bukan json'), isTrue, reason: 'file rusak = boleh (default produksi)');
      expect(demoAllowedFrom(null), isTrue);
    });

    test('env & waktu buka tersimpan, kembali ke prod menghapus waktunya', () async {
      final base = _Store();
      expect(await readEnv(base), CocoEnv.prod, reason: 'default selalu produksi');
      await writeEnv(base, CocoEnv.demo, now: DateTime.utc(2026, 11, 14, 8));
      expect(await readEnv(base), CocoEnv.demo);
      expect(await readEnvSince(base), DateTime.utc(2026, 11, 14, 8));
      await writeEnv(base, CocoEnv.prod);
      expect(await readEnv(base), CocoEnv.prod);
      expect(await readEnvSince(base), isNull);
    });

    test('payload membawa app.version/build/env', () {
      appEnvTag = CocoEnv.demo.id;
      final a = DopAction(id: '00000000-0000-4000-8000-000000000000', kind: 'DOP_DONE', taskId: 't1',
          taskCode: 'T1', text: 'selesai', at: '2026-11-14T01:00:00Z');
      final p = a.payload(const {}, userId: 7, username: 'uji');
      expect(p['app'], isA<Map>());
      expect((p['app'] as Map)['env'], 'demo');
      expect((p['app'] as Map)['version'], isNotEmpty);
      expect((p['app'] as Map)['build'], isA<int>());
      appEnvTag = CocoEnv.prod.id;
      expect((a.payload(const {}, userId: 7, username: 'uji')['app'] as Map)['env'], 'prod');
    });
  });

  group('layar', () {
    Future<void> pumpShell(WidgetTester t, {CocoEnv env = CocoEnv.demo, Future<void> Function()? onExit,
        Future<bool> Function(String)? onUnlock}) async {
      await t.pumpWidget(MaterialApp(home: AppShell(store: _Store(), transport: _Srv(), env: env,
          onExitDemo: onExit, onUnlockDemo: onUnlock)));
      await t.pumpAndSettle();
    }

    testWidgets('mode demo: strip peringatan tampil dan tombol Produksi jalan', (t) async {
      var exit = 0;
      await pumpShell(t, onExit: () async => exit++);
      expect(find.byKey(const Key('demoBar')), findsOneWidget);
      expect(find.byKey(const Key('demoBadge')), findsOneWidget, reason: 'badge besar di login');
      await t.tap(find.byKey(const Key('demoExit')));
      await t.pumpAndSettle();
      expect(find.byKey(const Key('demoExitConfirm')), findsOneWidget);
      await t.tap(find.byKey(const Key('demoExitGo')));
      await t.pumpAndSettle();
      expect(exit, 1);
    });

    testWidgets('produksi: tidak ada strip/badge demo', (t) async {
      await pumpShell(t, env: CocoEnv.prod);
      expect(find.byKey(const Key('demoBar')), findsNothing);
      expect(find.byKey(const Key('demoBadge')), findsNothing);
    });

    testWidgets('login demo minta konfirmasi dulu; batal = tidak login', (t) async {
      final srv = _Srv();
      await t.pumpWidget(MaterialApp(home: AppShell(store: _Store(), transport: srv, env: CocoEnv.demo,
          onExitDemo: () async {})));
      await t.pumpAndSettle();
      await t.enterText(find.byKey(const Key('loginAccount')), 'uji');
      await t.enterText(find.byKey(const Key('loginPassword')), 'rahasia');
      await t.tap(find.byKey(const Key('loginSubmit')));
      await t.pump(); // tombol jadi spinner, dialog konfirmasi muncul
      await t.pump(const Duration(milliseconds: 300));
      expect(find.byKey(const Key('demoLoginConfirm')), findsOneWidget);
      await t.tap(find.byKey(const Key('demoLoginCancel')));
      await t.pumpAndSettle();
      expect(srv.calls, isEmpty, reason: 'batal = tidak ada panggilan ke server demo');
    });

    testWidgets('pemilih server ada sebelum kolom login, demo butuh kode', (t) async {
      String? got;
      await pumpShell(t, env: CocoEnv.prod, onUnlock: (c) async { got = c; return demoCodeOk(c); });
      expect(find.byKey(const Key('serverChip')), findsOneWidget);
      expect(find.text('PRODUKSI'), findsOneWidget);
      // posisi: chip server di atas kolom akun
      final chipY = t.getTopLeft(find.byKey(const Key('serverChip'))).dy;
      final accY = t.getTopLeft(find.byKey(const Key('loginAccount'))).dy;
      expect(chipY, lessThan(accY), reason: 'server harus dipilih sebelum isi akun');

      await t.tap(find.byKey(const Key('serverChip')));
      await t.pumpAndSettle();
      expect(find.byKey(const Key('server_demo')), findsOneWidget);
      await t.tap(find.byKey(const Key('server_demo')));
      await t.pumpAndSettle();
      expect(find.byKey(const Key('demoCodeDialog')), findsOneWidget, reason: 'demo wajib kode');
      // Owner 2026-11-15: kode ditulis langsung di modal supaya tidak perlu tanya admin.
      expect(find.byKey(const Key('demoCodeHint')), findsOneWidget);
      expect(find.textContaining(demoUnlockCode), findsWidgets);
      await t.enterText(find.byKey(const Key('demoCode')), demoUnlockCode);
      await t.tap(find.byKey(const Key('demoCodeGo')));
      await t.pumpAndSettle();
      expect(got, demoUnlockCode);
    });

    testWidgets('kode salah: pesan error, server tidak pindah', (t) async {
      await pumpShell(t, env: CocoEnv.prod, onUnlock: (c) async => demoCodeOk(c));
      await t.tap(find.byKey(const Key('serverChip')));
      await t.pumpAndSettle();
      await t.tap(find.byKey(const Key('server_demo')));
      await t.pumpAndSettle();
      await t.enterText(find.byKey(const Key('demoCode')), 'ngawur');
      await t.tap(find.byKey(const Key('demoCodeGo')));
      await t.pumpAndSettle();
      expect(find.textContaining('Kode akses demo salah'), findsOneWidget);
      expect(find.text('PRODUKSI'), findsOneWidget, reason: 'tetap produksi');
    });

    testWidgets('batal isi kode: tidak ada panggilan unlock', (t) async {
      var called = 0;
      await pumpShell(t, env: CocoEnv.prod, onUnlock: (c) async { called++; return true; });
      await t.tap(find.byKey(const Key('serverChip')));
      await t.pumpAndSettle();
      await t.tap(find.byKey(const Key('server_demo')));
      await t.pumpAndSettle();
      await t.tap(find.byKey(const Key('demoCodeCancel')));
      await t.pumpAndSettle();
      expect(called, 0);
    });

    testWidgets('di mode demo: chip menampilkan DEMO dan bisa balik ke produksi', (t) async {
      var exit = 0;
      await pumpShell(t, env: CocoEnv.demo, onExit: () async => exit++, onUnlock: (c) async => true);
      expect(find.text('DEMO'), findsWidgets);
      await t.tap(find.byKey(const Key('serverChip')));
      await t.pumpAndSettle();
      await t.tap(find.byKey(const Key('server_prod')));
      await t.pumpAndSettle();
      await t.tap(find.byKey(const Key('demoExitGo')));
      await t.pumpAndSettle();
      expect(exit, 1);
    });

    testWidgets('akar app: env demo tersimpan -> strip tampil, keluar menyimpan produksi', (t) async {
      final base = _Store();
      await writeEnv(base, CocoEnv.demo, now: DateTime.utc(2026, 11, 14, 1));
      await t.pumpWidget(CocoaFieldApp(store: base, transport: _Srv(), now: () => DateTime.utc(2026, 11, 14, 9)));
      await t.pumpAndSettle();
      expect(find.byKey(const Key('demoBar')), findsOneWidget, reason: 'boot harus membaca env tersimpan');
      await t.tap(find.byKey(const Key('demoExit')));
      await t.pumpAndSettle();
      await t.tap(find.byKey(const Key('demoExitGo')));
      await t.pumpAndSettle();
      expect(base.v[envStoreKey], 'prod');
      expect(find.byKey(const Key('demoBar')), findsNothing);
    });

    testWidgets('akar app: kill switch demo_allowed=false memaksa produksi', (t) async {
      final base = _Store();
      await writeEnv(base, CocoEnv.demo, now: DateTime.utc(2026, 11, 14, 1));
      await t.pumpWidget(CocoaFieldApp(store: base, transport: _Srv(), now: () => DateTime.utc(2026, 11, 14, 2),
          demoAllowedCheck: () async => false));
      await t.pumpAndSettle();
      expect(find.byKey(const Key('demoBar')), findsNothing);
      expect(base.v[envStoreKey], 'prod');
    });

    testWidgets('akar app: kill switch dibiarkan (true) -> mode demo tetap', (t) async {
      final base = _Store();
      await writeEnv(base, CocoEnv.demo, now: DateTime.utc(2026, 11, 14, 1));
      await t.pumpWidget(CocoaFieldApp(store: base, transport: _Srv(), now: () => DateTime.utc(2026, 11, 14, 2),
          demoAllowedCheck: () async => true));
      await t.pumpAndSettle();
      expect(find.byKey(const Key('demoBar')), findsOneWidget);
      expect(base.v[envStoreKey], 'demo');
    });

    testWidgets('akar app: mode demo yang lewat 3 hari otomatis kembali produksi', (t) async {
      final base = _Store();
      await writeEnv(base, CocoEnv.demo, now: DateTime.utc(2026, 11, 10, 8));
      await t.pumpWidget(CocoaFieldApp(store: base, transport: _Srv(), now: () => DateTime.utc(2026, 11, 14, 9)));
      await t.pumpAndSettle();
      expect(find.byKey(const Key('demoBar')), findsNothing, reason: 'auto-exit 3 hari');
      expect(base.v[envStoreKey], 'prod');
    });

  });
}