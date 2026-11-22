// Layar "Sekolah Lapang" (P3) di HP.
//
// Petugas mencatat event SL SESUDAH kegiatan berjalan (web: mode `direct`),
// jadi tidak ada langkah plan/verifikasi di app. Draft disimpan di HP, dikirim
// lewat `mobile_submission` kind SL, lalu diterapkan workflow
// "COCOA - Mobile: apply SL (P3)" yang memvalidasi ulang (W-SL-EV / W-SL-PA).
import 'package:flutter/material.dart';

import 'evidence.dart';
import 'form_kit.dart';
import 'main.dart' show DraftStore;
import 'server.dart';
import 'session.dart';
import 'sl.dart';
import 'subreview.dart';
import 'theme.dart';

class SlPage extends StatefulWidget {
  const SlPage({super.key, required this.store, required this.user, this.api, this.submit,
      this.evidenceStore = const AppDirEvidenceStore(folder: 'evidence_sl'),
      this.picker = const PlatformEvidencePicker(), this.kampungs = const [], this.now, this.date});
  final DraftStore store;
  final SessionUser user;
  final NocoApi? api;
  final SubmitService? submit;
  final EvidenceStore evidenceStore;
  final EvidencePicker picker;
  /// Nama kampung dari bootstrap (pilihan lokasi pelaksanaan).
  final List<String> kampungs;
  final DateTime Function()? now;
  /// Tanggal dari task DOP (dipakai sebagai isi awal tanggal pelaksanaan).
  final String? date;
  @override
  State<SlPage> createState() => SlPageState();
}

class SlPageState extends State<SlPage> {
  late final SlStore _ms = SlStore(widget.store, widget.user.id);
  SlMaster? _master;
  List<SlKebun> _kebun = const [];
  List<SlDraft> _drafts = [];
  SlDraft? _d;
  bool _busy = false, _picking = false;
  String _err = '', _msg = '';
  int _page = 0;

  static const ptsPage = 10;
  DateTime get _now => (widget.now ?? DateTime.now)();
  String get _today => slToday(_now);

  @override
  void initState() {
    super.initState();
    _load();
  }

  Future<void> _load() async {
    setState(() => _busy = true);
    _drafts = await _ms.read();
    _master = await _ms.readMaster();
    _kebun = await _ms.readKebun();
    if (mounted) setState(() => _busy = false);
    if (_master == null && widget.api != null) await _refreshMaster();
  }

