import 'package:flutter/material.dart';

import 'acquisition_rules.dart' show newClientSubmissionId;
import 'doc_slots.dart';
import 'dop.dart';
import 'evidence.dart';
import 'form_kit.dart';
import 'kebun_geo.dart';
import 'main.dart' show DraftStore;
import 'kebun_pick.dart';
import 'polygon_editor.dart' show LocationSource;
import 'server.dart';
import 'session.dart';
import 'theme.dart';

/// Layar "Tugas saya" (P1b, doc 111): daftar task DOP milik sendiri, tandai
/// selesai (catatan + evidence) dan isi alasan. Tersimpan di HP saat offline,
/// dikirim lewat `mobile_submission` (DOP_DONE / DOP_REASON) lalu diterapkan server.
class DopPage extends StatefulWidget {
  const DopPage({super.key, required this.store, required this.user, this.api, this.submit,
      this.kebunLabels = const {}, this.petaniLabels = const {}, this.picker = const PlatformEvidencePicker(),
      this.evidenceStore = const AppDirEvidenceStore(folder: 'evidence_dop'), this.now, this.onWork, this.onSl,
      this.onAcq, this.location, this.kebunId});
  /// Dari Peta kebun: hanya tugas yang menyasar kebun ini.
  final String? kebunId;
  /// GPS untuk cek lokasi vs batas kebun task saat tandai selesai.
  final LocationSource? location;
  /// Kerjakan task Monev: buka Kunjungan kebun dengan kebun, bagian, dan tanggal task (null = tombol disabled).
  final Future<void> Function(DopTask t, String kebunId)? onWork;
  /// Kerjakan task Sekolah Lapang: buka catatan SL di app (P3).
  final Future<void> Function(DopTask t)? onSl;
  /// Kerjakan task Akuisisi kebun: buka form akuisisi dengan petani/kampung target task terisi
  /// (null = tombol disabled). Web hanya membuka form ini untuk PFC/SUP/AL; petugas lapangan
  /// (PFF/Pemandu) mengajukan lewat app, jadi dari HP tombolnya harus jalan.
  final Future<void> Function(DopTask t)? onAcq;
  final DraftStore store;
  final SessionUser user;
  final NocoApi? api;
  final SubmitService? submit;
  final Map<String, String> kebunLabels, petaniLabels;
  final EvidencePicker picker;
  final EvidenceStore evidenceStore;
  final DateTime? now;
  @override
  State<DopPage> createState() => _DopPageState();
}

const _dopFilters = [('act', 'Perlu tindakan'), ('all', 'Semua'), ('done', 'Selesai')];

class _DopPageState extends State<DopPage> {
  late final DopStore _ds = DopStore(widget.store, widget.user.id);
  List<DopTask> _tasks = [];
  List<DopAction> _queue = [];
  String _at = '', _err = '', _msg = '', _flt = 'act';
  bool _loading = true, _busy = false;
  /// Pesan tolak server per task (dari kirim ulang antrean).
  final Map<String, String> _rejected = {};

  DateTime get _now => widget.now ?? DateTime.now();
  String get _today => witaDay(_now);
  String get _level => dopLevel(widget.user.roles);

  @override
  void initState() {
    super.initState();
    _init();
  }

  Future<void> _init() async {
    try {
      final (t, at) = await _ds.readTasks();
      final q = await _ds.readQueue();
      if (!mounted) return;
      setState(() { _tasks = t; _at = at; _queue = q; _loading = false; });
    } catch (e) {
      if (mounted) setState(() { _err = 'Data tugas di HP tidak bisa dibaca.'; _loading = false; });
      return;
    }
    await _refresh();
  }

