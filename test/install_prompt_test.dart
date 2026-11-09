import 'package:coco/app_shell.dart';
import 'package:coco/home_page.dart';
import 'package:coco/install_prompt.dart';
import 'package:coco/main.dart' show DraftStore;
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

class _MemStore implements DraftStore {
  final m = <String, String>{};
  @override
  Future<String?> read(String k) async => m[k];
  @override
  Future<void> write(String k, String v) async => m[k] = v;
}

Future<void> pump(WidgetTester t, InstallSupport inst) async {
  await t.pumpWidget(MaterialApp(home: HomePage(owner: 'x', store: _MemStore(), install: inst)));
  await t.pumpAndSettle();
}

void main() {
  testWidgets('APK/desktop/terpasang: tidak ada ajakan', (t) async {
    await pump(t, const InstallSupport(kind: InstallKind.none));
    expect(find.byKey(const Key('installCard')), findsNothing);
  });

  testWidgets('iPhone Safari: kartu → panduan Bagikan; tutup tersimpan', (t) async {
    var hidden = false;
    await pump(t, InstallSupport(kind: InstallKind.iosSafari, onDismiss: () => hidden = true));
    expect(find.byKey(const Key('installCard')), findsOneWidget);
    await t.tap(find.byKey(const Key('installGo')));
    await t.pumpAndSettle();
    expect(find.byKey(const Key('installGuide')), findsOneWidget);
    expect(find.textContaining('Tambahkan ke Layar Utama'), findsOneWidget);
    await t.tap(find.text('Mengerti'));
    await t.pumpAndSettle();
    await t.tap(find.byKey(const Key('installHide')));
    await t.pumpAndSettle();
    expect(hidden, isTrue);
    expect(find.byKey(const Key('installCard')), findsNothing);
  });

  testWidgets('sudah ditutup: kartu tidak muncul, tetap ada di tab Akun', (t) async {
    await pump(t, const InstallSupport(kind: InstallKind.iosOther, dismissed: true));
    expect(find.byKey(const Key('installCard')), findsNothing);
    await t.tap(find.byKey(const Key('navAkun')));
    await t.pumpAndSettle();
    await t.scrollUntilVisible(find.byKey(const Key('installAkun')), 200);
    await t.tap(find.byKey(const Key('installAkun')));
    await t.pumpAndSettle();
    expect(find.textContaining('buka di Safari'), findsOneWidget);
  });

  testWidgets('Android Chrome: tombol memanggil dialog instal bawaan', (t) async {
    var called = 0;
    await pump(t, InstallSupport(kind: InstallKind.android, prompt: () async { called++; return true; }));
    await t.tap(find.byKey(const Key('installGo')));
    await t.pumpAndSettle();
    expect(called, 1);
    expect(find.byKey(const Key('installGuide')), findsNothing);
    expect(find.byKey(const Key('installCard')), findsNothing);
  });

  testWidgets('login: tombol pasang hanya di browser HP', (t) async {
    await t.pumpWidget(MaterialApp(home: LoginPage(onLogin: (_, _) async {},
        install: const InstallSupport(kind: InstallKind.none))));
    expect(find.byKey(const Key('installLogin')), findsNothing);
    await t.pumpWidget(MaterialApp(home: LoginPage(key: const Key('l2'), onLogin: (_, _) async {},
        install: const InstallSupport(kind: InstallKind.iosSafari))));
    await t.tap(find.byKey(const Key('installLogin')));
    await t.pumpAndSettle();
    expect(find.byKey(const Key('installGuide')), findsOneWidget);
  });
}
