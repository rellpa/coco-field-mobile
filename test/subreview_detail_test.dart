// Doc 194 Fase B: alasan dari reviewer (mobile_submission.review_note) benar-benar tampil
// di detail pengajuan yang Ditolak. Ini menutup bagian yang sebelumnya belum teruji.
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

import 'package:coco/home_page.dart';

HomeItem _item(SubSt st) => HomeItem(
      gap: false,
      id: 'sub-uji-1',
      title: 'Kebun Uji',
      sub: 'Akuisisi kebun',
      st: st,
    );

void main() {
  testWidgets('detail Ditolak menampilkan alasan dari reviewer', (tester) async {
    await tester.pumpWidget(MaterialApp(
      home: SubmissionDetailPage(
        item: _item(SubSt.rej),
        account: 'uji',
        reviewNote: 'Lokasi di luar area kerja. Kirim ulang setelah dicek.',
      ),
    ));
    expect(find.textContaining('Lokasi di luar area kerja'), findsOneWidget);
  });

  testWidgets('detail Ditolak tanpa alasan memakai kalimat bawaan', (tester) async {
    await tester.pumpWidget(MaterialApp(
      home: SubmissionDetailPage(item: _item(SubSt.rej), account: 'uji'),
    ));
    expect(find.textContaining('Alasan penolakan bisa ditanyakan ke reviewer'), findsOneWidget);
  });

  testWidgets('detail Menunggu ditinjau tidak menampilkan alasan tolak', (tester) async {
    await tester.pumpWidget(MaterialApp(
      home: SubmissionDetailPage(
        item: _item(SubSt.review),
        account: 'uji',
        reviewNote: 'seharusnya tidak tampil',
      ),
    ));
    expect(find.textContaining('seharusnya tidak tampil'), findsNothing);
  });
}