  /// Kirim antrean lalu unduh ulang task. Gagal jaringan: tetap pakai data HP.
  Future<void> _refresh() async {
    final api = widget.api;
    if (api == null || _busy) return;
    setState(() { _busy = true; _err = ''; });
    try {
      await _flush();
      final t = await syncDopTasks(api, widget.store, widget.user.id, now: _now);
      if (mounted) setState(() { _tasks = t; _at = _now.toIso8601String(); });
    } on ApiUnauthorized {
      if (mounted) setState(() => _err = 'Sesi login habis. Login ulang dari beranda; antrean tetap aman.');
    } on ApiException catch (e) {
      if (mounted) {
        setState(() => _err = e is ApiOffline
            ? 'Belum tersambung ke server. Menampilkan data terakhir di HP.'
            : 'Daftar tugas gagal diperbarui: ${e.message}');
      }
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  /// Kirim satu aksi (lihat [dopSendAction]). Return null = diterima; pesan = ditolak server.
  /// ApiOffline/ApiUnauthorized dilempar (aksi tetap di antrean).
  Future<String?> _send(DopAction a) => dopSendAction(a,
      submit: widget.submit, user: widget.user, evidenceStore: widget.evidenceStore);

  Future<void> _flush() async {
    for (final a in List.of(_queue)) {
      final err = await _send(a);
      _queue = [for (final x in _queue) if (x.id != a.id) x];
      await _ds.writeQueue(_queue);
      if (err == null) {
        _apply(a);
      } else {
        _rejected[a.taskId] = '${a.kind == 'DOP_DONE' ? 'Tandai selesai' : 'Alasan'} ditolak: $err';
      }
    }
  }

  void _apply(DopAction a) {
    _tasks = [for (final t in _tasks) t.id == a.taskId ? t.applied(a) : t];
    _rejected.remove(a.taskId);
    _ds.writeTasks(_tasks, _at);
  }

  /// Dipanggil dari sheet. Return pesan error untuk ditampilkan di sheet, atau null (sheet ditutup).
  Future<String?> _submitAction(DopAction a) async {
    try {
      final err = await _send(a);
      if (err != null) return err;
      setState(() { _apply(a); _msg = (a.kind == 'DOP_DONE' ? '${a.taskCode} ditandai selesai' : 'Alasan ${a.taskCode} terkirim') +
          (a.geo == null ? '' : ' · ${geoLabel(a.geo).text}'); });
      return null;
    } on ApiException catch (e) {
      _queue = [..._queue, a];
      await _ds.writeQueue(_queue);
      setState(() => _msg = e is ApiUnauthorized
          ? 'Sesi login habis. ${a.taskCode} disimpan di HP, login ulang lalu buka Tugas saya lagi.'
          : '${a.taskCode} disimpan di HP, dikirim otomatis saat ada sinyal.');
      return null;
    }
  }

  bool _queued(DopTask t) => _queue.any((a) => a.taskId == t.id);

  Set<String> _acts(DopTask t) =>
      _queued(t) ? const {} : dopActions(t, _today, widget.user.id, _level, dopStatus(t, _today).$2);

  /// Kartu: pasangan Kerjakan + Tandai selesai (v12) — aturannya di [dopActionPair].
  ({String w, String wOff, String mOff})? _pair(DopTask t) => dopActionPair(t, today: _today,
      me: widget.user.id, level: _level, queued: _queued(t), hasWork: widget.onWork != null,
      hasSl: widget.onSl != null, hasAcq: widget.onAcq != null);

  bool _match(DopTask t) => switch (_flt) {
    'act' => _acts(t).any(const {'kerjakan', 'update', 'manual', 'alasan'}.contains) || _queued(t) || _rejected.containsKey(t.id),
    'done' => t.status != 'OPEN',
    _ => true,
  };

  String _kebunText(DopTask t) {
    final k = [for (final id in t.kebunIds) widget.kebunLabels[id] ?? 'Kebun'];
    final p = widget.petaniLabels[t.targetPetaniId];
    return [if (k.isNotEmpty) k.length > 2 ? '${k.take(2).join(', ')} +${k.length - 2}' : k.join(', '), ?p].join(' · ');
  }

  /// Tanggal ringkas (`5 Nov 2026`) — lihat [dopFmtDay].
  static String fmtDay(String d) => dopFmtDay(d);

  @override
  Widget build(BuildContext context) {
    final kid = widget.kebunId;
    final list = [for (final t in _tasks) if (_match(t) && (kid == null || t.kebunIds.contains(kid))) t]
      ..sort((a, b) => b.day.compareTo(a.day));
    return Scaffold(
      appBar: AppBar(title: Text(kid == null ? 'Tugas saya' : 'Tugas · ${widget.kebunLabels[kid] ?? 'kebun ini'}',
          overflow: TextOverflow.ellipsis), actions: [
        IconButton(key: const Key('dopRefresh'), tooltip: 'Perbarui', onPressed: _busy || widget.api == null ? null : _refresh,
            icon: _busy ? const SizedBox(width: 18, height: 18, child: CircularProgressIndicator(strokeWidth: 2))
                : const Icon(Icons.sync)),
      ]),
      body: RefreshIndicator(
        onRefresh: _refresh,
        child: ListView(key: const Key('dopList'), padding: const EdgeInsets.only(bottom: 24), children: [
          Padding(
            padding: const EdgeInsets.fromLTRB(14, 10, 14, 0),
            child: Wrap(spacing: 8, children: [
              for (final (k, l) in _dopFilters)
                ChoiceChip(key: Key('dopFlt_$k'), label: Text(l), selected: _flt == k,
                    onSelected: (_) => setState(() => _flt = k)),
            ]),
          ),
          if (_err.isNotEmpty) _banner(_err, bad: true, key: const Key('dopError')),
          if (_queue.isNotEmpty)
            _banner('${_queue.length} aksi menunggu dikirim. Dikirim otomatis saat diperbarui dan ada sinyal.',
                key: const Key('dopQueued')),
          if (_msg.isNotEmpty) _banner(_msg, ok: true, key: const Key('dopMsg')),
          if (_at.isNotEmpty)
            Padding(padding: const EdgeInsets.fromLTRB(16, 8, 16, 0),
                child: Text('Diperbarui ${_stamp(_at)}', style: const TextStyle(fontSize: 12, color: KC.muted))),
          if (_loading)
            const Padding(padding: EdgeInsets.all(40), child: Center(child: CircularProgressIndicator()))
          else if (list.isEmpty)
            _empty()
          else
            for (final t in list) _card(t),
        ]),
      ),
    );
  }

  String _stamp(String iso) {
    final t = DateTime.tryParse(iso)?.toLocal();
    if (t == null) return '';
    String two(int v) => v.toString().padLeft(2, '0');
    return '${fmtDay(witaDay(t))} ${two(t.hour)}:${two(t.minute)}';
  }

  Widget _empty() {
    final none = _tasks.isEmpty;
    final (title, body) = none && _at.isEmpty
        ? ('Daftar tugas belum terunduh', 'Tarik ke bawah atau ketuk perbarui saat ada sinyal.')
        : none
        ? ('Belum ada tugas', 'Tugas DOP yang diberikan ke Anda muncul di sini.')
        : _flt == 'act'
        ? ('Tidak ada yang perlu ditindak', 'Semua tugas sudah beres. Lihat "Semua" untuk riwayat.')
        : ('Tidak ada tugas di filter ini', 'Coba filter lain.');
    return Padding(
      key: const Key('dopEmpty'),
      padding: const EdgeInsets.fromLTRB(30, 40, 30, 30),
      child: Column(children: [
        const Icon(Icons.event_available_outlined, size: 44, color: Color(0xFF9FD3B4)),
        const SizedBox(height: 8),
        Text(title, textAlign: TextAlign.center,
            style: const TextStyle(fontSize: 15, fontWeight: FontWeight.w700, color: KC.text)),
        const SizedBox(height: 6),
        Text(body, textAlign: TextAlign.center, style: const TextStyle(fontSize: 13, color: KC.muted)),
        if (_err.isNotEmpty && widget.api != null) ...[
          const SizedBox(height: 12),
          OutlinedButton(key: const Key('dopRetry'), onPressed: _refresh, child: const Text('Coba lagi')),
        ],
      ]),
    );
  }

  Widget _banner(String text, {bool bad = false, bool ok = false, Key? key}) => Container(
    key: key,
    margin: const EdgeInsets.fromLTRB(14, 10, 14, 0),
    padding: const EdgeInsets.all(12),
    decoration: BoxDecoration(color: bad ? KC.errorSoft : ok ? KC.greenSoft : KC.warnSoft,
        borderRadius: BorderRadius.circular(12)),
    child: Text(text, style: TextStyle(fontSize: 13, color: bad ? KC.error : KC.text)),
  );

  Widget _card(DopTask t) {
    final (tone, label) = dopStatus(t, _today);
    final acts = _acts(t);
    final pair = _pair(t);
    final rej = _rejected[t.id];
    final sub = _kebunText(t);
    return Container(
      key: Key('dopTask_${t.code}'),
      margin: const EdgeInsets.fromLTRB(14, 10, 14, 0),
      padding: const EdgeInsets.fromLTRB(14, 12, 14, 10),
      decoration: BoxDecoration(color: Colors.white, borderRadius: BorderRadius.circular(14),
          border: Border.all(color: KC.border2)),
      child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
        Row(children: [
          Expanded(child: Text('${t.actLabel} · ${fmtDay(t.day)}',
              style: const TextStyle(fontSize: 14.5, fontWeight: FontWeight.w700, color: KC.text))),
          _queued(t) ? const Pill('Menunggu kirim', tone: PillTone.warn) : Pill(label, tone: _tone(tone)),
        ]),
        const SizedBox(height: 2),
        Text([t.code, if (t.taskType == 'CATATAN') 'Catatan', if (t.sections.isNotEmpty)
            t.sections.map((s) => dopSecLabel[s] ?? s).join(', ')].join(' · '),
            style: const TextStyle(fontSize: 12, color: KC.muted)),
        if (sub.isNotEmpty) Padding(padding: const EdgeInsets.only(top: 4),
            child: Text(sub, style: const TextStyle(fontSize: 13, color: KC.text2))),
        if (t.catatanTugas.isNotEmpty) Padding(padding: const EdgeInsets.only(top: 4),
            child: Text(t.catatanTugas, maxLines: 3, overflow: TextOverflow.ellipsis,
                style: const TextStyle(fontSize: 13, color: KC.text2))),
        if (t.catatanHasil.isNotEmpty) _line('Hasil', t.catatanHasil),
        if (t.alasan.isNotEmpty) _line('Alasan', t.alasan),
        if (rej != null) Padding(padding: const EdgeInsets.only(top: 6),
            child: Text(rej, key: Key('dopRej_${t.code}'), style: const TextStyle(fontSize: 12.5, color: KC.error))),
        if (pair != null || acts.contains('alasan')) Padding(
          padding: const EdgeInsets.only(top: 8),
          child: Wrap(spacing: 8, runSpacing: 6, children: [
            if (pair != null) ...[
              FilledButton.icon(key: Key('dopWork_${t.code}'), onPressed: pair.wOff.isEmpty ? () => _work(t) : null,
                  icon: const Icon(Icons.play_arrow_rounded, size: 18),
                  label: Text(pair.w == 'update' ? 'Update laporan' : 'Kerjakan')),
              OutlinedButton.icon(key: Key('dopDone_${t.code}'), onPressed: pair.mOff.isEmpty ? () => _openDone(t) : null,
                  icon: const Icon(Icons.task_alt_outlined, size: 18), label: const Text('Tandai selesai')),
            ],
            if (acts.contains('alasan'))
              OutlinedButton.icon(key: Key('dopReason_${t.code}'), onPressed: () => _openReason(t),
                  icon: const Icon(Icons.edit_note_outlined, size: 18), label: Text(t.alasan.isEmpty ? 'Isi alasan' : 'Ubah alasan')),
          ]),
        ),
        // HP tidak punya hover: alasan tombol disabled ditulis di bawahnya
        if (pair != null && (pair.wOff.isNotEmpty || pair.mOff.isNotEmpty)) Padding(
          padding: const EdgeInsets.only(top: 6),
          child: Text({if (pair.wOff.isNotEmpty) pair.wOff, if (pair.mOff.isNotEmpty) pair.mOff}.join(' '),
              key: Key('dopHint_${t.code}'), style: const TextStyle(fontSize: 12, color: KC.muted)),
        ),
      ]),
    );
  }