  /// Unduh master SL (butuh sinyal). Gagal → pesan, data lama tetap dipakai.
  Future<void> _refreshMaster() async {
    final api = widget.api;
    if (api == null) return;
    setState(() => _busy = true);
    try {
      final (m, k) = await fetchSlMaster(api);
      await _ms.writeMaster(m);
      await _ms.writeKebun(k);
      if (mounted) setState(() { _master = m; _kebun = k; _err = ''; });
    } on ApiOffline {
      if (mounted) setState(() => _err = 'Belum tersambung ke server. Data Sekolah Lapang belum bisa diunduh.');
    } on ApiException catch (e) {
      if (mounted) setState(() => _err = 'Data Sekolah Lapang gagal diunduh: ${e.message}');
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  void _set(VoidCallback f) => setState(f);

  /// Dipakai tes: draft yang sedang dibuka di form.
  @visibleForTesting
  SlDraft? get debugDraft => _d;

  // ------------------------------------------------------------------ draft

  /// Draft baru: fasilitator default = akun yang login (web: user login masuk daftar).
  SlDraft _newDraft() {
    final me = SlFac(id: '${widget.user.id}', name: widget.user.display);
    final d0 = widget.date ?? '';
    final date = d0.length >= 10 && d0.compareTo(_today) <= 0 ? d0.substring(0, 10) : _today;
    return SlDraft(id: slNewId(), date: date, facIds: [me.id], facNames: [me.name],
        at: _now.toUtc().toIso8601String());
  }

  void _openNew() {
    if (_master == null) {
      setState(() => _err = 'Data master Sekolah Lapang belum ada. Sambungkan ke server lalu coba lagi.');
      return;
    }
    setState(() {
      _d = _newDraft();
      _page = 0;
      _err = '';
      _msg = '';
    });
  }

  void _openDraft(SlDraft d) => setState(() {
    _d = d;
    _page = 0;
    _err = '';
    _msg = '';
  });

  Future<void> _save(SlDraft d) async {
    d.at = _now.toUtc().toIso8601String();
    _drafts = [d, for (final x in _drafts) if (x.id != d.id) x];
    await _ms.write(_drafts);
  }

  Future<void> _drop(SlDraft d) async {
    final ok = await showDialog<bool>(context: context, builder: (c) => AlertDialog(
      title: const Text('Hapus catatan Sekolah Lapang?'),
      content: Text('Catatan ${d.topicLabel.isEmpty ? 'SL' : d.topicLabel} · ${d.date} akan dihapus dari HP.'),
      actions: [
        TextButton(onPressed: () => Navigator.pop(c, false), child: const Text('Batal')),
        TextButton(key: const Key('slDropOk'), onPressed: () => Navigator.pop(c, true),
            style: TextButton.styleFrom(foregroundColor: KC.error), child: const Text('Hapus')),
      ],
    ));
    if (ok != true) return;
    _drafts = [for (final x in _drafts) if (x.id != d.id) x];
    await _ms.write(_drafts);
    await widget.evidenceStore.prune(d.id, const {});
    if (mounted) setState(() { if (_d?.id == d.id) _d = null; });
  }

  /// Kirim satu draft. null = diterima; pesan = ditolak server.
  Future<String?> _send(SlDraft d) async {
    final svc = widget.submit;
    if (svc == null) throw const ApiOffline('Belum login');
    try {
      final up = await svc.uploadAll([for (final f in d.files) (d.id, f)], widget.evidenceStore);
      await svc.submit(id: d.id, kind: 'SL',
          payload: d.payload(up, userId: widget.user.id, username: widget.user.username), capturedAt: d.at);
      return null;
    } on ApiOffline {
      rethrow;
    } on ApiUnauthorized {
      rethrow;
    } on ApiException catch (e) {
      return e.message;
    }
  }

  List<String> _errors(SlDraft d) => slValidate(date: d.date, streamId: d.streamId, topicId: d.topicId,
      topicIds: d.modules,
      kampung: d.kampung, facIds: d.facIds, passing: _master?.passing, parts: d.parts, nFiles: d.files.length,
      notes: d.notes, today: _today);

  Future<void> _kirim() async {
    final d = _d;
    if (d == null) return;
    final errs = _errors(d);
    if (errs.isNotEmpty) {
      setState(() => _err = errs.take(4).join('\n'));
      return;
    }
    setState(() { _busy = true; _err = ''; _msg = ''; });
    await _save(d);
    try {
      final err = await _send(d);
      if (err != null) {
        d.state = 'REJECTED';
        d.error = err;
        await _ms.write(_drafts);
        if (mounted) setState(() { _err = 'Ditolak server: $err'; _busy = false; });
        return;
      }
      d.state = 'SENT';
      d.error = '';
      await _ms.write(_drafts);
      if (mounted) {
        setState(() { _d = null; _msg = 'Sekolah Lapang terkirim (${d.parts.length} peserta). ${kirimHint('SL')}'; _busy = false; });
      }
    } on ApiOffline {
      d.state = 'QUEUED';
      await _ms.write(_drafts);
      if (mounted) {
        setState(() { _d = null; _msg = 'Belum ada sinyal. Catatan SL tersimpan di HP dan dikirim nanti.'; _busy = false; });
      }
    } on ApiUnauthorized {
      if (mounted) setState(() { _err = 'Sesi habis. Masuk ulang lalu kirim lagi.'; _busy = false; });
    }
  }

  // --------------------------------------------------------------- kelompok

  Future<void> _addParts() async {
    final d = _d;
    if (d == null) return;
    final picked = await showModalBottomSheet<List<SlKebun>>(context: context, isScrollControlled: true,
        builder: (_) => _KebunPickSheet(items: _kebun, used: {for (final p in d.parts) p.kebunId},
            streamLabel: (c) => slStreamLabel[c] ?? c));
    if (picked == null || picked.isEmpty || !mounted) return;
    setState(() {
      d.parts = [...d.parts, for (final k in picked) SlPart(kebunId: k.id, petaniId: k.petaniId, code: k.code,
          petaniName: k.petaniName, kampung: k.kampung, stream: k.stream)];
      _err = '';
    });
  }

  Future<void> _addFac() async {
    final d = _d;
    final m = _master;
    if (d == null || m == null) return;
    final picked = await showModalBottomSheet<SlFac>(context: context, isScrollControlled: true,
        builder: (_) => _FacPickSheet(items: [for (final f in m.fac) if (!d.facIds.contains(f.id)) f]));
    if (picked == null || !mounted) return;
    setState(() {
      d.facIds = [...d.facIds, picked.id];
      d.facNames = [...d.facNames, picked.name];
    });
  }

  Future<void> _addPhoto({required bool camera}) async {
    final d = _d;
    if (d == null) return;
    setState(() => _picking = true);
    try {
      final room = slMaxPhotos - d.files.length;
      if (room <= 0) {
        setState(() => _msg = 'Maksimal $slMaxPhotos foto kegiatan.');
        return;
      }
      final picked = camera ? [?await widget.picker.camera()] : await widget.picker.files(max: room);
      var added = 0;
      String last = '';
      for (final p in picked) {
        try {
          final f = validateEvidence(rawName: p.name, bytes: p.bytes, existing: d.files,
              source: camera ? 'camera' : 'file', maxFiles: slMaxPhotos, maxDokumentasi: slMaxPhotos);
          await widget.evidenceStore.put(d.id, f, p.bytes);
          setState(() => d.files = [...d.files, f]);
          added++;
        } on EvidenceRejected catch (x) {
          last = x.message;
        }
      }
      if (mounted) setState(() => _msg = last.isNotEmpty ? last : added > 0 ? '$added foto ditambah' : '');
    } catch (_) {
      if (mounted) setState(() => _msg = camera ? 'Kamera tidak bisa dibuka' : 'File tidak bisa dibuka');
    } finally {
      if (mounted) setState(() => _picking = false);
    }
  }

  // -------------------------------------------------------------------- UI

  @override
  Widget build(BuildContext context) => Scaffold(
    appBar: AppBar(title: const Text('Sekolah Lapang'), actions: [
      IconButton(key: const Key('slRefresh'), tooltip: 'Perbarui data master', onPressed: _busy ? null : _refreshMaster,
          icon: const Icon(Icons.refresh)),
    ]),
    body: _d == null ? _list() : _form(_d!),
    bottomNavigationBar: _formFooter(),
  );

  Widget _list() {
    final done = [for (final d in _drafts) if (d.state == 'SENT') d];
    final open = [for (final d in _drafts) if (d.state != 'SENT') d];
    return ListView(children: [
      FormCard(child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
        const FieldLabel('Catat kegiatan', required: true),
        const Hint('Isi setelah kegiatan Sekolah Lapang berjalan: peserta, kehadiran, dan nilai pre/post test.'),
        const SizedBox(height: 10),
        FilledButton.icon(key: const Key('slNew'), onPressed: _busy ? null : _openNew,
            icon: const Icon(Icons.add), label: const Text('Catat Sekolah Lapang baru')),
        if (_master != null) Padding(padding: const EdgeInsets.only(top: 8),
            child: Text('Batas lulus aktif: ${_master!.passing ?? 'tidak terbaca (hubungi admin)'}'
                ' · ${_master!.topics.length} topik · ${_master!.fac.length} fasilitator',
                style: const TextStyle(fontSize: 12, color: KC.muted))),
      ])),
      if (_err.isNotEmpty) _note(_err, bad: true),
      if (_msg.isNotEmpty) _note(_msg),
      if (_busy) const Padding(padding: EdgeInsets.symmetric(vertical: 12), child: Center(child: CircularProgressIndicator())),
      if (open.isNotEmpty) ...[
        _section('Belum terkirim (${open.length})'),
        for (final d in open) _draftCard(d),
      ],
      if (done.isNotEmpty) ...[
        _section('Terkirim (${done.length})'),
        for (final d in done) _draftCard(d),
      ],
      if (_drafts.isEmpty && !_busy) const EmptyState(icon: Icons.school_outlined, title: 'Belum ada catatan SL',
          body: 'Catatan yang dibuat di HP akan muncul di sini, termasuk yang menunggu sinyal.'),
      const SizedBox(height: 24),
    ]);
  }

