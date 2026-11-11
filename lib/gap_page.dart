import 'dart:convert';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart' show rootBundle;

import 'doc_slots.dart';
import 'evidence.dart';
import 'form_kit.dart' show EmptyState, FieldLabel, FormCard, KDateField, SheetFrame, noKebunText;
import 'gap.dart';
import 'gap_view.dart';
import 'kebun_geo.dart';
import 'main.dart' show DraftStore;
import 'polygon_editor.dart' show LocationSource;
import 'server.dart';
import 'session.dart';
import 'theme.dart';

export 'gap_view.dart' show fmtScore;

/// Sumber paket GAP. Kelak: unduhan server setelah login.
abstract class GapPackageSource {
  Future<GapPackage> load();
}

class AssetGapPackageSource implements GapPackageSource {
  const AssetGapPackageSource();
  @override
  Future<GapPackage> load() async => GapPackage.fromJson(
      jsonDecode(await rootBundle.loadString('assets/gap_package_fixture.json')) as Map<String, dynamic>);
}

/// Kebun contoh + riwayat GAP-nya (kelak dari server, untuk auto-scope).
const fixtureGapKebun = [
  GapKebunContext(id: 'fx-kb-dev', label: 'KB-FX-001 · Petani Contoh A', stream: 'DEVELOPMENT',
      hint: 'Development'),
  GapKebunContext(id: 'fx-kb-pres1', label: 'KB-FX-002 · Petani Contoh B', stream: 'PRESERVATION',
      devFinal: true, hint: 'Preservation · ada GAP DEV FINAL, belum continuation'),
  GapKebunContext(id: 'fx-kb-pres2', label: 'KB-FX-003 · Petani Uji C', stream: 'PRESERVATION',
      devFinal: true, contDone: true, hint: 'Preservation · continuation sudah ada'),
  GapKebunContext(id: 'fx-kb-rehab', label: 'KB-FX-004 · Petani Contoh A', stream: 'REHABILITATION',
      hint: 'Rehabilitation'),
];


class GapPage extends StatefulWidget {
  const GapPage({super.key, required this.owner, required this.store,
      this.packages = const AssetGapPackageSource(), this.kebun = fixtureGapKebun, this.today,
      this.picker = const PlatformEvidencePicker(),
      this.evidenceStore = const AppDirEvidenceStore(folder: 'evidence_gap'), this.submit, this.user, this.openId,
      this.location, this.kebunId});
  /// Dari Peta kebun: buka draft GAP kebun ini yang belum diajukan, atau buat baru.
  final String? kebunId;
  /// GPS untuk cek lokasi vs batas kebun saat simpan (hanya akun login).
  final LocationSource? location;
  /// Dari beranda: langsung buka draft GAP dengan id ini.
  final String? openId;
  final SubmitService? submit;
  final SessionUser? user;
  final EvidencePicker picker;
  final EvidenceStore evidenceStore;
  final String owner;
  final DraftStore store;
  final GapPackageSource packages;
  final List<GapKebunContext> kebun;
  final DateTime? today;
  @override
  State<GapPage> createState() => _GapPageState();
}

class _GapPageState extends State<GapPage> {
  GapPackage? _pkg;
  String? _error;
  List<GapDraft> _drafts = [];
  GapDraft? _active;
  /// Salinan JSON saat terakhir disimpan, untuk deteksi perubahan.
  String _savedJson = '';
  final _date = TextEditingController();
  final _notes = TextEditingController();
  String _message = '';
  bool _picking = false;
  bool _busy = false;

  String get _key => 'gap:${widget.owner}';

  @override
  void initState() {
    super.initState();
    _init();
  }

