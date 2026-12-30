import 'dart:async';

import 'package:flutter/material.dart';

import 'inspeksi_ai/kakao_inspection.dart';
import 'inspeksi_ai/field_review.dart';
import 'inspeksi_ai/field_ui.dart';
import 'package:material_symbols_icons/symbols.dart';
import 'doc_slots.dart';
import 'evidence.dart';
import 'form_kit.dart';
import 'gap.dart';
import 'gap_view.dart';
import 'kebun_pick.dart';
import 'kebun_geo.dart';
import 'main.dart' show DraftStore;
import 'bundle_send.dart';
import 'bundle_store.dart';
import 'monev.dart';
import 'monev_dev.dart';
import 'monev_dev_page.dart';
import 'monev_ext.dart';
import 'modul_pick_page.dart';
import 'polygon_editor.dart' show GeolocatorSource, LocationSource;
import 'server.dart';
import 'session.dart';
import 'subreview.dart';
import 'theme.dart';

/// Layar "Kunjungan kebun" (P1c-1 + P1c-2 + P1d, doc 111): Monev kebun dengan GAP, pengajuan
/// bantuan, yield, aktivitas dampingan, pemanfaatan bantuan, persiapan lahan, lubang tanam, verifikasi tertanam, evidence. Draft tersimpan di HP, dikirim lewat
/// `mobile_submission` kind MONEV lalu diterapkan server (validasi ulang).
class MonevPage extends StatefulWidget {
  const MonevPage({super.key, required this.store, required this.user, required this.kebun, this.gap, this.api,
      this.submit, this.picker = const PlatformEvidencePicker(),
      this.evidenceStore = const AppDirEvidenceStore(folder: 'evidence_monev'), this.now, this.location = const GeolocatorSource(),
      this.mapTiles = true, this.task, this.kebunId, this.section, this.userId, this.onBundleAbsorbed,this.enableInspection=false});
  final bool enableInspection;
  /// Dari Peta kebun: buka kunjungan hari ini untuk kebun ini (draft yang sama dibuka lagi).
  final String? kebunId;
  /// Modul yang dipilih petugas (mis. `lt`). Owner 2026-11-18: pilihan modul harus BENAR-BENAR
  /// membuka modul itu, bukan jatuh ke bagian pertama.
  final String? section;
  /// Bundel kebun baru: kalau kebunnya `bd-…`, bagian diserap ke bundel, bukan dikirim ke server.
  final int? userId;
  /// Dipanggil setelah satu bagian diserap ke bundel.
  final void Function(String localId)? onBundleAbsorbed;
  /// GPS untuk titik lubang tanam (tes: palsu) dan tile peta (tes: mati).
  final LocationSource location;
  final bool mapTiles;
  /// Dari DOP "Kerjakan" (web openMonev): langsung buka kunjungan baru dengan kebun, bagian, dan tanggal task.
  /// [taskId] = `dop_task.id`; hanya terisi bila form dibuka dari task DOP → ikut sebagai `dop_task_id`
  /// supaya server menutup tasknya (DONE_AUTO, doc 192). Jalur bukan-task mengosongkannya.
  final ({String kebunId, List<String> sections, String date, String taskId})? task;
  final DraftStore store;
  final SessionUser user;
  final List<MonevKebun> kebun;
  /// Paket GAP aktif saat bootstrap (versi yang dipakai draft baru).
  final GapPackage? gap;
  final NocoApi? api;
  final SubmitService? submit;
  final EvidencePicker picker;
  final EvidenceStore evidenceStore;
  final DateTime? now;
  @override
  State<MonevPage> createState() => _MonevPageState();
}

class _MonevPageState extends State<MonevPage> {
  late final MonevStore _ms = MonevStore(widget.store, widget.user.id);
  List<MonevDraft> _drafts = [];
  MonevMaster? _master;
  ExtMaster? _ext;
  String _err = '', _msg = '';
  bool _loading = true, _busy = false;
  /// Sedang membuka form untuk kebun tertentu: tampilkan tunggu, bukan daftar (biar tidak dikira
  /// harus memilih kebun lagi).
  bool _opening = false;
  List<KebunGeo> _neighbors = const [];

  DateTime get _now => widget.now ?? DateTime.now();
  String get _today => monevToday(_now);
  bool get _canMonev => widget.user.roles.any(monevRoles.contains);

  @override
  void initState() {
    super.initState();
    _init();
  }

  Future<void> _init() async {
    // Owner 2026-11-17: kalau halaman ini dibuka UNTUK kebun tertentu (dari Peta kebun / kartu
    // bundle), form harus langsung terbuka. Sebelumnya `_refresh()` (unduh master) dijalankan
    // lebih dulu, jadi yang tampil adalah daftar Monev + tombol "Kunjungan baru" selama beberapa
    // detik — user mengira harus memilih kebun lagi.
    //
    // Sekarang: baca data HP → buka form tujuan → baru perbarui master di latar belakang.
    final wants = widget.task != null || widget.kebunId != null;
    if (wants && mounted) setState(() => _opening = true);
    try {
      _neighbors = (await readKebunGeo(widget.store, widget.user.id)).$1;
    } catch (_) { /* tanpa boundary kebun lain */ }
    try {
      final d = await _ms.read();
      final m = await _ms.readMaster();
      final x = await _ms.readExt();
      if (!mounted) return;
      setState(() { _drafts = d; _master = m; _ext = x; _loading = false; });
    } catch (_) {
      if (mounted) setState(() { _err = 'Data Monev di HP tidak bisa dibaca.'; _loading = false; _opening = false; });
      return;
    }
    // Pesan "kebun ini tidak bisa dibuka" harus bertahan: `_refresh()` membersihkan `_err` miliknya
    // sendiri, jadi tanpa ini alasan penolakan hilang dan user hanya melihat daftar kosong.
    var targetErr = '';
    if (wants) await _prefetchMaster();
    if (widget.task != null && mounted) {
      // Wrapper: modul selesai → tutup pembungkus, pemanggil (hub / Peta kebun) terlihat lagi.
      final r = await _draftFor(widget.task!.kebunId, widget.task!.date, widget.task!.sections);
      if (r.draft != null && mounted) {
        await _open(r.draft!, only: widget.section);
        // Wrapper: apa pun hasilnya (selesai atau dibatalkan), pemanggil harus terlihat lagi.
        // Kalau hanya `done` yang menutup pembungkus, back dari form meninggalkan petugas di daftar
        // Monev/daftar modul — bingung, dan bisa memilih kebun lain yang bukan bagian bundle.
        if (_wrapper && mounted) {
          Navigator.pop(context, true);
          return;
        }
      }
      targetErr = _err;
    } else if (widget.kebunId != null && mounted) {
      final r = await _draftFor(widget.kebunId!, _today, const []);
      if (r.draft != null && mounted) {
        await _open(r.draft!, only: widget.section);
        if (_wrapper && mounted) {
          Navigator.pop(context, true);
          return;
        }
      }
      targetErr = _err;
    }
    if (mounted) setState(() => _opening = false);
    // Master diperbarui setelah form terbuka; hasilnya tetap tersimpan untuk kunjungan berikutnya.
    await _refresh();
    if (targetErr.isNotEmpty && mounted && _err.isEmpty) setState(() => _err = targetErr);
  }

  /// web openMonev({kebunId, presets, date}): bagian = preset task ∩ bagian stream kebun yang didukung HP.
  ///
  /// [section] = modul yang dipilih petugas. Bila kosong, dipakai `widget.section` (jalur dari hub
  /// kunjungan lewat rute halaman).
  /// Modul req/yield butuh baris awal supaya bisa diisi. Sama persis dengan perilaku chip
  /// "Bagian yang diisi", jadi modul tunggal tidak terasa berbeda dari alur lama.
  void _initRows(MonevDraft d, String? sec) {
    if (sec == null || sec.isEmpty) return;
    if (sec == 'req' && d.req.isEmpty) d.req = [MonevReq()];
    if (sec == 'yield' && d.yld.isEmpty && _master != null) d.yld = [monevNewYield(_master!, d.date)];
  }

  Future<({MonevDraft? draft, String? err})> _draftFor(String kebunId, String date, List<String> preset,
      {String? section}) async {
    final sec = section ?? widget.section;
    final k = widget.kebun.where((x) => x.id == kebunId).firstOrNull;
    final m = _master;
    final why = k == null ? 'Kebun ini belum ada di data Monev HP. Perbarui data di beranda saat ada sinyal.'
        : !_canMonev ? 'Peran Anda hanya bisa melihat Monev.'
        : m != null && !monevStreamOk(k.streamCurrent, m.team, monevHpStreamGate && monevLimited(widget.user.roles))
        ? (m.team == null ? 'Anda belum masuk tim stream.' : 'Kebun task ini di luar stream tim Anda.') : '';
    if (why.isNotEmpty) {
      setState(() => _err = why);
      return (draft: null, err: why);
    }
    // Setelah gerbang di atas, kebun dijamin ada.
    final kb = k!;
    // draft yang sama (kebun + tanggal, belum terkirim) dibuka lagi, bukan dobel
    final old = _drafts.where((d) => d.kebunId == kb.id && d.date == date && (d.state == 'DRAFT' || d.state == 'REJECTED')).firstOrNull;
    if (old != null) {
      // Owner 2026-11-18: draft hari itu mungkin sudah berisi bagian LAIN. Modul yang dipilih harus
      // DITAMBAHKAN ke bagian aktif, bukan mengabaikan draft lama dan bukan menghapus isinya.
      if (sec != null && sec.isNotEmpty && !old.sections.contains(sec)) {
        final okOld = [for (final s in kb.avail) if (monevSupported.contains(s) && (s != 'gap' || widget.gap != null)) s];
        if (!okOld.contains(sec)) {
          final msg = !(kb.avail.contains(sec))
              ? 'Bagian ${monevSecLabel[sec] ?? sec} tidak ada untuk stream ${kb.stream}.'
              : 'Bagian ${monevSecLabel[sec] ?? sec} belum bisa diisi dari HP. Isi lewat web dulu.';
          setState(() => _err = msg);
          return (draft: null, err: msg);
        }
        old.sections = {...old.sections, sec};
        _initRows(old, sec);
        await _save(old);
      } else {
        _initRows(old, sec);
      }
      return (draft: old, err: null);
    }
    final d = MonevDraft.create(kb, today: _today, gapVersion: widget.gap?.versionNo ?? 0);
    if (date.isNotEmpty && date.compareTo(_today) <= 0) d.date = d.lp.date = d.lt.date = d.vt.date = date;
    final ok = [for (final s in kb.avail) if (monevSupported.contains(s) && (s != 'gap' || widget.gap != null)) s];
    final pre = {for (final s in preset) if (ok.contains(s)) s};
    // Owner 2026-11-18: modul yang dipilih petugas di hub MENENTUKAN bagian yang dibuka.
    // Sebelumnya `pre` dari hub selalu kosong (`sections: const []`) lalu jatuh ke `ok.take(1)`,
    // jadi tap "Lubang tanam" membuka "Persiapan lahan". Pilihan petugas dibuang di sini.
    if (sec != null && sec.isNotEmpty) {
      if (ok.contains(sec)) {
        d.sections = {sec};
        _initRows(d, sec);
      } else {
        // Bagian ini tidak tersedia untuk kebun/stream ini. Beri tahu apa adanya, jangan diam-diam
        // membuka bagian lain — itu yang bikin petugas mengira pilihannya diabaikan.
        final whyNot = !(kb.avail.contains(sec))
            ? 'Bagian ${monevSecLabel[sec] ?? sec} tidak ada untuk stream ${kb.stream}.'
            : !monevSupported.contains(sec)
                ? 'Bagian ${monevSecLabel[sec] ?? sec} belum bisa diisi dari HP. Isi lewat web dulu.'
                : 'Bagian ${monevSecLabel[sec] ?? sec} butuh paket GAP yang belum ada di HP.';
        setState(() => _err = whyNot);
        return (draft: null, err: whyNot);
      }
    } else {
      d.sections = pre.isNotEmpty ? pre : ok.take(1).toSet();
    }
    final miss = [for (final s in preset) if (!ok.contains(s)) monevSecLabel[s] ?? s];
    if (miss.isNotEmpty) setState(() => _msg = 'Bagian ${miss.join(', ')} tidak tersedia di HP untuk kebun ini.');
    return (draft: d, err: null);
  }