  Widget _section(String t) => Padding(padding: const EdgeInsets.fromLTRB(18, 16, 18, 4),
      child: Text(t, style: const TextStyle(fontSize: 13, fontWeight: FontWeight.w800, color: KC.text2)));

  Widget _note(String t, {bool bad = false, String? warnKey}) => Container(
    key: warnKey == null ? null : Key(warnKey),
    margin: const EdgeInsets.fromLTRB(14, 10, 14, 0),
    padding: const EdgeInsets.all(12),
    decoration: BoxDecoration(color: bad ? KC.errorSoft : KC.greenSoft, borderRadius: BorderRadius.circular(12)),
    child: Text(t, style: TextStyle(fontSize: 12.5, color: bad ? KC.error : KC.greenDark)),
  );

  Widget _draftCard(SlDraft d) {
    final sent = d.state == 'SENT';
    return FormCard(padding: const EdgeInsets.fromLTRB(16, 12, 12, 12), child: Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Row(children: [
          Expanded(child: Text(d.topicLabels.isEmpty
                  ? (d.topicLabel.isEmpty ? 'Sekolah Lapang' : d.topicLabel)
                  : (d.topicLabels.length == 1 ? d.topicLabels.first : '${d.topicLabels.first} +${d.topicLabels.length - 1} modul'),
              maxLines: 2, overflow: TextOverflow.ellipsis,
              style: const TextStyle(fontSize: 14.5, fontWeight: FontWeight.w700, color: KC.text))),
          Pill(switch (d.state) {
            'SENT' => 'Terkirim', 'QUEUED' => 'Menunggu sinyal', 'REJECTED' => 'Ditolak', _ => 'Draf',
          }, tone: switch (d.state) {
            'SENT' => PillTone.ok, 'QUEUED' => PillTone.info, 'REJECTED' => PillTone.bad, _ => PillTone.neutral,
          }),
        ]),
        const SizedBox(height: 4),
        Text('${d.date} · ${d.parts.length} peserta · ${d.facNames.isEmpty ? '—' : d.facNames.join(', ')}',
            maxLines: 2, overflow: TextOverflow.ellipsis, style: const TextStyle(fontSize: 12, color: KC.muted)),
        if (d.error.isNotEmpty) Padding(padding: const EdgeInsets.only(top: 4),
            child: Text(d.error, style: const TextStyle(fontSize: 12, color: KC.error))),
        const SizedBox(height: 6),
        Row(children: [
          TextButton(key: Key('slOpen_${d.id}'), onPressed: () => _openDraft(d), child: Text(sent ? 'Lihat' : 'Buka')),
          const Spacer(),
          if (!sent) IconButton(key: Key('slDrop_${d.id}'), tooltip: 'Hapus', onPressed: () => _drop(d),
              color: KC.muted, icon: const Icon(Icons.delete_outline, size: 20)),
        ]),
      ],
    ));
  }

  Widget _form(SlDraft d) {
    final m = _master;
    final keep = d.modules.toSet();
    final topics = m == null ? <SlTopic>[] : m.topicsFor(d.streamId, keepIds: keep);
    final passing = m?.passing;
    final pages = (d.parts.length / ptsPage).ceil();
    if (pages > 0 && _page >= pages) _page = pages - 1;
    final start = _page * ptsPage;
    final shown = d.parts.sublist(start.clamp(0, d.parts.length), (start + ptsPage).clamp(0, d.parts.length));
    final locked = d.state == 'SENT';
    final kampungItems = [for (final k in widget.kampungs) if (k.trim().isNotEmpty) k];
    final warn = [
      ...slModuleWarnings(cross: m?.modulesCrossStream(d.modules, d.streamId) ?? const []),
      ...slWarnings(streamCode: d.streamCode, parts: d.parts),
    ];

    return ListView(children: [
      Padding(padding: const EdgeInsets.fromLTRB(14, 8, 14, 0), child: Row(children: [
        TextButton.icon(key: const Key('slBack'), onPressed: () => setState(() { _d = null; _err = ''; _msg = ''; }),
            icon: const Icon(Icons.arrow_back, size: 18), label: const Text('Daftar')),
      ])),
      if (locked) _note('Catatan ini sudah terkirim. Kalau ada yang salah, batalkan (VOID) lewat web lalu catat ulang.'),
      if (_err.isNotEmpty) _note(_err, bad: true),
      if (_msg.isNotEmpty) _note(_msg),
      if (warn.isNotEmpty) _note(warn.take(4).join('\n'), warnKey: 'slWarn'),

      // Kegiatan
      FormCard(child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
        const FieldLabel('Kegiatan', required: true),
        FieldBlock(children: [
          const FieldLabel('Stream utama', required: true),
          KDropdown<String>(
            key: const Key('slStream'),
            value: d.streamId.isEmpty ? null : d.streamId,
            hint: 'Pilih stream',
            enabled: !locked,
            items: [for (final s in m?.streams ?? const <SlStream>[]) (s.id, s.label)],
            onChanged: (v) => _set(() {
              d.streamId = v;
              final s = m?.streams.where((x) => x.id == v).firstOrNull;
              d.streamCode = s?.code ?? '';
              // Bundle stream baru jadi pilihan awal (K6/K10). Modul pilihan lama yang tidak ada di
              // bundle baru dibuang supaya tidak ada modul "hantu" dari stream sebelumnya.
              final own = m!.bundleOwn(v);
              if (own.isNotEmpty) {
                d.setModules(own);
              } else {
                d.setModules(const []);
              }
            }),
          ),
        ]),
        FieldBlock(children: [
          FieldLabel('Modul sesi (${d.modules.length})', required: true),
          KModulePicker(
            key: const Key('slModules'),
            picked: d.modules,
            streamId: d.streamId,
            topics: topics,
            locked: locked,
            onChanged: (ids) => _set(() => d.setModules([for (final id in ids) ?_topicById(topics, id)])),
          ),
          // Bundle stream (K6): modul milik stream ini + modul umum, terpilih otomatis saat stream dipilih.
          if (!locked && d.streamId.isNotEmpty && topics.isNotEmpty)
            Padding(
              padding: const EdgeInsets.only(top: 8),
              child: Wrap(spacing: 8, runSpacing: 6, children: [
                ActionChip(
                  key: const Key('slUseBundle'),
                  label: const Text('Pakai bundle saja'),
                  visualDensity: VisualDensity.compact,
                  avatar: const Icon(Icons.download_done, size: 16),
                  onPressed: () => _set(() => d.setModules(m!.bundleOwn(d.streamId))),
                ),
              ]),
            ),
          Hint(d.streamId.isEmpty
              ? 'Pilih stream dulu.'
              : 'Bundle stream ini: ${m?.bundleOwn(d.streamId).map((t) => t.label).join(', ') ?? '-'}. '
                  'Modul umum boleh ditambah bila memang diajarkan.'),
          if (topics.isEmpty && d.streamId.isNotEmpty)
            const Hint('Belum ada modul untuk stream ini. Tambah di web (Master topik SL).'),
        ]),
        FieldBlock(children: [
          const FieldLabel('Tanggal pelaksanaan', required: true),
          KDateField(key: const Key('slDate'), value: d.date, last: _today, enabled: !locked,
              onChanged: (v) => _set(() => d.date = v)),
          const Hint('Catat setelah kegiatan berjalan; tanggal tidak boleh setelah hari ini.'),
        ]),
        FieldBlock(children: [
          const FieldLabel('Kampung pelaksanaan', required: true),
          if (kampungItems.isEmpty)
            TextFormField(
              key: const Key('slKampung'),
              initialValue: d.kampung,
              enabled: !locked,
              decoration: const InputDecoration(hintText: 'Nama kampung'),
              onChanged: (v) => d.kampung = v,
            )
          else
            KDropdown<String>(
              key: const Key('slKampung'),
              value: d.kampung.isEmpty ? null : d.kampung,
              hint: 'Pilih kampung',
              enabled: !locked,
              items: [for (final k in kampungItems) (k, k)],
              onChanged: (v) => _set(() => d.kampung = v),
            ),
        ]),
        FieldBlock(children: [
          const FieldLabel('Catatan kegiatan', optional: true),
          TextFormField(
            key: const Key('slNotes'),
            initialValue: d.notes,
            enabled: !locked,
            maxLines: 3,
            maxLength: slNoteMax,
            decoration: const InputDecoration(hintText: 'Ringkas materi/kegiatan (opsional)'),
            onChanged: (v) => d.notes = v,
          ),
        ]),
      ])),

      // Fasilitator
      FormCard(child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
        FieldLabel('Fasilitator (${d.facIds.length})', required: true),
        const Hint('Fasilitator = user PFF, PFC, atau Supervisor. Akun yang login otomatis terisi.'),
        const SizedBox(height: 8),
        Wrap(spacing: 8, runSpacing: 8, children: [
          for (var i = 0; i < d.facIds.length; i++)
            Chip(
              key: Key('slFacChip_${d.facIds[i]}'),
              label: Text(d.facNames.length > i ? d.facNames[i] : d.facIds[i]),
              onDeleted: locked ? null : () => _set(() {
                d.facIds.removeAt(i);
                if (d.facNames.length > i) d.facNames.removeAt(i);
              }),
            ),
        ]),
        if (!locked) Padding(padding: const EdgeInsets.only(top: 8), child: Align(alignment: Alignment.centerLeft,
            child: OutlinedButton.icon(key: const Key('slAddFac'), onPressed: _addFac,
                icon: const Icon(Icons.person_add_alt, size: 18), label: const Text('Tambah fasilitator')))),
      ])),

      // Peserta
      FormCard(child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
        FieldLabel('Peserta (${d.parts.length})', required: true),
        const Hint('Peserta = petani + kebun. Kehadiran dan nilai pre/post test diisi per orang.'),
        const SizedBox(height: 8),
        if (!locked) Align(alignment: Alignment.centerLeft, child: OutlinedButton.icon(
          key: const Key('slAddPart'), onPressed: _addParts,
          icon: const Icon(Icons.add, size: 18), label: const Text('Tambah peserta'))),
        if (d.parts.isEmpty) const Padding(padding: EdgeInsets.only(top: 10),
            child: Text('Belum ada peserta.', style: TextStyle(fontSize: 12.5, color: KC.muted))),
        for (var i = 0; i < shown.length; i++)
          _partRow(d, shown[i], start + i + 1, locked, passing),
        if (d.parts.length > ptsPage) _pager(d, pages),
        const SizedBox(height: 8),
        if (d.parts.isNotEmpty) Padding(padding: const EdgeInsets.only(top: 2), child: Text(
          'Lulus ${d.parts.where((p) => p.state(passing) == 'FULFILLED').length} dari ${d.parts.length} peserta'
          '${passing == null ? ' (batas lulus belum terbaca)' : ' · batas lulus $passing'}',
          style: const TextStyle(fontSize: 12, color: KC.text2))),
      ])),

      // Foto kegiatan
      FormCard(child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
        FieldLabel('Foto kegiatan (${d.files.length}/$slMaxPhotos)', required: true),
        const Hint('Minimal 1 foto kegiatan. Bisa kamera atau file (jpg/png/heic/pdf, maks 5 MB per file).'),
        const SizedBox(height: 8),
        TileGrid(children: [
          for (final f in d.files) FileTile(
            key: Key('slFile_${f.id}'),
            file: f,
            caption: f.name,
            bytes: () => widget.evidenceStore.read(d.id, f),
            onTap: () {},
            onRemove: locked ? null : () => _set(() => d.files = [for (final x in d.files) if (x.id != f.id) x]),
            removeTooltip: 'Lepas ${f.name}',
            removeKey: Key('slFileDrop_${f.id}'),
          ),
          if (!locked && d.files.length < slMaxPhotos)
            AddTile(key: const Key('slPhoto'), icon: Icons.photo_camera_outlined, label: 'Foto',
                onPressed: _picking ? null : () => _addPhoto(camera: true)),
          if (!locked && d.files.length < slMaxPhotos)
            AddTile(key: const Key('slAttach'), icon: Icons.attach_file, label: 'File',
                onPressed: _picking ? null : () => _addPhoto(camera: false)),
        ]),
      ])),

      if (!locked) const SizedBox(height: 24),
    ]);
  }

  /// Bar tombol bawah form: nempel di layar, tidak ikut ter-scroll.
  Widget? _formFooter() {
    final d = _d;
    if (d == null || d.state == 'SENT') return null;
    return SafeArea(child: Padding(
      padding: const EdgeInsets.fromLTRB(14, 8, 14, 10),
      child: Row(children: [
        Expanded(child: OutlinedButton(key: const Key('slSaveDraft'), onPressed: _busy ? null : () async {
          await _save(d);
          if (mounted) setState(() => _msg = 'Draft tersimpan di HP.');
        }, child: const Text('Simpan draft'))),
        const SizedBox(width: 10),
        Expanded(child: FilledButton(key: const Key('slKirim'), onPressed: _busy ? null : _kirim,
            child: Text(_busy ? 'Mengirim…' : 'Ajukan'))),
      ]),
    ));
  }

  Widget _pager(SlDraft d, int pages) {
    final from = _page * ptsPage + 1;
    final to = ((_page + 1) * ptsPage).clamp(0, d.parts.length);
    return Padding(padding: const EdgeInsets.only(top: 6), child: Row(children: [
      Text('$from–$to dari ${d.parts.length}', style: const TextStyle(fontSize: 12, color: KC.muted)),
      const Spacer(),
      IconButton(key: const Key('slPtPrev'), onPressed: _page > 0 ? () => _set(() => _page--) : null,
          visualDensity: VisualDensity.compact, icon: const Icon(Icons.chevron_left)),
      Text('${_page + 1}/$pages', style: const TextStyle(fontSize: 12, color: KC.text2)),
      IconButton(key: const Key('slPtNext'), onPressed: _page + 1 < pages ? () => _set(() => _page++) : null,
          visualDensity: VisualDensity.compact, icon: const Icon(Icons.chevron_right)),
    ]));
  }

  Widget _partRow(SlDraft d, SlPart p, int no, bool locked, num? passing) {
    final st = p.state(passing);
    final tone = switch (st) {
      'FULFILLED' => PillTone.ok, 'NOT_PRESENT' => PillTone.neutral, _ => PillTone.bad,
    };
    return Container(
      key: Key('slPart_$no'),
      padding: const EdgeInsets.only(top: 10),
      decoration: const BoxDecoration(border: Border(top: BorderSide(color: KC.border2))),
      child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
        Row(children: [
          Text('$no. ', style: const TextStyle(fontSize: 13, fontWeight: FontWeight.w800, color: KC.text2)),
          Expanded(child: Text(p.code.isEmpty ? p.kebunId : p.code, maxLines: 1, overflow: TextOverflow.ellipsis,
              style: const TextStyle(fontSize: 14, fontWeight: FontWeight.w700, color: KC.text))),
          Pill(slStateLabel[st] ?? st, tone: tone),
          if (!locked) IconButton(key: Key('slPartDrop_$no'), tooltip: 'Hapus peserta',
              visualDensity: VisualDensity.compact, color: KC.muted, icon: const Icon(Icons.close, size: 18),
              onPressed: () => _set(() => d.parts.remove(p))),
        ]),
        Text([p.petaniName, if (p.kampung.isNotEmpty) p.kampung,
            slStreamLabel[p.stream] ?? p.stream].where((x) => x.isNotEmpty).join(' · '),
            maxLines: 1, overflow: TextOverflow.ellipsis, style: const TextStyle(fontSize: 12, color: KC.muted)),
        const SizedBox(height: 6),
        Row(children: [
          for (final a in const [('PRESENT', 'Hadir'), ('ABSENT', 'Tidak hadir')]) ...[
            ChoiceChip(
              key: Key('slAtt_${a.$1}_$no'),
              label: Text(a.$2, style: const TextStyle(fontSize: 12.5)),
              selected: p.att == a.$1,
              onSelected: locked ? null : (_) => _set(() {
                p.att = a.$1;
                if (a.$1 == 'ABSENT') { p.pre = null; p.post = null; }
              }),
            ),
            const SizedBox(width: 6),
          ],
        ]),
        if (p.att == 'PRESENT') Padding(padding: const EdgeInsets.only(top: 8), child: Row(children: [
          Expanded(child: _NumIn(key: Key('slPre_$no'), label: 'Pre', value: p.pre, enabled: !locked,
              onChanged: (v) => _set(() => p.pre = v))),
          const SizedBox(width: 10),
          Expanded(child: _NumIn(key: Key('slPost_$no'), label: 'Post', value: p.post, enabled: !locked,
              onChanged: (v) => _set(() => p.post = v))),
        ])),
        if (!locked && p.att == 'PRESENT') Padding(padding: const EdgeInsets.only(top: 6), child: TextFormField(
          key: Key('slNote_$no'),
          initialValue: p.note,
          maxLength: slRowNoteMax,
          style: const TextStyle(fontSize: 13),
          decoration: const InputDecoration(hintText: 'Catatan fasilitator (opsional)', isDense: true,
              counterText: ''),
          onChanged: (v) => p.note = v,
        )),
        const SizedBox(height: 4),
      ]),
    );
  }
}