  Future<void> _init() async {
    try {
      final pkg = await widget.packages.load();
      final raw = await widget.store.read(_key);
      if (!mounted) return;
      setState(() { _pkg = pkg; _drafts = decodeGapDrafts(raw); });
      final o = _drafts.where((d) => d.id == widget.openId).firstOrNull;
      if (o != null) {
        _open(o);
      } else if (widget.kebunId != null) {
        final kid = widget.kebunId!;
        final ex = _drafts.reversed.where((d) => d.kebunId == kid && !(widget.submit?.isSent(d.id) ?? false)).firstOrNull;
        final k = widget.kebun.where((k) => k.id == kid).firstOrNull;
        if (ex != null) {
          _open(ex);
        } else if (k != null) {
          _startFor(k);
        } else {
          setState(() => _message = 'Kebun ini belum ada di data GAP HP. Perbarui data di beranda.');
        }
      }
      // Baca sukses → buang folder evidence GAP yang tidak dirujuk draft mana pun.
      widget.evidenceStore.removeOrphans({for (final d in _drafts) d.id}).catchError((_) {});
    } catch (e) {
      if (mounted) setState(() => _error = 'Paket GAP tidak bisa dibaca: $e');
    }
  }

  @override
  void dispose() {
    _date.dispose(); _notes.dispose();
    super.dispose();
  }

  bool get _dirty => _active != null && jsonEncode(_snapshot().toJson()) != _savedJson;

  GapDraft _snapshot() {
    final a = _active!;
    return GapDraft(id: a.id, kebunId: a.kebunId, kebunLabel: a.kebunLabel, scope: a.scope,
        packageVersion: a.packageVersion, configId: a.configId, date: _date.text.trim(),
        notes: _notes.text.trim(), answers: Map.of(a.answers), createdAt: a.createdAt,
        evidence: List.of(a.evidence), geo: a.geo);
  }

  void _open(GapDraft d) {
    final copy = GapDraft.fromJson(d.toJson())!;
    setState(() {
      _active = copy;
      _date.text = copy.date; _notes.text = copy.notes;
      _savedJson = _drafts.any((x) => x.id == d.id) ? jsonEncode(copy.toJson()) : '';
      _message = '';
    });
  }

  Future<void> _new() async {
    // Sama dengan pemilih kebun Kunjungan kebun (owner 2026-11-11): bottom sheet + cari + daftar.
    final k = await showModalBottomSheet<GapKebunContext>(context: context, isScrollControlled: true,
        builder: (_) => _GapKebunPicker(kebun: widget.kebun));
    if (k == null || !mounted) return;
    _startFor(k);
  }

  /// Draft GAP baru untuk kebun [k], tanggal default hari ini.
  void _startFor(GapKebunContext k) {
    final pkg = _pkg!;
    _open(GapDraft(kebunId: k.id, kebunLabel: k.label, scope: gapScopeFor(k),
        packageVersion: pkg.versionNo, configId: pkg.configId, date: _ymd(widget.today ?? DateTime.now())));
  }

  Future<bool> _confirmLeave() async {
    if (!_dirty) return true;
    final r = await showDialog<bool>(context: context, builder: (c) => AlertDialog(
      title: const Text('Perubahan belum disimpan'),
      content: const Text('Jawaban GAP yang belum disimpan akan hilang.'),
      actions: [
        TextButton(onPressed: () => Navigator.pop(c, false), child: const Text('Batal')),
        TextButton(onPressed: () => Navigator.pop(c, true), child: const Text('Buang perubahan')),
      ],
    ));
    return r == true;
  }

  bool get _sent => _active != null && (widget.submit?.isSent(_active!.id) ?? false);

