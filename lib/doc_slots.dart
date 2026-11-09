import 'dart:typed_data';

import 'package:flutter/material.dart';

import 'evidence.dart';

/// Satu slot dokumen (maks 1 file per kategori): kosong → tombol Foto/File;
/// terisi → nama file + lepas.
class DocSlot extends StatelessWidget {
  const DocSlot({super.key, required this.category, required this.file, required this.busy,
      required this.onPick, required this.onRemove, this.onPreview});
  final VoidCallback? onPreview;
  final DocCategory category;
  final EvidenceFile? file;
  final bool busy;
  final void Function(bool camera) onPick;
  final VoidCallback onRemove;

  static String sizeLabel(int b) => b >= 1024 * 1024
      ? '${(b / 1024 / 1024).toStringAsFixed(1)} MB'
      : '${(b / 1024).ceil()} KB';

  @override
  Widget build(BuildContext context) {
    final f = file;
    return ListTile(
      key: Key('doc-${category.code}'),
      contentPadding: EdgeInsets.zero,
      dense: true,
      onTap: f == null ? null : onPreview,
      leading: Icon(f == null ? Icons.upload_file_outlined
          : f.isImage ? Icons.image_outlined : Icons.picture_as_pdf_outlined),
      title: Text(category.label),
      subtitle: Text(f == null ? 'Belum ada · opsional' : '${f.name} · ${sizeLabel(f.sizeBytes)}',
          overflow: TextOverflow.ellipsis),
      trailing: f != null
          ? IconButton(key: Key('docRemove-${category.code}'), tooltip: 'Lepas ${category.label}',
              icon: const Icon(Icons.close), onPressed: busy ? null : onRemove)
          : Row(mainAxisSize: MainAxisSize.min, children: [
              IconButton(key: Key('docCamera-${category.code}'), tooltip: 'Foto ${category.label}',
                  icon: const Icon(Icons.photo_camera_outlined), onPressed: busy ? null : () => onPick(true)),
              IconButton(key: Key('docFile-${category.code}'), tooltip: 'File ${category.label}',
                  icon: const Icon(Icons.attach_file), onPressed: busy ? null : () => onPick(false)),
            ]),
    );
  }
}

/// Pratinjau lampiran dari folder privat app. Gambar ditampilkan; PDF/HEIC
/// yang tidak bisa didekode cukup info file (tanpa viewer/plugin tambahan).
Future<void> showEvidencePreview(BuildContext context, EvidenceFile f, Future<Uint8List?> bytes) =>
    showDialog<void>(context: context, builder: (c) => AlertDialog(
      key: const Key('previewDialog'),
      title: Text(f.category == catDokumentasi ? f.name : categoryLabel(f.category),
          overflow: TextOverflow.ellipsis),
      contentPadding: const EdgeInsets.fromLTRB(16, 12, 16, 0),
      content: FutureBuilder<Uint8List?>(
        future: bytes,
        builder: (c, snap) {
          final info = Text('${f.name} · ${DocSlot.sizeLabel(f.sizeBytes)} · '
              '${f.source == 'camera' ? 'kamera' : 'file'}', style: const TextStyle(fontSize: 12));
          if (snap.connectionState != ConnectionState.done) {
            return const SizedBox(height: 120, child: Center(child: CircularProgressIndicator()));
          }
          final b = snap.data;
          final Widget body = b == null
              ? const Text('File tidak ditemukan di perangkat', key: Key('previewMissing'))
              : f.mime == 'application/pdf'
                  ? const Text('PDF · pratinjau belum tersedia di prototipe', key: Key('previewPdf'))
                  : ConstrainedBox(
                      constraints: const BoxConstraints(maxHeight: 420),
                      child: InteractiveViewer(child: Image.memory(b, key: const Key('previewImage'),
                          fit: BoxFit.contain,
                          errorBuilder: (_, _, _) => const Text('Gambar tidak bisa ditampilkan',
                              key: Key('previewError')))),
                    );
          return Column(mainAxisSize: MainAxisSize.min, crossAxisAlignment: CrossAxisAlignment.start,
              children: [body, const SizedBox(height: 8), info]);
        },
      ),
      actions: [TextButton(onPressed: () => Navigator.pop(c), child: const Text('Tutup'))],
    ));
