// Pemilih modul pengisian (owner 2026-11-18).
//
// Owner: "flow pengisian di aplikasi juga kayaknya bisa dibikin jadi lebih smooth dan activity atau
// modul pengisian yang dipilih itu benar-benar sesuai seterusnya. karena saat ini masih kayak fitur
// biasa yang hanya mengarahkan."
//
// Kenapa halaman terpisah, bukan chip di dalam form: yang salah sebelumnya justru chip di dalam form.
// Petugas memilih di pintu masuk, lalu chip bertanya lagi hal yang sama — dan di antara keduanya
// pilihannya hilang (dulu `section` tidak diteruskan, jatuh ke bagian pertama). Sekarang modul
// dipilih SEKALI di sini, dan form yang terbuka hanya modul itu.
//
// Kenapa daftar bagiannya tidak ditulis di sini: diambil dari `bundleAllowedSections` /
// `monevAvail` supaya tidak ada daftar kedua yang bisa melenceng dari server. Halaman ini hanya
// menampilkan apa yang diberikan pemanggil.
import 'package:flutter/material.dart';

import 'monev.dart' show monevSecLabel;
import 'theme.dart';

/// Satu modul yang bisa dipilih.
class ModulPick {
  const ModulPick({required this.key, required this.note, this.filled = false, this.disabled = false});
  final String key;
  /// Keterangan pendek: sudah terisi, belum, atau kenapa tidak bisa dipilih.
  final String note;
  final bool filled;
  final bool disabled;

  String get label => monevSecLabel[key] ?? key;
}

/// Ikon per modul. Bukan aturan bisnis — hanya supaya mata cepat menemukan bagiannya.
const _ikon = {
  'gap': Icons.checklist_rtl_outlined,
  'req': Icons.inbox_outlined,
  'yield': Icons.eco_outlined,
  'dmp': Icons.bug_report_outlined,
  'util': Icons.volunteer_activism_outlined,
  'lp': Icons.landscape_outlined,
  'lt': Icons.grid_on_outlined,
  'vt': Icons.fact_check_outlined,
};

/// Layar pemilihan modul. Mengembalikan `key` modul lewat `Navigator.pop`, atau `null` bila dibatalkan.
class ModulPickPage extends StatelessWidget {
  const ModulPickPage({
    super.key,
    required this.title,
    required this.subtitle,
    required this.items,
  });

  final String title;
  final String subtitle;
  final List<ModulPick> items;

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      backgroundColor: KC.bg,
      appBar: AppBar(
        title: const Text('Pilih modul'),
        backgroundColor: KC.green, foregroundColor: Colors.white,
        leading: IconButton(key: const Key('modulPickClose'), icon: const Icon(Icons.close),
            onPressed: () => Navigator.pop(context)),
      ),
      body: ListView(padding: const EdgeInsets.fromLTRB(16, 16, 16, 20), children: [
        Text(title, style: const TextStyle(fontSize: 18, fontWeight: FontWeight.w700, color: KC.text)),
        const Padding(
          padding: EdgeInsets.only(top: 4, bottom: 14),
          child: Text('Yang dibuka hanya modul yang kamu pilih. Bisa diisi mana dulu saja, '
              'dan bisa berhenti kapan saja.',
              style: TextStyle(fontSize: 12.5, color: KC.muted, height: 1.35)),
        ),
        if (subtitle.isNotEmpty)
          Padding(
            padding: const EdgeInsets.only(bottom: 12),
            child: Container(
              padding: const EdgeInsets.symmetric(horizontal: 11, vertical: 9),
              decoration: BoxDecoration(color: KC.greenSoft, borderRadius: BorderRadius.circular(11)),
              child: Text(subtitle, style: const TextStyle(fontSize: 12, color: KC.greenDark, height: 1.35)),
            ),
          ),
        for (final m in items) ...[
          _row(context, m),
          const SizedBox(height: 10),
        ],
      ]),
    );
  }

  Widget _row(BuildContext context, ModulPick m) => Material(
        color: Colors.white,
        borderRadius: BorderRadius.circular(14),
        child: InkWell(
          key: Key('modulPick_${m.key}'),
          borderRadius: BorderRadius.circular(14),
          onTap: m.disabled ? null : () => Navigator.pop(context, m.key),
          child: Container(
            padding: const EdgeInsets.fromLTRB(14, 14, 14, 14),
            decoration: BoxDecoration(
              borderRadius: BorderRadius.circular(14),
              border: Border.all(color: m.filled ? KC.green : KC.border, width: m.filled ? 1.4 : 1),
            ),
            child: Row(crossAxisAlignment: CrossAxisAlignment.start, children: [
              Container(
                padding: const EdgeInsets.all(8),
                decoration: BoxDecoration(
                  color: m.filled ? KC.green : KC.bg,
                  borderRadius: BorderRadius.circular(10),
                ),
                child: Icon(m.filled ? Icons.check : (_ikon[m.key] ?? Icons.edit_outlined), size: 20,
                    color: m.filled ? Colors.white : KC.text2),
              ),
              const SizedBox(width: 12),
              Expanded(child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                Text(m.label, style: TextStyle(fontSize: 14.5, fontWeight: FontWeight.w700,
                    color: m.disabled ? KC.faint : (m.filled ? KC.greenDark : KC.text))),
                const SizedBox(height: 3),
                Text(m.note, style: TextStyle(fontSize: 12, height: 1.35,
                    color: m.disabled ? KC.faint : (m.filled ? KC.green : KC.muted))),
              ])),
              if (!m.disabled)
                const Padding(padding: EdgeInsets.only(top: 2),
                    child: Icon(Icons.chevron_right, size: 20, color: KC.faint)),
            ]),
          ),
        ),
      );
}