/// Input angka 0–100 (nilai pre/post test).
class _NumIn extends StatefulWidget {
  const _NumIn({super.key, required this.label, required this.value, required this.onChanged, this.enabled = true});
  final String label;
  final num? value;
  final ValueChanged<num?> onChanged;
  final bool enabled;
  @override
  State<_NumIn> createState() => _NumInState();
}

class _NumInState extends State<_NumIn> {
  late final TextEditingController _c = TextEditingController(text: widget.value?.toString() ?? '');

  @override
  void dispose() {
    _c.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => TextFormField(
    controller: _c,
    enabled: widget.enabled,
    keyboardType: const TextInputType.numberWithOptions(decimal: true),
    style: const TextStyle(fontSize: 14),
    decoration: InputDecoration(labelText: widget.label, isDense: true),
    onChanged: (v) {
      final t = v.trim();
      widget.onChanged(t.isEmpty ? null : num.tryParse(t));
    },
  );
}
class _KebunPickSheet extends StatefulWidget {
  const _KebunPickSheet({required this.items, required this.used, required this.streamLabel});
  final List<SlKebun> items;
  final Set<String> used;
  final String Function(String) streamLabel;
  @override
  State<_KebunPickSheet> createState() => _KebunPickSheetState();
}

class _KebunPickSheetState extends State<_KebunPickSheet> {
  String _q = '';
  final Set<String> _sel = {};

