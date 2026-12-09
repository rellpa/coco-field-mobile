import 'dart:convert';
import 'app_env.dart';

import 'acquisition_rules.dart' show newClientSubmissionId, uuidV4Pattern;
import 'evidence.dart';
import 'kebun_geo.dart' show geoLabel;
import 'main.dart' show DraftStore;
import 'server.dart';
import 'session.dart';
import 'subreview.dart';

/// DOP "Tugas saya" (P1b, doc 111). Aturan disalin dari web DOP v12
/// (`js_blocks/dop/dop_main_v12.js`: dopLevel, dopStatus, dopActions, dopActionHint, dopManualErr,
/// dopBypassImpact). Server (seed/p1a_apply.js) mengecek ulang semuanya; bila aturan
/// web berubah, file ini dan p1a_apply.js wajib ikut berubah (log 42, paritas).

const dopRSupal = ['root', 'admin', 'plant_spv', 'admin_laporan'];
const dopRPfc = 'plant_fieldCoor';
const dopRFf = ['plant_ff', 'plantpemandu', 'plantext'];
const dopActLabel = {'MONEV': 'Monev', 'SL': 'Sekolah Lapang', 'AKUISISI': 'Akuisisi kebun', 'LAINNYA': 'Lainnya'};
const dopSecLabel = {
  'gap': 'Assessment GAP', 'req': 'Pengajuan bantuan', 'dmp': 'Aktivitas Dampingan', 'yield': 'Yield / panen',
  'util': 'Pemanfaatan bantuan', 'lp': 'Persiapan lahan', 'lt': 'Lubang tanam', 'vt': 'Verifikasi tertanam',
};
const _fuDone = {'MOVED': 'Dipindah', 'REASSIGNED': 'Di-assign ulang', 'CLOSED': 'Ditutup'};

/// Batas teks (Input.TextArea maxLength web) dan lampiran (UpZone web: 5 file × 5 MB).
const dopMaxLen = 1000;
const dopEvMax = 5;

String _p2(int v) => v.toString().padLeft(2, '0');

/// Tanggal WITA (UTC+8), sama dengan server.
String witaDay(DateTime t) {
  final x = t.toUtc().add(const Duration(hours: 8));
  return '${x.year}-${_p2(x.month)}-${_p2(x.day)}';
}

/// Tanggal ringkas untuk tampilan tugas (`5 Nov 2026`) — dipakai daftar & detail di app.
String dopFmtDay(String d) {
  const bln = ['Jan', 'Feb', 'Mar', 'Apr', 'Mei', 'Jun', 'Jul', 'Agu', 'Sep', 'Okt', 'Nov', 'Des'];
  final x = DateTime.tryParse(d);
  return x == null ? d : '${x.day} ${bln[x.month - 1]} ${x.year}';
}

String dopLevel(List<String> roles) {
  if (roles.any(dopRSupal.contains)) return 'SUPAL';
  if (roles.contains(dopRPfc)) return 'PFC';
  if (roles.any(dopRFf.contains)) return 'FF';
  return 'NONE';
}

int? _int(Object? v) => v is int ? v : v is num ? v.toInt() : int.tryParse('${v ?? ''}');
String _s(Object? v) => v == null ? '' : '$v';

class DopTask {
  const DopTask({
    required this.id, required this.code, required this.tanggal, this.assigneeId, this.assignerId,
    this.createdById, this.taskType = 'PLAN', this.activityType = '', this.sections = const [],
    this.targetPetaniId = '', this.targetKampungId = '', this.catatanTugas = '', this.catatanHasil = '', this.status = 'OPEN',
    this.alasan = '', this.followup = '', this.closedAt = '', this.reportUpdatedAt = '', this.kebunIds = const [],
  });
  final String id, code, tanggal;
  final int? assigneeId, assignerId, createdById;
  final String taskType, activityType;
  final List<String> sections;
  final String targetPetaniId, targetKampungId, catatanTugas, catatanHasil, status, alasan, followup, closedAt,
      reportUpdatedAt;
  final List<String> kebunIds;

