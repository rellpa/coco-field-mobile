// Hub kunjungan bundle (owner 2026-11-17).
//
// Owner: "kalo emang pilih kebun baru bundle dari awal, itu seterusnya langsung aja lanjut ke form
// lain yang dia mau isi. jadi dinamis, bukan di akhir setelah akuisisi lahan selesai."
//
// Kenapa hub, bukan wizard paksa: dalam satu kunjungan petugas sering hanya butuh 2 dari 5 bagian,
// urutannya juga tidak tetap (tergantung apa yang dia temui di kebun). Wizard paksa memaksanya
// melewati bagian yang tidak perlu, dan kalau sinyal mati di tengah dia mentok. Hub membiarkan dia
// mulai dari mana saja, berhenti kapan saja, dan tetap tahu apa yang belum.
//
// Kenapa layar penuh, bukan dialog: pilihan ini menentukan bentuk seluruh kunjungan; popup di HP
// gampang ketutup / salah tap.
//
// Yang TIDAK dilakukan di sini: menulis aturan bagian. Daftar bagian sepenuhnya dari
// `bundleAllowedSections` (AVAIL stream + tahun tanam belum pasti) supaya tidak ada daftar kedua
// yang bisa melenceng dari server.
import 'package:flutter/material.dart';

import 'bundle_send.dart';
import 'bundle_store.dart';
import 'bundle_summary.dart';
import 'monev.dart' show monevSecLabel;
import 'theme.dart';

/// Satu baris bagian di hub.
class BundleHubItem {
  const BundleHubItem({required this.key, required this.label, required this.filled, this.locked = false});
  final String key, label;
  final bool filled;
  /// Bagian ditahan karena stream belum pasti (tahun tanam hanya tahun, doc 142).
  final bool locked;
}

/// Bagian yang ditampilkan di hub, urut AVAIL bundle.
///
/// `filled` dihitung ulang setiap kali hub dibuka — bukan disimpan — supaya tidak bisa melenceng
/// dari isi bundle yang sebenarnya.
List<BundleHubItem> bundleHubItems(KebunBundle b, {DateTime? today}) {
  final allowed = bundleAllowedSections(b, today: today);
  final locked = bundleLockedSections(b, today: today);
  final filled = bundleFilledSections(b);
  return [
    for (final k in allowed)
      BundleHubItem(key: k, label: monevSecLabel[k] ?? k, filled: filled.contains(k), locked: false),
    for (final k in locked)
      BundleHubItem(key: k, label: monevSecLabel[k] ?? k, filled: filled.contains(k), locked: true),
  ];
}

/// Judul ringkas status kunjungan, mis. "2 dari 5 bagian terisi".
String bundleHubSummary(List<BundleHubItem> items) {
  final open = [for (final i in items) if (!i.locked) i];
  if (open.isEmpty) return 'Belum ada bagian yang bisa diisi';
  final done = open.where((i) => i.filled).length;
  return '$done dari ${open.length} bagian terisi';
}

/// Layar hub: daftar bagian kunjungan untuk satu bundle.
///
/// `onFill(key)` membuka form bagian itu; hub tidak tahu apa pun soal GAP/Monev — itu urusan
/// pemanggil, supaya tidak ada dua tempat yang mengatur navigasi bagian.
class BundleHubPage extends StatefulWidget {
  const BundleHubPage({
    super.key,
    required this.bundle,
    required this.onFill,
    this.onSubmit,
    this.reload,
    this.onDelete,
    this.today,
  });

