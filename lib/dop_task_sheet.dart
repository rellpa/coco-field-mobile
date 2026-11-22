import 'package:flutter/material.dart';

import 'dop.dart';
import 'dop_page.dart' show dopWorkTask, showDopActionSheet;
import 'evidence.dart';
import 'form_kit.dart';
import 'kebun_geo.dart';
import 'main.dart' show DraftStore;
import 'polygon_editor.dart' show LocationSource;
import 'server.dart';
import 'session.dart';
import 'theme.dart';

/// Detail satu task DOP langsung dari kartu "TASK" di beranda (doc 186): tap barisnya → lihat
/// info lengkap, lalu "Kerjakan" / "Tandai selesai" / "Isi alasan" tanpa masuk halaman
/// "Tugas saya". Aturan aksi, validasi, evidence, dan antrean offline-nya sama dengan halaman itu
/// ([dopActionPair], [dopWorkTask], [showDopActionSheet], [dopPushAction]).
Future<void> showDopTaskSheet(
  BuildContext host, {
  required DopTask task,
  required SessionUser user,
  required DraftStore store,
  NocoApi? api,
  SubmitService? submit,
  DateTime? now,
  Map<String, String> kebunLabels = const {},
  Map<String, String> petaniLabels = const {},
  Map<String, String> kampungLabels = const {},
  LocationSource? location,
  EvidencePicker picker = const PlatformEvidencePicker(),
  EvidenceStore evidenceStore = const AppDirEvidenceStore(folder: 'evidence_dop'),
  Future<void> Function(DopTask t, String kebunId)? onWork,
  Future<void> Function(DopTask t)? onSl,
  Future<void> Function(DopTask t)? onAcq,
  VoidCallback? onChanged,
}) async {
  final cmd = await showModalBottomSheet<String>(
    context: host,
    isScrollControlled: true,
    builder: (_) => _TaskSheet(
      task: task,
      user: user,
      store: store,
      now: now,
      kebunLabels: kebunLabels,
      petaniLabels: petaniLabels,
      kampungLabels: kampungLabels,
      hasWork: onWork != null,
      hasSl: onSl != null,
      hasAcq: onAcq != null,
    ),
  );
  if (cmd == null || !host.mounted) return;
  await dopTaskCommand(host, task, cmd, user: user, store: store, submit: submit, now: now,
      kebunLabels: kebunLabels, location: location, picker: picker, evidenceStore: evidenceStore,
      onWork: onWork, onSl: onSl, onAcq: onAcq, onChanged: onChanged);
}