  String get day => tanggal.length >= 10 ? tanggal.substring(0, 10) : tanggal;
  String get actLabel => dopActLabel[activityType] ?? activityType;

  static DopTask? fromJson(Object? j) {
    if (j is! Map || j['id'] == null) return null;
    final kl = j['kebunIds'] is List
        ? [for (final k in j['kebunIds'] as List) '$k']
        : j['kebun_list'] is List
        ? [for (final k in j['kebun_list'] as List) if (k is Map && k['kebunId'] != null) '${k['kebunId']}']
        : <String>[];
    final sec = j['monev_sections'];
    return DopTask(
      id: '${j['id']}', code: _s(j['task_code']), tanggal: _s(j['tanggal']),
      assigneeId: _int(j['assigneeId']), assignerId: _int(j['assignerId']), createdById: _int(j['createdById']),
      taskType: _s(j['task_type']), activityType: _s(j['activity_type']),
      sections: sec is List ? [for (final s in sec) '$s'] : const [],
      targetPetaniId: _s(j['targetPetaniId']), targetKampungId: _s(j['targetKampungId']),
      catatanTugas: _s(j['catatan_tugas']),
      catatanHasil: _s(j['catatan_hasil']), status: _s(j['status']), alasan: _s(j['alasan']),
      followup: _s(j['followup_action']), closedAt: _s(j['closed_at']),
      reportUpdatedAt: _s(j['report_updated_at']), kebunIds: kl,
    );
  }

  Map<String, dynamic> toJson() => {
    'id': id, 'task_code': code, 'tanggal': tanggal, 'assigneeId': assigneeId, 'assignerId': assignerId,
    'createdById': createdById, 'task_type': taskType, 'activity_type': activityType, 'monev_sections': sections,
    'targetPetaniId': targetPetaniId, 'targetKampungId': targetKampungId, 'catatan_tugas': catatanTugas, 'catatan_hasil': catatanHasil,
    'status': status, 'alasan': alasan, 'followup_action': followup, 'closed_at': closedAt,
    'report_updated_at': reportUpdatedAt, 'kebunIds': kebunIds,
  };

  /// Salinan setelah apply sukses (tampilan sebelum sinkron berikutnya). `DOP_UPDATE` cuma
  /// menandai laporan sudah diperbarui (followup_action + report_updated_at); status/isi tetap.
  DopTask applied(DopAction a) {
    final j = toJson();
    if (a.kind == 'DOP_DONE') {
      j..['status'] = 'DONE_MANUAL'..['catatan_hasil'] = a.text.trim()..['closed_at'] = a.at;
    } else if (a.kind == 'DOP_UPDATE') {
      j..['followup_action'] = 'UPDATE_REPORT'..['report_updated_at'] = a.at;
    } else {
      j['alasan'] = a.text.trim();
    }
    return DopTask.fromJson(j)!;
  }
}

/// Status tampil (dopStatus web, tanpa progres form: progres dihitung di web).
(String tone, String label) dopStatus(DopTask t, String today) {
  if (t.status == 'CANCELLED') return ('neutral', 'Dibatalkan');
  if (t.status == 'CLOSED') return ('neutral', _fuDone[t.followup] ?? 'Ditutup');
  if (t.status == 'DONE_MANUAL') return ('ok', 'Selesai');
  // Ditutup otomatis oleh server saat laporan Monev dari task ini diterima (doc 192). Tampil sama
  // dengan DONE_MANUAL supaya filter 'done'/'act'/'terlambat' memperlakukannya sama.
  if (t.status == 'DONE_AUTO') return ('ok', 'Selesai');
  if (t.taskType == 'CATATAN') return ('info', 'Tercatat');
  if (t.day.compareTo(today) < 0) return ('bad', 'Tidak terlaksana');
  return ('neutral', 'Belum mulai');
}