  Future<void> _submitGap() async {
    final svc = widget.submit, user = widget.user, pkg = _pkg;
    if (svc == null || user == null || pkg == null || _active == null || _busy) return;
    if (_dirty || !_drafts.any((x) => x.id == _active!.id)) {
      setState(() => _message = 'Simpan draft dulu sebelum diajukan');
      return;
    }
    final d = _active!;
    final miss = gapMissing(d, pkg, today: widget.today);
    if (miss.isNotEmpty) {
      setState(() => _message = 'Belum bisa diajukan: ${miss.join(', ')}');
      return;
    }
    final ok = await showDialog<bool>(context: context, builder: (c) => AlertDialog(
      title: const Text('Ajukan GAP ke server?'),
      content: Text('${d.kebunLabel} · ${d.answers.length} jawaban · ${d.evidence.length} evidence.\n'
          'Skor akhir dihitung ulang server. Setelah terkirim draft tidak bisa diubah.'),
      actions: [
        TextButton(onPressed: () => Navigator.pop(c, false), child: const Text('Batal')),
        TextButton(key: const Key('gapConfirmSubmit'), onPressed: () => Navigator.pop(c, true), child: const Text('Ajukan')),
      ],
    ));
    if (ok != true || !mounted) return;
    setState(() { _busy = true; _message = 'Mengirim…'; });
    try {
      final up = await svc.uploadAll([for (final f in d.evidence) (d.id, f)], widget.evidenceStore,
          progress: (a, n) { if (mounted) setState(() => _message = 'Upload evidence $a/$n…'); });
      await svc.submit(id: d.id, kind: 'GAP', payload: gapPayload(d, pkg, up, user: user),
          capturedAt: DateTime.now().toUtc().toIso8601String());
      if (mounted) setState(() => _message = 'Terkirim · menunggu review');
    } on ApiException catch (e) {
      if (mounted) {
        setState(() => _message = e is ApiOffline
            ? 'Belum terkirim: ${e.message}. Draft aman, coba lagi saat ada sinyal.'
            : 'Belum terkirim: ${e.message}');
      }
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  Future<void> _save() async {
    if (_sent) {
      setState(() => _message = 'GAP ini sudah diajukan, tidak bisa diubah');
      return;
    }
    final u = widget.user;
    if (u != null && _active != null) {
      setState(() => _message = 'Menyimpan & mengecek lokasi…');
      final g = await captureGeo(widget.location, widget.store, u.id, [_active!.kebunId]);
      if (!mounted) return;
      _active!.geo = mergeGeo(_active!.geo, g);
    }
    final d = _snapshot();
    final next = [for (final x in _drafts) if (x.id != d.id) x, d];
    try {
      await widget.store.write(_key, encodeGapDrafts(next));
    } catch (e) {
      setState(() => _message = 'Gagal menyimpan: $e');
      return;
    }
    if (!mounted) return;
    setState(() {
      // _active harus salinan: kalau objek yang sama dengan isi _drafts,
      // mengubah jawaban setelah simpan ikut mengubah daftar tersimpan.
      _drafts = next; _active = GapDraft.fromJson(d.toJson()); _savedJson = jsonEncode(d.toJson());
      _message = 'Draft GAP tersimpan di perangkat${d.geo == null ? '' : '\n${geoLabel(d.geo).text}'}';
    });
    widget.evidenceStore.prune(d.id, {for (final e in d.evidence) e.id}).catchError((_) {});
  }

  Future<void> _delete() async {
    final d = _active!;
    final saved = _drafts.any((x) => x.id == d.id);
    final ok = await showDialog<bool>(context: context, builder: (c) => AlertDialog(
      title: const Text('Hapus draft GAP?'),
      content: Text('Penilaian ${d.kebunLabel}${d.evidence.isEmpty ? '' : ' beserta ${d.evidence.length} evidence'} '
          'dihapus dari perangkat. Tidak bisa dibatalkan.'),
      actions: [
        TextButton(onPressed: () => Navigator.pop(c, false), child: const Text('Batal')),
        TextButton(key: const Key('gapConfirmDelete'), onPressed: () => Navigator.pop(c, true),
            child: const Text('Hapus')),
      ],
    ));
    if (ok != true || !mounted) return;
    final next = [for (final x in _drafts) if (x.id != d.id) x];
    try {
      if (saved) await widget.store.write(_key, encodeGapDrafts(next));
    } catch (e) {
      if (mounted) setState(() => _message = 'Gagal menghapus: $e');
      return;
    }
    widget.evidenceStore.removeOrphans({for (final x in next) x.id}).catchError((_) {});
    if (!mounted) return;
    setState(() { _drafts = next; _active = null; _savedJson = ''; });
    ScaffoldMessenger.of(context).showSnackBar(const SnackBar(content: Text('Draft GAP dihapus')));
  }

  Future<void> _addEvidence({required bool camera}) async {
    final d = _active!;
    final room = gapEvMax - d.evidence.length;
    if (_picking || room <= 0) return;
    setState(() { _picking = true; _message = ''; });
    final rejected = <String>[];
    var added = 0;
    try {
      final picked = camera ? [?await widget.picker.camera()] : await widget.picker.files(max: room);
      for (final p in picked) {
        try {
          final f = validateEvidence(rawName: p.name, bytes: p.bytes, existing: d.evidence,
              source: camera ? 'camera' : 'file', maxFiles: gapEvMax, maxDokumentasi: gapEvMax);
          await widget.evidenceStore.put(d.id, f, p.bytes);
          d.evidence = [...d.evidence, f];
          added++;
        } on EvidenceRejected catch (e) {
          rejected.add(e.message);
        }
      }
    } catch (_) {
      rejected.add(camera ? 'Kamera tidak bisa dibuka' : 'File tidak bisa dibuka');
    } finally {
      if (mounted) {
        setState(() {
          _picking = false;
          _message = [if (added > 0) '$added evidence ditambah · simpan draft supaya tersimpan', ...rejected]
              .join('\n');
        });
      }
    }
  }

  @override
  Widget build(BuildContext context) {
    if (_error != null) return Scaffold(appBar: AppBar(title: const Text('GAP')), body: Center(child: Text(_error!)));
    if (_pkg == null) return const Scaffold(body: Center(child: CircularProgressIndicator()));
    return PopScope(
      canPop: _active == null,
      onPopInvokedWithResult: (did, _) async {
        if (did) return;
        if (await _confirmLeave() && mounted) setState(() => _active = null);
      },
      child: _active == null ? _list() : _editor(),
    );
  }

  Widget _list() {
    final pkg = _pkg!;
    return Scaffold(
      appBar: AppBar(title: const Text('Draft GAP')),
      floatingActionButton: widget.user != null && widget.kebun.isEmpty ? null : FloatingActionButton.extended(
          key: const Key('gapNew'), onPressed: _new, icon: const Icon(Icons.add), label: const Text('GAP baru')),
      body: withNetBanner(widget.submit?.api, ListView(padding: const EdgeInsets.all(16), children: [
        Text('Paket GAP v${pkg.versionNo}${widget.user == null ? ' (contoh dari staging)' : ''} · '
            '${pkg.scopes.map((k, v) => MapEntry(k, v.length)).entries.map((e) => '${e.key} ${e.value}').join(' · ')} parameter',
            style: const TextStyle(fontSize: 12, color: KC.muted)),
        const SizedBox(height: 8),
        if (_drafts.isEmpty)
          widget.user != null && widget.kebun.isEmpty
              ? EmptyState(key: const Key('gapEmpty'), icon: Icons.fact_check_outlined,
                  title: noKebunText(widget.user!.kampungId).$1, body: noKebunText(widget.user!.kampungId).$2)
              : const EmptyState(key: Key('gapEmpty'), icon: Icons.fact_check_outlined,
                  title: 'Belum ada draft GAP.', body: 'Ketuk "GAP baru", pilih kebun, lalu isi penilaian.'),
        for (final d in _drafts.reversed)
          Card(child: ListTile(
            key: Key('gapDraft-${d.id}'),
            title: Text('${widget.submit?.isSent(d.id) ?? false ? '✓ ' : ''}${d.kebunLabel}'),
            subtitle: Text('${GapPackage.scopeLabels[d.scope] ?? d.scope} · '
                '${d.answers.length}/${pkg.paramsFor(d.scope).length} terisi · '
                '${d.date.isEmpty ? 'tanpa tanggal' : d.date}'),
            onTap: () => _open(d),
          )),
      ])),
    );
  }

  Widget _editor() {
    final pkg = _pkg!;
    final d = _active!;
    final missing = gapMissing(_snapshot(), pkg, today: widget.today);
    final ro = _sent;
    final today = _ymd(widget.today ?? DateTime.now());
    Widget note(String t, {bool ok = false, Key? key}) => Container(
      key: key, width: double.infinity,
      margin: const EdgeInsets.fromLTRB(14, 10, 14, 0), padding: const EdgeInsets.all(12),
      decoration: BoxDecoration(color: ok ? KC.greenSoft : KC.warnSoft, borderRadius: BorderRadius.circular(12)),
      child: Text(t, style: const TextStyle(fontSize: 13, color: KC.text)),
    );
    return Scaffold(
      appBar: AppBar(title: Text(d.kebunLabel, overflow: TextOverflow.ellipsis), actions: [
        IconButton(key: const Key('gapDelete'), tooltip: 'Hapus draft GAP',
            icon: const Icon(Icons.delete_outline), onPressed: _delete),
      ]),
      bottomNavigationBar: SafeArea(child: Padding(
        padding: const EdgeInsets.fromLTRB(14, 8, 14, 10),
        child: Column(mainAxisSize: MainAxisSize.min, children: [
          if (_message.isNotEmpty) Padding(padding: const EdgeInsets.only(bottom: 6),
              child: Text(_message, key: const Key('gapMessage'))),
          if (_sent)
            const Text('Sudah diajukan', key: Key('gapSent'))
          else
            Row(children: [
              Expanded(child: OutlinedButton(key: const Key('gapSave'), onPressed: _busy ? null : _save,
                  child: const Text('Simpan draft'))),
              if (widget.submit != null) ...[
                const SizedBox(width: 10),
                Expanded(child: FilledButton(key: const Key('gapSubmit'), onPressed: _busy ? null : _submitGap,
                    child: const Text('Ajukan'))),
              ],
            ]),
        ]),
      )),
      body: withNetBanner(widget.submit?.api, ListView(padding: const EdgeInsets.only(bottom: 24), children: [
        if (d.geo != null) note(geoLabel(d.geo).text, ok: geoLabel(d.geo).ok, key: const Key('gapGeo')),
        FormCard(child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
          Text('${GapPackage.scopeLabels[d.scope]} · ${d.kebunLabel}', style: const TextStyle(fontSize: 12.5, color: KC.text2)),
          const SizedBox(height: 10),
          const FieldLabel('Tanggal penilaian', required: true),
          KDateField(key: const Key('gapDate'), value: _date.text, last: today, enabled: !ro,
              onChanged: (v) => setState(() => _date.text = v)),
          const SizedBox(height: 12),
        ])),
        GapAssessmentCard(
          keyPrefix: 'gap', pkg: pkg, scope: d.scope, version: d.packageVersion, answers: d.answers, ro: ro,
          onSet: (pid, rid) => setState(() { if (rid == null) { d.answers.remove(pid); } else { d.answers[pid] = rid; } }),
          footer: [
            const FieldLabel('Catatan GAP', optional: true),
            TextFormField(key: const Key('gapNotes'), controller: _notes, enabled: !ro, minLines: 1, maxLines: 3,
                onChanged: (_) => setState(() {})),
          ],
        ),
        FormCard(child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
          Text('Evidence GAP (opsional) · ${d.evidence.length}/$gapEvMax',
              key: const Key('gapEvHeader'), style: const TextStyle(fontSize: 15, fontWeight: FontWeight.w700, color: KC.text)),
          const Text('Foto kebun atau PDF, maks 5 MB per file.', style: TextStyle(fontSize: 12, color: KC.muted)),
          for (final f in d.evidence)
            ListTile(
              key: Key('gapEv-${f.id}'), dense: true, contentPadding: EdgeInsets.zero,
              leading: Icon(f.isImage ? Icons.image_outlined : Icons.picture_as_pdf_outlined),
              title: Text(f.name, overflow: TextOverflow.ellipsis),
              subtitle: Text(DocSlot.sizeLabel(f.sizeBytes)),
              onTap: () => showEvidencePreview(context, f,
                  widget.evidenceStore.read(d.id, f).catchError((_) => null)),
              trailing: ro ? null : IconButton(tooltip: 'Lepas ${f.name}', icon: const Icon(Icons.close),
                  onPressed: () => setState(() {
                    d.evidence = d.evidence.where((e) => e.id != f.id).toList();
                    _message = 'Evidence dilepas · simpan draft supaya tersimpan';
                  })),
            ),
          if (!ro)
            Wrap(spacing: 8, children: [
              OutlinedButton.icon(key: const Key('gapEvCamera'),
                  onPressed: _picking || d.evidence.length >= gapEvMax ? null : () => _addEvidence(camera: true),
                  icon: const Icon(Icons.photo_camera_outlined), label: const Text('Foto')),
              OutlinedButton.icon(key: const Key('gapEvFile'),
                  onPressed: _picking || d.evidence.length >= gapEvMax ? null : () => _addEvidence(camera: false),
                  icon: const Icon(Icons.attach_file), label: const Text('File')),
            ]),
          const SizedBox(height: 12),
        ])),
        Container(
          key: const Key('gapReadiness'),
          margin: const EdgeInsets.fromLTRB(14, 12, 14, 0), padding: const EdgeInsets.all(12),
          decoration: BoxDecoration(color: missing.isEmpty ? KC.greenSoft : KC.warnSoft, borderRadius: BorderRadius.circular(12)),
          child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
            Text(missing.isEmpty ? 'Siap diajukan untuk review saat sync tersedia' : 'Belum siap diajukan',
                style: const TextStyle(fontWeight: FontWeight.bold)),
            for (final m in missing) Text('· $m'),
            const SizedBox(height: 4),
            const Text('Reviewer memeriksa dan memfinalkan di NocoBase.', style: TextStyle(fontSize: 12)),
          ]),
        ),
      ])),
    );
  }
}

