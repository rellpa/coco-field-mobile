import 'package:flutter/material.dart';

import 'server.dart';

/// Token warna v2 (brief Stella / doc 92). Font memakai bawaan platform:
/// Roboto di Android, SF di iOS (tanpa aset font tambahan).
class KC {
  static const green = Color(0xFF0F7B3E);
  static const greenDark = Color(0xFF0B5A2D);
  static const greenSoft = Color(0xFFEAF6EE);
  static const text = Color(0xFF13171C);
  static const text2 = Color(0xFF505D6E);
  static const bg = Color(0xFFF4F6F9);
  static const border = Color(0xFFDCE1E8);
  static const warn = Color(0xFFB28600);
  static const warnSoft = Color(0xFFFFF6DB);
  static const error = Color(0xFFC4302B);
  static const errorSoft = Color(0xFFFDECEB);
  static const blueSoft = Color(0xFFE8EFF8);
  static const blue = Color(0xFF3B5B85);
  /// Teks sekunder pudar / placeholder / garis (mockup s1).
  static const muted = Color(0xFF8490A1);
  static const faint = Color(0xFFA4AEBD);
  static const line = Color(0xFFD5DBE5);
  static const border2 = Color(0xFFE8ECF1);
}

ThemeData kakaoTheme() {
  final scheme = ColorScheme.fromSeed(seedColor: KC.green).copyWith(
    primary: KC.green, onPrimary: Colors.white, primaryContainer: KC.greenSoft, onPrimaryContainer: KC.greenDark,
    secondaryContainer: KC.greenSoft, onSecondaryContainer: KC.greenDark,
    error: KC.error, surface: Colors.white, onSurface: KC.text, onSurfaceVariant: KC.text2,
    outline: KC.border, outlineVariant: KC.border,
  );
  final radius = BorderRadius.circular(12);
  OutlineInputBorder ob(Color c, [double w = 1]) =>
      OutlineInputBorder(borderRadius: radius, borderSide: BorderSide(color: c, width: w));
  const btnSize = WidgetStatePropertyAll(Size(64, 48));
  final btnShape = WidgetStatePropertyAll(RoundedRectangleBorder(borderRadius: radius));
  return ThemeData(
    useMaterial3: true,
    fontFamily: 'Roboto', // dibundel di assets/fonts (offline web)
    colorScheme: scheme,
    scaffoldBackgroundColor: KC.bg,
    appBarTheme: const AppBarTheme(
      backgroundColor: KC.green, foregroundColor: Colors.white, elevation: 0, scrolledUnderElevation: 0,
      titleTextStyle: TextStyle(fontSize: 18, fontWeight: FontWeight.w700, color: Colors.white),
    ),
    cardTheme: CardThemeData(
      color: Colors.white, elevation: 0, margin: const EdgeInsets.symmetric(vertical: 6),
      shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(14), side: const BorderSide(color: KC.border)),
    ),
    inputDecorationTheme: InputDecorationTheme(
      filled: true, fillColor: Colors.white, isDense: false,
      contentPadding: const EdgeInsets.symmetric(horizontal: 14, vertical: 14),
      border: ob(KC.border), enabledBorder: ob(KC.border), focusedBorder: ob(KC.green, 2),
      errorBorder: ob(KC.error), focusedErrorBorder: ob(KC.error, 2),
      labelStyle: const TextStyle(color: KC.text2), helperStyle: const TextStyle(color: KC.text2),
      hintStyle: const TextStyle(color: Color(0xFF98A2B3)),
    ),
    filledButtonTheme: FilledButtonThemeData(style: ButtonStyle(minimumSize: btnSize, shape: btnShape,
        textStyle: const WidgetStatePropertyAll(TextStyle(fontSize: 15, fontWeight: FontWeight.w600)))),
    outlinedButtonTheme: OutlinedButtonThemeData(style: ButtonStyle(minimumSize: btnSize, shape: btnShape,
        side: const WidgetStatePropertyAll(BorderSide(color: KC.border)))),
    textButtonTheme: TextButtonThemeData(style: ButtonStyle(shape: btnShape)),
    chipTheme: ChipThemeData(
      shape: const StadiumBorder(side: BorderSide(color: KC.border)), backgroundColor: Colors.white,
      selectedColor: KC.green, checkmarkColor: Colors.white,
      // Chip terpilih berlatar hijau tua (`KC.green`), jadi labelnya wajib putih.
      // `ChipThemeData.labelStyle` dipakai untuk dua state sekaligus; Chip membaca
      // `labelStyle.color` lalu me-resolve-nya sebagai WidgetStateProperty, jadi
      // warnanya harus WidgetStateColor (bukan TextStyle biasa).
      labelStyle: TextStyle(
        color: WidgetStateColor.resolveWith((states) =>
            states.contains(WidgetState.selected) ? Colors.white : KC.text),
        fontWeight: FontWeight.w500,
      ),
    ),
    segmentedButtonTheme: SegmentedButtonThemeData(style: ButtonStyle(shape: btnShape,
        side: const WidgetStatePropertyAll(BorderSide(color: KC.border)))),
    dividerTheme: const DividerThemeData(color: KC.border, space: 1),
    snackBarTheme: const SnackBarThemeData(behavior: SnackBarBehavior.floating),
  );
}

