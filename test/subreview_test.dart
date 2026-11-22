import 'dart:convert';
import 'dart:io';

import 'package:coco/subreview.dart';
import 'package:flutter_test/flutter_test.dart';

/// Tabel di app harus sama persis dengan `seed/kind_review.json` (sumber tunggal,
/// doc 191/194). Tes ini yang menjaga agar tabel tidak terpisah jalan.
///
/// Path relatif dari root paket (`.../v2_design/mobile/cocoa_field_mobile`) →
/// `v2_design/seed/kind_review.json`.
Map<String, dynamic> _seed() {
  final f = File('../../seed/kind_review.json');
  if (!f.existsSync()) {
    throw StateError('seed/kind_review.json tidak ada dari root paket (cwd ${Directory.current.path})');
  }
  return jsonDecode(f.readAsStringSync()) as Map<String, dynamic>;
}

void main() {
  late final seed = _seed();
  final semuaKind = {...perluReviewKinds, ...langsungKinds};

  test('perlu_review di JSON == perluReviewKinds di Dart', () {
    expect(perluReviewKinds, (seed['perlu_review'] as List).cast<String>().toSet());
  });

  test('langsung di JSON == langsungKinds di Dart', () {
    expect(langsungKinds, (seed['langsung'] as List).cast<String>().toSet());
  });

  test('hint di JSON == kindHints di Dart (kalimat persis)', () {
    final j = (seed['hint'] as Map).cast<String, dynamic>();
    expect(kindHints.keys.toSet(), j.keys.cast<String>().toSet());
    for (final k in j.keys) {
      expect(kindHints[k], j[k], reason: 'hint $k');
    }
  });

  test('perluReview benar untuk 8 kind (antara sisi review & langsung terpisah)', () {
    expect(semuaKind, hasLength(8));
    expect(perluReviewKinds.intersection(langsungKinds), isEmpty);
    for (final k in perluReviewKinds) {
      expect(perluReview(k), isTrue, reason: k);
    }
    for (final k in langsungKinds) {
      expect(perluReview(k), isFalse, reason: k);
    }
    // Huruf kecil dikenali juga.
    expect(perluReview('acquisition'), isTrue);
    expect(perluReview('monev'), isFalse);
  });

  test('kirimHint: kind dikenal punya kalimat, kind asing kosong', () {
    for (final k in semuaKind) {
      expect(kirimHint(k), isNotEmpty, reason: k);
    }
    expect(kirimHint('TIDAK_ADA'), '');
  });

  test('kata status mengikuti tabel: perlu ditinjau vs menunggu diproses', () {
    expect(statusMenungguLabel('ACQUISITION'), 'Menunggu ditinjau');
    expect(statusMenungguLabel('MONEV'), 'Menunggu diproses');
    expect(perluReviewKinds.every((k) => statusMenungguLabel(k) == 'Menunggu ditinjau'), isTrue);
    expect(langsungKinds.every((k) => statusMenungguLabel(k) == 'Menunggu diproses'), isTrue);
  });

  test('penanda DOP: aktivitas AKUISISI perlu ditinjau, lainnya langsung', () {
    expect(perluReview(dopActivityKind('AKUISISI')), isTrue);
    expect(perluReview(dopActivityKind('MONEV')), isFalse);
    expect(perluReview(dopActivityKind('SL')), isFalse);
    expect(perluReview(dopActivityKind('LAINNYA')), isFalse);
    expect(perluReview(dopActivityKind('')), isFalse);
  });
}