  /// Unduh master (item/satuan/produk/tim) lalu kirim antrean. Gagal jaringan: pakai data HP.
  Future<void> _refresh() async {
    final api = widget.api;
    if (api == null || _busy) return;
    setState(() { _busy = true; _err = ''; });
    try {
      final m = await fetchMonevMaster(api, widget.user.id, now: _now);
      await _ms.writeMaster(m);
      final x = await fetchExtMaster(api);
      await _ms.writeExt(x);
      if (mounted) setState(() { _master = m; _ext = x; });
      await _flush();
    } on ApiUnauthorized {
      if (mounted) setState(() => _err = 'Sesi login habis. Login ulang dari beranda; draft tetap aman.');
    } on ApiException catch (e) {
      if (mounted) {
        setState(() => _err = e is ApiOffline
            ? 'Belum tersambung ke server. Draft tetap tersimpan di HP.'
            : 'Data master gagal diperbarui: ${e.message}');
      }
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  /// Unduh master SEBELUM form dibuka, dengan batas waktu keras.
  ///
  /// Kenapa: `_init` sengaja membuka form dulu lalu memperbarui master "di latar belakang". Saat
  /// tidak ada sinyal, form terlanjur terbuka dengan `_master == null` sehingga tombol simpan
  /// menolak dengan "Data master belum terunduh" — padahal master SUDAH ada di HP dari kunjungan
  /// sebelumnya (laporan owner 2026-11-23: "padahal statusnya udah semua, peta offline juga udah").
  /// Jadi: coba baca dari HP dulu (selalu berhasil, tanpa jaringan), lalu coba segarkan dari server
  /// dengan tenggat — lewat tenggat, pakai yang ada di HP dan form tetap terbuka.
  Future<void> _prefetchMaster() async {
    if (_master != null) return;
    final api = widget.api;
    if (api == null || _busy) return;
    final fromHp = await _ms.readMaster();
    if (fromHp != null && mounted) setState(() => _master = fromHp);
    try {
      final m = await fetchMonevMaster(api, widget.user.id, now: _now).timeout(const Duration(seconds: 12));
      final x = await fetchExtMaster(api).timeout(const Duration(seconds: 12));
      await _ms.writeMaster(m);
      await _ms.writeExt(x);
      if (mounted) setState(() { _master = m; _ext = x; });
    } catch (_) {
      // Tanpa sinyal / server lambat: master dari HP (bila ada) tetap dipakai.
    }
  }

  /// Kirim satu draft. null = diterima; pesan = ditolak server. Offline/401 dilempar.
  ///
  /// Kebun bundel (belum ada di server) tidak dikirim: bagiannya diserap ke bundel dan ikut
  /// terkirim saat "Ajukan bundel" (doc 140).
  Future<String?> _send(MonevDraft d) async {
    if (isBundleKebunId(d.kebunId)) {
      final err = await _absorbToBundle(d);
      return err; // null = masuk bundel
    }
    final svc = widget.submit;
    if (svc == null) throw const ApiOffline('Belum login');
    try {
      final up = await svc.uploadAll([for (final f in d.allFiles) (d.id, f)], widget.evidenceStore);
      await svc.submit(id: d.id, kind: 'MONEV',
          payload: d.payload(up, userId: widget.user.id, username: widget.user.username, taskId: widget.task?.taskId),
          capturedAt: d.at);
      return null;
    } on ApiOffline {
      rethrow;
    } on ApiUnauthorized {
      rethrow;
    } on ApiException catch (e) {
      return e.message;
    }
  }

  /// Serap bagian Monev ke bundel kebun baru. null = berhasil.
  Future<String?> _absorbToBundle(MonevDraft d) async {
    // `userId` diisi khusus oleh pemanggil yang butuh penyerapan; `user.id` selalu ada. Dulu hanya
    // `widget.userId` yang dipakai, sehingga dari hub kunjungan penyerapan dianggap "Belum login"
    // dan modul tidak pernah masuk bundle.
    final uid = widget.userId ?? widget.user.id;
    final bs = BundleStore(store: widget.store, userId: uid);
    final b = await bs.get(d.kebunId);
    if (b == null) return 'Bundle kebun ini tidak ditemukan di HP';
    // Unggah baru terjadi saat "Ajukan bundel" (butuh jaringan); di sini cukup tanpa attachment
    // supaya tetap jalan offline — tujuan fiturnya justru mencatat saat tidak ada sinyal.
    //
    // Tapi "tanpa attachment" tidak boleh berarti "lampiran hilang": tiap file dicatat di bundel
    // dan diberi placeholder, lalu placeholder itu dipakai di payload. Tanpa ini `lampiran` selalu
    // `[]` dan foto modul tidak pernah sampai ke server (doc 208 §M2).
    final ph = bundleAttachFiles(b, d.id, d.allFiles, store: 'evidence_monev');
    final up = {for (final f in d.allFiles) if (ph.containsKey(f.id)) f.id: {'id': ph[f.id]}};
    final payload = d.payload(up, userId: uid, username: widget.user.username);
    bundleAbsorbMonev(b, payload, now: DateTime.now().toUtc().toIso8601String());
    // Folder draft Monev diserahkan ke bundel: kalau petugas nanti menghapus draft Monev dari HP,
    // lampirannya tetap hidup sampai bundel terkirim.
    if (!b.evidenceDirs.contains(d.id)) b.evidenceDirs.add(d.id);
    await bs.put(b);
    widget.onBundleAbsorbed?.call(b.localId);
    return null;
  }

  Future<void> _flush() async {
    for (final d in [for (final x in _drafts) if (x.state == 'QUEUED') x]) {
      final err = await _send(d);
      d.state = err == null ? 'SENT' : 'REJECTED';
      d.error = err ?? '';
      await _ms.write(_drafts);
      if (mounted) setState(() {});
    }
  }

  /// Folder lampiran milik bundel yang belum terkirim (doc 208 §M2/M3).
  Future<Set<String>> _bundleDirsLive() async {
    try {
      final all = await BundleStore(store: widget.store, userId: widget.userId ?? widget.user.id).load();
      return bundleEvidenceIds(all);
    } catch (_) {
      return <String>{};
    }
  }

  /// Simpan isian ke HP diam-diam (dipanggil form setiap field berubah).
  ///
  /// Tanpa GPS dan tanpa jaringan — murni tulis draft supaya isian tidak pernah hilang walau
  /// aplikasi ditutup paksa. Tidak menyentuh bundel; penyerapan tetap lewat `_save`/`_send`
  /// supaya ceklis hub dan kiriman hanya berubah saat petugas memang menyimpan.
  Future<void> _autosaveHp(MonevDraft d) async {
    d.at = _now.toUtc().toIso8601String();
    _drafts = [d, for (final x in _drafts) if (x.id != d.id) x];
    await _ms.write(_drafts);
  }

  Future<void> _save(MonevDraft d) async {
    d.at = _now.toUtc().toIso8601String();
    // Cek lokasi vs batas kebun: hanya ditandai untuk review, tidak menghalangi.
    //
    // Diberi tenggat: dulu `captureGeo` bisa menggantung (GPS belum fix / prompt izin tidak
    // dijawab) sehingga `_busy` di form tetap true dan layar terlihat "load terus" (laporan owner
    // 2026-11-23). Lokasi hanya penanda review, jadi lebih baik dilewati daripada mengunci simpan.
    if (d.state != 'SENT') {
      try {
        final g = await captureGeo(widget.location, widget.store, widget.user.id, [d.kebunId], now: () => _now)
            .timeout(const Duration(seconds: 35));
        d.geo = mergeGeo(d.geo, g);
      } catch (_) {
        // Tanpa lokasi: draft tetap tersimpan, hanya tanpa penanda geo.
      }
    }
    _drafts = [d, for (final x in _drafts) if (x.id != d.id) x];
    await _ms.write(_drafts);
    // Kebun bundel tidak punya server. Tanpa penyerapan di sini, "Simpan & kembali" hanya menulis ke
    // draft HP sehingga hub tetap menampilkan modul sebagai "belum terisi" — persis keluhan owner
    // 2026-11-18 ("ceklis kunjungan yg diisi ga kecentang"). Penyerapan dulu hanya terjadi di
    // `_send`, dan tombol Ajukan sengaja disembunyikan untuk kebun bundel, jadi modul bundel tidak
    // pernah sampai ke bundel sama sekali.
    if (isBundleKebunId(d.kebunId)) {
      final err = await _absorbToBundle(d);
      if (err != null) throw StateError(err);
    }
  }

  /// Dari form: simpan + kirim. Return pesan tolak (form tetap terbuka) atau null.
  Future<String?> _submit(MonevDraft d) async {
    await _save(d);
    try {
      final err = await _send(d);
      if (err != null) {
        d.state = 'REJECTED';
        d.error = err;
        await _ms.write(_drafts);
        setState(() {});
        return err;
      }
      d.state = 'SENT';
      d.error = '';
      await _ms.write(_drafts);
      setState(() => _msg = 'Monev ${d.kebunLabel} terkirim. ${kirimHint('MONEV')}');
      return null;
    } on ApiException catch (e) {
      d.state = 'QUEUED';
      await _ms.write(_drafts);
      setState(() => _msg = e is ApiUnauthorized
          ? 'Sesi login habis. Monev disimpan di HP, login ulang lalu buka Monev lagi.'
          : 'Monev ${d.kebunLabel} disimpan di HP, dikirim otomatis saat ada sinyal.');
      return null;
    }
  }

  Future<void> _delete(MonevDraft d) async {
    // Kebun bundel: isi modul sudah diserap ke bundel (doc 156), jadi menghapus draft saja tidak
    // mengubah apa pun di hub — bagiannya tetap tercentang. Hapus juga bagiannya dari bundel.
    if (isBundleKebunId(d.kebunId)) {
      final blocker = await _bundleDeleteBlocker(d.kebunId);
      if (blocker != null) {
        setState(() => _msg = blocker);
        return;
      }
      final uid = widget.userId ?? widget.user.id;
      final bs = BundleStore(store: widget.store, userId: uid);
      final b = await bs.get(d.kebunId);
      if (b != null) {
        // Pakai `sections` (pilihan mentah petugas) — BUKAN `activeSections`, karena itu irisan
        // dengan `monevAvail[stream]`. Untuk kebun bundel irisan itu bisa kosong (stream bundle
        // diturunkan dari tahun tanam, isi bundle bisa dari bagian lain), sehingga tidak ada satu
        // pun kunci yang dihapus dan bundel tetap utuh — inilah sebab "masih belum bisa hapus".
        for (final s in {...d.sections, ...d.activeSections}) {
          bundleRemoveSection(b, s);
        }
        await bs.put(b);
      }
    }
    _drafts = [for (final x in _drafts) if (x.id != d.id) x];
    await _ms.write(_drafts);
    await widget.evidenceStore.removeOrphans({
      for (final x in _drafts) x.id,
      ...await _bundleDirsLive(),
    });
    setState(() => _msg = 'Draft dihapus');
  }

  /// Bundel yang sudah masuk NocoBase tidak boleh dihapus dari HP (owner 2026-11-19).
  Future<String?> _bundleDeleteBlocker(String kebunId) async {
    final uid = widget.userId ?? widget.user.id;
    final b = await BundleStore(store: widget.store, userId: uid).get(kebunId);
    return b == null ? null : bundleDeleteBlocker(b);
  }

  /// Riwayat dampingan + baris tanda terima kebun: unduh bila online (disimpan di HP), selain itu pakai simpanan.
  Future<KebunExt?> _kebunExt(String kebunId) async {
    final api = widget.api, x = _ext;
    if (api != null && x != null) {
      try {
        final r = await Future.wait([fetchDmpHist(api, kebunId, x), fetchUtilLines(api, kebunId)]);
        final k = KebunExt(hist: r[0] as DmpHist, lines: r[1] as List<UtilLine>, at: _now.toUtc().toIso8601String());
        await _ms.writeKebun(kebunId, k);
        return k;
      } on ApiException catch (_) {
        // offline / gagal: pakai data HP
      }
    }
    return _ms.readKebun(kebunId);
  }

  /// Data LP/LT/VT kebun Development: unduh bila online (disimpan di HP), selain itu pakai simpanan.
  Future<DevMeta?> _devMeta(String kebunId) async {
    final api = widget.api;
    if (api != null) {
      try {
        final m = await fetchDevMeta(api, kebunId);
        await _ms.writeDev(kebunId, m);
        return m;
      } on ApiException catch (_) {
        // offline / gagal: pakai data HP
      }
    }
    return _ms.readDev(kebunId);
  }

  /// Wrapper mode: halaman ini dibuka HANYA untuk membungkus form satu kebun (dari Peta kebun atau
  /// hub kunjungan). Setelah form selesai, pembungkusnya ditutup supaya pemanggil terlihat lagi.
  bool get _wrapper => widget.task == null && widget.kebunId != null;

  Future<bool> _open(MonevDraft d, {String? only}) async {
    final k = widget.kebun.where((x) => x.id == d.kebunId).firstOrNull;
    final ro = d.state == 'SENT' || d.state == 'QUEUED';
    final kx = ro ? await _ms.readKebun(d.kebunId) : await _kebunExt(d.kebunId);
    // Owner 2026-11-16: LT/LP/VT dibuka untuk semua stream, jadi DevMeta (riwayat ukur + titik VT)
    // diambil untuk stream apa pun yang punya bagian lp/lt/vt — bukan hanya DEVELOPMENT.
    final needDev = d.sections.any((s) => s == 'lp' || s == 'lt' || s == 'vt') || d.stream == 'DEVELOPMENT';
    final dev = !needDev ? null : ro ? await _ms.readDev(d.kebunId) : await _devMeta(d.kebunId);
    if (!mounted) return false;
    // Kebun bundel yang sudah diajukan: hapus draft dimatikan (owner 2026-11-19).
    String? delBlocker;
    if (isBundleKebunId(d.kebunId)) {
      delBlocker = await _bundleDeleteBlocker(d.kebunId);
    }
    if (!mounted) return false;
    final done = await Navigator.push(context, MaterialPageRoute(builder: (_) => MonevForm(
      inspectionApi:widget.enableInspection?widget.api:null,
      inspectionStore: widget.store,
      draft: d, kebun: k, master: _master, gap: widget.gap, today: _today, user: widget.user, ext: _ext, kx: kx, dev: dev,
      location: widget.location, mapTiles: widget.mapTiles, neighbors: _neighbors,
      picker: widget.picker, evidenceStore: widget.evidenceStore, onSave: _save,
      onAutosave: _autosaveHp,
      onSubmit: widget.submit == null ? null : _submit, onDelete: _delete,
      deleteBlocker: delBlocker,
      // Modul tunggal: dari hub kunjungan, petugas sudah memilih satu modul.
      only: only,
    )));
    if (!mounted) return false;
    return done == true;
  }

  Future<void> _new() async {
    final lim = monevHpStreamGate && monevLimited(widget.user.roles);
    final m = _master;
    final id = await pickKebun(context, rowKey: (id) => 'monevKebun_$id', queryKey: const Key('monevKebunSearch'),
      distances: kebunDistances(widget.store, widget.user.id, widget.location),
      items: [
        for (final k in widget.kebun)
          KebunPickItem.fromLabel(k.id, k.label, stream: k.stream, why:
              m != null && !monevStreamOk(k.streamCurrent, m.team, lim)
                  ? (m.team == null ? 'Anda belum masuk tim stream' : 'Di luar stream tim Anda')
                  : k.avail.isEmpty ? 'Belum ada bagian Monev untuk stream ini'
                  : !k.avail.any(monevSupported.contains) ? 'Bagian stream ini diisi lewat web' : ''),
      ],
    );
    final k = widget.kebun.where((x) => x.id == id).firstOrNull;
    if (k == null || !mounted) return;

    // Owner 2026-11-18: modul dipilih SEBELUM form, bukan lewat chip di dalam form. Kalau tidak,
    // petugas memilih bagian lalu diminta memilih lagi hal yang sama — dan pilihannya hilang di
    // tengah jalan (form selalu jatuh ke bagian pertama).
    final ok = [for (final s in k.avail) if (monevSupported.contains(s) && (s != 'gap' || widget.gap != null)) s];
    if (ok.isEmpty) {
      setState(() => _err = 'Belum ada modul yang bisa diisi dari HP untuk kebun ini.');
      return;
    }
    final sudah = _drafts
        .where((d) => d.kebunId == k.id && d.date == _today && (d.state == 'DRAFT' || d.state == 'REJECTED'))
        .expand((d) => d.sections)
        .toSet();
    final pick = await Navigator.push<String>(context, MaterialPageRoute(builder: (_) => ModulPickPage(
      title: 'Mau isi modul apa?',
      subtitle: '${k.label} · ${k.stream}',
      items: [
        for (final s in ok)
          ModulPick(key: s, filled: sudah.contains(s), note: sudah.contains(s) ? 'Sudah ada isinya hari ini · tap untuk lanjut' : 'Belum diisi hari ini'),
        for (final s in k.avail)
          if (!monevSupported.contains(s))
            ModulPick(key: s, disabled: true, note: 'Diisi lewat web'),
      ],
    )));
    if (pick == null || !mounted) return;
    final r = await _draftFor(k.id, _today, const [], section: pick);
    if (r.draft == null || !mounted) return;
    final done = await _open(r.draft!, only: pick);
    // Kunjungan baru dari Home: begitu modul selesai, langsung tawarkan modul berikutnya —
    // pemilihan modul ini memang pintu masuknya, jadi tidak perlu kembali ke daftar lalu "Kunjungan baru".
    if (done && mounted) setState(() {});
  }

  @override
  Widget build(BuildContext context) {
    final list = [..._drafts]..sort((a, b) => b.at.compareTo(a.at));
    return Scaffold(
      appBar: AppBar(title: const Text('Monev'), actions: [
        IconButton(key: const Key('monevRefresh'), tooltip: 'Perbarui', onPressed: _busy || widget.api == null ? null : _refresh,
            icon: _busy ? const SizedBox(width: 18, height: 18, child: CircularProgressIndicator(strokeWidth: 2))
                : const Icon(Icons.sync)),
      ]),
      // Saat membuka form kebun tertentu, tombol "Kunjungan baru" disembunyikan: tidak relevan dan
      // itulah yang bikin user mengira harus mengulang pilih kebun.
      floatingActionButton: _canMonev && !_loading && !_opening
          ? FloatingActionButton.extended(key: const Key('monevNew'), onPressed: _new,
              icon: const Icon(Icons.add_location_alt_outlined), label: const Text('Kunjungan baru'))
          : null,
      body: RefreshIndicator(
        onRefresh: _refresh,
        child: ListView(key: const Key('monevList'), padding: const EdgeInsets.only(bottom: 96), children: [
          if (!_canMonev) _banner('Peran Anda hanya bisa melihat Monev.', key: const Key('monevNoRole')),
          if (_err.isNotEmpty) _banner(_err, bad: true, key: const Key('monevError')),
          if (_msg.isNotEmpty) _banner(_msg, ok: true, key: const Key('monevMsg')),
          if (_master == null && !_loading && _err.isEmpty && widget.api != null)
            _banner('Data master belum terunduh. Tarik ke bawah saat ada sinyal.'),
          if (_loading || _opening)
            Padding(
              key: const Key('monevOpening'),
              padding: const EdgeInsets.all(40),
              child: Column(mainAxisSize: MainAxisSize.min, children: [
                const CircularProgressIndicator(),
                if (_opening) const Padding(
                  padding: EdgeInsets.only(top: 12),
                  child: Text('Membuka kunjungan kebun ini…',
                      style: TextStyle(fontSize: 12.5, color: KC.muted), textAlign: TextAlign.center)),
              ]),
            )
          else if (list.isEmpty)
            _empty()
          else
            for (final d in list) _card(d),
        ]),
      ),
    );
  }

  Widget _empty() => Padding(
    key: const Key('monevEmpty'),
    padding: const EdgeInsets.fromLTRB(30, 40, 30, 30),
    child: Column(children: [
      const Icon(Icons.agriculture_outlined, size: 44, color: Color(0xFF9FD3B4)),
      const SizedBox(height: 8),
      Text(widget.kebun.isEmpty ? noKebunText(widget.user.kampungId).$1 : 'Belum ada kunjungan',
          style: const TextStyle(fontSize: 15, fontWeight: FontWeight.w700, color: KC.text)),
      const SizedBox(height: 6),
      Text(widget.kebun.isEmpty ? noKebunText(widget.user.kampungId).$2
          : 'Ketuk "Kunjungan baru" untuk mencatat Monev kebun.',
          textAlign: TextAlign.center, style: const TextStyle(fontSize: 13, color: KC.muted)),
      if (_err.isNotEmpty && widget.api != null) ...[
        const SizedBox(height: 12),
        OutlinedButton(key: const Key('monevRetry'), onPressed: _refresh, child: const Text('Coba lagi')),
      ],
    ]),
  );

  Widget _banner(String text, {bool bad = false, bool ok = false, Key? key}) => Container(
    key: key,
    margin: const EdgeInsets.fromLTRB(14, 10, 14, 0),
    padding: const EdgeInsets.all(12),
    decoration: BoxDecoration(color: bad ? KC.errorSoft : ok ? KC.greenSoft : KC.warnSoft,
        borderRadius: BorderRadius.circular(12)),
    child: Text(text, style: TextStyle(fontSize: 13, color: bad ? KC.error : KC.text)),
  );

  Widget _card(MonevDraft d) {
    final (label, tone) = switch (d.state) {
      'SENT' => ('Terkirim', PillTone.ok),
      'QUEUED' => ('Menunggu kirim', PillTone.warn),
      'REJECTED' => ('Perlu diperbaiki', PillTone.bad),
      _ => ('Draft', PillTone.neutral),
    };
    return InkWell(
      key: Key('monev_${d.id}'),
      onTap: () => _open(d),
      child: Container(
        margin: const EdgeInsets.fromLTRB(14, 10, 14, 0),
        padding: const EdgeInsets.fromLTRB(14, 12, 14, 12),
        decoration: BoxDecoration(color: Colors.white, borderRadius: BorderRadius.circular(14), border: Border.all(color: KC.border2)),
        child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
          Row(children: [
            Expanded(child: Text(d.kebunLabel, style: const TextStyle(fontSize: 14.5, fontWeight: FontWeight.w700, color: KC.text))),
            Pill(label, tone: tone),
          ]),
          const SizedBox(height: 4),
          Text('${d.date} · ${d.activeSections.map((s) => monevSecLabel[s]).join(', ')}',
              style: const TextStyle(fontSize: 12.5, color: KC.text2)),
          if (d.state == 'REJECTED' && d.error.isNotEmpty)
            Padding(padding: const EdgeInsets.only(top: 6),
                child: Text(d.error, key: Key('monevRej_${d.id}'), style: const TextStyle(fontSize: 12.5, color: KC.error))),
        ]),
      ),
    );
  }
}