  final KebunBundle bundle;
  /// Membuka form bagian. Boleh async: hub memuat ulang isi bundle setelahnya, supaya status
  /// "terisi" langsung berubah. Tanpa ini hub menampilkan status basi setelah petugas mengisi.
  final Future<void> Function(String sectionKey) onFill;
  /// Ajukan bundle. Menerima isi bundle TERBARU (bukan yang ditangkap saat hub dibuka): kalau
  /// petugas baru mengisi bagian lalu langsung menekan Ajukan, bagian itu harus ikut terkirim.
  /// Mengembalikan pesan kegagalan (ditampilkan di layar), atau `null` bila berhasil.
  /// `null` untuk fungsi ini = belum bisa mengajukan (mis. belum login).
  final Future<String?> Function(KebunBundle bundle)? onSubmit;
  /// Ambil isi bundle terbaru dari simpanan HP.
  final Future<KebunBundle?> Function()? reload;
  /// Hapus bundle dari HP. `null` = tidak bisa menghapus dari layar ini.
  ///
  /// Owner 2026-11-19: bundle yang sudah "menunggu review" TIDAK boleh dihapus karena sudah masuk
  /// NocoBase — hub tetap menampilkan tombol tapi mematikannya ([bundleDeleteBlocker]).
  final Future<void> Function(KebunBundle bundle)? onDelete;
  final DateTime? today;

  @override
  State<BundleHubPage> createState() => _BundleHubPageState();
}

class _BundleHubPageState extends State<BundleHubPage> {
  late KebunBundle _b;
  /// Sedang mengajukan: tombol mati + spinner, supaya tidak terlihat "tidak terjadi apa-apa".
  bool _sending = false;
  /// Pesan gagal kirim. Ditampilkan di layar — bukan hanya snackbar — karena kegagalan pengajuan
  /// harus terbaca jelas dan tidak boleh hilang saat layar berpindah.
  String _sendError = '';

  @override
  void initState() {
    super.initState();
    _b = widget.bundle;
  }

  /// Muat ulang isi bundle: dipanggil setelah form bagian ditutup dan setelah kirim.
  Future<void> _refresh() async {
    final r = widget.reload;
    if (r == null) return;
    try {
      final fresh = await r();
      if (fresh != null && mounted) setState(() => _b = fresh);
    } catch (_) { /* biarkan isi lama tampil */ }
  }

  Future<void> _fill(String key) async {
    await widget.onFill(key);
    await _refresh();
  }

  /// Ajukan bundle lewat pemanggil, lalu tampilkan hasilnya di layar.
  ///
  /// Dulu hub hanya `await widget.onSubmit(...)` tanpa status sibuk dan tanpa menangkap error:
  /// kalau server menolak (mis. `kind` belum diizinkan), layar tampak "loading terus" karena tidak
  /// ada satu pun perubahan yang terlihat. Sekarang: spinner + tombol mati selama kirim, dan pesan
  /// penolakan ditulis di layar.
  Future<void> _send() async {
    final onSubmit = widget.onSubmit;
    if (onSubmit == null || _sending) return;
    setState(() { _sending = true; _sendError = ''; });
    var sukses = false;
    try {
      final err = await onSubmit(_b);
      sukses = err == null || err.isEmpty;
      if (!sukses && mounted) setState(() => _sendError = err);
    } catch (e) {
      if (mounted) setState(() => _sendError = 'Belum terkirim: $e');
    } finally {
      if (mounted) setState(() => _sending = false);
      await _refresh();
    }
    // Owner 2026-12-10: "setelah selesai input dan simpan dan berhasil terunggah semua dari bundle,
    // formnya balik ke homepage." Hub DITUTUP setelah sukses; beranda menampilkan pengajuan itu
    // sebagai ringkasan. Kalau gagal, tetap di sini supaya pesan penolakannya terbaca.
    if (sukses && mounted) Navigator.of(context).pop(true);
  }

