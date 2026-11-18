import 'package:coco/home_page.dart' show HomeSort, ItemKind;
import 'package:coco/pengajuan_filter.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

Widget _host(Widget child) => MaterialApp(home: Scaffold(body: child));

void main() {
  group('PengajuanFilterBar', () {
    testWidgets('menampilkan empat chip jenis + chip terpilih menyala', (t) async {
      ItemKind? picked;
      await t.pumpWidget(_host(PengajuanFilterBar(
        kind: null,
        sort: HomeSort.terbaru,
        counts: const {ItemKind.bundle: 2, ItemKind.gap: 1},
        onKind: (k) => picked = k,
        onSort: (_) {},
      )));

      for (final k in ['semua', 'akuisisi', 'gap', 'bundle']) {
        expect(find.byKey(Key('kind-$k')), findsOneWidget, reason: 'chip $k harus ada');
      }
      // "Semua" terpilih saat kind == null
      expect(find.text('Semua'), findsOneWidget);

      await t.tap(find.byKey(const Key('kind-bundle')));
      expect(picked, ItemKind.bundle);
    });

    testWidgets('chip jenis menampilkan jumlah, yang nol tidak mengotori', (t) async {
      await t.pumpWidget(_host(PengajuanFilterBar(
        kind: null,
        sort: HomeSort.terbaru,
        counts: const {ItemKind.bundle: 0, ItemKind.gap: 3},
        onKind: (_) {},
        onSort: (_) {},
      )));

      expect(find.text('3'), findsOneWidget, reason: 'jumlah GAP tampil');
      expect(find.text('0'), findsNothing, reason: 'jenis kosong tidak menampilkan angka 0');
    });

    testWidgets('menu urutan membuka empat pilihan dan mengembalikan yang dipilih', (t) async {
      HomeSort? got;
      await t.pumpWidget(_host(PengajuanFilterBar(
        kind: null,
        sort: HomeSort.terbaru,
        onKind: (_) {},
        onSort: (s) => got = s,
      )));

      expect(find.text('Terbaru'), findsOneWidget);
      await t.tap(find.byKey(const Key('sortMenu')));
      await t.pumpAndSettle();

      for (final s in HomeSort.values) {
        expect(find.byKey(Key('sort-${s.name}')), findsOneWidget, reason: 'pilihan ${s.name}');
      }
      await t.tap(find.byKey(const Key('sort-terlama')));
      await t.pumpAndSettle();
      expect(got, HomeSort.terlama);
    });

    testWidgets('showSort=false menyembunyikan menu urutan', (t) async {
      await t.pumpWidget(_host(PengajuanFilterBar(
        kind: ItemKind.bundle,
        sort: HomeSort.terbaru,
        showSort: false,
        onKind: (_) {},
        onSort: (_) {},
      )));
      expect(find.byKey(const Key('sortMenu')), findsNothing);
      expect(find.byKey(const Key('kind-bundle')), findsOneWidget);
    });
  });
}