/// Jalankan satu aksi task **tanpa** membuka sheet detail — dipakai tombol cepat di baris tugas
/// beranda. Satu jalur dengan [showDopTaskSheet]: `work` -> [dopWorkTask]; `done`/`reason` ->
/// [showDopActionSheet] + [dopPushAction] (validasi, evidence, dan antrean offline-nya sama).
Future<void> dopTaskCommand(
  BuildContext host,
  DopTask task,
  String cmd, {
  required SessionUser user,
  required DraftStore store,
  SubmitService? submit,
  DateTime? now,
  Map<String, String> kebunLabels = const {},
  LocationSource? location,
  EvidencePicker picker = const PlatformEvidencePicker(),
  EvidenceStore evidenceStore = const AppDirEvidenceStore(folder: 'evidence_dop'),
  Future<void> Function(DopTask t, String kebunId)? onWork,
  Future<void> Function(DopTask t)? onSl,
  Future<void> Function(DopTask t)? onAcq,
  VoidCallback? onChanged,
}) async {
  if (cmd == 'work') {
    // Tombol "Update laporan" (task tanggal lewat) = perilaku web: kirim/antrekan `DOP_UPDATE`
    // DULU, baru buka form laporan yang sama ([dopWorkTask]). Ditolak server → pesan, form TIDAK dibuka.
    final pair = dopActionPair(task, today: witaDay(now ?? DateTime.now()), me: user.id, level: dopLevel(user.roles));
    if (pair?.w == 'update') {
      final r = await dopUpdateReport(store: store, user: user, submit: submit, task: task,
          evidenceStore: evidenceStore, now: now);
      if (!host.mounted) return;
      if (r.err != null) {
        ScaffoldMessenger.of(host).showSnackBar(
            SnackBar(content: Text('${dopKindLabel('DOP_UPDATE')} ditolak: ${r.err}')));
        return;
      }
      if (r.note.isNotEmpty) ScaffoldMessenger.of(host).showSnackBar(SnackBar(content: Text(r.note)));
    }
    await dopWorkTask(host, task, store: store, user: user, kebunLabels: kebunLabels, location: location,
        onWork: onWork, onSl: onSl, onAcq: onAcq);
    onChanged?.call();
    return;
  }
  // Tandai selesai / isi alasan: pakai sheet yang sama dengan halaman Tugas saya.
  var note = '';
  await showDopActionSheet(host, task: task, kind: cmd == 'reason' ? 'DOP_REASON' : 'DOP_DONE',
      picker: picker, evidenceStore: evidenceStore, now: now,
      geo: (t) => captureGeo(location, store, user.id, t.kebunIds, now: () => now ?? DateTime.now()),
      onSubmit: (a) async {
        final r = await dopPushAction(a, ds: DopStore(store, user.id), user: user, submit: submit,
            evidenceStore: evidenceStore);
        note = r.note;
        return r.err;
      });
  if (!host.mounted) return;
  onChanged?.call();
  if (note.isNotEmpty) ScaffoldMessenger.of(host).showSnackBar(SnackBar(content: Text(note)));
}

class _TaskSheet extends StatefulWidget {
  const _TaskSheet({
    required this.task,
    required this.user,
    required this.store,
    required this.kebunLabels,
    required this.petaniLabels,
    required this.kampungLabels,
    required this.hasWork,
    required this.hasSl,
    required this.hasAcq,
    this.now,
  });
  final DopTask task;
  final SessionUser user;
  final DraftStore store;
  final Map<String, String> kebunLabels, petaniLabels, kampungLabels;
  /// Kemampuan app saat ini (tombol Kerjakan disabled + alasan tertulis kalau tidak ada).
  final bool hasWork, hasSl, hasAcq;
  final DateTime? now;
  @override
  State<_TaskSheet> createState() => _TaskSheetState();
}

class _TaskSheetState extends State<_TaskSheet> {
  DopTask get t => widget.task;
  /// Aksi task ini yang masih menunggu kirim (dari halaman Tugas saya atau dari beranda).
  bool _queued = false;

  @override
  void initState() {
    super.initState();
    _loadQueue();
  }

  Future<void> _loadQueue() async {
    final q = await DopStore(widget.store, widget.user.id).readQueue();
    if (mounted && q.any((a) => a.taskId == t.id)) setState(() => _queued = true);
  }

  String _kebunText() {
    final k = [for (final id in t.kebunIds) widget.kebunLabels[id] ?? 'Kebun'];
    final p = widget.petaniLabels[t.targetPetaniId];
    return [if (k.isNotEmpty) k.length > 2 ? '${k.take(2).join(', ')} +${k.length - 2}' : k.join(', '), ?p].join(' · ');
  }