  @override
  Widget build(BuildContext context) {
    final q = _q.trim().toLowerCase();
    final rows = [
      for (final k in widget.items)
        if (!widget.used.contains(k.id) &&
            (q.isEmpty || k.code.toLowerCase().contains(q) || k.petaniName.toLowerCase().contains(q) ||
                k.kampung.toLowerCase().contains(q)))
          k,
    ];
    return SheetFrame(title: 'Tambah peserta (${rows.length} kebun)', child: Column(mainAxisSize: MainAxisSize.min, children: [
      Padding(padding: const EdgeInsets.fromLTRB(16, 0, 16, 8), child: TextField(
        key: const Key('slKebunQuery'),
        decoration: const InputDecoration(hintText: 'Cari kode kebun / nama petani / kampung',
            prefixIcon: Icon(Icons.search, color: KC.faint)),
        onChanged: (v) => setState(() => _q = v),
      )),
      Flexible(child: rows.isEmpty
          ? const EmptyState(icon: Icons.search_off, title: 'Tidak ada kebun cocok',
              body: 'Perbarui data dari beranda saat ada sinyal, atau hapus peserta yang sudah ada.')
          : ListView.builder(itemCount: rows.length, shrinkWrap: true, itemBuilder: (_, i) {
              final k = rows[i];
              final on = _sel.contains(k.id);
              return CheckboxListTile(
                key: Key('slKebun_${k.id}'), value: on, dense: true,
                title: Text(k.code, style: const TextStyle(fontWeight: FontWeight.w700, fontSize: 14)),
                subtitle: Text([k.petaniName, if (k.kampung.isNotEmpty) k.kampung,
                    widget.streamLabel(k.stream)].where((x) => x.isNotEmpty).join(' · '),
                    maxLines: 1, overflow: TextOverflow.ellipsis, style: const TextStyle(fontSize: 12)),
                onChanged: (v) => setState(() => v == true ? _sel.add(k.id) : _sel.remove(k.id)),
              );
            })),
      Padding(padding: const EdgeInsets.all(12), child: SizedBox(width: double.infinity, child: FilledButton(
        key: const Key('slKebunAdd'), onPressed: _sel.isEmpty ? null : () => Navigator.pop(context,
            [for (final k in widget.items) if (_sel.contains(k.id)) k]),
        child: Text(_sel.isEmpty ? 'Pilih kebun dulu' : 'Tambah ${_sel.length} peserta'),
      ))),
    ]));
  }
}

class _FacPickSheet extends StatefulWidget {
  const _FacPickSheet({required this.items});
  final List<SlFac> items;
  @override
  State<_FacPickSheet> createState() => _FacPickSheetState();
}

class _FacPickSheetState extends State<_FacPickSheet> {
  String _q = '';

