import 'dart:convert';
import 'dart:io';

import 'package:coco/gap.dart';
import 'package:flutter_test/flutter_test.dart';

/// Paritas aturan scope GAP app vs `GAP_FORMULA_LIB` web/server.
/// Vektor dibuat `seed/gap_scope_parity.test.js` (keputusan owner 2026-11-20:
/// default tetap otomatis per stream, tapi boleh ditimpa dengan penjagaan).
void main() {
  final v = jsonDecode(File('test/gap_scope_vectors.json').readAsStringSync()) as Map<String, dynamic>;
  final kasus = (v['kasus'] as List).cast<Map<String, dynamic>>();

  GapKebunContext ctx(Map<String, dynamic> m) => GapKebunContext(
        id: 'k', label: 'Kebun uji',
        stream: m['stream'] as String,
        devFinal: m['devFinal'] as bool,
        contDone: m['contDone'] as bool,
      );

  test('vektor ada dan lengkap', () {
    expect(kasus.length, greaterThanOrEqualTo(11));
    for (final m in kasus) {
      for (final k in ['stream', 'devFinal', 'contDone', 'auto', 'allowed', 'label', 'alasan']) {
        expect(m.containsKey(k), isTrue, reason: 'vektor kehilangan kunci $k: $m');
      }
    }
  });

  test('aturan scope GAP sama dengan JS (auto, boleh dipilih, alasan, label)', () {
    for (final m in kasus) {
      final nama = '${m['stream']} devFinal=${m['devFinal']} contDone=${m['contDone']}';
      final o = gapScopeOptions(ctx(m));
      expect(o.auto, m['auto'], reason: 'auto: $nama');
      expect(o.allowed, (m['allowed'] as List).cast<String>(), reason: 'allowed: $nama');
      expect(o.allowed.first, o.auto, reason: 'default harus di depan: $nama');
      expect(o.allows('FULL'), isTrue, reason: 'FULL selalu boleh: $nama');
      final alasan = m['alasan'] as Map<String, dynamic>;
      for (final sc in ['DEV', 'PRES_CONT']) {
        expect(o.blockReason(sc), '${alasan[sc]}', reason: 'alasan $sc: $nama');
      }
      (m['label'] as Map).forEach((k, teks) {
        expect(GapScopeOptions.labelOf('$k'), teks, reason: 'label $k: $nama');
      });
    }
  });

  test('gapScopeFor tidak berubah (perilaku lama) dan = auto', () {
    for (final m in kasus) {
      final c = ctx(m);
      expect(gapScopeFor(c), gapScopeAuto(c), reason: 'gapScopeFor harus = auto untuk ${m['stream']}');
      expect(gapScopeFor(c), m['auto']);
    }
  });

  test('penjagaan: Development boleh DEV+FULL, Preservation/Rehab FULL saja, UNKNOWN boleh DEV', () {
    final dev = GapKebunContext(id: 'a', label: 'A', stream: 'DEVELOPMENT');
    expect(gapScopeOptions(dev).allowed, ['DEV', 'FULL']);
    expect(gapScopeOptions(dev).blockReason('FULL'), '');

    final pres = GapKebunContext(id: 'b', label: 'B', stream: 'PRESERVATION');
    expect(gapScopeOptions(pres).allowed, ['FULL']);
    expect(gapScopeOptions(pres).allows('DEV'), isFalse);
    expect(gapScopeOptions(pres).blockReason('DEV'), isNotEmpty);
    expect(gapScopeOptions(pres).blockReason('PRES_CONT'), contains('FINAL'));

    // continuation hanya setelah DEV FINAL dan belum ada continuation
    final presDev = GapKebunContext(id: 'c', label: 'C', stream: 'PRESERVATION', devFinal: true);
    expect(gapScopeOptions(presDev).auto, 'PRES_CONT');
    expect(gapScopeOptions(presDev).allowed, ['PRES_CONT', 'FULL']);
    final presDone = GapKebunContext(id: 'd', label: 'D', stream: 'PRESERVATION', devFinal: true, contDone: true);
    expect(gapScopeOptions(presDone).allowed, ['FULL']);
    expect(gapScopeOptions(presDone).blockReason('PRES_CONT'), contains('sudah ada'));

    final rehab = GapKebunContext(id: 'e', label: 'E', stream: 'REHABILITATION');
    expect(gapScopeOptions(rehab).allowed, ['FULL']);

    final tdk = GapKebunContext(id: 'f', label: 'F', stream: 'UNKNOWN');
    expect(gapScopeOptions(tdk).allowed, ['FULL', 'DEV']);
    expect(gapScopeOptions(tdk).blockReason('PRES_CONT'), isNotEmpty);
  });
}