/// Form Monev satu kebun.
class MonevForm extends StatefulWidget {
  const MonevForm({super.key, required this.draft, required this.kebun, required this.master, required this.gap,
      required this.today, required this.user, required this.picker, required this.evidenceStore, required this.onSave,
      required this.onSubmit, required this.onDelete, this.deleteBlocker, this.ext, this.kx, this.dev, this.location = const GeolocatorSource(),
      this.mapTiles = true, this.neighbors = const [], this.only, this.onAutosave,this.inspectionApi, this.inspectionStore});
  final NocoApi? inspectionApi;
  final DraftStore? inspectionStore;
  /// Modul tunggal yang dibuka (mis. `lt`). Bila diisi: hanya bagian ini yang ditampilkan, tanpa
  /// langkah "Umum", tanpa stepper, tanpa chip "Bagian yang diisi" — karena petugas sudah memilih
  /// modulnya di hub kunjungan (owner 2026-11-18).
  final String? only;
  /// Boundary kebun lain (peta lubang tanam).
  final List<KebunGeo> neighbors;
  /// Data LP/LT/VT kebun Development (P1d).
  final DevMeta? dev;
  final LocationSource location;
  final bool mapTiles;
  final MonevDraft draft;
  /// Master dampingan/pemanfaatan + data kebun (riwayat dampingan, baris tanda terima).
  final ExtMaster? ext;
  final KebunExt? kx;
  final MonevKebun? kebun;
  final MonevMaster? master;
  final GapPackage? gap;
  final String today;
  final SessionUser user;
  final EvidencePicker picker;
  final EvidenceStore evidenceStore;
  final Future<void> Function(MonevDraft) onSave;
  final Future<String?> Function(MonevDraft)? onSubmit;
  final Future<void> Function(MonevDraft) onDelete;
  /// Simpan diam-diam ke HP setiap kali isian berubah (tanpa GPS/jaringan). `null` = matikan.
  final Future<void> Function(MonevDraft)? onAutosave;
  /// Alasan hapus draft dimatikan (`null` = boleh). Diisi untuk kebun bundel yang sudah masuk
  /// NocoBase: pengajuannya sudah ada di server, jadi menghapus di HP akan menyesatkan.
  final String? deleteBlocker;
  @override
  State<MonevForm> createState() => _MonevFormState();
}