  @override
  Widget build(BuildContext context) {
    final q = _q.trim().toLowerCase();
    final rows = [for (final f in widget.items) if (q.isEmpty || f.name.toLowerCase().contains(q)) f];
    return SheetFrame(title: 'Tambah fasilitator (${rows.length})', child: Column(mainAxisSize: MainAxisSize.min, children: [
      Padding(padding: const EdgeInsets.fromLTRB(16, 0, 16, 8), child: TextField(
        key: const Key('slFacQuery'),
        decoration: const InputDecoration(hintText: 'Cari nama fasilitator',
            prefixIcon: Icon(Icons.search, color: KC.faint)),
        onChanged: (v) => setState(() => _q = v),
      )),
      Flexible(child: rows.isEmpty
          ? const EmptyState(icon: Icons.person_off_outlined, title: 'Tidak ada fasilitator cocok',
              body: 'Fasilitator = user dengan peran PFF, PFC, atau Supervisor.')
          : ListView.builder(itemCount: rows.length, shrinkWrap: true, itemBuilder: (_, i) =>
              ListTile(key: Key('slFac_${rows[i].id}'), dense: true, title: Text(rows[i].name),
                  onTap: () => Navigator.pop(context, rows[i])))),
    ]));
  }
}
/// Cari modul berdasarkan id (label bisa kosong bila modul sudah nonaktif di master).
SlTopic? _topicById(List<SlTopic> topics, String id) {
  for (final t in topics) {
    if (t.id == id) return t;
  }
  return null;
}

/// Pemilih modul sesi (multi) — doc 151 K1/K6.
///
/// Kenapa bukan dropdown biasa: web mengizinkan satu sesi mengajarkan beberapa modul, dan modul yang
/// dipilih menentukan ceklis kelulusan Petani (K2/K7). Tombol simpan tetap satu, tapi petugas harus
/// bisa melihat seluruh modul yang diajarkan sekaligus — bukan satu per satu.
///
/// Bentuknya disamakan dengan input Fasilitator (permintaan owner 2026-11-19): modul terpilih jadi
/// **chip** (semua kelihatan sekaligus, bisa dihapus per chip) dan menambah modul lewat sheet berisi
/// daftar + pencarian. Semantik tidak berubah: banyak modul per sesi, modul stream lain tetap ditandai,
/// dan ceklis kelulusan Petani tetap mengikuti daftar modul sesi.
class KModulePicker extends StatelessWidget {
  const KModulePicker({super.key, required this.picked, required this.streamId, required this.topics,
      required this.onChanged, this.locked = false});