String _ymd(DateTime t) => '${t.year}-${t.month.toString().padLeft(2, '0')}-${t.day.toString().padLeft(2, '0')}';

/// Pemilih kebun GAP — tampilan sama dengan `_KebunPicker` Kunjungan kebun.
class _GapKebunPicker extends StatefulWidget {
  const _GapKebunPicker({required this.kebun});
  final List<GapKebunContext> kebun;
  @override
  State<_GapKebunPicker> createState() => _GapKebunPickerState();
}

class _GapKebunPickerState extends State<_GapKebunPicker> {
  String _q = '';
  @override
  Widget build(BuildContext context) {
    final ql = _q.trim().toLowerCase();
    final list = [for (final k in widget.kebun) if (ql.isEmpty || k.label.toLowerCase().contains(ql)) k];
    return SheetFrame(title: 'Pilih kebun', child: Column(mainAxisSize: MainAxisSize.min, children: [
      TextField(key: const Key('gapKebunSearch'), onChanged: (v) => setState(() => _q = v),
          decoration: const InputDecoration(prefixIcon: Icon(Icons.search), hintText: 'Cari kode kebun / petani / kampung')),
      const SizedBox(height: 8),
      if (list.isEmpty)
        const Padding(padding: EdgeInsets.all(20), child: Text('Tidak ada kebun yang cocok.', style: TextStyle(color: KC.muted)))
      else
        Flexible(child: ListView(shrinkWrap: true, children: [
          for (final k in list)
            ListTile(
              key: Key('kebun-${k.id}'),
              leading: const Icon(Icons.grass_outlined),
              title: Text(k.label),
              subtitle: Text('${k.stream} · ${GapPackage.scopeLabels[gapScopeFor(k)]}'),
              onTap: () => Navigator.pop(context, k),
            ),
        ])),
    ]));
  }
}