/// Pita status jaringan di bawah app bar. Tidak memblokir layar.
/// [online] null = belum tahu (belum ada kontak ke server), tidak ditampilkan.
class NetBanner extends StatelessWidget {
  const NetBanner({super.key, required this.online, this.busy = '', this.detail = ''});
  final bool? online;
  /// Teks proses berjalan, mis. "Menyiapkan data…" / "Mengirim…".
  final String busy;
  /// Tambahan saat offline, mis. "2 pengajuan menunggu sinyal".
  final String detail;

  @override
  Widget build(BuildContext context) {
    if (busy.isNotEmpty) {
      return _bar(KC.greenSoft, KC.greenDark, 'Online', busy, key: const Key('netBusy'), progress: true);
    }
    if (online == false) {
      return _bar(KC.warnSoft, KC.warn, 'Offline', detail.isEmpty ? 'Draft tetap bisa diisi' : detail,
          key: const Key('netOffline'));
    }
    return const SizedBox.shrink();
  }

  Widget _bar(Color bg, Color fg, String head, String text, {Key? key, bool progress = false}) => Container(
    key: key, width: double.infinity, color: bg,
    padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 7),
    child: Row(children: [
      if (progress)
        SizedBox(width: 10, height: 10, child: CircularProgressIndicator(strokeWidth: 2, color: fg))
      else
        Container(width: 8, height: 8, decoration: BoxDecoration(color: fg, shape: BoxShape.circle)),
      const SizedBox(width: 8),
      Text(head, style: TextStyle(color: fg, fontWeight: FontWeight.w700, fontSize: 13)),
      const SizedBox(width: 6),
      Expanded(child: Text(text, overflow: TextOverflow.ellipsis,
          style: const TextStyle(color: KC.text, fontWeight: FontWeight.w600, fontSize: 13))),
    ]),
  );
}

/// Pita jaringan yang ikut status [NocoApi.online]. Tanpa api (mode contoh) kosong.
class ApiNetBanner extends StatelessWidget {
  const ApiNetBanner({super.key, required this.api, this.busy = '', this.detail = ''});
  final NocoApi? api;
  final String busy;
  final String detail;
  @override
  Widget build(BuildContext context) => api == null
      ? NetBanner(online: null, busy: busy, detail: detail)
      : ValueListenableBuilder<bool?>(valueListenable: api!.online,
          builder: (_, on, _) => NetBanner(online: on, busy: busy, detail: detail));
}

/// Body dengan pita jaringan menempel di atas.
Widget withNetBanner(NocoApi? api, Widget body, {String busy = ''}) =>
    Column(children: [ApiNetBanner(api: api, busy: busy), Expanded(child: body)]);