  final List<String> picked;
  final String streamId;
  final List<SlTopic> topics;
  final ValueChanged<List<String>> onChanged;
  final bool locked;

  SlTopic? _find(String id) {
    for (final t in topics) {
      if (t.id == id) return t;
    }
    return null;
  }

  Future<void> _open(BuildContext context) async {
    final next = await showKSheet<List<String>>(context,
        (_) => _ModPickSheet(topics: topics, picked: picked, streamId: streamId));
    if (next != null) onChanged(next);
  }

  @override
  Widget build(BuildContext context) {
    if (topics.isEmpty) {
      return Text(streamId.isEmpty ? 'Pilih stream dulu.' : 'Belum ada modul.',
          style: const TextStyle(fontSize: 13, color: KC.muted));
    }
    return Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
      if (picked.isEmpty)
        const Text('Belum ada modul dipilih.', key: Key('slModEmpty'),
            style: TextStyle(fontSize: 12.5, color: KC.muted))
      else
        Wrap(spacing: 8, runSpacing: 8, children: [
          for (final id in picked)
            Chip(
              key: Key('slModChip-$id'),
              label: Text(_find(id)?.label ?? id),
              onDeleted: locked ? null : () => onChanged([...picked]..remove(id)),
            ),
        ]),
      if (!locked) Padding(
        padding: const EdgeInsets.only(top: 8),
        child: Align(alignment: Alignment.centerLeft, child: OutlinedButton.icon(
            key: const Key('slAddMod'), onPressed: () => _open(context),
            icon: const Icon(Icons.playlist_add, size: 18), label: const Text('Tambah modul'))),
      ),
    ]);
  }
}