  Widget _line(String k, String v) => Padding(padding: const EdgeInsets.only(top: 4),
      child: Text('$k: $v', maxLines: 3, overflow: TextOverflow.ellipsis,
          style: const TextStyle(fontSize: 12.5, color: KC.text2)));

  PillTone _tone(String t) => switch (t) {
    'ok' => PillTone.ok, 'bad' => PillTone.bad, 'info' => PillTone.info, _ => PillTone.neutral,
  };

  /// Kerjakan: Akuisisi → form akuisisi (petani/kampung target task terisi), SL → catatan SL,
  /// Monev → Kunjungan kebun (satu kebun langsung, lebih dari satu pilih dulu — web: onPick).
  /// Routing-nya di [dopWorkTask] supaya sama dengan detail task di beranda.
  Future<void> _work(DopTask t) async {
    await dopWorkTask(context, t, store: widget.store, user: widget.user, kebunLabels: widget.kebunLabels,
        location: widget.location, onWork: widget.onWork, onSl: widget.onSl, onAcq: widget.onAcq);
    if (mounted) await _refresh();
  }

  Future<void> _openDone(DopTask t) => _sheet(t, 'DOP_DONE');
  Future<void> _openReason(DopTask t) => _sheet(t, 'DOP_REASON');

  Future<void> _sheet(DopTask t, String kind) async {
    await showModalBottomSheet<void>(
      context: context,
      isScrollControlled: true,
      builder: (_) => _ActionSheet(task: t, kind: kind, picker: widget.picker, evidenceStore: widget.evidenceStore,
          onSubmit: _submitAction, now: widget.now,
          geo: (t) => captureGeo(widget.location, widget.store, widget.user.id, t.kebunIds, now: () => widget.now ?? DateTime.now())),
    );
  }
}