/// Aksi (dopActions web v12): `kerjakan`, `update`, `manual` (tandai selesai), `alasan`, `lanjut`.
/// Di HP: kerjakan = Monev (kind MONEV) atau Akuisisi kebun (form akuisisi, target petani task
/// sudah terisi); update/lanjut/SL tetap lewat web (lihat [dopWorkHint]).
Set<String> dopActions(DopTask t, String today, int me, String level, String st) {
  final a = <String>{};
  if (t.status != 'OPEN' || st == 'Selesai') return a;
  final mine = t.assigneeId == me;
  final boss = level == 'SUPAL' || t.assignerId == me || t.createdById == me;
  final auto = t.activityType != 'LAINNYA';
  if (mine && auto && (t.taskType == 'CATATAN' || t.day == today)) a.add('kerjakan');
  if ((mine || boss) && t.day.compareTo(today) <= 0) a.add('manual');
  if (st == 'Tidak terlaksana') {
    if (mine && auto) a.add('update');
    if (mine && !boss) a.add('alasan');
    if (boss) a.add('lanjut');
  }
  return a;
}

/// Pasangan tombol tetap (dopActionHint web v12): null = tidak tampil (bukan OPEN / Selesai);
/// selain itu slot kerja `w` ('kerjakan' | 'update') + alasan disabled (`wOff`, `mOff`; '' = aktif).
({String w, String wOff, String mOff})? dopActionHint(DopTask t, String today, int me, String level, String st) {
  if (t.status != 'OPEN' || st == 'Selesai') return null;
  final a = dopActions(t, today, me, level, st);
  final w = a.contains('update') ? 'update' : 'kerjakan';
  var wOff = '';
  if (!a.contains(w)) {
    if (t.activityType == 'LAINNYA') {
      wOff = 'Aktivitas Lainnya diselesaikan lewat Tandai selesai.';
    } else if (t.assigneeId != me) {
      wOff = 'Hanya petugas task yang bisa mengerjakan.';
    } else if (t.day.compareTo(today) > 0) {
      wOff = 'Bisa dikerjakan mulai ${_ddmm(t.day)}.';
    } else {
      wOff = 'Belum bisa dikerjakan.';
    }
  }
  final mOff = a.contains('manual') ? ''
      : t.day.compareTo(today) > 0 ? 'Bisa ditandai selesai mulai ${_ddmm(t.day)}.' : 'Hanya petugas, pemberi tugas, atau SUP/AL.';
  return (w: w, wOff: wOff, mOff: mOff);
}

/// Alasan tambahan khusus HP untuk slot kerja yang diizinkan web tapi belum ada di app ('' = bisa di HP).
/// `update` sama dengan web: tombolnya aktif di app (aksi = kirim `DOP_UPDATE` lalu buka form laporan).
String dopWorkHint(DopTask t, String w) {
  if (w == 'update') return '';
  if (t.activityType == 'MONEV' && t.kebunIds.isEmpty) return 'Task belum punya kebun.';
  return '';
}

/// Pasangan tombol tetap + alasan-disabled untuk satu task, dengan kemampuan app saat ini
/// (`hasWork`/`hasSl`/`hasAcq`; false = tombol diarahkan ke web). Dipakai halaman "Tugas saya"
/// dan detail task di beranda supaya aturannya cuma ada di satu tempat. null = tombol disembunyikan.
({String w, String wOff, String mOff})? dopActionPair(DopTask t, {required String today, required int me,
    required String level, bool queued = false, bool hasWork = true, bool hasSl = true, bool hasAcq = true}) {
  if (queued) return null;
  final p = dopActionHint(t, today, me, level, dopStatus(t, today).$2);
  if (p == null) return null;
  final hp = p.wOff.isEmpty
      ? switch (t.activityType) {
          'SL' => hasSl ? dopWorkHint(t, p.w) : 'Kerjakan lewat web.',
          'AKUISISI' => hasAcq ? dopWorkHint(t, p.w) : 'Akuisisi dibuka dari Beranda.',
          _ => hasWork ? dopWorkHint(t, p.w) : 'Kerjakan lewat web.',
        }
      : '';
  return (w: p.w, wOff: p.wOff.isEmpty ? hp : p.wOff, mOff: p.mOff);
}

