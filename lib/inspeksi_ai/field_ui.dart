import 'package:flutter/material.dart';
import 'package:material_symbols_icons/symbols.dart';
import '../theme.dart';

abstract final class FieldUI {
  static const inset = EdgeInsets.all(16);
  static const panel = BorderRadius.all(Radius.circular(16));
  static const inner = BorderRadius.all(Radius.circular(8));
  static const warning = Color(0xFF884708);
  static const figure = TextStyle(
    fontFamily: 'Inter',
    fontSize: 14,
    fontWeight: FontWeight.w600,
    fontFeatures: [FontFeature.tabularFigures()],
    color: forest,
  );
  static const forest = Color(0xFF103D2E);
  static const ink = Color(0xFF17251E);
  static const muted = Color(0xFF52645A);
  static const line = Color(0xFFDCE5DE);
  static const paper = Color(0xFFF6F8F6);
  static const sage = Color(0xFFEAF4ED);
  static const gold = Color(0xFFFFD579);
  static const body = TextStyle(
    fontFamily: 'Inter',
    fontSize: 16,
    height: 1.45,
    color: ink,
  );
  static const caption = TextStyle(
    fontFamily: 'Inter',
    fontSize: 14,
    height: 1.4,
    color: muted,
  );
  static const heading = TextStyle(
    fontFamily: 'Inter',
    fontSize: 18,
    height: 1.3,
    fontWeight: FontWeight.w600,
    color: forest,
  );
  static const shape = RoundedRectangleBorder(
    borderRadius: BorderRadius.all(Radius.circular(12)),
  );
  static ThemeData theme(BuildContext context) {
    final base = Theme.of(context);
    final type = base.textTheme.apply(
      fontFamily: 'Inter',
      bodyColor: ink,
      displayColor: forest,
    );
    const style = ButtonStyle(
      minimumSize: WidgetStatePropertyAll(Size(48, 48)),
      shape: WidgetStatePropertyAll(shape),
      padding: WidgetStatePropertyAll(
        EdgeInsets.symmetric(horizontal: 16, vertical: 12),
      ),
      textStyle: WidgetStatePropertyAll(
        TextStyle(
          fontFamily: 'Inter',
          fontSize: 16,
          fontWeight: FontWeight.w600,
        ),
      ),
    );
    return base.copyWith(
      chipTheme: base.chipTheme.copyWith(
        shape: const RoundedRectangleBorder(borderRadius: inner),
        showCheckmark: true,
        side: const BorderSide(color: Color(0xFF80988B)),
        padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 8),
      ),
      textTheme: type.copyWith(
        bodyMedium: body,
        titleMedium: heading,
        bodySmall: caption,
      ),
      filledButtonTheme: const FilledButtonThemeData(style: style),
      outlinedButtonTheme: OutlinedButtonThemeData(
        style: style.copyWith(
          side: const WidgetStatePropertyAll(
            BorderSide(color: Color(0xff79998A)),
          ),
        ),
      ),
      scaffoldBackgroundColor: paper,
      colorScheme: base.colorScheme.copyWith(
        primary: KC.green,
        onPrimary: Colors.white,
      ),
    );
  }
}

class FieldEntry extends StatelessWidget {
  const FieldEntry({super.key, required this.camera, required this.gallery});
  final VoidCallback camera, gallery;
  @override
  Widget build(BuildContext context) => Theme(
    data: FieldUI.theme(context),
    child: Container(
      margin: const EdgeInsets.fromLTRB(16, 12, 16, 12),
      padding: FieldUI.inset,
      decoration: const BoxDecoration(
        color: FieldUI.forest,
        borderRadius: FieldUI.panel,
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      'Analisis Kakao',
                      style: FieldUI.heading.copyWith(color: Colors.white),
                    ),
                    const SizedBox(height: 4),
                    Text(
                      'Periksa indikasi hama dan penyakit pada buah.',
                      style: FieldUI.caption.copyWith(
                        color: const Color(0xFFE4EFE7),
                      ),
                    ),
                  ],
                ),
              ),
              const SizedBox(width: 12),
              ClipRRect(
                borderRadius: BorderRadius.circular(8),
                child: Image.asset(
                  'assets/kakao/contoh-buah.jpg',
                  width: 80,
                  height: 96,
                  fit: BoxFit.cover,
                  semanticLabel: 'Contoh buah kakao',
                ),
              ),
            ],
          ),
          const SizedBox(height: 16),
          FieldActions(
            children: [
              FilledButton.icon(
                onPressed: camera,
                style: FilledButton.styleFrom(
                  backgroundColor: Colors.white,
                  foregroundColor: FieldUI.forest,
                ),
                icon: const Icon(Symbols.photo_camera_rounded, size: 20),
                label: const Text('Ambil foto'),
              ),
              OutlinedButton.icon(
                onPressed: gallery,
                style: OutlinedButton.styleFrom(
                  foregroundColor: Colors.white,
                  side: const BorderSide(color: Color(0xff9EBFB1)),
                ),
                icon: const Icon(Symbols.photo_library_rounded, size: 20),
                label: const Text('Galeri'),
              ),
            ],
          ),
        ],
      ),
    ),
  );
}

/// Switch to full-width actions before large text starts wrapping.
class FieldActions extends StatelessWidget {
  const FieldActions({super.key, required this.children});
  final List<Widget> children;
  @override
  Widget build(BuildContext context) => LayoutBuilder(
    builder: (context, box) {
      final scale = MediaQuery.textScalerOf(context).scale(16) / 16;
      final stacked = box.maxWidth < 368 * scale.clamp(1.0, 2.0);
      if (stacked) {
        return Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            for (final (i, child) in children.indexed) ...[
              if (i != 0) const SizedBox(height: 8),
              child,
            ],
          ],
        );
      }
      return Row(
        children: [
          for (final (i, child) in children.indexed) ...[
            if (i != 0) const SizedBox(width: 8),
            Expanded(child: child),
          ],
        ],
      );
    },
  );
}