class _ActionSheet extends StatefulWidget {
  const _ActionSheet({required this.task, required this.kind, required this.picker, required this.evidenceStore,
      required this.onSubmit, this.now, this.geo});
  /// Cek lokasi task (null = tidak dicek).
  final Future<Map<String, dynamic>> Function(DopTask)? geo;
  final DopTask task;
  final String kind;
  final EvidencePicker picker;
  final EvidenceStore evidenceStore;
  final Future<String?> Function(DopAction) onSubmit;
  final DateTime? now;
  @override
  State<_ActionSheet> createState() => _ActionSheetState();
}

class _ActionSheetState extends State<_ActionSheet> {
  late final _text = TextEditingController(text: widget.kind == 'DOP_REASON' ? widget.task.alasan : '');
  /// Id aksi = folder evidence = client_submission_id (tetap sama saat kirim ulang).
  final String _id = newClientSubmissionId();
  List<EvidenceFile> _ev = [];
  String _err = '';
  bool _busy = false, _picking = false;
  bool get _done => widget.kind == 'DOP_DONE';

  @override
  void dispose() {
    _text.dispose();
    super.dispose();
  }

  Future<void> _add({required bool camera}) async {
    final room = dopEvMax - _ev.length;
    if (_picking || room <= 0) return;
    setState(() { _picking = true; _err = ''; });
    final rejected = <String>[];
    try {
      final picked = camera ? [?await widget.picker.camera()] : await widget.picker.files(max: room);
      for (final p in picked) {
        try {
          final f = validateEvidence(rawName: p.name, bytes: p.bytes, existing: _ev,
              source: camera ? 'camera' : 'file', maxFiles: dopEvMax, maxDokumentasi: dopEvMax);
          await widget.evidenceStore.put(_id, f, p.bytes);
          _ev = [..._ev, f];
        } on EvidenceRejected catch (e) {
          rejected.add(e.message);
        }
      }
    } catch (_) {
      rejected.add(camera ? 'Kamera tidak bisa dibuka' : 'File tidak bisa dibuka');
    } finally {
      if (mounted) setState(() { _picking = false; _err = rejected.join('\n'); });
    }
  }