String _ddmm(String d) => d.length >= 10 ? '${d.substring(8, 10)}/${d.substring(5, 7)}' : d;

String dopManualErr(DopTask t, String note, int nFiles) {
  if (note.trim().isEmpty) return 'Catatan hasil wajib diisi.';
  if (note.trim().length > dopMaxLen) return 'Catatan hasil maksimal $dopMaxLen karakter.';
  if (t.activityType == 'LAINNYA' && nFiles == 0) return 'Activity Lainnya ditutup dengan lampiran evidence.';
  return '';
}

String dopReasonErr(String why) {
  if (why.trim().isEmpty) return 'Alasan wajib diisi.';
  if (why.trim().length > dopMaxLen) return 'Alasan maksimal $dopMaxLen karakter.';
  return '';
}

/// Dampak bypass form (dopBypassImpact web, tanpa baris progres).
List<String> dopBypassImpact(DopTask t) {
  final f = const {
    'MONEV': ['Monev', 'Monev/GAP kebun tidak bertambah dan skor/riwayat kebun tetap seperti sebelumnya'],
    'SL': ['Sekolah Lapang', 'event SL dan daftar hadir tidak tercatat, kehadiran petani tidak bertambah'],
    'AKUISISI': ['Akuisisi', 'petani/kebun baru tidak terdaftar'],
  }[t.activityType];
  if (f == null) return const [];
  return [
    'Form ${f[0]} dilewati: ${f[1]}.',
    'Task langsung berstatus Selesai dan dihitung done di progress, walau data di sistem belum ada.',
    'Tidak bisa dibatalkan dari DOP. Catatan hasil + evidence jadi satu-satunya bukti.',
  ];
}

/// Satu aksi DOP yang disimpan di HP sampai diterima server.
class DopAction {
  DopAction({required this.id, required this.kind, required this.taskId, required this.taskCode,
      required this.text, required this.at, this.evidence = const [], this.geo});
  final String id;
  /// `DOP_DONE`, `DOP_REASON`, atau `DOP_UPDATE` (tandai laporan sudah diperbarui).
  final String kind;
  final String taskId, taskCode;
  /// Catatan hasil (DONE) atau alasan (REASON); kosong untuk DOP_UPDATE.
  final String text;
  /// Waktu kegiatan (UTC ISO) = done_at; tetap sama saat kirim ulang (hash stabil).
  final String at;
  final List<EvidenceFile> evidence;
  /// Cek lokasi saat tandai selesai (hanya DOP_DONE dengan kebun), dikirim sebagai `geo_check`.
  final Map<String, dynamic>? geo;

  static DopAction create({required String kind, required DopTask t, required String text,
      List<EvidenceFile> evidence = const [], String? id, DateTime? now, Map<String, dynamic>? geo}) =>
      DopAction(id: id ?? newClientSubmissionId(), kind: kind, taskId: t.id, taskCode: t.code, text: text.trim(),
          at: (now ?? DateTime.now()).toUtc().toIso8601String(), evidence: evidence, geo: geo);

  Map<String, dynamic> toJson() => {'id': id, 'kind': kind, 'taskId': taskId, 'taskCode': taskCode, 'text': text,
    'at': at, 'evidence': [for (final e in evidence) e.toJson()], 'geo': geo};