class _MonevFormState extends State<MonevForm> {
  MonevDraft get d => widget.draft;
  bool _busy = false, _picking = false, _tried = false;
  String _msg = '', _serverErr = '';
  Timer? _autosaveTimer;

  bool get _ro => d.state == 'SENT' || d.state == 'QUEUED';
  /// Draft dari versi GAP lama tetap boleh dikirim (doc 111 §3), selama paket versi itu masih ada di HP.
  GapPackage? get _pkg => widget.gap != null && widget.gap!.versionNo == d.gapVersion ? widget.gap : null;
  List<GapParam> get _params => _pkg?.paramsFor(d.gapScope) ?? const [];

  Map<String, String> get _errs => monevValidate(d, widget.today, params: _params, minFill: _pkg?.formula.minFill ?? 0,
      gapVersion: d.gapVersion, master: widget.master, ext: widget.ext, kx: widget.kx, dev: widget.dev);

  /// Modul tunggal (dari hub kunjungan): hanya bagian yang dipilih, tanpa "Umum" dan tanpa stepper.
  ///
  /// Kenapa tanpa "Umum": tanggal mengikuti tanggal kunjungan (sudah ditentukan saat modul dibuka) dan
  /// catatan ikut ke modulnya masing-masing — owner 2026-11-18: "tanggal + catatan ikut di tiap modul".
  bool get _solo => widget.only != null && widget.only!.isNotEmpty;

  @override
  void initState() {
    super.initState();
    _serverErr = d.state == 'REJECTED' ? d.error : '';
  }

  @override
  void dispose() {
    // Perubahan terakhir yang masih di dalam debounce harus ikut tersimpan; kalau timer hanya
    // dibatalkan, ketikan beberapa ratus milidetik terakhir hilang saat petugas menekan kembali.
    if (_autosaveTimer?.isActive ?? false) {
      _autosaveTimer!.cancel();
      final cb = widget.onAutosave;
      if (cb != null && !_ro) cb(d);
    }
    super.dispose();
  }

  void _set(VoidCallback f) {
    setState(() {
      f();
      if (d.state == 'REJECTED') d.state = 'DRAFT';
    });
    _autosave();
  }

  /// Simpan otomatis setiap perubahan isian (debounce 700 ms).
  ///
  /// Kenapa: `_set` dulu hanya `setState`, jadi isian modul baru ditulis ke HP saat tombol
  /// "Simpan" ditekan. Petugas yang keluar aplikasi, aplikasi di-kill OS, atau menekan kembali
  /// kehilangan semua isian dan harus mengulang dari nol — persis keluhan owner 2026-11-23
  /// ("field-field di lubang tanam keulang terus"). Autosave menulis ke HP saja (tanpa jaringan,
  /// tanpa GPS) supaya tidak memperlambat form.
  void _autosave() {
    final cb = widget.onAutosave;
    if (cb == null || _ro) return;
    _autosaveTimer?.cancel();
    _autosaveTimer = Timer(const Duration(milliseconds: 700), () async {
      try {
        await cb(d);
      } catch (_) {
        // Autosave gagal tidak boleh mengganggu form; "Simpan" tetap jalur resmi.
      }
    });
  }

  Future<void> _saveOnly() async {
    setState(() { _busy = true; _msg = 'Menyimpan & mengecek lokasi…'; });
    await widget.onSave(d);
    if (mounted) setState(() { _busy = false; _msg = 'Draft tersimpan di HP'; });
  }

  /// Simpan modul lalu kembali. Validasi TIDAK memblokir: modul boleh disimpan setengah jadi dan
  /// dilanjutkan nanti — sama seperti "Simpan draft" di layar lain. Yang menghalangi hanya pengajuan.
  ///
  /// Layar pemanggil (hub) memuat ulang status setelah ini, jadi petugas langsung melihat modulnya
  /// berubah jadi "terisi" tanpa perlu menekan back sendiri.
  Future<void> _soloDone() async {
    setState(() => _busy = true);
    try {
      await widget.onSave(d);
      if (mounted) Navigator.pop(context, true);
    } catch (e) {
      if (mounted) setState(() { _busy = false; _msg = 'Gagal menyimpan di HP: $e'; });
    }
  }

  /// Konfirmasi sebelum menghapus — owner 2026-11-19: "gada konfirmasinya kalo mau hapus. harusnya ada."
  ///
  /// Kalau bundel sudah masuk NocoBase, dialognya berubah jadi pemberitahuan saja: tidak ada tombol
  /// Hapus, dan alasannya terbaca. Tombol yang diam saja saat diketuk terasa seperti aplikasi rusak.
  Future<void> _confirmDelete(BuildContext context, MonevDraft d) async {
    final blocker = widget.deleteBlocker;
    if (blocker != null) {
      await showDialog<void>(context: context, builder: (c) => AlertDialog(
        title: const Text('Tidak bisa dihapus'),
        content: Text(blocker),
        actions: [TextButton(onPressed: () => Navigator.pop(c), child: const Text('Mengerti'))],
      ));
      return;
    }
    final n = d.evidence.length;
    final ok = await showDialog<bool>(context: context, builder: (c) => AlertDialog(
      title: const Text('Hapus draft ini?'),
      content: Text('${monevSecLabel[widget.only] ?? 'Monev'} ${d.kebunLabel}'
          '${n == 0 ? '' : ' beserta $n evidence'} dihapus dari perangkat'
          '${isBundleKebunId(d.kebunId) ? ', termasuk dari kunjungan ini' : ''}. Tidak bisa dibatalkan.'),
      actions: [
        TextButton(onPressed: () => Navigator.pop(c, false), child: const Text('Batal')),
        TextButton(key: const Key('monevConfirmDelete'), onPressed: () => Navigator.pop(c, true),
            child: const Text('Hapus')),
      ],
    ));
    if (ok != true || !context.mounted) return;
    await widget.onDelete(d);
    if (context.mounted) Navigator.pop(context);
  }

  Future<void> _send() async {
    setState(() => _tried = true);
    final e = _errs;
    final extra = <String>[
      if (widget.master == null) 'Data master belum terunduh. Kembali lalu tarik untuk memperbarui.',
      if (d.activeSections.contains('gap') && _pkg == null) 'Paket GAP v${d.gapVersion} tidak ada di HP. Hapus bagian GAP atau buat kunjungan baru.',
    ];
    if (e.isNotEmpty || extra.isNotEmpty) {
      setState(() => _msg = 'Periksa lagi: ${[...extra, ...e.values].first}');
      return;
    }
    setState(() { _busy = true; _serverErr = ''; });
    final err = await widget.onSubmit!(d);
    if (!mounted) return;
    setState(() => _busy = false);
    if (err != null) {
      setState(() => _serverErr = err);
    } else {
      Navigator.pop(context);
    }
  }

  Future<void> _addEvidence({required bool camera}) async {
    setState(() => _picking = true);
    try {
      final room = monevEvMax - d.evidence.length;
      final picked = camera ? [?await widget.picker.camera()] : await widget.picker.files(max: room);
      var added = 0;
      String last = '';
      for (final p in picked) {
        try {
          final f = validateEvidence(rawName: p.name, bytes: p.bytes, existing: d.evidence,
              source: camera ? 'camera' : 'file', maxFiles: monevEvMax, maxDokumentasi: monevEvMax);
          await widget.evidenceStore.put(d.id, f, p.bytes);
          _set(() => d.evidence = [...d.evidence, f]);
          added++;
        } on EvidenceRejected catch (x) {
          last = x.message;
        }
      }
      if (mounted) setState(() => _msg = last.isNotEmpty ? last : added > 0 ? '$added evidence ditambah' : '');
    } catch (_) {
      if (mounted) setState(() => _msg = camera ? 'Kamera tidak bisa dibuka' : 'File tidak bisa dibuka');
    } finally {
      if (mounted) setState(() => _picking = false);
    }
  }

  /// Langkah form: umum → bagian aktif (urutan web) → evidence & kirim.
  ///
  /// Mode modul tunggal (dari hub): hanya bagian itu + "kirim". Tidak ada "umum" (tanggal & catatan
  /// sudah ikut ke modulnya) dan tidak ada bagian lain — pilihan petugas di hub menentukan isi form.
  List<String> get _steps => _solo
      ? [widget.only!]
      : ['umum', for (final s in const ['gap', 'req', 'yield', 'dmp', 'vt', 'lt', 'lp', 'util'])
          if (d.activeSections.contains(s)) s, 'kirim'];
  static const _stepLabel = {
    'umum': 'Umum', 'gap': 'GAP', 'req': 'Bantuan', 'yield': 'Panen', 'dmp': 'Dampingan', 'vt': 'Tertanam',
    'lt': 'Lubang', 'lp': 'Lahan', 'util': 'Manfaat', 'kirim': 'Ajukan',
  };
  int _step = 0;
  final Set<String> _visited = {};

  /// Error validasi → langkah.
  static String _stepOfErr(String k) {
    for (final s in const ['gap', 'req', 'yield', 'dmp', 'util', 'vt', 'lt', 'lp']) {
      if (k == s || k.startsWith('${s}_') || k.startsWith(s)) return s;
    }
    if (k.startsWith('yld')) return 'yield';
    if (k == 'evidence') return 'kirim';
    return 'umum';
  }

  StepState2 _state(String id, Map<String, String> errs) {
    final bad = errs.keys.any((k) => _stepOfErr(k) == id);
    if (id == 'kirim') return StepState2.none;
    if (!_tried && !_visited.contains(id)) return StepState2.none;
    return bad ? StepState2.warn : StepState2.ok;
  }

  void _go(int j) {
    final st = _steps;
    if (j < 0 || j >= st.length) return;
    setState(() { _visited.add(st[_step.clamp(0, st.length - 1)]); _step = j; });
  }