  @override
  Widget build(BuildContext context) {
    final bundle = _b;
    final today = widget.today;
    // Owner 2026-12-10: "pengajuan yang sudah berhasil itu ketika dibuka hanya berupa summary aja,
    // bukan berupa form lagi yang bisa diresubmit edit dll." MENUNGGU_ACC = sudah ada di server,
    // jadi layar ini jadi ringkasan baca-saja. DITOLAK tetap bisa diisi & diajukan ulang (keputusan
    // owner 2026-11-19), jadi mode edit hanya dimatikan untuk MENUNGGU_ACC.
    final ro = bundle.status == BundleStatus.menungguAcc;
    final items = bundleHubItems(bundle, today: today);
    final blocker = bundleSubmitBlocker(bundle, today: today);
    final filled = [for (final i in items) if (i.filled && !i.locked) i.key];
    final petani = bundle.petaniNama;
    final kampung = bundle.kampungNama;
    return Scaffold(
      backgroundColor: KC.bg,
      appBar: AppBar(
        title: Text(ro ? 'Ringkasan pengajuan' : 'Kunjungan ini', key: const Key('hubTitle')),
        backgroundColor: KC.green, foregroundColor: Colors.white),
      body: ListView(padding: const EdgeInsets.fromLTRB(16, 14, 16, 20), children: [
        // Ringkasan kebun: petugas harus yakin ini kebun yang benar sebelum mengisi apa pun.
        Container(
          key: const Key('hubKebun'),
          padding: const EdgeInsets.all(14),
          decoration: BoxDecoration(color: Colors.white, borderRadius: BorderRadius.circular(14),
              border: Border.all(color: KC.border2)),
          child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
            Text(petani.isEmpty ? 'Kebun baru' : petani,
                style: const TextStyle(fontSize: 16, fontWeight: FontWeight.w700, color: KC.text)),
            if (kampung.isNotEmpty)
              Padding(padding: const EdgeInsets.only(top: 2),
                  child: Text(kampung, style: const TextStyle(fontSize: 12.5, color: KC.muted))),
            const SizedBox(height: 8),
            Row(children: [
              Container(
                padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 3),
                decoration: BoxDecoration(color: KC.greenSoft, borderRadius: BorderRadius.circular(6)),
                child: Text(bundleStreamCode(bundle.tahunTanam, today: today),
                    style: const TextStyle(fontSize: 10.5, fontWeight: FontWeight.w700, color: KC.greenDark)),
              ),
              const SizedBox(width: 8),
              Expanded(child: Text(bundleHubSummary(items),
                  key: const Key('hubSummary'),
                  style: const TextStyle(fontSize: 12, color: KC.text2))),
            ]),
          ]),
        ),
        const SizedBox(height: 16),
        if (ro) ..._ringkasan(bundle, today) else ...[
          const Padding(padding: EdgeInsets.only(left: 4, bottom: 8),
              child: Text('ISI KUNJUNGAN', style: TextStyle(fontSize: 11.5, fontWeight: FontWeight.w700,
                  color: KC.muted, letterSpacing: 0.6))),
          for (final it in items) _row(context, it),
          if (items.isEmpty)
            const Padding(padding: EdgeInsets.all(16),
                child: Text('Tidak ada bagian untuk stream kebun ini.',
                    style: TextStyle(fontSize: 12.5, color: KC.muted))),
          const SizedBox(height: 18),
          _footer(context, bundle, blocker, filled),
          if (widget.onDelete != null) ...[
            const SizedBox(height: 14),
            _deleteRow(context, bundle),
          ],
        ],
      ]),
    );
  }

  /// Isi layar saat pengajuan SUDAH diajukan: status + rincian tiap bagian yang diisi + lampiran.
  ///
  /// Hanya bagian yang benar-benar diisi yang muncul (`bundleSummarySections`) — bagian kosong
  /// disembunyikan supaya tidak terlihat seperti isian yang hilang. Tidak ada tombol isi/ubah/kirim:
  /// pengajuan yang sudah masuk server bukan milik HP lagi.
  List<Widget> _ringkasan(KebunBundle bundle, DateTime? today) {
    final kirim = DateTime.tryParse(bundle.updatedAt)?.toLocal();
    final waktu = kirim == null
        ? 'Waktu kirim tidak tercatat'
        : '${kirim.day.toString().padLeft(2, '0')}/${kirim.month.toString().padLeft(2, '0')}/${kirim.year} '
          '${kirim.hour.toString().padLeft(2, '0')}:${kirim.minute.toString().padLeft(2, '0')}';
    return [
      Container(
        key: const Key('hubStatusCard'),
        padding: const EdgeInsets.fromLTRB(14, 12, 14, 12),
        decoration: BoxDecoration(color: KC.blueSoft, borderRadius: BorderRadius.circular(12)),
        child: Row(children: [
          const Icon(Icons.cloud_done_outlined, size: 18, color: KC.blue),
          const SizedBox(width: 8),
          Expanded(
            child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
              const Text('Sudah diajukan · menunggu ACC',
                  style: TextStyle(fontSize: 12.5, fontWeight: FontWeight.w700, color: KC.blue)),
              Padding(
                padding: const EdgeInsets.only(top: 2),
                child: Text(waktu,
                    key: const Key('hubSubmitTime'),
                    style: const TextStyle(fontSize: 11.5, color: KC.text2)),
              ),
            ]),
          ),
        ]),
      ),
      const SizedBox(height: 14),
      const Padding(padding: EdgeInsets.only(left: 4, bottom: 8),
          child: Text('RINCIAN ISIAN', style: TextStyle(fontSize: 11.5, fontWeight: FontWeight.w700,
              color: KC.muted, letterSpacing: 0.6))),
      BundleSummaryView(bundle: bundle, today: today),
      const SizedBox(height: 12),
      const Padding(padding: EdgeInsets.only(left: 4, right: 4),
          child: Text(
              'Isian ini sudah dikirim ke server dan tidak bisa diubah dari HP. Kalau ada yang perlu '
              'dikoreksi, tunggu hasil review.',
              key: Key('hubReadOnlyNote'),
              style: TextStyle(fontSize: 11.5, color: KC.muted, height: 1.35))),
    ];
  }

  /// Hapus bundle dari HP. Dimatikan (dengan alasannya) kalau sudah masuk NocoBase.
  Widget _deleteRow(BuildContext context, KebunBundle bundle) {
    final blocker = bundleDeleteBlocker(bundle);
    return Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
      if (blocker != null)
        Padding(padding: const EdgeInsets.only(bottom: 6),
            child: Text(blocker, key: const Key('hubDeleteBlocker'),
                textAlign: TextAlign.center,
                style: const TextStyle(fontSize: 11.5, color: KC.muted))),
      TextButton.icon(
        key: const Key('hubDelete'),
        // Tetap bisa diketuk walau diblokir: yang muncul adalah alasannya, bukan diam saja.
        onPressed: _sending ? null : () => _delete(context, bundle),
        icon: Icon(blocker != null ? Icons.lock_outline : Icons.delete_outline, size: 18),
        label: const Text('Hapus kunjungan ini'),
        style: TextButton.styleFrom(foregroundColor: blocker != null ? KC.muted : KC.error),
      ),
    ]);
  }

  Future<void> _delete(BuildContext context, KebunBundle bundle) async {
    final onDelete = widget.onDelete;
    if (onDelete == null) return;
    final blocker = bundleDeleteBlocker(bundle);
    if (blocker != null) {
      await showDialog<void>(context: context, builder: (c) => AlertDialog(
        title: const Text('Tidak bisa dihapus'),
        content: Text(blocker),
        actions: [TextButton(onPressed: () => Navigator.pop(c), child: const Text('Mengerti'))],
      ));
      return;
    }
    final n = bundleFilledSections(bundle).length;
    final ok = await showDialog<bool>(
      context: context,
      builder: (c) => AlertDialog(
        title: const Text('Hapus kunjungan ini?'),
        content: Text('${bundle.petaniNama.isEmpty ? 'Kebun baru' : bundle.petaniNama}'
            '${n == 0 ? '' : ' beserta isi $n bagian'} dihapus dari perangkat. Tidak bisa dibatalkan.'),
        actions: [
          TextButton(onPressed: () => Navigator.pop(c, false), child: const Text('Batal')),
          TextButton(key: const Key('hubConfirmDelete'), onPressed: () => Navigator.pop(c, true),
              child: const Text('Hapus')),
        ],
      ),
    );
    if (ok != true) return;
    await onDelete(bundle);
    if (mounted) Navigator.pop(context);
  }

  Widget _row(BuildContext context, BundleHubItem it) => Padding(
    padding: const EdgeInsets.only(bottom: 8),
    child: Material(
      color: Colors.white,
      borderRadius: BorderRadius.circular(12),
      child: InkWell(
        key: Key('hub-${it.key}'),
        borderRadius: BorderRadius.circular(12),
        // Bagian yang ditahan tidak bisa dibuka: stream-nya bisa berubah, jadi isinya berisiko.
        onTap: it.locked ? null : () => _fill(it.key),
        child: Container(
          padding: const EdgeInsets.fromLTRB(12, 12, 12, 12),
          decoration: BoxDecoration(borderRadius: BorderRadius.circular(12),
              border: Border.all(color: it.locked ? KC.border2 : KC.border)),
          child: Row(children: [
            Icon(it.locked ? Icons.lock_outline : it.filled ? Icons.check_circle : Icons.radio_button_unchecked,
                size: 20, color: it.locked ? KC.faint : it.filled ? KC.green : KC.faint),
            const SizedBox(width: 10),
            Expanded(child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
              Text(it.label, style: TextStyle(fontSize: 13.5, fontWeight: FontWeight.w600,
                  color: it.locked ? KC.muted : KC.text)),
              if (it.locked)
                const Padding(padding: EdgeInsets.only(top: 2),
                    child: Text('Ditahan: tahun tanam belum pasti, stream bisa berubah',
                        style: TextStyle(fontSize: 11, color: KC.muted))),
            ])),
            if (!it.locked)
              Text(it.filled ? 'Ubah' : 'Isi',
                  style: TextStyle(fontSize: 12.5, fontWeight: FontWeight.w700,
                      color: it.filled ? KC.text2 : KC.green)),
          ]),
        ),
      ),
    ),
  );

  Widget _footer(BuildContext context, KebunBundle bundle, String? blocker, List<String> filled) => Column(
    crossAxisAlignment: CrossAxisAlignment.stretch,
    children: [
      if (blocker != null)
        Padding(padding: const EdgeInsets.only(bottom: 8),
            child: Text(blocker, key: const Key('hubBlocker'),
                style: const TextStyle(fontSize: 12, color: KC.warn))),
      if (_sendError.isNotEmpty)
        Padding(padding: const EdgeInsets.only(bottom: 8),
            child: Text(_sendError, key: const Key('hubSendError'),
                style: const TextStyle(fontSize: 12, color: KC.error))),
      FilledButton.icon(
        key: const Key('hubSubmit'),
        onPressed: blocker != null || widget.onSubmit == null || _sending ? null : _send,
        style: FilledButton.styleFrom(minimumSize: const Size.fromHeight(48)),
        icon: _sending
            ? const SizedBox(width: 16, height: 16,
                child: CircularProgressIndicator(strokeWidth: 2, color: Colors.white))
            : const Icon(Icons.cloud_upload_outlined, size: 18),
        label: Text(_sending
            ? 'Mengirim…'
            : filled.isEmpty ? 'Ajukan bundle (akuisisi saja)' : 'Ajukan bundle · ${filled.length} bagian'),
      ),
      const SizedBox(height: 6),
      const Text('Satu pengajuan, satu ACC. Bisa dilanjutkan nanti — isian tersimpan di HP.',
          textAlign: TextAlign.center, style: TextStyle(fontSize: 11, color: KC.muted)),
    ],
  );
}