  static DopAction? fromJson(Object? j) {
    if (j is! Map || j['id'] is! String || !uuidV4Pattern.hasMatch(j['id'] as String)) return null;
    if (j['kind'] != 'DOP_DONE' && j['kind'] != 'DOP_REASON' && j['kind'] != 'DOP_UPDATE') return null;
    return DopAction(id: j['id'] as String, kind: j['kind'] as String, taskId: _s(j['taskId']),
        taskCode: _s(j['taskCode']), text: _s(j['text']), at: _s(j['at']),
        evidence: j['evidence'] is List ? [for (final e in j['evidence'] as List) ?EvidenceFile.fromJson(e)] : const [],
        geo: j['geo'] is Map ? Map<String, dynamic>.from(j['geo'] as Map) : null);
  }

  /// Payload `mobile_submission` (field yang dibaca server: task_id, catatan_hasil,
  /// lampiran, done_at, alasan). `DOP_UPDATE` cuma `{task_id}` — server yang mengisi
  /// `followup_action='UPDATE_REPORT'` + `report_updated_at` (app tidak mengirim keduanya).
  Map<String, dynamic> payload(Map<String, Map<String, dynamic>> uploaded, {required int userId,
      required String username}) => kind == 'DOP_UPDATE' ? {
    'task_id': taskId,
  } : {
    'kind': kind,
    'client_submission_id': id,
    'task_id': taskId,
    'task_code': taskCode,
    if (kind == 'DOP_DONE') ...{
      'catatan_hasil': text,
      'lampiran': [for (final e in evidence) ?uploaded[e.id]?['id']],
      'done_at': at,
      'geo_check': ?geo,
    } else
      'alasan': text,
    'submitted_by': {'id': userId, 'username': username},
    'app': appMeta(),
  };
}

/// Label aksi per jenis kiriman (pesan tolak/sukses) — satu tempat untuk semua kind DOP.
String dopKindLabel(String kind) => switch (kind) {
  'DOP_DONE' => 'Tandai selesai',
  'DOP_UPDATE' => 'Update laporan',
  _ => 'Alasan',
};

/// Cache task (`dop:<uid>`) dan antrean aksi (`dopq:<uid>`) di HP.
class DopStore {
  DopStore(this.store, this.userId);
  final DraftStore store;
  final int userId;
  String get _tKey => 'dop:$userId';
  String get _qKey => 'dopq:$userId';

  Future<(List<DopTask>, String)> readTasks() async {
    try {
      final j = jsonDecode(await store.read(_tKey) ?? '{}');
      if (j is! Map || j['tasks'] is! List) return (<DopTask>[], '');
      return ([for (final t in j['tasks'] as List) ?DopTask.fromJson(t)], _s(j['at']));
    } on FormatException {
      return (<DopTask>[], '');
    }
  }

  Future<void> writeTasks(List<DopTask> t, String at) =>
      store.write(_tKey, jsonEncode({'version': 1, 'at': at, 'tasks': [for (final x in t) x.toJson()]}));

  Future<List<DopAction>> readQueue() async {
    try {
      final j = jsonDecode(await store.read(_qKey) ?? '[]');
      return j is List ? [for (final a in j) ?DopAction.fromJson(a)] : <DopAction>[];
    } on FormatException {
      return <DopAction>[];
    }
  }

  Future<void> writeQueue(List<DopAction> q) => store.write(_qKey, jsonEncode([for (final a in q) a.toJson()]));
}

/// Kirim satu aksi DOP ke server: evidence diunggah dulu, lalu `mobile_submission:create`.
/// Return null = diterima, pesan = ditolak server (jangan diantre). ApiOffline/ApiUnauthorized
/// dilempar supaya pemanggil bisa mengantre dan mencoba lagi nanti.
Future<String?> dopSendAction(DopAction a, {required SubmitService? submit, required SessionUser user,
    required EvidenceStore evidenceStore}) async {
  final svc = submit;
  if (svc == null) throw const ApiOffline('Belum login');
  try {
    final up = await svc.uploadAll([for (final f in a.evidence) (a.id, f)], evidenceStore);
    await svc.submit(id: a.id, kind: a.kind,
        payload: a.payload(up, userId: user.id, username: user.username), capturedAt: a.at);
    return null;
  } on ApiOffline {
    rethrow;
  } on ApiUnauthorized {
    rethrow;
  } on ApiException catch (e) {
    return e.message;
  }
}