  Future<void> _go() async {
    final t = widget.task;
    final e = _done ? dopManualErr(t, _text.text, _ev.length) : dopReasonErr(_text.text);
    if (e.isNotEmpty) {
      setState(() => _err = e);
      return;
    }
    // Sama dengan web: Monev/SL/Akuisisi = bypass form, minta konfirmasi + dampak.
    final imp = _done ? dopBypassImpact(t) : const <String>[];
    if (imp.isNotEmpty) {
      final ok = await showDialog<bool>(context: context, builder: (c) => AlertDialog(
        key: const Key('dopImpact'),
        title: const Text('Tandai selesai tanpa isi form?'),
        content: SingleChildScrollView(child: Column(crossAxisAlignment: CrossAxisAlignment.start, mainAxisSize: MainAxisSize.min, children: [
          Text('Ini bypass: task ${t.code} ditutup tanpa data lewat form. Dampaknya:'),
          const SizedBox(height: 6),
          for (final x in imp) Padding(padding: const EdgeInsets.only(top: 4), child: Text('• $x', style: const TextStyle(fontSize: 13))),
          const SizedBox(height: 10),
          const Text('Kalau pekerjaan bisa dicatat di sistem, isi lewat form-nya dulu.', style: TextStyle(fontSize: 13, color: KC.text2)),
        ])),
        actions: [
          TextButton(onPressed: () => Navigator.pop(c, false), child: const Text('Kembali')),
          TextButton(key: const Key('dopImpactOk'), onPressed: () => Navigator.pop(c, true),
              style: TextButton.styleFrom(foregroundColor: KC.error), child: const Text('Ya, tandai selesai')),
        ],
      ));
      if (ok != true || !mounted) return;
    }
    setState(() { _busy = true; _err = ''; });
    // Cek lokasi hanya untuk tandai selesai task berkebun: ditandai untuk review, tidak menghalangi.
    final geo = _done && t.kebunIds.isNotEmpty && widget.geo != null ? await widget.geo!(t) : null;
    if (!mounted) return;
    final a = DopAction.create(kind: widget.kind, t: t, text: _text.text, evidence: _ev, id: _id, now: widget.now, geo: geo);
    final err = await widget.onSubmit(a);
    if (!mounted) return;
    if (err == null) {
      Navigator.pop(context);
    } else {
      setState(() { _busy = false; _err = 'Ditolak server: $err'; });
    }
  }