  @override
  Widget build(BuildContext context) {
    final k = widget.kebun;
    final avail = monevAvail[d.stream] ?? const <String>[];
    final steps = _steps;
    if (_step >= steps.length) _step = steps.length - 1;
    final id = steps[_step];
    final all = _errs;
    final e = _tried || _visited.contains(id) ? all : const <String, String>{};
    final last = _step == steps.length - 1;

    /// Kepala modul tunggal: modul apa, kebun mana, tanggal berapa, dan catatannya.
    /// Owner 2026-11-18: "tanggal + catatan ikut di tiap modul" — jadi keduanya ada di sini,
    /// bukan di langkah "Umum" yang terpisah.
    Widget soloHead() => FormCard(child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
      Row(children: [
        Expanded(child: Text(monevSecLabel[widget.only] ?? widget.only!,
            style: const TextStyle(fontSize: 15, fontWeight: FontWeight.w700, color: KC.text))),
      ]),
      const SizedBox(height: 2),
      Text('${d.stream} · ${k?.label ?? d.kebunLabel}',
          style: const TextStyle(fontSize: 12, color: KC.text2)),
      const SizedBox(height: 12),
      const FieldLabel('Tanggal', required: true),
      KDateField(key: const Key('monevDate'), value: d.date, last: widget.today, enabled: !_ro,
          onChanged: (v) => _set(() => d.date = v)),
      if (e['date'] != null) Hint(e['date']!, color: KC.error),
      const SizedBox(height: 12),
      const FieldLabel('Catatan modul', optional: true),
      TextFormField(key: const Key('monevNote'), initialValue: d.catatan, enabled: !_ro, minLines: 1, maxLines: 3,
          maxLength: monevLen.catatan, onChanged: (v) => _set(() => d.catatan = v),
          decoration: const InputDecoration(hintText: 'Catatan untuk modul ini')),
    ]));

    Widget content() => switch (id) {
      'umum' => FormCard(child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
          Text('${d.stream} · ${k?.label ?? d.kebunLabel}', style: const TextStyle(fontSize: 12.5, color: KC.text2)),
          const SizedBox(height: 10),
          const FieldLabel('Tanggal Monev', required: true),
          KDateField(key: const Key('monevDate'), value: d.date, last: widget.today, enabled: !_ro,
              onChanged: (v) => _set(() => d.date = v)),
          if (e['date'] != null) Hint(e['date']!, color: KC.error),
          const SizedBox(height: 12),
          const FieldLabel('Bagian yang diisi', required: true),
          Wrap(spacing: 8, runSpacing: 4, children: [
            // web B9: VT hanya ditawarkan bila masih ada bibit diterima yang belum tercatat
            for (final s in avail)
              if (s != 'vt' || widget.dev == null || widget.dev!.open.isNotEmpty || d.sections.contains('vt'))
              FilterChip(
                key: Key('monevSec_$s'),
                label: Text(monevSecLabel[s]!),
                selected: d.sections.contains(s),
                onSelected: _ro || !monevSupported.contains(s) || (s == 'gap' && widget.gap == null && !d.sections.contains(s))
                    ? null : (on) => _set(() {
                        d.sections = on ? {...d.sections, s} : ({...d.sections}..remove(s));
                        if (on && s == 'req' && d.req.isEmpty) d.req = [MonevReq()];
                        if (on && s == 'yield' && d.yld.isEmpty && widget.master != null) d.yld = [monevNewYield(widget.master!, d.date)];
                      }),
              ),
          ]),
          if (avail.any((s) => !monevSupported.contains(s)))
            Hint('${avail.where((s) => !monevSupported.contains(s)).map((s) => monevSecLabel[s]).join(', ')}: isi lewat web dulu.'),
          if (e['sections'] != null) Hint(e['sections']!, color: KC.error),
          const SizedBox(height: 12),
          const FieldLabel('Catatan Monev', optional: true),
          TextFormField(key: const Key('monevNote'), initialValue: d.catatan, enabled: !_ro, minLines: 1, maxLines: 3,
              maxLength: monevLen.catatan, onChanged: (v) => _set(() => d.catatan = v),
              decoration: const InputDecoration(hintText: 'Catatan umum kunjungan/kegiatan')),
        ])),
      'gap' => _gap(e),
      'req' => _req(e),
      'yield' => _yield(e),
      'dmp' => _dmp(e),
      'vt' || 'lt' || 'lp' => DevSections(draft: d, meta: widget.dev, today: widget.today, errs: e, ro: _ro, onChanged: _set,
          addFiles: _addDevFiles, evidenceStore: widget.evidenceStore, location: widget.location, showTiles: widget.mapTiles,
          neighbors: widget.neighbors, only: id),
      'util' => _util(e),
      _ => Column(children: [_evidence(), _summary(all)]),
    };
    return Scaffold(
      appBar: AppBar(title: Text(_solo ? (monevSecLabel[widget.only] ?? d.kebunLabel) : d.kebunLabel,
          overflow: TextOverflow.ellipsis), actions: [
        if (!_ro)
          IconButton(key: const Key('monevDelete'), tooltip: 'Hapus draft', icon: const Icon(Icons.delete_outline),
              // Dimatikan HANYA saat sedang menyimpan. Kalau bundel sudah masuk NocoBase, tombolnya
              // tetap bisa diketuk tapi hanya MENAMPILKAN alasan — tombol mati tanpa penjelasan
              // membuat petugas mengira aplikasinya rusak (owner 2026-11-19: "masih belum bisa hapus").
              onPressed: _busy ? null : () => _confirmDelete(context, d)),
      ]),
      bottomNavigationBar: SafeArea(child: Padding(
        padding: const EdgeInsets.fromLTRB(14, 8, 14, 10),
        // Mode modul tunggal: "Simpan & kembali" selalu ada, dan "Ajukan" hanya untuk kebun yang
        // sudah terdaftar (bukan bundle). Untuk bundle, pengajuan tetap lewat hub — satu bundle, satu
        // ACC — jadi tidak boleh ada tombol Ajukan yang mengirim setengah kunjungan.
        child: _solo ? Row(children: [
          Expanded(child: OutlinedButton(
            key: const Key('monevSoloDone'),
            onPressed: _busy ? null : _soloDone,
            child: _busy
                ? const SizedBox(width: 18, height: 18, child: CircularProgressIndicator(strokeWidth: 2))
                : const Text('Simpan & kembali', overflow: TextOverflow.ellipsis),
          )),
          if (!_ro && widget.onSubmit != null && !isBundleKebunId(d.kebunId)) ...[
            const SizedBox(width: 10),
            Expanded(child: FilledButton(
              key: const Key('monevSend'),
              onPressed: _busy ? null : _send,
              child: _busy
                  ? const SizedBox(width: 18, height: 18, child: CircularProgressIndicator(strokeWidth: 2, color: Colors.white))
                  : const Text('Ajukan'),
            )),
          ],
        ]) : Row(children: [
          if (_step > 0) ...[
            IconButton.outlined(key: const Key('monevBack'), tooltip: 'Kembali', onPressed: () => _go(_step - 1),
                icon: const Icon(Icons.arrow_back)),
            const SizedBox(width: 8),
          ],
          if (!_ro) Expanded(child: OutlinedButton(key: const Key('monevSave'), onPressed: _busy ? null : _saveOnly,
              child: const Text('Simpan draft'))),
          if (!last) ...[
            const SizedBox(width: 10),
            Expanded(child: FilledButton(key: const Key('monevNext'), onPressed: () => _go(_step + 1),
                child: Text('Lanjut · ${_stepLabel[steps[_step + 1]]}', overflow: TextOverflow.ellipsis))),
          ] else if (!_ro && widget.onSubmit != null) ...[
            const SizedBox(width: 10),
            Expanded(child: FilledButton(key: const Key('monevSend'), onPressed: _busy ? null : _send,
                child: _busy ? const SizedBox(width: 18, height: 18, child: CircularProgressIndicator(strokeWidth: 2, color: Colors.white))
                    : const Text('Ajukan'))),
          ],
        ]),
      )),
      body: Column(children: [
        // Mode modul tunggal tidak menampilkan stepper: tidak ada langkah lain yang perlu ditunjukkan,
        // dan stepper itulah yang membuat form terasa seperti wadah besar, bukan satu modul.
        if (!_solo)
          KStepper(labels: [for (final s in steps) _stepLabel[s]!], ids: steps, current: _step, onTap: _go,
              states: [for (final s in steps) _state(s, all)]),
        if (!_solo) const Divider(height: 1, color: KC.border2),
        Expanded(child: ListView(key: const Key('monevForm'), padding: const EdgeInsets.only(bottom: 24), children: [
          if (_ro) _note(d.state == 'SENT' ? 'Sudah terkirim dan diterapkan server. Perubahan lanjutan lewat web.'
              : 'Menunggu dikirim saat ada sinyal.', ok: d.state == 'SENT'),
          if (_serverErr.isNotEmpty) _note('Ditolak server: $_serverErr', bad: true, key: const Key('monevServerErr')),
          if (k == null) _note('Kebun ini tidak ada lagi di data HP. Draft tetap bisa dikirim; server memeriksa ulang.'),
          if (_msg.isNotEmpty) _note(_msg, key: const Key('monevFormMsg')),
          if (d.geo != null && (id == 'umum' || _solo)) _note(geoLabel(d.geo).text, ok: geoLabel(d.geo).ok, key: const Key('monevGeo')),
          if (_solo) soloHead(),
          content(),
          // Mode modul tunggal tidak punya langkah "kirim" terpisah, jadi evidence ada di layar yang
          // sama. Tanpa ini foto tidak bisa ditambahkan sama sekali di mode modul.
          if (_solo) _evidence(),
        ])),
      ]),
    );
  }

  /// Ringkasan di langkah terakhir: bagian yang masih perlu dilengkapi.
  Widget _summary(Map<String, String> all) {
    final steps = _steps;
    final bad = <String, List<String>>{};
    for (final en in all.entries) {
      (bad[_stepOfErr(en.key)] ??= []).add(en.value);
    }
    return FormCard(key: const Key('monevSummary'), child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
      _title('Ringkasan', bad.isEmpty ? 'Semua bagian lengkap. Siap dikirim.' : 'Masih ada yang perlu dilengkapi'),
      for (var j = 0; j < steps.length; j++)
        ListTile(
          key: Key('monevSum_${steps[j]}'), dense: true, contentPadding: EdgeInsets.zero,
          leading: Icon(bad.containsKey(steps[j]) ? Icons.error_outline : Icons.check_circle_outline,
              color: bad.containsKey(steps[j]) ? KC.warn : KC.green),
          title: Text(steps[j] == 'umum' ? 'Umum' : steps[j] == 'kirim' ? 'Evidence kegiatan'
              : monevSecLabel[steps[j]] ?? steps[j]),
          subtitle: bad[steps[j]] == null ? null
              : Text(bad[steps[j]]!.map((m) => '· $m').join('\n'), style: const TextStyle(fontSize: 12)),
          trailing: j == steps.length - 1 ? null : TextButton(onPressed: () => _go(j), child: const Text('Buka')),
        ),
      const SizedBox(height: 8),
    ]));
  }

  Widget _note(String t, {bool bad = false, bool ok = false, Key? key}) => Container(
    key: key,
    margin: const EdgeInsets.fromLTRB(14, 10, 14, 0),
    padding: const EdgeInsets.all(12),
    decoration: BoxDecoration(color: bad ? KC.errorSoft : ok ? KC.greenSoft : KC.warnSoft, borderRadius: BorderRadius.circular(12)),
    child: Text(t, style: TextStyle(fontSize: 13, color: bad ? KC.error : KC.text)),
  );

  Widget _title(String t, [String sub = '']) => Padding(
    padding: const EdgeInsets.only(bottom: 8),
    child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
      Text(t, style: const TextStyle(fontSize: 15, fontWeight: FontWeight.w700, color: KC.text)),
      if (sub.isNotEmpty) Text(sub, style: const TextStyle(fontSize: 12, color: KC.muted)),
    ]),
  );

  Widget _gap(Map<String, String> e) {
    final pkg = _pkg;
    if (pkg == null) {
      return FormCard(child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
        _title('Assessment GAP'),
        Text('Draft ini memakai GAP v${d.gapVersion}, paketnya tidak ada lagi di HP. Matikan bagian GAP '
            'atau buat kunjungan baru.', style: const TextStyle(fontSize: 13, color: KC.error)),
        const SizedBox(height: 12),
      ]));
    }
    return GapAssessmentCard(
      keyPrefix: 'monev', pkg: pkg, scope: d.gapScope, version: d.gapVersion, answers: d.gapAns, ro: _ro,
      error: e['gap'],
      onSet: (pid, rid) => _set(() { if (rid == null) { d.gapAns.remove(pid); } else { d.gapAns[pid] = rid; } }),
      footer: [
        const FieldLabel('Catatan GAP', optional: true),
        TextFormField(key: const Key('monevGapNote'), initialValue: d.gapNote, enabled: !_ro, minLines: 1, maxLines: 3,
            maxLength: monevLen.gapNote, onChanged: (v) => _set(() => d.gapNote = v)),
      ],
    );
  }

  Widget _req(Map<String, String> e) {
    final m = widget.master;
    return FormCard(key: const Key('monevReq'), child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
      _title('Pengajuan bantuan', 'Item yang dibutuhkan kebun ini'),
      if (e['req'] != null) Hint(e['req']!, color: KC.error),
      if (m == null) const Hint('Data master belum terunduh.', color: KC.error),
      for (var i = 0; i < d.req.length; i++) _reqRow(i, m, e['req$i']),
      if (!_ro)
        TextButton.icon(key: const Key('monevReqAdd'), onPressed: () => _set(() => d.req = [...d.req, MonevReq()]),
            icon: const Icon(Icons.add), label: const Text('Tambah item')),
    ]));
  }

  Widget _reqRow(int i, MonevMaster? m, String? err) {
    final r = d.req[i];
    final it = m?.item(r.itemId);
    final unit = m?.unit(it?.unitId);
    return Container(
      key: Key('monevReq_$i'),
      margin: const EdgeInsets.only(bottom: 10),
      padding: const EdgeInsets.all(10),
      decoration: BoxDecoration(border: Border.all(color: err == null ? KC.border2 : KC.error), borderRadius: BorderRadius.circular(12)),
      child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
        Row(children: [
          Expanded(child: Text('Item ${i + 1}', style: const TextStyle(fontWeight: FontWeight.w600))),
          if (!_ro)
            IconButton(tooltip: 'Hapus item', icon: const Icon(Icons.close), onPressed: () => _set(() => d.req = [...d.req]..removeAt(i))),
        ]),
        KDropdown<String>(key: Key('monevReqItem_$i'), value: r.itemId, enabled: !_ro && m != null, hint: 'Pilih item',
            items: [for (final x in m?.items ?? const <MonevItem>[]) (x.id, '${x.label} · ${x.code}')],
            onChanged: (v) => _set(() { r.itemId = v; r.purpose = m?.item(v)?.seed == true ? 'SULAMAN' : null; })),
        const SizedBox(height: 8),
        Row(children: [
          Expanded(child: TextFormField(key: Key('monevReqQty_$i'), initialValue: r.qty?.toString() ?? '', enabled: !_ro,
              keyboardType: const TextInputType.numberWithOptions(decimal: true),
              onChanged: (v) => _set(() => r.qty = num.tryParse(v.replaceAll(',', '.'))),
              decoration: InputDecoration(labelText: 'Jumlah', suffixText: unit?.label ?? ''))),
        ]),
        if (it?.seed == true) ...[
          const SizedBox(height: 8),
          KDropdown<String>(key: Key('monevReqPurpose_$i'), value: r.purpose ?? 'SULAMAN', enabled: !_ro,
              items: const [('SULAMAN', 'Sulaman'), ('TANAM_BARU', 'Tanam Baru')], onChanged: (v) => _set(() => r.purpose = v)),
        ],
        const SizedBox(height: 8),
        TextFormField(key: Key('monevReqReason_$i'), initialValue: r.reason, enabled: !_ro, maxLength: monevLen.reason,
            onChanged: (v) => _set(() => r.reason = v),
            decoration: const InputDecoration(labelText: 'Alasan *', hintText: 'mis. tanaman kuning, butuh pupuk')),
        TextFormField(key: Key('monevReqNote_$i'), initialValue: r.note, enabled: !_ro, maxLength: monevLen.note,
            onChanged: (v) => _set(() => r.note = v), decoration: const InputDecoration(labelText: 'Catatan (opsional)')),
        if (err != null) Hint(err, color: KC.error),
      ]),
    );
  }

  Widget _yield(Map<String, String> e) {
    final m = widget.master;
    return FormCard(key: const Key('monevYield'), child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
      _title('Yield / panen'),
      if (e['yield'] != null) Hint(e['yield']!, color: KC.error),
      if (m == null) const Hint('Data master belum terunduh.', color: KC.error),
      for (var i = 0; i < d.yld.length; i++) _yRow(i, m, e['yld$i']),
      if (!_ro && m != null)
        TextButton.icon(key: const Key('monevYldAdd'), onPressed: () => _set(() => d.yld = [...d.yld, monevNewYield(m, d.date)]),
            icon: const Icon(Icons.add), label: const Text('Tambah catatan panen')),
    ]));
  }

  Widget _yRow(int i, MonevMaster? m, String? err) {
    final y = d.yld[i];
    return Container(
      key: Key('monevYld_$i'),
      margin: const EdgeInsets.only(bottom: 10),
      padding: const EdgeInsets.all(10),
      decoration: BoxDecoration(border: Border.all(color: err == null ? KC.border2 : KC.error), borderRadius: BorderRadius.circular(12)),
      child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
        Row(children: [
          Expanded(child: Text('Panen ${i + 1}', style: const TextStyle(fontWeight: FontWeight.w600))),
          if (!_ro)
            IconButton(tooltip: 'Hapus panen', icon: const Icon(Icons.close), onPressed: () => _set(() => d.yld = [...d.yld]..removeAt(i))),
        ]),
        KDateField(key: Key('monevYldDate_$i'), value: y.date, last: widget.today, enabled: !_ro, label: 'Tanggal panen',
            onChanged: (v) => _set(() => y.date = v)),
        const SizedBox(height: 8),
        KDropdown<String>(key: Key('monevYldType_$i'), value: y.typeId, enabled: !_ro && m != null, hint: 'Bentuk produk',
            items: [for (final x in m?.types ?? const <MonevRef>[]) (x.id, x.label)],
            onChanged: (v) => _set(() { y.typeId = v; y.unitId = m?.type(v)?.unitId ?? y.unitId; })),
        const SizedBox(height: 8),
        Row(children: [
          Expanded(child: TextFormField(key: Key('monevYldQty_$i'), initialValue: y.qty?.toString() ?? '', enabled: !_ro,
              keyboardType: const TextInputType.numberWithOptions(decimal: true),
              onChanged: (v) => _set(() => y.qty = num.tryParse(v.replaceAll(',', '.'))),
              decoration: const InputDecoration(labelText: 'Jumlah'))),
          const SizedBox(width: 8),
          Expanded(child: KDropdown<String>(key: Key('monevYldUnit_$i'), value: y.unitId, enabled: !_ro && m != null, hint: 'Satuan',
              items: [for (final x in m?.units ?? const <MonevRef>[]) (x.id, x.label)], onChanged: (v) => _set(() => y.unitId = v))),
        ]),
        TextFormField(key: Key('monevYldFreq_$i'), initialValue: y.freq, enabled: !_ro, maxLength: monevLen.freq,
            onChanged: (v) => _set(() => y.freq = v), decoration: const InputDecoration(labelText: 'Frekuensi', hintText: 'mis. 1x seminggu')),
        TextFormField(key: Key('monevYldNote_$i'), initialValue: y.note, enabled: !_ro, maxLength: monevLen.yNote,
            onChanged: (v) => _set(() => y.note = v), decoration: const InputDecoration(labelText: 'Catatan')),
        if (err != null) Hint(err, color: KC.error),
      ]),
    );
  }

  Widget _evidence() => FormCard(key: const Key('monevEvidence'), child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
    _title('Evidence kegiatan', 'Foto atau PDF, maks $monevEvMax file × 5 MB '
        '${d.activeSections.contains('dmp') ? '(wajib untuk centang pertama "Mulai berbuah")' : '(opsional)'}'),
    for (final f in d.evidence)
      ListTile(
        key: Key('monevEv_${f.id}'), dense: true, contentPadding: EdgeInsets.zero,
        leading: Icon(f.isImage ? Icons.image_outlined : Icons.picture_as_pdf_outlined),
        title: Text(f.name, overflow: TextOverflow.ellipsis),
        subtitle: Text(DocSlot.sizeLabel(f.sizeBytes)),
        onTap: () => showEvidencePreview(context, f, widget.evidenceStore.read(d.id, f).catchError((_) => null)),
        trailing: _ro ? null : IconButton(tooltip: 'Lepas ${f.name}', icon: const Icon(Icons.close),
            onPressed: () => _set(() => d.evidence = [for (final x in d.evidence) if (x.id != f.id) x])),
      ),
    if (!_ro)
      Wrap(spacing: 8, children: [
        OutlinedButton.icon(key: const Key('monevEvCamera'),
            onPressed: _picking || d.evidence.length >= monevEvMax ? null : () => _addEvidence(camera: true),
            icon: const Icon(Icons.photo_camera_outlined), label: const Text('Foto')),
        OutlinedButton.icon(key: const Key('monevEvFile'),
            onPressed: _picking || d.evidence.length >= monevEvMax ? null : () => _addEvidence(camera: false),
            icon: const Icon(Icons.attach_file), label: const Text('File')),
      ]),
    const SizedBox(height: 12),
  ]));

  /* ---------------- Aktivitas dampingan (host dmp web) ---------------- */

  int _noteRev=0;
  String _inspectionFeedback='';
  Future<void> _inspect(ExtMaster master) async{
    final api=widget.inspectionApi;
    if(_busy||_picking||_ro||api==null||api.token==null)return;
    final token=api.token;
    final draft=d;
    FocusScope.of(context).unfocus();
    final result=await Navigator.push<FieldFinding>(context,MaterialPageRoute<FieldFinding>(
      builder:(_)=>KakaoInspectionPage(api:api,
        pending: widget.inspectionStore == null ? null :
          PendingInspection(widget.inspectionStore!, widget.user.id, 'monev:${d.id}:${d.kebunId}'),
        plot:'${d.kebunLabel} · ${d.date}',
        options:[for(final pest in master.pests)(id:pest.id,label:pest.label)])));
    if(!mounted||result==null||_ro||!identical(d,draft)||api.token!=token)return;
    final u=d.dmp;
    final id=result.pestId;
    if(id!=null && widget.ext?.pest(id)==null){
      setState(()=>_inspectionFeedback='Master berubah. Pilih ulang hasil pengamatan.');
      return;
    }
    final summary=result.decision==FieldDecision.check
      ? 'Ground Check diperlukan · Indikasi AI: ${result.indication}'
      : '${result.decision==FieldDecision.accept?"Dikonfirmasi":"Dikoreksi"} · Indikasi AI: ${result.indication} · Pengamatan: ${master.pest(id!)!.label}';
    final note=appendInspectionNote(u.note,summary);
    if(note==null){
      setState(()=>_inspectionFeedback='Catatan penuh. Ringkas kondisi umum kebun sebelum menambahkan hasil. Isian belum berubah.');
      return;
    }
    EvidenceFile? attachment;
    if(result.photo!=null){
      setState((){_picking=true;_busy=true;});
      try{
        final bytes=result.photo!;
        final file=validateEvidence(rawName:'inspeksi-${result.requestId}.png',
          bytes:bytes,existing:d.evidence,source:result.camera?'camera':'file',
          maxFiles:monevEvMax,maxDokumentasi:monevEvMax);
        final store = widget.evidenceStore;
        await store.put(draft.id,file,bytes);
        if(!mounted || _ro || !identical(d,draft) || api.token!=token ||
            !identical(u,d.dmp) || appendInspectionNote(u.note,summary)!=note){
          if (store is AppDirEvidenceStore) await store.discardPending(draft.id,file);
          if (mounted) setState(()=>_inspectionFeedback='Isian atau sesi berubah. Periksa kembali sebelum menambahkan hasil.');
          return;
        }
        attachment=file;
      }catch(e){
        if(mounted)setState(()=>_inspectionFeedback=e is EvidenceRejected?e.message:'Foto gagal disimpan. Isian belum berubah.');
        return;
      }finally{if(mounted)setState((){_picking=false;_busy=false;});}
    }
    _set((){
      if(attachment!=null) d.evidence=[...d.evidence,attachment];
      if(id!=null && !u.pests.contains(id))u.pests=[...u.pests,id];
      u.note=note;
      _noteRev++;
      _inspectionFeedback=id==null?'Catatan Ground Check ditambahkan. Lengkapi aktivitas atau pengamatan sebelum mengirim.':
        'Hasil ditambahkan ke draf. Periksa tingkat serangan dan dokumentasi.';
    });
  }

  Widget _dmp(Map<String, String> e) {
    final m = widget.ext, kx = widget.kx;
    if (m == null || kx == null) {
      return FormCard(key: const Key('monevDmp'), child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
        _title('Aktivitas Dampingan'),
        const Text('Data aktivitas & riwayat kebun ini belum terunduh. Buka kunjungan ini lagi saat ada sinyal.',
            key: Key('monevDmpNoData'), style: TextStyle(fontSize: 13, color: KC.error)),
        const SizedBox(height: 12),
      ]));
    }
    final acts = m.actsOf(d.stream);
    final u = d.dmp;
    const streams={'REHABILITATION':'Rehabilitation','PRESERVATION':'Preservation','DEVELOPMENT':'Development'};
    final streamLabel=streams[d.stream]??'Kunjungan';
    return Theme(data:FieldUI.theme(context),child:FormCard(key: const Key('monevDmp'), child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
      _title('Aktivitas Dampingan',
          '$streamLabel · ${acts.where((a) => (u.a[a.id] ?? DmpVal()).filled).length} dari ${acts.length} diisi'),
      const Text('Yang tidak diisi tidak dicatat. Riwayat diambil saat kunjungan dibuka; server memeriksa ulang saat terkirim.',
          style: FieldUI.caption),
      if (kx.at.isNotEmpty) Text('Riwayat per ${dmpFmtDate(kx.at)}', style: FieldUI.caption),
      if (e['dmp'] != null) Hint(e['dmp']!, color: KC.error),
      const SizedBox(height: 8),
      if (acts.isEmpty)
        const Padding(
          padding: EdgeInsets.only(bottom: 4),
          child: Text(
            'Belum ada aktivitas aktif untuk stream ini di master. '
            'Hama & penyakit di bawah tetap bisa dicatat.',
            key: Key('monevDmpNoActs'),
            style: FieldUI.caption,
          ),
        ),
      for (final a in acts) _actCard(a, m, dmpStateOf(a, kx.hist, d.date), e['dmp_${a.id}']),
      const SizedBox(height: 24),
      if(widget.inspectionApi!=null && !_ro && inspectionEndpointConfigured &&
          widget.user.roles.any(submitterRoles.contains))...[
        OutlinedButton.icon(key:const Key('monevInspection'),
          onPressed:_busy||_picking?null:()=>_inspect(m),
          icon:const Icon(Symbols.photo_camera_rounded,size:20),label:const Text('Analisis Kakao')),
        if(_inspectionFeedback.isNotEmpty)
          Semantics(liveRegion:true,child:Padding(padding:const EdgeInsets.only(top:8),
            child:Text(_inspectionFeedback,style:FieldUI.caption))),
        const SizedBox(height:16),
      ],
      const FieldLabel('Hama & penyakit teramati', optional: true),
      const SizedBox(height: 4),
      const Text('Pilih semua yang teramati.', style: FieldUI.caption),
      const SizedBox(height: 8),
      Wrap(spacing: 8, runSpacing: 8, children: [
        for (final p in m.pests)
          FilterChip(key: Key('monevPest_${p.code}'), showCheckmark: true, label: Text('${p.label} · ${p.cat == 'HAMA' ? 'Hama' : 'Penyakit'}'),
              selected: u.pests.contains(p.id),
              onSelected: _ro ? null : (on) => _set(() {
                u.pests = on ? [...u.pests, p.id] : [for (final x in u.pests) if (x != p.id) x];
                if (!on) u.sev.remove(p.id);
              })),
      ]),
      if (u.pests.isNotEmpty) ...[
        const SizedBox(height: 24),
        const Text('Tingkat serangan', style: FieldUI.heading),
        const SizedBox(height: 4),
        const Text('Opsional. Isi berdasarkan pengamatan di kebun.', style: FieldUI.caption),
      ],
      for(final id in u.pests)...[
        const SizedBox(height:12),
        Text(m.pest(id)?.label??'—',style:FieldUI.body),
        const SizedBox(height:4),
        KDropdown<String>(key:Key('monevSev_$id'),value:u.sev[id],enabled:!_ro,
          hint:'Tingkat (opsional)',items:dmpSeverity,onChanged:(v)=>_set(()=>u.sev[id]=v)),
      ],
      const SizedBox(height:24),
      const FieldLabel('Kondisi umum kebun', optional: true),
      TextFormField(key: _noteRev==0?const Key('monevDmpNote'):ValueKey('monevDmpNote-$_noteRev'), initialValue: u.note, enabled: !_ro, minLines: 1, maxLines: 3,
          maxLength: dmpLen.note, onChanged: (v) => _set(() => u.note = v)),
    ])));
  }

  Widget _box(Key key, String? err, bool used, List<Widget> children) => Container(
    key: key,
    margin: const EdgeInsets.only(bottom: 10),
    padding: const EdgeInsets.fromLTRB(12, 10, 12, 10),
    decoration: BoxDecoration(
        color: err != null ? const Color(0xFFFFF8F7) : used ? const Color(0xFFFBFEFC) : Colors.white,
        border: Border.all(color: err != null ? const Color(0xFFF3C2C0) : used ? const Color(0xFFBFE3CC) : KC.line),
        borderRadius: BorderRadius.circular(10)),
    child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [...children, if (err != null) Hint(err, color: KC.error)]),
  );

  Widget _head(String label, [Widget? trailing]) => Row(children: [
    Expanded(child: Text(label, style: const TextStyle(fontWeight: FontWeight.w600, fontSize: 13.5))),
    ?trailing,
  ]);

  Widget _actCard(DmpAct a, ExtMaster m, DmpState st, String? err) {
    final v = d.dmp.v(a.id);
    final key = Key('monevAct_${a.code}');
    const muted = TextStyle(fontSize: 12, color: KC.muted);
    switch (a.type) {
      case 'DONE_NOTE' when a.lock100:
        if (st.lockedAt != null) {
          return _box(key, err, false, [_head(a.label, Pill(dmpLockText(a, st.lockedAt!), tone: PillTone.ok)),
            const Text('Terkunci permanen, tidak perlu dicatat lagi.', style: muted)]);
        }
        final on = v.status == 'DONE';
        return _box(key, err, v.filled, [
          CheckboxListTile(key: Key('monevActChk_${a.code}'), dense: true, contentPadding: EdgeInsets.zero, value: on,
              controlAffinity: ListTileControlAffinity.leading, title: Text(a.label, style: const TextStyle(fontWeight: FontWeight.w600)),
              subtitle: const Text('Sudah'), onChanged: _ro ? null : (x) => _set(() => v.status = x == true ? 'DONE' : null)),
          if (on) ...[
            TextFormField(key: Key('monevActNote_${a.code}'), initialValue: v.note, enabled: !_ro, maxLength: dmpLen.act,
                decoration: InputDecoration(hintText: a.noteLabel ?? 'Catatan (opsional)'), onChanged: (x) => _set(() => v.note = x)),
            const Text('Wajib lampirkan foto di Evidence kegiatan. Setelah terkirim, terkunci permanen untuk kebun ini.',
                style: TextStyle(fontSize: 12, color: KC.warn)),
          ],
        ]);
      case 'STATUS' || 'DONE_NOTE':
        final stv = v.status ?? 'NOT_CHECKED';
        final qty = a.type == 'STATUS' && a.qtyLabel != null && stv == 'DONE';
        final req = a.type == 'DONE_NOTE' && stv == 'DONE';
        final last = st.last;
        return _box(key, err, v.filled, [
          _head(a.label),
          const SizedBox(height: 6),
          SegmentedButton<String>(
            key: Key('monevActSt_${a.code}'), showSelectedIcon: false,
            style: const ButtonStyle(visualDensity: VisualDensity.compact),
            segments: [for (final x in dmpStatus) ButtonSegment(value: x.$1, label: Text(x.$1 == 'NOT_CHECKED' ? 'Blm dicek' : x.$2.split(' ').first))],
            selected: {stv},
            onSelectionChanged: _ro ? null : (x) => _set(() => v.status = x.first),
          ),
          if (last != null)
            Padding(padding: const EdgeInsets.only(top: 4), child: Text(
                'Terakhir: ${dmpStatus.where((x) => x.$1 == last.status).firstOrNull?.$2 ?? last.status ?? '—'}'
                '${_isNote(last.noteValue) ? ' · ${last.noteValue}' : ''} (${dmpFmtDate(last.date)})', style: muted)),
          if (stv != 'NOT_CHECKED' || v.note.isNotEmpty)
            TextFormField(key: Key('monevActNote_${a.code}'), initialValue: v.note, enabled: !_ro, maxLength: dmpLen.act,
                decoration: InputDecoration(hintText: req ? '${a.noteLabel ?? 'Keterangan'} (wajib)'
                    : stv == 'NOT_DONE' ? 'Kenapa belum dilakukan? (opsional)' : 'Catatan (opsional)'),
                onChanged: (x) => _set(() => v.note = x)),
          if (qty)
            TextFormField(key: Key('monevActQty_${a.code}'), initialValue: v.qty?.toString() ?? '', enabled: !_ro,
                keyboardType: const TextInputType.numberWithOptions(decimal: true),
                decoration: InputDecoration(labelText: a.qtyLabel, suffixText: m.units[a.qtyUnitId] ?? ''),
                onChanged: (x) => _set(() => v.qty = num.tryParse(x.replaceAll(',', '.')))),
        ]);
      case 'PERCENT':
        if (st.lockedAt != null) {
          return _box(key, err, false, [_head(a.label, Pill('Selesai 100% sejak ${dmpFmtDate(st.lockedAt)}', tone: PillTone.ok)),
            const Text('Terkunci permanen, tidak perlu dicatat lagi.', style: muted)]);
        }
        final val = (v.pct ?? st.pct).toDouble();
        return _box(key, err, v.filled, [
          _head(a.label, Pill(v.pct == null ? 'Tidak dicatat' : '${v.pct}%', tone: v.pct == null ? PillTone.neutral : v.pct! >= 100 ? PillTone.ok : PillTone.info)),
          Text('Progres terakhir: ${st.pct}%${st.pctAt != null ? ' (${dmpFmtDate(st.pctAt)})' : ' · belum pernah dicatat'}. Geser untuk mencatat progres kumulatif.',
              style: muted),
          Slider(key: Key('monevActPct_${a.code}'), min: 0, max: 100, divisions: 100 ~/ a.step, value: val.clamp(0, 100),
              label: '${val.round()}%', onChanged: _ro ? null : (x) => _set(() => v.pct = x.round())),
          if (v.pct != null && v.pct! < st.pct)
            Text('Lebih rendah dari progres terakhir (${st.pct}%), pastikan sudah benar.', style: const TextStyle(fontSize: 12, color: KC.warn)),
          if (v.pct != null && v.pct! >= 100 && a.lock100)
            const Text('Setelah terkirim, aktivitas ini terkunci selesai untuk kebun ini.', style: muted),
          if (v.pct != null && !_ro)
            TextButton(key: Key('monevActPctClear_${a.code}'), onPressed: () => _set(() => v.pct = null), child: const Text('Batal catat')),
        ]);
      case 'CHECKLIST' when !a.period:
        final ps = m.parOf[a.id] ?? const <DmpPar>[];
        final n = ps.where((p) => v.chk[p.id] == true).length;
        return _box(key, err, v.filled, [
          _head(a.label, Pill(n > 0 ? '$n dipilih' : 'Tidak dicatat', tone: n > 0 ? PillTone.info : PillTone.neutral)),
          const Text('Pilihan per kunjungan.', style: muted),
          for (final p in ps) ...[
            CheckboxListTile(key: Key('monevPar_${p.code}'), dense: true, contentPadding: EdgeInsets.zero, value: v.chk[p.id] == true,
                controlAffinity: ListTileControlAffinity.leading, title: Text(p.label),
                onChanged: _ro ? null : (x) => _set(() => v.chk[p.id] = x == true)),
            if (v.chk[p.id] == true && p.unitId != null)
              Padding(padding: const EdgeInsets.only(left: 40), child: TextFormField(key: Key('monevParQty_${p.code}'),
                  initialValue: v.pqty[p.id]?.toString() ?? '', enabled: !_ro, keyboardType: const TextInputType.numberWithOptions(decimal: true),
                  decoration: InputDecoration(hintText: 'jumlah (opsional)', suffixText: m.units[p.unitId] ?? ''),
                  onChanged: (x) => _set(() => v.pqty[p.id] = num.tryParse(x.replaceAll(',', '.'))))),
          ],
          if (n > 0 || v.note.isNotEmpty)
            TextFormField(key: Key('monevActNote_${a.code}'), initialValue: v.note, enabled: !_ro, maxLength: dmpLen.act,
                decoration: const InputDecoration(hintText: 'Catatan (opsional)'), onChanged: (x) => _set(() => v.note = x)),
        ]);
      case 'CHECKLIST':
        final ps = m.parOf[a.id] ?? const <DmpPar>[];
        final n = ps.where((p) => st.checked.containsKey(p.id) || v.chk[p.id] == true).length;
        return _box(key, err, v.filled, [
          _head(a.label, Pill('$n/${ps.length} ditangani', tone: n == ps.length && ps.isNotEmpty ? PillTone.ok : PillTone.neutral)),
          Text('Periode ${dmpPeriodLabel(a, st.pk)}. Centang yang sudah ditangani.', style: muted),
          for (final p in ps)
            st.checked.containsKey(p.id)
                ? CheckboxListTile(dense: true, contentPadding: EdgeInsets.zero, value: true, onChanged: null,
                    controlAffinity: ListTileControlAffinity.leading, title: Text(p.label),
                    subtitle: Text('sudah, ${dmpFmtDate(st.checked[p.id])}'))
                : CheckboxListTile(key: Key('monevPar_${p.code}'), dense: true, contentPadding: EdgeInsets.zero, value: v.chk[p.id] == true,
                    controlAffinity: ListTileControlAffinity.leading, title: Text(p.label),
                    onChanged: _ro ? null : (x) => _set(() => v.chk[p.id] = x == true)),
        ]);
      case 'STAGE':
        final ps = m.parOf[a.id] ?? const <DmpPar>[];
        final n = ps.where((p) => st.stages.containsKey(p.id) || v.stages.contains(p.id)).length;
        final lo = dmpPStart(a, st.pk);
        return _box(key, err, v.filled, [
          _head(a.label, Pill('$n/${ps.length} tahap',
              tone: n == ps.length && ps.isNotEmpty ? PillTone.ok : v.stages.isNotEmpty ? PillTone.info : PillTone.neutral)),
          Text('Periode ${dmpPeriodLabel(a, st.pk)}. Boleh langsung centang tahap berikutnya; tahap yang terlewat ikut tercatat. '
              'Isi tanggal pelaksanaan tiap tahap.', style: muted),
          for (final p in ps)
            if (st.stages.containsKey(p.id))
              CheckboxListTile(dense: true, contentPadding: EdgeInsets.zero, value: true, onChanged: null,
                  controlAffinity: ListTileControlAffinity.leading, title: Text(p.name), subtitle: Text('sudah, ${dmpFmtDate(st.stages[p.id])}'))
            else ...[
              CheckboxListTile(key: Key('monevStage_${p.code}'), dense: true, contentPadding: EdgeInsets.zero, value: v.stages.contains(p.id),
                  controlAffinity: ListTileControlAffinity.leading, title: Text(p.name),
                  subtitle: v.stages.contains(p.id) && v.stages.last != p.id ? const Text('ikut, melengkapi', style: TextStyle(color: KC.warn)) : null,
                  onChanged: _ro ? null : (x) => _set(() => v.stages = dmpStagePick(a, m, st, p.id, x == true))),
              if (v.stages.contains(p.id))
                Padding(padding: const EdgeInsets.only(left: 40, bottom: 6), child: KDateField(key: Key('monevStageDate_${p.code}'),
                    value: v.sd[p.id] ?? d.date, last: d.date, first: lo, enabled: !_ro, label: 'Tanggal ${p.label}',
                    onChanged: (x) => _set(() => v.sd[p.id] = x))),
            ],
          if (ps.isNotEmpty && ps.every((p) => st.stages.containsKey(p.id)))
            const Text('Semua tahap periode ini sudah tercatat.', style: muted),
        ]);
      default:
        return _box(key, null, false, [_head(a.label), Text('Cara isi "${a.type}" belum didukung di app. Isi lewat web.', style: muted)]);
    }
  }

  static final _isoRe = RegExp(r'^\d{4}-\d{2}-\d{2}$');
  bool _isNote(String? v) => v != null && v.isNotEmpty && !_isoRe.hasMatch(v);

  /* ---------------- Pemanfaatan bantuan (D7 web) ---------------- */

  Widget _util(Map<String, String> e) {
    final m = widget.ext, kx = widget.kx;
    if (m == null || kx == null) {
      return FormCard(key: const Key('monevUtil'), child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
        _title('Pemanfaatan bantuan'),
        const Text('Data barang diterima kebun ini belum terunduh. Buka kunjungan ini lagi saat ada sinyal.',
            key: Key('monevUtilNoData'), style: TextStyle(fontSize: 13, color: KC.error)),
        const SizedBox(height: 12),
      ]));
    }
    final by = {for (final u in d.util) u.lineId: u};
    final gone = [for (final u in d.util) if (!kx.lineBy.containsKey(u.lineId)) u];
    return FormCard(key: const Key('monevUtil'), child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
      _title('Pemanfaatan bantuan', 'Barang diterima kebun ini (diterima - retur > 0, tanpa bibit)'),
      if (e['util'] != null) Hint(e['util']!, color: KC.error),
      if (kx.lines.isEmpty)
        const Padding(padding: EdgeInsets.symmetric(vertical: 8), child: Text('Belum ada barang diterima untuk kebun ini.',
            key: Key('monevUtilEmpty'), style: TextStyle(fontSize: 13, color: KC.muted))),
      for (final l in kx.lines) _utLine(l, by[l.id], m, e['util_${l.id}']),
      for (final u in gone)
        _box(Key('monevUtGone_${u.lineId}'), null, false, [
          _head('Barang tidak ada lagi di data kebun', _ro ? null : IconButton(tooltip: 'Lepas', icon: const Icon(Icons.close),
              onPressed: () => _set(() => d.util = [for (final x in d.util) if (x.lineId != u.lineId) x]))),
          const Text('Server akan melewati baris ini.', style: TextStyle(fontSize: 12, color: KC.muted)),
        ]),
      const SizedBox(height: 8),
    ]));
  }

  Widget _utLine(UtilLine l, UtilVal? v, ExtMaster m, String? err) {
    final on = v != null;
    final st = m.status(v?.statusId);
    const muted = TextStyle(fontSize: 12, color: KC.muted);
    return _box(Key('monevUt_${l.id}'), err, on, [
      CheckboxListTile(key: Key('monevUtChk_${l.id}'), dense: true, contentPadding: EdgeInsets.zero, value: on,
          controlAffinity: ListTileControlAffinity.leading,
          title: Text(l.label, style: const TextStyle(fontWeight: FontWeight.w600)),
          subtitle: Text('${l.rcCode} · ${dmpFmtDate(l.rcDate)} · sisa ${_n(l.sisa)} ${l.unit}'
              '${l.ret > 0 ? ' (diterima ${_n(l.got)}, retur ${_n(l.ret)})' : ''}', style: muted),
          onChanged: _ro ? null : (x) => _set(() {
            d.util = x == true ? [...d.util, UtilVal(lineId: l.id)] : [for (final y in d.util) if (y.lineId != l.id) y];
          })),
      if (v != null) ...[
        KDropdown<String>(key: Key('monevUtSt_${l.id}'), value: v.statusId, enabled: !_ro, hint: 'Status *',
            items: [for (final s in m.sts) (s.$1, s.$3)], onChanged: (x) => _set(() => v.statusId = x)),
        const SizedBox(height: 8),
        TextFormField(key: Key('monevUtQty_${l.id}'), initialValue: v.qty?.toString() ?? '', enabled: !_ro,
            keyboardType: const TextInputType.numberWithOptions(decimal: true),
            decoration: InputDecoration(labelText: 'Jumlah dimanfaatkan · opsional', hintText: 'maks ${_n(l.sisa)}', suffixText: l.unit),
            onChanged: (x) => _set(() => v.qty = num.tryParse(x.replaceAll(',', '.')))),
        const SizedBox(height: 8),
        FieldLabel('Alasan', required: st?.$2 == 'NOT_AS_EXPECTED', optional: st?.$2 != 'NOT_AS_EXPECTED'),
        Wrap(spacing: 6, runSpacing: 2, children: [
          for (final r in m.rsn)
            FilterChip(key: Key('monevUtRs_${l.id}_${r.$1}'), label: Text(r.$2), selected: v.reasons.contains(r.$1),
                onSelected: _ro ? null : (x) => _set(() => v.reasons = x ? [...v.reasons, r.$1] : [for (final y in v.reasons) if (y != r.$1) y])),
        ]),
        TextFormField(key: Key('monevUtNote_${l.id}'), initialValue: v.note, enabled: !_ro, maxLength: utilLen, minLines: 1, maxLines: 3,
            decoration: InputDecoration(labelText: 'Catatan${v.reasons.contains('OTHER') ? ' *' : ' · opsional'}'),
            onChanged: (x) => _set(() => v.note = x)),
        _utFiles(v),
      ],
    ]);
  }

  String _n(num v) => v == v.roundToDouble() ? '${v.toInt()}' : '$v'.replaceAll('.', ',');

  Widget _utFiles(UtilVal v) => Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
    Text('Foto pemanfaatan · opsional, maks $utilEvMax', style: const TextStyle(fontSize: 12, color: KC.muted)),
    for (final f in v.files)
      ListTile(
        key: Key('monevUtEv_${f.id}'), dense: true, contentPadding: EdgeInsets.zero,
        leading: Icon(f.isImage ? Icons.image_outlined : Icons.picture_as_pdf_outlined),
        title: Text(f.name, overflow: TextOverflow.ellipsis), subtitle: Text(DocSlot.sizeLabel(f.sizeBytes)),
        onTap: () => showEvidencePreview(context, f, widget.evidenceStore.read(d.id, f).catchError((_) => null)),
        trailing: _ro ? null : IconButton(tooltip: 'Lepas ${f.name}', icon: const Icon(Icons.close),
            onPressed: () => _set(() => v.files = [for (final x in v.files) if (x.id != f.id) x])),
      ),
    if (!_ro)
      Wrap(spacing: 8, children: [
        OutlinedButton.icon(key: Key('monevUtCam_${v.lineId}'), onPressed: _picking || v.files.length >= utilEvMax ? null : () => _addUtFile(v, camera: true),
            icon: const Icon(Icons.photo_camera_outlined), label: const Text('Foto')),
        OutlinedButton.icon(key: Key('monevUtFile_${v.lineId}'), onPressed: _picking || v.files.length >= utilEvMax ? null : () => _addUtFile(v, camera: false),
            icon: const Icon(Icons.attach_file), label: const Text('File')),
      ]),
  ]);

  /// Tambah evidence LP/LT/VT (maks [max] per bagian, aturan file = evidence Monev).
  Future<void> _addDevFiles(List<EvidenceFile> Function() get, void Function(List<EvidenceFile>) put,
      {required bool camera, required int max}) async {
    setState(() => _picking = true);
    try {
      final picked = camera ? [?await widget.picker.camera()] : await widget.picker.files(max: max - get().length);
      String last = '';
      for (final p in picked) {
        try {
          final f = validateEvidence(rawName: p.name, bytes: p.bytes, existing: get(),
              source: camera ? 'camera' : 'file', maxFiles: max, maxDokumentasi: max);
          await widget.evidenceStore.put(d.id, f, p.bytes);
          _set(() => put([...get(), f]));
        } on EvidenceRejected catch (x) {
          last = x.message;
        }
      }
      if (mounted && last.isNotEmpty) setState(() => _msg = last);
    } catch (_) {
      if (mounted) setState(() => _msg = camera ? 'Kamera tidak bisa dibuka' : 'File tidak bisa dibuka');
    } finally {
      if (mounted) setState(() => _picking = false);
    }
  }

  Future<void> _addUtFile(UtilVal v, {required bool camera}) async {
    setState(() => _picking = true);
    try {
      final picked = camera ? [?await widget.picker.camera()] : await widget.picker.files(max: utilEvMax - v.files.length);
      String last = '';
      for (final p in picked) {
        try {
          final f = validateEvidence(rawName: p.name, bytes: p.bytes, existing: v.files,
              source: camera ? 'camera' : 'file', maxFiles: utilEvMax, maxDokumentasi: utilEvMax);
          await widget.evidenceStore.put(d.id, f, p.bytes);
          _set(() => v.files = [...v.files, f]);
        } on EvidenceRejected catch (x) {
          last = x.message;
        }
      }
      if (mounted && last.isNotEmpty) setState(() => _msg = last);
    } catch (_) {
      if (mounted) setState(() => _msg = camera ? 'Kamera tidak bisa dibuka' : 'File tidak bisa dibuka');
    } finally {
      if (mounted) setState(() => _picking = false);
    }
  }
}

/// Input tanggal YYYY-MM-DD lewat date picker (tidak boleh lewat [last], tidak sebelum [first] bila diisi).
