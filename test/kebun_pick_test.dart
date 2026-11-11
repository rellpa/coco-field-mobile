import 'package:coco/kebun_pick.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  testWidgets('pemilih kebun bersama: urut jarak, cari, kebun terblokir tidak bisa dipilih', (tester) async {
    String? got = 'x';
    await tester.pumpWidget(MaterialApp(home: Builder(builder: (c) => TextButton(child: const Text('buka'),
        onPressed: () async => got = await pickKebun(c, items: [
          KebunPickItem.fromLabel('a', 'KB-A · Budi · Suaran', stream: 'PRESERVATION'),
          KebunPickItem.fromLabel('b', 'KB-B · Sari · Tasuk', stream: 'DEVELOPMENT'),
          KebunPickItem.fromLabel('c', 'KB-C · Ani · Suaran', why: 'Di luar stream tim Anda'),
        ], distances: Future.value({'b': 40.0, 'a': 1500.0}))))));
    await tester.tap(find.text('buka'));
    await tester.pumpAndSettle();
    expect(find.text('3 kebun · urut dari yang terdekat'), findsOneWidget);
    expect(tester.getTopLeft(find.text('KB-B')).dy < tester.getTopLeft(find.text('KB-A')).dy, isTrue);
    expect(find.text('40 m'), findsOneWidget);
    expect(find.text('1.5 km'), findsOneWidget);
    expect(find.text('Ani · Suaran · Di luar stream tim Anda'), findsOneWidget);
    await tester.tap(find.byKey(const Key('kebunRow_c')));
    await tester.pumpAndSettle();
    expect(find.byKey(const Key('kebunListView')), findsOneWidget, reason: 'terblokir: sheet tetap');
    await tester.enterText(find.byKey(const Key('kebunQuery')), 'tasuk');
    await tester.pumpAndSettle();
    expect(find.text('1 kebun · urut dari yang terdekat'), findsOneWidget);
    await tester.tap(find.byKey(const Key('kebunRow_b')));
    await tester.pumpAndSettle();
    expect(got, 'b');
  });
}
