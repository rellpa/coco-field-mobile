import '../lib/main.dart' show DraftStore;
import 'dart:typed_data';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import '../lib/inspeksi_ai/field_ui.dart';
import '../lib/inspeksi_ai/field_review.dart';
import '../lib/inspeksi_ai/kakao_inspection.dart';
import '../lib/theme.dart';

class _Store implements DraftStore {
  final values = <String, String>{};
  @override
  Future<String?> read(String owner) async => values[owner];
  @override
  Future<void> write(String owner, String value) async {
    values[owner] = value;
  }
}

void main() {
  test('Resume hanya untuk foto, akun dan kunjungan yang sama', () async {
    final store = _Store();
    final saved = PendingInspection(store, 1, 'visit');
    final bytes = Uint8List.fromList([1, 2, 3]);
    const id = '12345678-1234-1234-1234-123456789abc';
    await saved.save(bytes, id);
    expect(await PendingInspection(store, 1, 'visit').find(bytes), id);
    expect(await PendingInspection(store, 2, 'visit').find(bytes), isNull);
    expect(await PendingInspection(store, 1, 'quick').find(bytes), isNull);
    expect(await saved.find(Uint8List(5)), isNull);
    await saved.clear('other');
    expect(await saved.find(bytes), id);
    await saved.clear(id);
    expect(await saved.find(bytes), isNull);
  });
  final item = <String, dynamic>{
    'nama': 'Objek uji',
    'kepercayaan': .78,
    'kotak': {'x': .1, 'y': .2, 'w': .3, 'h': .4},
  };
  test('Bedakan daftar kosong, respons rusak dan objek sah', () {
    expect(validDetections(null), isFalse);
    expect(validDetections(''), isFalse);
    expect(validDetections([]), isTrue);
    expect(validDetections([item]), isTrue);
    expect(validDetections([item, null]), isFalse);
    expect(
      validDetections([
        {...item, 'kepercayaan': 101},
      ]),
      isFalse,
    );
    expect(
      validDetections([
        {
          ...item,
          'kotak': {'x': .5, 'y': .1, 'w': .7, 'h': .1},
        },
      ]),
      isFalse,
    );
    expect(
      validDetections([
        {...item, 'kotak': null, 'seluruh_foto': true},
      ]),
      isTrue,
    );
  });
  test('Objek bertumpuk dapat dipilih bergantian', () {
    const size = Size(100, 200);
    expect(objectAt([item, item], size, const Offset(20, 50), null), 0);
    expect(objectAt([item, item], size, const Offset(20, 50), 0), 1);
    expect(objectAt([item], size, const Offset(89, 90), null), isNull);
  });
  test('Catatan lama dipertahankan, tidak digandakan atau dipotong', () {
    expect(appendInspectionNote('awal', 'baru'), 'awal\nbaru');
    expect(appendInspectionNote('awal\nbaru', 'baru'), 'awal\nbaru');
    expect(appendInspectionNote('a' * 999, 'baru'), isNull);
  });
  for (final width in [320, 390, 768]) {
    testWidgets('Akses kamera dan galeri $width', (t) async {
      t.view.devicePixelRatio = 1;
      t.view.physicalSize = Size(width.toDouble(), 800);
      addTearDown(t.view.reset);
      var action = '';
      await t.pumpWidget(
        MaterialApp(
          theme: kakaoTheme(),
          home: Scaffold(
            body: ListView(
              children: [
                FieldEntry(
                  camera: () => action = 'camera',
                  gallery: () => action = 'gallery',
                ),
              ],
            ),
          ),
        ),
      );
      await t.tap(find.text('Ambil foto'));
      expect(action, 'camera');
      await t.tap(find.text('Galeri'));
      expect(action, 'gallery');
      expect(t.takeException(), isNull);
    });
  }
  for (final width in [320.0, 760.0]) {
    testWidgets('Aksi bertumpuk hanya pada lebar sempit $width', (t) async {
      await t.pumpWidget(
        MaterialApp(
          home: Scaffold(
            body: SizedBox(
              width: width,
              child: const FieldActions(
                children: [
                  SizedBox(key: Key('a'), height: 48),
                  SizedBox(key: Key('b'), height: 48),
                ],
              ),
            ),
          ),
        ),
      );
      final a = t.getRect(find.byKey(const Key('a')));
      final b = t.getRect(find.byKey(const Key('b')));
      if (width == 320) {
        expect(b.top - a.bottom, 8);
        expect(b.width, a.width);
      } else {
        expect(b.left - a.right, 8);
        expect(a.top, b.top);
      }
      expect(t.takeException(), isNull);
    });
  }
  for (final choice in FieldDecision.values) {
    testWidgets('Konfirmasi eksplisit $choice', (t) async {
      FieldFinding? result;
      await t.pumpWidget(
        MaterialApp(
          home: Builder(
            builder: (c) => Scaffold(
              body: TextButton(
                onPressed: () async {
                  result = await Navigator.push<FieldFinding>(
                    c,
                    MaterialPageRoute(
                      builder: (_) => FieldReview(
                        indication: 'Indikasi uji',
                        plot: 'Kebun uji',
                        photo: Uint8List(0),
                        camera: true,
                        requestId: 'uji',
                        options: const [(id: 'a', label: 'Master uji')],
                      ),
                    ),
                  );
                },
                child: const Text('Buka'),
              ),
            ),
          ),
        ),
      );
      await t.tap(find.text('Buka'));
      await t.pumpAndSettle();
      await t.tap(find.byKey(ValueKey(choice)));
      await t.pumpAndSettle();
      if (choice != FieldDecision.check) {
        expect(
          t.widget<FilledButton>(find.byType(FilledButton)).onPressed,
          isNull,
        );
        await t.ensureVisible(find.text('Master uji'));
        await t.tap(find.text('Master uji'));
        await t.pumpAndSettle();
      }
      final go = find.byType(FilledButton);
      await t.ensureVisible(go);
      await t.tap(go);
      await t.pumpAndSettle();
      expect(result?.decision, choice);
      expect(result?.pestId, choice == FieldDecision.check ? null : 'a');
      expect(result?.photo, isNull);
    });
  }
}
