// Tampilan isian GAP bersama: dipakai form GAP mandiri (gap_page) dan bagian GAP
// di Kunjungan kebun (monev_page) supaya keduanya sama persis (owner 2026-11-11).
import 'package:flutter/material.dart';

import 'form_kit.dart' show FormCard, Hint;
import 'gap.dart';
import 'theme.dart';

String fmtScore(double? v) => v == null ? '—' : v.toStringAsFixed(2);

/// Kartu "Assessment GAP": ringkasan scope/versi/terisi, aspek (lipat) berisi
/// parameter + rubrik, pratinjau skor, dan slot [footer] (mis. catatan).
///
/// Key widget memakai [keyPrefix]: `${p}Gap` (kartu), `${p}Asp_<aspek>`,
/// `${p}Rb_<param>_<skor>`, `${p}Clear_<param>`, `${p}GapPreview`.
class GapAssessmentCard extends StatelessWidget {
  const GapAssessmentCard({super.key, required this.pkg, required this.scope, required this.version,
      required this.answers, required this.onSet, this.ro = false, this.error, this.footer = const [],
      this.keyPrefix = 'gap', this.bolehGantiPaket = false});
  /// Paket boleh diganti petugas (form GAP mandiri, owner 2026-11-20) — hanya mengubah keterangan.
  final bool bolehGantiPaket;
  final GapPackage pkg;
  final String scope;
  final int version;
  /// parameter_id → rubric_id.
  final Map<String, String> answers;
  /// Pilih rubrik (rubricId null = kosongkan).
  final void Function(String paramId, String? rubricId) onSet;
  final bool ro;
  final String? error;
  final List<Widget> footer;
  final String keyPrefix;

  @override
  Widget build(BuildContext context) {
    final p = keyPrefix;
    final ps = pkg.paramsFor(scope);
    final sc = <String, num?>{};
    for (final x in ps) {
      final r = x.rubrics.where((r) => r.id == answers[x.id]).firstOrNull;
      if (r != null) sc[x.id] = r.score;
    }
    final pv = gapCalc(pkg.formula, scope, ps, sc);
    final byAsp = <String, List<GapParam>>{};
    for (final x in ps) {
      (byAsp[x.aspectCode] ??= []).add(x);
    }
    final aspLabel = {for (final a in pkg.aspects) a.code: a.label};
    final n = ps.where((x) => answers[x.id] != null).length;
    return FormCard(key: Key('${p}Gap'), child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
      const Text('Assessment GAP', style: TextStyle(fontSize: 15, fontWeight: FontWeight.w700, color: KC.text)),
      Text('${GapPackage.scopeLabels[scope] ?? scope} · GAP v$version · $n/${ps.length} terisi',
          key: Key('${p}GapHead'), style: const TextStyle(fontSize: 12, color: KC.muted)),
      const SizedBox(height: 4),
      Text(bolehGantiPaket
              ? 'Paket penilaian default otomatis dari stream & riwayat GAP kebun, boleh diganti di atas. Parameter lain boleh kosong.'
              : 'Jenis GAP ditentukan otomatis dari stream & riwayat GAP kebun. Parameter lain boleh kosong.',
          style: const TextStyle(fontSize: 12, color: KC.muted)),
      if (error != null) Hint(error!, color: KC.error),
      const SizedBox(height: 6),
      for (final a in byAsp.entries)
        Container(
          margin: const EdgeInsets.only(bottom: 8),
          decoration: BoxDecoration(border: Border.all(color: KC.border2), borderRadius: BorderRadius.circular(12)),
          child: ExpansionTile(
            key: Key('${p}Asp_${a.key}'),
            shape: const Border(), collapsedShape: const Border(),
            tilePadding: const EdgeInsets.symmetric(horizontal: 12),
            title: Text('${a.key} · ${aspLabel[a.key] ?? ''}', style: const TextStyle(fontSize: 14, fontWeight: FontWeight.w600)),
            subtitle: Text('${a.value.where((x) => answers[x.id] != null).length}/${a.value.length} terisi · '
                'skor ${fmtScore(pv.perAspect[a.key]?.value)}', style: const TextStyle(fontSize: 12)),
            children: [for (final x in a.value) _param(x)],
          ),
        ),
      Container(
        key: Key('${p}GapPreview'),
        width: double.infinity,
        margin: const EdgeInsets.only(top: 2, bottom: 8),
        padding: const EdgeInsets.all(10),
        decoration: BoxDecoration(color: KC.greenSoft, borderRadius: BorderRadius.circular(10)),
        child: Text('Pratinjau skor ${fmtScore(pv.finalScore)} · ${pv.answered}/${pv.expected} terisi'
            '${pv.missingAspects.isEmpty || pv.answered == 0 ? '' : ' · aspek kosong: ${pv.missingAspects.map((a) => aspLabel[a] ?? a).join(', ')}'}'
            '\nSkor di HP hanya pratinjau, server menghitung ulang.',
            style: const TextStyle(fontSize: 12.5, color: KC.text2)),
      ),
      ...footer,
    ]));
  }

  Widget _param(GapParam x) {
    final p = keyPrefix;
    final sel = answers[x.id];
    return Padding(
      padding: const EdgeInsets.fromLTRB(12, 0, 12, 8),
      child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
        Row(children: [
          Expanded(child: Text('${x.code} · ${x.label}', style: const TextStyle(fontWeight: FontWeight.w600, fontSize: 13))),
          if (sel != null && !ro)
            TextButton(key: Key('${p}Clear_${x.code}'), onPressed: () => onSet(x.id, null), child: const Text('Kosongkan')),
        ]),
        RadioGroup<String>(
          groupValue: sel,
          onChanged: (v) { if (v != null && !ro) onSet(x.id, v); },
          child: Column(children: [
            for (final r in x.rubrics)
              RadioListTile<String>(key: Key('${p}Rb_${x.code}_${r.score}'), value: r.id, dense: true,
                  contentPadding: EdgeInsets.zero, title: Text(r.label), secondary: Text('${r.score}')),
          ]),
        ),
      ]),
    );
  }
}
