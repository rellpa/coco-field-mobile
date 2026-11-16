// Layar pemilihan di awal akuisisi (owner 2026-11-17).
//
// Owner: "jadi di awal banget sebelum masuk form Akuisisi ini sudah muncul dialog atau konfirmasi
// untuk user mau pilih akuisisi yang mana. nah kemudian barulah formnya akan menyesuaikan".
// Keputusan owner: layar penuh (bukan popup) — pilihan besar, jelas, tidak gampang ketutup.
//
// Kenapa ini layar, bukan cuma saklar di dalam form: pilihan ini menentukan bentuk seluruh
// kunjungan (isinya, urutannya, dan cara pengajuannya). Menanyakannya di tengah form membuat
// petugas baru sadar setelah terlanjur mengisi.
import 'package:flutter/material.dart';

import 'theme.dart';

/// Hasil pemilihan mode akuisisi.
enum AcqMode {
  /// Kebun didaftarkan dulu; GAP/Monev diisi setelah kebun di-ACC.
  biasa,

  /// Kunjungan lengkap: akuisisi + GAP + Monev + foto, satu pengajuan, satu ACC.
  bundle,
}

/// Layar pemilihan mode. Mengembalikan [AcqMode] lewat `Navigator.pop`, atau `null` bila dibatalkan.
class AcqModePage extends StatelessWidget {
  const AcqModePage({super.key, this.initial = AcqMode.biasa});

  final AcqMode initial;

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      backgroundColor: KC.bg,
      appBar: AppBar(
        title: const Text('Kunjungan baru'),
        backgroundColor: KC.green, foregroundColor: Colors.white,
        leading: IconButton(icon: const Icon(Icons.close), onPressed: () => Navigator.pop(context)),
      ),
      body: ListView(padding: const EdgeInsets.fromLTRB(16, 16, 16, 20), children: [
        const Text('Kunjungan ini untuk apa?',
            style: TextStyle(fontSize: 18, fontWeight: FontWeight.w700, color: KC.text)),
        const Padding(
          padding: EdgeInsets.only(top: 4, bottom: 14),
          child: Text('Menentukan cara pengisian dan pengajuannya. Bisa diubah nanti sebelum diajukan.',
              style: TextStyle(fontSize: 12.5, color: KC.muted, height: 1.35)),
        ),
        _choice(
          context,
          key: const Key('modeBiasa'),
          mode: AcqMode.biasa,
          title: 'Akuisisi kebun saja',
          sub: 'Kebun sudah ada atau akan didaftarkan dulu. GAP & Monev diisi setelah kebun di-ACC.',
          icon: Icons.pentagon_outlined,
        ),
        const SizedBox(height: 10),
        _choice(
          context,
          key: const Key('modeBundle'),
          mode: AcqMode.bundle,
          title: 'Bundle — kunjungan lengkap',
          sub: 'Kebun belum ada di sistem. Isi akuisisi + GAP + Monev + foto sekarang, '
              'diajukan SEKALI, satu kali ACC. Bisa dikerjakan offline.',
          icon: Icons.inventory_2_outlined,
          highlight: true,
        ),
        const SizedBox(height: 18),
        Row(children: [
          const Icon(Icons.info_outline, size: 15, color: KC.muted),
          const SizedBox(width: 6),
          Expanded(child: Text(
            initial == AcqMode.bundle
                ? 'Pilihan terakhir: bundle.'
                : 'Keduanya tetap membuat data kebun baru. Bedanya kapan bagian lain diisi.',
            style: const TextStyle(fontSize: 11.5, color: KC.muted))),
        ]),
      ]),
    );
  }

  Widget _choice(BuildContext context, {required Key key, required AcqMode mode,
      required String title, required String sub, required IconData icon, bool highlight = false}) =>
    Material(
      color: Colors.white,
      borderRadius: BorderRadius.circular(14),
      child: InkWell(
        key: key,
        borderRadius: BorderRadius.circular(14),
        onTap: () => Navigator.pop(context, mode),
        child: Container(
          padding: const EdgeInsets.fromLTRB(14, 16, 14, 16),
          decoration: BoxDecoration(
            borderRadius: BorderRadius.circular(14),
            border: Border.all(color: highlight ? KC.green : KC.border, width: highlight ? 1.6 : 1),
          ),
          child: Row(crossAxisAlignment: CrossAxisAlignment.start, children: [
            Container(
              padding: const EdgeInsets.all(8),
              decoration: BoxDecoration(
                color: highlight ? KC.greenSoft : KC.bg,
                borderRadius: BorderRadius.circular(10),
              ),
              child: Icon(icon, size: 22, color: highlight ? KC.green : KC.text2),
            ),
            const SizedBox(width: 12),
            Expanded(child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
              Text(title, style: TextStyle(fontSize: 14.5, fontWeight: FontWeight.w700,
                  color: highlight ? KC.greenDark : KC.text)),
              const SizedBox(height: 4),
              Text(sub, style: const TextStyle(fontSize: 12, color: KC.muted, height: 1.35)),
            ])),
            const Padding(padding: EdgeInsets.only(top: 2),
                child: Icon(Icons.chevron_right, size: 20, color: KC.faint)),
          ]),
        ),
      ),
    );
}
