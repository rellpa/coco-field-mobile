import 'package:flutter/material.dart';

/// Warna mode demo: amber, sengaja beda dari hijau COCO supaya kelihatan jelas.
const demoInk = Color(0xFF7C2D12);
const demoBg = Color(0xFFF59E0B);

/// Strip permanen paling atas saat app menunjuk server demo. Tidak bisa di-scroll
/// hilang dan selalu ada di semua halaman. Tombol "Produksi" mengembalikan app.
class DemoBar extends StatelessWidget {
  const DemoBar({super.key, this.onExit});

  final Future<void> Function()? onExit;

  @override
  Widget build(BuildContext context) => Material(
    color: demoBg,
    child: SafeArea(
      bottom: false,
      child: Padding(
        padding: const EdgeInsets.fromLTRB(12, 6, 6, 6),
        child: Row(children: [
          const Icon(Icons.science_outlined, size: 18, color: demoInk),
          const SizedBox(width: 8),
          const Expanded(
            child: Text('SERVER DEMO · data di sini bukan data asli',
                key: Key('demoBar'),
                maxLines: 2,
                style: TextStyle(fontSize: 12, fontWeight: FontWeight.w800, color: demoInk)),
          ),
          if (onExit != null)
            TextButton(
              key: const Key('demoExit'),
              onPressed: onExit,
              style: TextButton.styleFrom(
                  foregroundColor: demoInk, padding: const EdgeInsets.symmetric(horizontal: 10),
                  minimumSize: const Size(0, 32), tapTargetSize: MaterialTapTargetSize.shrinkWrap),
              child: const Text('Produksi', style: TextStyle(fontWeight: FontWeight.w800)),
            ),
        ]),
      ),
    ),
  );
}

/// Label kecil "SERVER DEMO" untuk layar login (bentuk besar, biar susah dilewatkan).
class DemoBadge extends StatelessWidget {
  const DemoBadge({super.key});

  @override
  Widget build(BuildContext context) => Container(
    key: const Key('demoBadge'),
    margin: const EdgeInsets.only(top: 10),
    padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 8),
    decoration: BoxDecoration(color: demoBg, borderRadius: BorderRadius.circular(10)),
    child: const Row(children: [
      Icon(Icons.science_outlined, size: 18, color: demoInk),
      SizedBox(width: 8),
      Expanded(
        child: Text('SERVER DEMO — data uji, bukan data asli',
            style: TextStyle(fontWeight: FontWeight.w800, color: demoInk, fontSize: 13)),
      ),
    ]),
  );
}

/// Konfirmasi sebelum login ke server demo: bikin orang tidak "kepeleset".
Future<bool> confirmDemoLogin(BuildContext context) async {
  final ok = await showDialog<bool>(
    context: context,
    builder: (c) => AlertDialog(
      key: const Key('demoLoginConfirm'),
      icon: const Icon(Icons.science_outlined, color: demoBg, size: 32),
      title: const Text('Masuk server DEMO'),
      content: const Text('Data yang kamu isi di sini masuk ke server demo, bukan data asli. '
          'Jangan dipakai untuk pekerjaan lapangan sungguhan.'),
      actions: [
        TextButton(key: const Key('demoLoginCancel'), onPressed: () => Navigator.pop(c, false), child: const Text('Batal')),
        FilledButton(key: const Key('demoLoginGo'), onPressed: () => Navigator.pop(c, true), child: const Text('Masuk demo')),
      ],
    ),
  );
  return ok == true;
}

/// Konfirmasi keluar dari mode demo (kembali ke produksi).
Future<bool> confirmExitDemo(BuildContext context) async {
  final ok = await showDialog<bool>(
    context: context,
    builder: (c) => AlertDialog(
      key: const Key('demoExitConfirm'),
      title: const Text('Kembali ke produksi?'),
      content: const Text('App akan menunjuk server produksi dan kamu perlu login lagi. '
          'Data demo tetap tersimpan terpisah di HP.'),
      actions: [
        TextButton(onPressed: () => Navigator.pop(c, false), child: const Text('Batal')),
        FilledButton(key: const Key('demoExitGo'), onPressed: () => Navigator.pop(c, true), child: const Text('Kembali ke produksi')),
      ],
    ),
  );
  return ok == true;
}

/// Kotak kecil "SERVER DEMO" untuk judul beranda.
class DemoPill extends StatelessWidget {
  const DemoPill({super.key});

  @override
  Widget build(BuildContext context) => Container(
    padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 2),
    decoration: BoxDecoration(color: demoBg, borderRadius: BorderRadius.circular(20)),
    child: const Text('DEMO',
        style: TextStyle(fontSize: 10.5, fontWeight: FontWeight.w900, color: demoInk, letterSpacing: 0.4)),
  );
}

/// Baris kecil di layar login saat mode demo aktif tapi belum login.
const demoLoginHint = 'Mode demo: jangan pakai di kebun. Ketuk "Produksi" di strip atas untuk kembali.';