  @override
  Widget build(BuildContext context) {
    final t = widget.task;
    final needEv = t.activityType == 'LAINNYA';
    return Padding(
      padding: EdgeInsets.only(bottom: MediaQuery.of(context).viewInsets.bottom),
      child: SafeArea(
        child: SingleChildScrollView(
          padding: const EdgeInsets.fromLTRB(16, 16, 16, 16),
          child: Column(crossAxisAlignment: CrossAxisAlignment.start, mainAxisSize: MainAxisSize.min, children: [
            Text(_done ? 'Tandai selesai' : (t.alasan.isEmpty ? 'Isi alasan' : 'Ubah alasan'),
                style: const TextStyle(fontSize: 17, fontWeight: FontWeight.w700, color: KC.text)),
            Text('${t.code} · ${t.actLabel} · ${_DopPageState.fmtDay(t.day)}',
                style: const TextStyle(fontSize: 12.5, color: KC.muted)),
            const SizedBox(height: 12),
            FieldLabel(_done ? 'Catatan hasil' : 'Alasan tidak terlaksana', required: true),
            const SizedBox(height: 4),
            TextField(key: const Key('dopText'), controller: _text, minLines: 3, maxLines: 6, maxLength: dopMaxLen,
                decoration: InputDecoration(hintText: _done ? 'Apa yang dikerjakan / hasilnya' : 'Kenapa belum terlaksana')),
            if (_done) ...[
              FieldLabel('Evidence', required: needEv, optional: !needEv),
              const SizedBox(height: 4),
              for (final f in _ev)
                ListTile(
                  contentPadding: EdgeInsets.zero,
                  leading: Icon(f.isImage ? Icons.image_outlined : Icons.description_outlined),
                  title: Text(f.name, overflow: TextOverflow.ellipsis),
                  subtitle: Text(DocSlot.sizeLabel(f.sizeBytes)),
                  onTap: () => showEvidencePreview(context, f, widget.evidenceStore.read(_id, f).catchError((_) => null)),
                  trailing: IconButton(tooltip: 'Lepas ${f.name}', icon: const Icon(Icons.close),
                      onPressed: _busy ? null : () => setState(() => _ev = [for (final x in _ev) if (x.id != f.id) x])),
                ),
              Wrap(spacing: 8, children: [
                OutlinedButton.icon(key: const Key('dopEvCamera'),
                    onPressed: _busy || _picking || _ev.length >= dopEvMax ? null : () => _add(camera: true),
                    icon: const Icon(Icons.photo_camera_outlined), label: const Text('Foto')),
                OutlinedButton.icon(key: const Key('dopEvFile'),
                    onPressed: _busy || _picking || _ev.length >= dopEvMax ? null : () => _add(camera: false),
                    icon: const Icon(Icons.attach_file), label: const Text('File')),
              ]),
              Text('Maks $dopEvMax file · foto/PDF${needEv ? ' · wajib untuk Lainnya' : ''}',
                  style: const TextStyle(fontSize: 12, color: KC.muted)),
            ],
            if (_err.isNotEmpty) Padding(padding: const EdgeInsets.only(top: 10),
                child: Text(_err, key: const Key('dopSheetErr'), style: const TextStyle(color: KC.error, fontSize: 13))),
            const SizedBox(height: 14),
            Row(children: [
              Expanded(child: OutlinedButton(onPressed: _busy ? null : () => Navigator.pop(context), child: const Text('Batal'))),
              const SizedBox(width: 10),
              Expanded(child: FilledButton(key: const Key('dopSend'), onPressed: _busy ? null : _go,
                  child: Text(_busy ? 'Mengirim…' : 'Ajukan'))),
            ]),
          ]),
        ),
      ),
    );
  }
}

