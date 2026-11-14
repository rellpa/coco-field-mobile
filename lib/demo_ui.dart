import 'package:flutter/material.dart';

import 'app_env.dart' show CocoEnv, demoUnlockCode;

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

/// Pilih server SEBELUM login (akun produksi & demo bisa berbeda).
/// Demo tetap butuh kode akses supaya user lapangan tidak bisa masuk tanpa sengaja.
/// Dipakai dialog (bukan bottom sheet) supaya dua pilihan selalu kelihatan, juga
/// di layar pendek seperti jendela browser.
Future<CocoEnv?> pickServer(BuildContext context, {required CocoEnv current}) => showDialog<CocoEnv>(
      context: context,
      builder: (c) => AlertDialog(
        key: const Key('serverDialog'),
        title: const Text('Pilih server'),
        contentPadding: const EdgeInsets.fromLTRB(8, 12, 8, 0),
        content: Column(mainAxisSize: MainAxisSize.min, children: [
          _ServerTile(env: CocoEnv.prod, current: current, onTap: () => Navigator.pop(c, CocoEnv.prod)),
          _ServerTile(env: CocoEnv.demo, current: current, onTap: () => Navigator.pop(c, CocoEnv.demo)),
          Padding(padding: const EdgeInsets.fromLTRB(16, 8, 16, 0), child: Align(alignment: Alignment.centerLeft,
              child: Text('Mode demo butuh kode akses: $demoUnlockCode',
                  key: const Key('demoCodeInfo'), style: const TextStyle(fontSize: 11.5, color: Colors.black54)))),
        ]),
        actions: [TextButton(key: const Key('serverCancel'), onPressed: () => Navigator.pop(c), child: const Text('Batal'))],
      ),
    );

class _ServerTile extends StatelessWidget {
  const _ServerTile({required this.env, required this.current, required this.onTap});
  final CocoEnv env;
  final CocoEnv current;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final demo = env == CocoEnv.demo;
    final active = env == current;
    return ListTile(
      key: Key('server_${env.id}'),
      onTap: onTap,
      dense: true,
      contentPadding: const EdgeInsets.symmetric(horizontal: 16, vertical: 2),
      leading: Icon(demo ? Icons.science_outlined : Icons.verified_user_outlined,
          color: demo ? demoBg : const Color(0xFF0E7B45)),
      title: Text(demo ? 'Demo (staging)' : 'Produksi', style: const TextStyle(fontWeight: FontWeight.w700, fontSize: 15)),
      subtitle: Text(demo ? 'Data uji untuk demo & pelatihan.' : 'Data asli kebun & petani.',
          style: const TextStyle(fontSize: 11.5)),
      trailing: active
          ? const Icon(Icons.check_circle, size: 20)
          : (demo ? const Icon(Icons.lock_outline, size: 16, color: Colors.black38) : null),
    );
  }
}

/// Tanya kode akses mode demo. Null = dibatalkan.
Future<String?> askDemoCode(BuildContext context) =>
    showDialog<String>(context: context, builder: (c) => const _CodeDialog());

class _CodeDialog extends StatefulWidget {
  const _CodeDialog();
  @override
  State<_CodeDialog> createState() => _CodeDialogState();
}

class _CodeDialogState extends State<_CodeDialog> {
  // Controller dimiliki dialog ini: kalau di-dispose di luar, animasi tutup masih
  // memakai TextField-nya dan melempar "TextEditingController used after dispose".
  final _ctl = TextEditingController();

  @override
  void dispose() {
    _ctl.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => AlertDialog(
    key: const Key('demoCodeDialog'),
    icon: const Icon(Icons.science_outlined, color: demoBg, size: 30),
    title: const Text('Kode akses demo'),
    content: Column(mainAxisSize: MainAxisSize.min, crossAxisAlignment: CrossAxisAlignment.start, children: [
      TextField(key: const Key('demoCode'), controller: _ctl, autofocus: true, autocorrect: false,
          onSubmitted: (v) => Navigator.pop(context, v),
          decoration: const InputDecoration(hintText: 'Ketik kode di sini', isDense: true)),
      const SizedBox(height: 10),
      Text('Kode mode demo: $demoUnlockCode',
          key: const Key('demoCodeHint'),
          style: const TextStyle(fontSize: 12.5, fontWeight: FontWeight.w700, color: demoInk)),
    ]),
    actions: [
      TextButton(key: const Key('demoCodeCancel'), onPressed: () => Navigator.pop(context), child: const Text('Batal')),
      FilledButton(key: const Key('demoCodeGo'), onPressed: () => Navigator.pop(context, _ctl.text),
          child: const Text('Buka')),
    ],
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
