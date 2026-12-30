import 'dart:typed_data';
import 'package:flutter/material.dart';
import 'field_ui.dart';

typedef PestChoice = ({String id, String label});

enum FieldDecision { accept, correct, check }

String? appendInspectionNote(String current, String summary) {
  final line = summary.replaceAll(RegExp(r'[\r\n]+'), ' ').trim();
  if (current.split('\n').contains(line)) return current;
  final updated = current.isEmpty ? line : '$current\n$line';
  return updated.length <= 1000 ? updated : null;
}

class FieldFinding {
  const FieldFinding(
    this.decision,
    this.pestId,
    this.indication, {
    this.photo,
    this.requestId,
    this.camera = false,
  });
  final Uint8List? photo;
  final String? requestId;
  final bool camera;
  final FieldDecision decision;
  final String? pestId;
  final String indication;
}

// Never translate a confidence score into a severity or infer a master ID.
class FieldReview extends StatefulWidget {
  const FieldReview({
    super.key,
    required this.indication,
    required this.options,
    required this.plot,
    required this.photo,
    required this.requestId,
    required this.camera,
  });
  final Uint8List photo;
  final String requestId;
  final bool camera;
  final String indication, plot;
  final List<PestChoice> options;
  @override
  State<FieldReview> createState() => _FieldReviewState();
}