/// Sheet aksi DOP (`Tandai selesai` / `Isi alasan`) — dipakai halaman "Tugas saya" dan detail task
/// di beranda supaya kolom, validasi, evidence, dan konfirmasi bypass-nya cuma ada di satu tempat.
Future<void> showDopActionSheet(
  BuildContext context, {
  required DopTask task,
  required String kind,
  required EvidencePicker picker,
  required EvidenceStore evidenceStore,
  required Future<String?> Function(DopAction) onSubmit,
  DateTime? now,
  Future<Map<String, dynamic>> Function(DopTask)? geo,
}) => showModalBottomSheet<void>(
  context: context,
  isScrollControlled: true,
  builder: (_) => _ActionSheet(task: task, kind: kind, picker: picker, evidenceStore: evidenceStore,
      onSubmit: onSubmit, now: now, geo: geo),
);

/// Kerjakan satu task dari layar mana pun (halaman "Tugas saya" / detail task di beranda):
/// Akuisisi → form akuisisi (petani/kampung target task ikut terisi), SL → catatan SL,
/// lainnya → kunjungan kebun (pilih kebun dulu bila task menyasar lebih dari satu).
Future<void> dopWorkTask(
  BuildContext context,
  DopTask t, {
  required DraftStore store,
  required SessionUser user,
  required Map<String, String> kebunLabels,
  LocationSource? location,
  Future<void> Function(DopTask t, String kebunId)? onWork,
  Future<void> Function(DopTask t)? onSl,
  Future<void> Function(DopTask t)? onAcq,
}) async {
  if (t.activityType == 'AKUISISI') {
    final f = onAcq;
    if (f == null) return;
    await f(t);
    return;
  }
  if (t.activityType == 'SL') {
    final f = onSl;
    if (f == null) return;
    await f(t);
    return;
  }
  final on = onWork;
  if (on == null || t.kebunIds.isEmpty) return;
  var kid = t.kebunIds.first;
  if (t.kebunIds.length > 1) {
    final k = await pickKebun(context, title: 'Pilih kebun · ${t.code}', rowKey: (id) => 'dopPick_$id',
      distances: kebunDistances(store, user.id, location),
      items: [for (final id in t.kebunIds) KebunPickItem.fromLabel(id, kebunLabels[id] ?? 'Kebun')],
    );
    if (k == null) return;
    kid = k;
  }
  await on(t, kid);
}