/// Sheet tambah modul sesi — banyak pilih sekaligus + pencarian (pola sama dengan sheet fasilitator).
class _ModPickSheet extends StatefulWidget {
  const _ModPickSheet({required this.topics, required this.picked, required this.streamId});
  final List<SlTopic> topics;
  final List<String> picked;
  final String streamId;
  @override
  State<_ModPickSheet> createState() => _ModPickSheetState();
}

class _ModPickSheetState extends State<_ModPickSheet> {
  late final List<String> _sel = [...widget.picked];
  String _q = '';

  @override
  Widget build(BuildContext context) {
    final q = _q.trim().toLowerCase();
    final rows = [for (final t in widget.topics) if (q.isEmpty || t.label.toLowerCase().contains(q)) t];
    return SheetFrame(title: 'Modul sesi (${_sel.length} dipilih)', child: Column(mainAxisSize: MainAxisSize.min, children: [
      Padding(padding: const EdgeInsets.fromLTRB(16, 0, 16, 8), child: TextField(
        key: const Key('slModQuery'),
        decoration: const InputDecoration(hintText: 'Cari modul sesi',
            prefixIcon: Icon(Icons.search, color: KC.faint)),
        onChanged: (v) => setState(() => _q = v),
      )),
      Flexible(child: rows.isEmpty
          ? const EmptyState(icon: Icons.search_off, title: 'Tidak ada modul cocok',
              body: 'Modul diatur di web (Master topik SL).')
          : ListView.builder(itemCount: rows.length, shrinkWrap: true, itemBuilder: (_, i) {
              final t = rows[i];
              final on = _sel.contains(t.id);
              return ListTile(
                key: Key('slMod-${t.id}'),
                dense: true,
                leading: Icon(on ? Icons.check_box : Icons.check_box_outline_blank,
                    size: 20, color: on ? KC.green : KC.faint),
                title: Text(t.label),
                // Modul stream lain ditandai di sini juga, bukan hanya lewat peringatan di atas form.
                trailing: (t.streamId != null && widget.streamId.isNotEmpty && t.streamId != widget.streamId)
                    ? const Text('stream lain', style: TextStyle(fontSize: 11, color: KC.warn))
                    : null,
                onTap: () => setState(() => on ? _sel.remove(t.id) : _sel.add(t.id)),
              );
            })),
      Padding(padding: const EdgeInsets.fromLTRB(16, 8, 16, 12), child: SizedBox(width: double.infinity,
        child: FilledButton(key: const Key('slModDone'), onPressed: () => Navigator.pop(context, _sel),
            child: const Text('Simpan pilihan modul')))),
    ]));
  }
}