class _FieldReviewState extends State<FieldReview> {
  FieldDecision? decision;
  String? selected;
  bool attach = false;
  @override
  Widget build(BuildContext context) {
    final check = decision == FieldDecision.check;
    return Theme(
      data: FieldUI.theme(context),
      child: Scaffold(
        appBar: AppBar(
          title: const Text(
            'Konfirmasi petugas',
            style: TextStyle(
              fontFamily: 'Inter',
              fontSize: 18,
              fontWeight: FontWeight.w600,
            ),
          ),
        ),
        bottomNavigationBar: SafeArea(
          minimum: const EdgeInsets.all(16),
          child: Center(
            heightFactor: 1,
            child: ConstrainedBox(
              constraints: const BoxConstraints(maxWidth: 560),
              child: SizedBox(
                width: double.infinity,
                child: FilledButton(
                  onPressed: decision == null || (!check && selected == null)
                      ? null
                      : () {
                          Navigator.pop(
                            context,
                            FieldFinding(
                              decision!,
                              check ? null : selected,
                              widget.indication,
                              photo: attach ? widget.photo : null,
                              requestId: widget.requestId,
                              camera: widget.camera,
                            ),
                          );
                        },
                  child: Text(check ? 'Tambahkan catatan' : 'Gunakan hasil'),
                ),
              ),
            ),
          ),
        ),
        body: SafeArea(
          child: Center(
            child: ConstrainedBox(
              constraints: const BoxConstraints(maxWidth: 592),
              child: ListView(
                padding: const EdgeInsets.all(16),
                children: [
                  Text(widget.plot, style: FieldUI.caption),
                  const SizedBox(height: 16),
                  ClipRRect(
                    borderRadius: FieldUI.panel,
                    child: ColoredBox(
                      color: FieldUI.forest,
                      child: Padding(
                        padding: const EdgeInsets.all(8),
                        child: Row(
                          children: [
                            ClipRRect(
                              borderRadius: FieldUI.inner,
                              child: Image.memory(
                                widget.photo,
                                width: 80,
                                height: 104,
                                fit: BoxFit.contain,
                                semanticLabel: 'Foto yang dianalisis',
                                errorBuilder: (_, error, stack) =>
                                    const SizedBox.shrink(),
                              ),
                            ),
                            const SizedBox(width: 12),
                            Expanded(
                              child: Padding(
                                padding: const EdgeInsets.fromLTRB(0, 8, 8, 8),
                                child: Column(
                                  crossAxisAlignment: CrossAxisAlignment.start,
                                  children: [
                                    Text(
                                      'Indikasi utama',
                                      style: FieldUI.caption.copyWith(
                                        color: Colors.white,
                                      ),
                                    ),
                                    const SizedBox(height: 4),
                                    Text(
                                      widget.indication,
                                      style: FieldUI.heading.copyWith(
                                        color: Colors.white,
                                      ),
                                    ),
                                  ],
                                ),
                              ),
                            ),
                          ],
                        ),
                      ),
                    ),
                  ),
                  const SizedBox(height: 24),
                  const Text(
                    'Bagaimana hasil pengamatanmu?',
                    style: FieldUI.heading,
                  ),
                  const SizedBox(height: 8),
                  for (final pair in const [
                    (FieldDecision.accept, 'Sesuai'),
                    (FieldDecision.correct, 'Koreksi hasil'),
                    (FieldDecision.check, 'Perlu Ground Check'),
                  ])
                    _choice(
                      key: ValueKey(pair.$1),
                      label: pair.$2,
                      active: decision == pair.$1,
                      onTap: () => setState(() {
                        if (decision != pair.$1) selected = null;
                        decision = pair.$1;
                      }),
                    ),
                  if (check)
                    const Padding(
                      padding: EdgeInsets.only(left: 32, top: 4),
                      child: Text(
                        'Catatan ini tidak membuat tugas baru. Lengkapi aktivitas atau pengamatan sebelum mengirim Monev.',
                        style: FieldUI.caption,
                      ),
                    ),
                  if (decision != null && !check) ...[
                    const SizedBox(height: 24),
                    const Text(
                      'Hasil pengamatan di kebun',
                      style: FieldUI.heading,
                    ),
                    const SizedBox(height: 4),
                    Text(
                      widget.options.isEmpty
                          ? 'Master belum tersedia. Kembali ke Monev untuk memperbarui data.'
                          : 'Pilih satu. Isi tingkat serangan di Monev.',
                      style: FieldUI.caption,
                    ),
                    const SizedBox(height: 8),
                    for (final item in widget.options)
                      _choice(
                        key: ValueKey('pest-${item.id}'),
                        label: item.label,
                        active: selected == item.id,
                        onTap: () => setState(() => selected = item.id),
                      ),
                  ],
                  const SizedBox(height: 16),
                  const Divider(height: 1, color: FieldUI.line),
                  CheckboxListTile(
                    value: attach,
                    contentPadding: EdgeInsets.zero,
                    controlAffinity: ListTileControlAffinity.leading,
                    title: const Text(
                      'Lampirkan foto ke Monev',
                      style: FieldUI.body,
                    ),
                    subtitle: const Text(
                      'Foto tanpa penanda ikut saat Monev dikirim.',
                      style: FieldUI.caption,
                    ),
                    onChanged: (v) => setState(() => attach = v == true),
                  ),
                  const SizedBox(height: 24),
                ],
              ),
            ),
          ),
        ),
      ),
    );
  }
}

Widget _choice({
  required Key key,
  required String label,
  required bool active,
  required VoidCallback onTap,
}) {
  return Semantics(
    key: key,
    checked: active,
    inMutuallyExclusiveGroup: true,
    child: Material(
      color: active ? FieldUI.sage : Colors.transparent,
      borderRadius: FieldUI.inner,
      child: InkWell(
        borderRadius: FieldUI.inner,
        onTap: onTap,
        child: ConstrainedBox(
          constraints: const BoxConstraints(minHeight: 48),
          child: Padding(
            padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 12),
            child: Row(
              children: [
                Icon(
                  active
                      ? Icons.radio_button_checked
                      : Icons.radio_button_unchecked,
                  size: 20,
                  color: active ? FieldUI.forest : FieldUI.muted,
                ),
                const SizedBox(width: 12),
                Expanded(
                  child: Text(
                    label,
                    style: FieldUI.body.copyWith(
                      fontWeight: active ? FontWeight.w600 : FontWeight.w400,
                    ),
                  ),
                ),
              ],
            ),
          ),
        ),
      ),
    ),
  );
}
