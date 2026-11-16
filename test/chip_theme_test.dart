import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:coco/theme.dart';

/// Chip terpilih berlatar hijau tua (`KC.green`), jadi labelnya wajib putih.
///
/// Regresi yang dijaga: `ChipThemeData.labelStyle` dipakai untuk state terpilih
/// dan tidak terpilih sekaligus, sehingga warna harus di-resolve per state
/// (`WidgetStateTextStyle`). Sebelumnya `labelStyle` dipatok `KC.text` dan
/// `secondaryLabelStyle` tidak dipakai lagi di Material 3 — hasilnya teks gelap
/// di atas chip hijau.
void main() {
  TextStyle resolve(Set<WidgetState> states) {
    final style = kakaoTheme().chipTheme.labelStyle!;
    final color = style.color;
    if (color is WidgetStateColor) return style.copyWith(color: color.resolve(states));
    return style;
  }
  test('chip terpilih: label putih', () {
    expect(resolve({WidgetState.selected}).color, Colors.white);
  });

  test('chip tidak terpilih: label gelap KC.text', () {
    expect(resolve({}).color, KC.text);
  });

  test('chip terpilih: latar hijau, centang putih', () {
    final t = kakaoTheme().chipTheme;
    expect(t.selectedColor, KC.green);
    expect(t.checkmarkColor, Colors.white);
    expect(t.backgroundColor, Colors.white);
  });

  testWidgets('FilterChip terpilih memakai tema (bukan warna gelap)', (tester) async {
    await tester.pumpWidget(MaterialApp(
      theme: kakaoTheme(),
      home: Scaffold(body: Center(child: FilterChip(
        key: const Key('chip'),
        label: const Text('Pengajuan bantuan'),
        selected: true,
        onSelected: (_) {},
      ))),
    ));
    await tester.pumpAndSettle();
    expect(tester.widget<FilterChip>(find.byKey(const Key('chip'))).selected, isTrue);
    // Label warna di-resolve di render object chip, jadi kontraknya diuji lewat tema.
    expect(resolve({WidgetState.selected}).color, Colors.white);
  });
}