  @override
  Widget build(BuildContext context) {
    final today = witaDay(widget.now ?? DateTime.now());
    final level = dopLevel(widget.user.roles);
    final (tone, label) = dopStatus(t, today);
    final pair = dopActionPair(t, today: today, me: widget.user.id, level: level, queued: _queued,
        hasWork: widget.hasWork, hasSl: widget.hasSl, hasAcq: widget.hasAcq);
    final acts = _queued ? const <String>{} : dopActions(t, today, widget.user.id, level, label);
    final kebun = _kebunText();
    final kampung = widget.kampungLabels[t.targetKampungId] ?? '';
    final hint = pair == null
        ? ''
        : [if (pair.wOff.isNotEmpty) pair.wOff, if (pair.mOff.isNotEmpty) pair.mOff].join(' ');
    return SafeArea(
      child: SingleChildScrollView(
        padding: const EdgeInsets.fromLTRB(16, 12, 16, 16),
        child: Column(crossAxisAlignment: CrossAxisAlignment.start, mainAxisSize: MainAxisSize.min, children: [
          Row(children: [
            Expanded(
              child: Text('${t.actLabel} · ${dopFmtDay(t.day)}',
                  style: const TextStyle(fontSize: 16, fontWeight: FontWeight.w700, color: KC.text)),
            ),
            _queued ? const Pill('Menunggu kirim', tone: PillTone.warn) : Pill(label, tone: _tone(tone)),
          ]),
          const SizedBox(height: 3),
          Text(
            [t.code, if (t.taskType == 'CATATAN') 'Catatan', if (t.sections.isNotEmpty)
              t.sections.map((s) => dopSecLabel[s] ?? s).join(', ')].join(' · '),
            key: const Key('homeTaskMeta'),
            style: const TextStyle(fontSize: 12, color: KC.muted),
          ),
          if (kebun.isNotEmpty) _line('Kebun', kebun),
          if (kampung.isNotEmpty) _line('Kampung', kampung),
          if (t.catatanTugas.isNotEmpty) _line('Catatan tugas', t.catatanTugas),
          if (t.catatanHasil.isNotEmpty) _line('Hasil', t.catatanHasil),
          if (t.alasan.isNotEmpty) _line('Alasan', t.alasan),
          if (pair != null || acts.contains('alasan'))
            Padding(
              padding: const EdgeInsets.only(top: 12),
              child: Wrap(spacing: 8, runSpacing: 6, children: [
                if (pair != null) ...[
                  FilledButton.icon(
                    key: const Key('homeWork'),
                    onPressed: pair.wOff.isEmpty ? () => Navigator.pop(context, 'work') : null,
                    // Ikon disamakan dengan beranda: play = Kerjakan, pensil+catatan = Update laporan.
                    icon: Icon(pair.w == 'update' ? Icons.edit_note_outlined : Icons.play_arrow_rounded, size: 18),
                    label: Text(pair.w == 'update' ? 'Update laporan' : 'Kerjakan'),
                  ),
                  OutlinedButton.icon(
                    key: const Key('homeDone'),
                    onPressed: pair.mOff.isEmpty ? () => Navigator.pop(context, 'done') : null,
                    icon: const Icon(Icons.task_alt_outlined, size: 18),
                    label: const Text('Tandai selesai'),
                  ),
                ],
                if (acts.contains('alasan'))
                  OutlinedButton.icon(
                    key: const Key('homeReason'),
                    onPressed: () => Navigator.pop(context, 'reason'),
                    icon: const Icon(Icons.edit_note_outlined, size: 18),
                    label: Text(t.alasan.isEmpty ? 'Isi alasan' : 'Ubah alasan'),
                  ),
              ]),
            ),
          // HP tidak punya hover: alasan tombol disabled ditulis di bawahnya.
          if (hint.isNotEmpty)
            Padding(
              padding: const EdgeInsets.only(top: 8),
              child: Text(hint, key: const Key('homeTaskHint'),
                  style: const TextStyle(fontSize: 12, color: KC.muted)),
            ),
        ]),
      ),
    );
  }

  Widget _line(String k, String v) => Padding(
      padding: const EdgeInsets.only(top: 5),
      child: Text('$k: $v', style: const TextStyle(fontSize: 13, color: KC.text2)));

  PillTone _tone(String t) => switch (t) {
    'ok' => PillTone.ok, 'bad' => PillTone.bad, 'info' => PillTone.info, _ => PillTone.neutral,
  };
}