/// Kirim satu aksi dari layar mana pun (halaman "Tugas saya", detail task di beranda):
/// sukses → cache task di HP langsung diperbarui; jaringan/sesi gagal → aksi masuk antrean
/// `dopq:<uid>` supaya terkirim otomatis saat ada sinyal (aturan sama dengan halaman Tugas saya).
/// `err` = ditolak server (pemanggil menampilkannya di sheet, aksi TIDAK diantre), `note` = pesan untuk petugas.
Future<({String? err, String note})> dopPushAction(DopAction a, {required DopStore ds,
    required SessionUser user, SubmitService? submit, required EvidenceStore evidenceStore}) async {
  try {
    final err = await dopSendAction(a, submit: submit, user: user, evidenceStore: evidenceStore);
    if (err != null) return (err: err, note: '');
    final (ts, at) = await ds.readTasks();
    await ds.writeTasks([for (final t in ts) t.id == a.taskId ? t.applied(a) : t], at);
    return (
      err: null,
      // Teks catatan hasil per jenis kiriman (DONE selesai / UPDATE diperbarui / REASON alasan),
      // ditambah keterangan doc 194: aksi DOP langsung diterapkan (tidak perlu ditinjau).
      note: [(a.kind == 'DOP_DONE'
              ? '${a.taskCode} ditandai selesai'
              : a.kind == 'DOP_UPDATE'
                  ? 'Laporan ${a.taskCode} ditandai untuk diperbarui'
                  : 'Alasan ${a.taskCode} terkirim'),
          if (a.geo != null) geoLabel(a.geo!).text,
          if (kirimHint(a.kind).isNotEmpty) kirimHint(a.kind)].join(' · '),
    );
  } on ApiException catch (e) {
    await ds.writeQueue([...await ds.readQueue(), a]);
    return (
      err: null,
      note: e is ApiUnauthorized
          ? 'Sesi login habis. ${a.taskCode} disimpan di HP, login ulang lalu buka tugasnya lagi.'
          : '${a.taskCode} disimpan di HP, dikirim otomatis saat ada sinyal.',
    );
  }
}

/// Kirim semua aksi DOP yang masih mengantre di HP (`dopq:<uid>`) — dipakai tombol
/// "Kirim sekarang" di layar "Data & unduh".
///
/// Aturannya sama dengan pengiriman satu aksi ([dopPushAction]): aksi yang DITOLAK server
/// dibuang dari antrean, sedangkan gangguan jaringan/sesi membuat aksi itu **dan sisanya**
/// tetap mengantre (tidak ada aksi yang hilang).
Future<({int sent, int left, String note})> dopFlushQueue({
  required DraftStore store,
  required SessionUser user,
  SubmitService? submit,
  EvidenceStore evidenceStore = const AppDirEvidenceStore(folder: 'evidence_dop'),
}) async {
  final ds = DopStore(store, user.id);
  final q = await ds.readQueue();
  if (q.isEmpty) return (sent: 0, left: 0, note: 'Tidak ada aksi yang menunggu kirim.');
  final sisa = <DopAction>[];
  var sent = 0, ditolak = 0, stop = false;
  for (final a in q) {
    if (stop) {
      sisa.add(a);
      continue;
    }
    try {
      final err = await dopSendAction(a, submit: submit, user: user, evidenceStore: evidenceStore);
      if (err != null) {
        ditolak++;
        continue;
      }
      sent++;
      final (ts, at) = await ds.readTasks();
      await ds.writeTasks([for (final t in ts) t.id == a.taskId ? t.applied(a) : t], at);
    } on ApiException {
      stop = true;
      sisa.add(a);
    }
  }
  await ds.writeQueue(sisa);
  final note = [
    if (sent > 0) '$sent aksi terkirim',
    if (ditolak > 0) '$ditolak ditolak server',
    if (sisa.isNotEmpty) '${sisa.length} masih menunggu sinyal',
  ].join(' · ');
  return (sent: sent, left: sisa.length, note: note.isEmpty ? 'Tidak ada aksi yang menunggu kirim.' : note);
}

/// Tandai laporan task sudah diperbarui (tombol "Update laporan", perilaku web): mengirim kiriman
/// `DOP_UPDATE` berisi cuma `{task_id}` lewat jalur kirim yang sama dengan aksi lain
/// ([dopPushAction]): ada sinyal → langsung terkirim, tidak ada → masuk antrean `dopq:<uid>`.
/// Server yang mengisi `followup_action='UPDATE_REPORT'` + `report_updated_at`; app hanya
/// menerapkannya ke cache setelah kirim sukses. `err` = ditolak server (form laporan JANGAN
/// dibuka), `note` = pesan untuk petugas.
Future<({String? err, String note})> dopUpdateReport({
  required DraftStore store,
  required SessionUser user,
  SubmitService? submit,
  required DopTask task,
  EvidenceStore evidenceStore = const AppDirEvidenceStore(folder: 'evidence_dop'),
  DateTime? now,
}) => dopPushAction(DopAction.create(kind: 'DOP_UPDATE', t: task, text: '', now: now),
    ds: DopStore(store, user.id), user: user, submit: submit, evidenceStore: evidenceStore);

const dopTaskFields = ['id', 'task_code', 'tanggal', 'assigneeId', 'assignerId', 'createdById', 'task_type',
    'activity_type', 'monev_sections', 'targetPetaniId', 'targetKampungId', 'catatan_tugas', 'catatan_hasil', 'status', 'alasan',
    'followup_action', 'closed_at', 'report_updated_at'];

/// Task milik saya: semua yang masih OPEN + riwayat 30 hari terakhir.
Future<List<DopTask>> fetchDopTasks(NocoApi api, int me, {DateTime? now}) async {
  final from = witaDay((now ?? DateTime.now()).subtract(const Duration(days: 30)));
  final rows = await api.listAll('dop_task',
      filter: {r'$and': [
        {'assigneeId': {r'$eq': me}},
        {r'$or': [{'status': {r'$eq': 'OPEN'}}, {'tanggal': {r'$gte': from}}]},
      ]},
      fields: dopTaskFields, sort: ['-tanggal'], pageSize: 200, maxRows: 500);
  // Sama dengan web: kebun per task dibaca terpisah (appends tidak terbaca di sesi role gabungan).
  final ids = [for (final r in rows) '${r['id']}'];
  final byTask = <String, List<String>>{};
  for (var i = 0; i < ids.length; i += 100) {
    final tk = await api.listAll('dop_task_kebun', filter: {'taskId': {r'$in': ids.sublist(i, (i + 100).clamp(0, ids.length))}},
        fields: ['id', 'taskId', 'kebunId'], pageSize: 200, maxRows: 2000);
    for (final k in tk) {
      (byTask['${k['taskId']}'] ??= []).add('${k['kebunId']}');
    }
  }
  return [for (final r in rows) ?DopTask.fromJson({...r, 'kebunIds': byTask['${r['id']}'] ?? const []})];
}

/// Unduh + simpan cache. Dipanggil saat sinkron dan dari layar Tugas saya.
Future<List<DopTask>> syncDopTasks(NocoApi api, DraftStore store, int me, {DateTime? now}) async {
  final t = await fetchDopTasks(api, me, now: now);
  await DopStore(store, me).writeTasks(t, (now ?? DateTime.now()).toIso8601String());
  return t;
}
