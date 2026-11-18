// Sekolah Lapang (P3) di HP: petugas mencatat event SL SESUDAH kegiatan berjalan
// (web: mode `direct`). Status langsung SAVED, tanpa plan dan tanpa langkah
// verifikasi terpisah — verifikasi jadi tugas coordinator di web.
//
// Aturan validasi = port `slValidate` (web kebun_sl_host v13) untuk target SAVED,
// ditambah cermin W-SL-EV / W-SL-PA (event & peserta). Server tetap penentu akhir;
// workflow "COCOA - Mobile: cek awal SL (P3)" menolak payload yang sama.
//
// Data dikirim lewat `mobile_submission` kind `SL` (bukan tulis langsung ke
// sl_event) supaya antrean offline, retry, dan jejak audit sama dengan MONEV.
import 'dart:convert';
import 'app_env.dart';
import 'dart:math' as math;

import 'evidence.dart' show EvidenceFile;
import 'main.dart' show DraftStore;
import 'server.dart' show NocoApi;

/// Peran pencatat SL = CAN_INPUT web. `plantpemandu` dihitung PFF (owner 2026-10-23).
const slInputRoles = {'root', 'admin', 'plant_spv', 'admin_laporan', 'plant_fieldCoor', 'plant_ff'};
bool slCanInput(String role) => slInputRoles.contains(role == 'plantpemandu' ? 'plant_ff' : role);

/// Peran yang boleh jadi fasilitator (W-SL-EV: PFF, PFC, Supervisor).
const slFacRoles = ['plant_ff', 'plantpemandu', 'plant_fieldCoor', 'plant_spv'];

const slNoteMax = 2000;
const slRowNoteMax = 300;
const slMaxPhotos = 5;

const slStreamLabel = {
  'DEVELOPMENT': 'Development',
  'PRESERVATION': 'Preservation',
  'REHABILITATION': 'Rehabilitation',
  'UNKNOWN': 'Belum diketahui',
};

/// Label status peserta (web ST_LBL).
const slStateLabel = {
  'FULFILLED': 'Lulus',
  'NOT_PRESENT': 'Tidak hadir',
  'SCORE_INCOMPLETE': 'Hadir, skor belum lengkap',
  'NOT_PASSED': 'Belum lulus',
  'NO_POST_TEST': 'Belum lulus · tanpa post-test',
};

class SlStream {
  const SlStream({required this.id, required this.code, required this.label});
  final String id, code, label;
  static SlStream? fromJson(Object? j) {
    if (j is! Map) return null;
    final id = j['id'];
    if (id == null) return null;
    final code = '${j['code'] ?? ''}';
    return SlStream(id: '$id', code: code, label: '${j['label'] ?? slStreamLabel[code] ?? code}');
  }
  Map<String, dynamic> toJson() => {'id': id, 'code': code, 'label': label};
}

class SlTopic {
  const SlTopic({required this.id, required this.code, required this.label, this.streamId, this.active = true,
      this.sort = 0});
  final String id, code, label;
  /// null = topik berlaku untuk semua stream (web: t.streamId == null).
  final String? streamId;
  final bool active;
  final int sort;
  static SlTopic? fromJson(Object? j) {
    if (j is! Map || j['id'] == null) return null;
    return SlTopic(id: '${j['id']}', code: '${j['code'] ?? ''}', label: '${j['label'] ?? ''}',
        streamId: j['streamId'] == null ? null : '${j['streamId']}', active: j['active'] != false,
        sort: j['sort'] is num ? (j['sort'] as num).toInt() : 0);
  }
  Map<String, dynamic> toJson() => {'id': id, 'code': code, 'label': label, 'streamId': streamId,
      'active': active, 'sort': sort};
}

/// Fasilitator (user PFF/PFC/Supervisor).
class SlFac {
  const SlFac({required this.id, required this.name});
  final String id, name;
  static SlFac? fromJson(Object? j) {
    if (j is! Map || j['id'] == null) return null;
    return SlFac(id: '${j['id']}', name: '${j['name'] ?? ''}');
  }
  Map<String, dynamic> toJson() => {'id': id, 'name': name};
}

/// Kebun calon peserta: yang penting petaniId-nya ada (W-SL-PA menolak kebun
/// yang bukan milik petani). `stream` = snapshot stream kebun.
class SlKebun {
  const SlKebun({required this.id, required this.code, required this.petaniId, required this.petaniName,
      this.kampung = '', this.stream = 'UNKNOWN'});
  final String id, code, petaniId, petaniName, kampung, stream;
  String get label => [code, petaniName, if (kampung.isNotEmpty) kampung].where((x) => x.isNotEmpty).join(' · ');
  static SlKebun? fromJson(Object? j) {
    if (j is! Map || j['id'] == null || j['petaniId'] == null) return null;
    return SlKebun(id: '${j['id']}', code: '${j['code'] ?? ''}', petaniId: '${j['petaniId']}',
        petaniName: '${j['petaniName'] ?? ''}', kampung: '${j['kampung'] ?? ''}',
        stream: '${j['stream'] ?? 'UNKNOWN'}');
  }
  Map<String, dynamic> toJson() => {'id': id, 'code': code, 'petaniId': petaniId, 'petaniName': petaniName,
      'kampung': kampung, 'stream': stream};
}

/// Data master SL yang diunduh sekali lalu dipakai offline.
class SlMaster {
  const SlMaster({required this.fetchedAt, required this.streams, required this.topics, this.passing,
      required this.fac});
  final String fetchedAt;
  final List<SlStream> streams;
  final List<SlTopic> topics;
  /// Batas lulus aktif; null = konfigurasi tidak terbaca (harus tepat 1).
  final num? passing;
  final List<SlFac> fac;

  /// Topik yang berlaku untuk stream terpilih (web slTopicsFor).
  ///
  /// `keepIds` = modul yang sudah dipilih petugas: tetap ditampilkan walau stream berganti, supaya
  /// pilihannya tidak hilang diam-diam saat stream diubah (kasus K6: modul lintas stream).
  List<SlTopic> topicsFor(String streamId, {String keepId = '', Set<String> keepIds = const {}}) => [
        for (final t in topics)
          if (t.id == keepId ||
              keepIds.contains(t.id) ||
              (t.active && (t.streamId == null || t.streamId == streamId)))
            t
      ]..sort((a, b) => a.sort != b.sort ? a.sort - b.sort : a.label.compareTo(b.label));

  /// Modul milik stream itu sendiri (web `slBundleOwn`) — pilihan awal saat stream dipilih.
  List<SlTopic> bundleOwn(String streamId) => [
        for (final t in topics)
          if (t.active && streamId.isNotEmpty && t.streamId == streamId) t
      ]..sort((a, b) => a.sort != b.sort ? a.sort - b.sort : a.label.compareTo(b.label));

  /// Bundle stream = modul milik stream + modul umum (web `slBundleSet`).
  List<SlTopic> bundleSet(String streamId) => [
        for (final t in topics)
          if (t.active && (t.streamId == null || t.streamId == streamId)) t
      ];

  /// Nama modul yang diambil dari stream lain (inti peringatan K6). Tidak memblokir.
  List<SlTopic> modulesCrossStream(List<String> ids, String streamId) {
    final out = <SlTopic>[];
    for (final id in ids) {
      for (final t in topics) {
        if (t.id == id && t.streamId != null && t.streamId != streamId) out.add(t);
      }
    }
    return out;
  }

  /// Tandai `keepIds` supaya modul terpilih tetap muncul walau stream berganti.
  Map<String, dynamic> toJson() => {
    'fetchedAt': fetchedAt, 'passing': passing,
    'streams': [for (final s in streams) s.toJson()],
    'topics': [for (final t in topics) t.toJson()],
    'fac': [for (final f in fac) f.toJson()],
  };

  static SlMaster? fromJson(Object? j) {
    if (j is! Map || j['streams'] is! List) return null;
    return SlMaster(
      fetchedAt: '${j['fetchedAt'] ?? ''}',
      streams: [for (final x in j['streams'] as List) ?SlStream.fromJson(x)],
      topics: [for (final x in (j['topics'] as List? ?? const [])) ?SlTopic.fromJson(x)],
      passing: j['passing'] is num ? j['passing'] as num : null,
      fac: [for (final x in (j['fac'] as List? ?? const [])) ?SlFac.fromJson(x)],
    );
  }
}

/// Satu peserta (petani + kebun) di draft SL.
class SlPart {
  SlPart({required this.kebunId, required this.petaniId, this.code = '', this.petaniName = '', this.kampung = '',
      this.stream = 'UNKNOWN', this.att = '', this.pre, this.post, this.note = ''});
  final String kebunId, petaniId, code, petaniName, kampung;
  final String stream;
  /// `PRESENT` / `ABSENT` / '' (belum diisi).
  String att;
  num? pre, post;
  String note;

  String get label => [code, petaniName, if (kampung.isNotEmpty) kampung].where((x) => x.isNotEmpty).join(' · ');

  /// web slState (event SAVED).
  String state(num? passing) {
    if (att != 'PRESENT') return 'NOT_PRESENT';
    if (post == null) return 'NO_POST_TEST';
    return passing != null && post! >= passing ? 'FULFILLED' : 'NOT_PASSED';
  }

  Map<String, dynamic> toJson() => {'kebunId': kebunId, 'petaniId': petaniId, 'code': code,
      'petaniName': petaniName, 'kampung': kampung, 'stream': stream, 'att': att, 'pre': pre, 'post': post,
      'note': note};

  static SlPart? fromJson(Object? j) {
    if (j is! Map || j['kebunId'] == null || j['petaniId'] == null) return null;
    num? n(Object? v) => v is num ? v : (v is String && v.trim().isNotEmpty ? num.tryParse(v) : null);
    return SlPart(kebunId: '${j['kebunId']}', petaniId: '${j['petaniId']}', code: '${j['code'] ?? ''}',
        petaniName: '${j['petaniName'] ?? ''}', kampung: '${j['kampung'] ?? ''}',
        stream: '${j['stream'] ?? 'UNKNOWN'}', att: '${j['att'] ?? ''}', pre: n(j['pre']), post: n(j['post']),
        note: '${j['note'] ?? ''}');
  }
}

/// Draft SL di HP.
class SlDraft {
  SlDraft({required this.id, required this.date, this.streamId = '', this.streamCode = '', this.topicId = '',
      this.topicLabel = '', List<String>? topicIds, List<String>? topicLabels, this.kampung = '',
      this.notes = '', List<String>? facIds, List<String>? facNames,
      List<SlPart>? parts, List<EvidenceFile>? files, this.state = 'DRAFT', required this.at, this.error = ''})
      : topicIds = topicIds ?? <String>[],
        topicLabels = topicLabels ?? <String>[],
        facIds = facIds ?? <String>[], facNames = facNames ?? <String>[], parts = parts ?? <SlPart>[],
        files = files ?? <EvidenceFile>[];

  final String id;
  /// Tanggal pelaksanaan (yyyy-MM-dd).
  String date;
  String streamId, streamCode;
  /// Modul utama = modul PERTAMA. Tetap diisi supaya `sl_event.topicId` dan W-SL-EV tidak berubah
  /// (doc 151 F2: "sl_event.topicId tetap diisi modul pertama").
  String topicId, topicLabel;
  /// Semua modul yang diajarkan di sesi ini (K1: 1 sesi boleh banyak modul).
  List<String> topicIds, topicLabels;
  /// Nama kampung pelaksanaan (server: location_text).
  String kampung;
  String notes;
  List<String> facIds, facNames;
  List<SlPart> parts;
  List<EvidenceFile> files;
  /// DRAFT | QUEUED | SENT | REJECTED
  String state;
  String at;
  String error;

  SlDraft clone() => SlDraft.fromJson(toJson())!;

  Map<String, dynamic> toJson() => {'id': id, 'date': date, 'streamId': streamId, 'streamCode': streamCode,
      'topicId': topicId, 'topicLabel': topicLabel, 'topicIds': topicIds, 'topicLabels': topicLabels,
      'kampung': kampung, 'notes': notes, 'facIds': facIds,
      'facNames': facNames, 'parts': [for (final p in parts) p.toJson()],
      'files': [for (final f in files) f.toJson()], 'state': state, 'at': at, 'error': error};

  static SlDraft? fromJson(Object? j) {
    if (j is! Map || j['id'] == null) return null;
    List<String> strs(Object? v) => [for (final x in (v is List ? v : const [])) '$x'];
    return SlDraft(id: '${j['id']}', date: '${j['date'] ?? ''}', streamId: '${j['streamId'] ?? ''}',
        streamCode: '${j['streamCode'] ?? ''}', topicId: '${j['topicId'] ?? ''}',
        topicLabel: '${j['topicLabel'] ?? ''}', topicIds: strs(j['topicIds']), topicLabels: strs(j['topicLabels']),
        kampung: '${j['kampung'] ?? ''}', notes: '${j['notes'] ?? ''}',
        facIds: strs(j['facIds']), facNames: strs(j['facNames']),
        parts: [for (final x in (j['parts'] as List? ?? const [])) ?SlPart.fromJson(x)],
        files: [for (final x in (j['files'] as List? ?? const [])) ?EvidenceFile.fromJson(x)],
        state: '${j['state'] ?? 'DRAFT'}', at: '${j['at'] ?? ''}', error: '${j['error'] ?? ''}');
  }

  /// Modul terpilih. Draft lama (sebelum K1) hanya punya `topicId`: tetap dibaca sebagai satu modul.
  List<String> get modules {
    final ids = [for (final x in topicIds) if (x.isNotEmpty) x];
    if (ids.isEmpty && topicId.isNotEmpty) return [topicId];
    return ids;
  }

  /// Set modul + label, sekaligus menjaga `topicId`/`topicLabel` = modul pertama (lihat komentar field).
  void setModules(List<SlTopic> picked) {
    topicIds = [for (final t in picked) t.id];
    topicLabels = [for (final t in picked) t.label];
    topicId = picked.isEmpty ? '' : picked.first.id;
    topicLabel = picked.isEmpty ? '' : picked.first.label;
  }

  /// Payload `mobile_submission` kind SL. Kunci = yang dibaca apply workflow.
  ///
  /// `topik_ids` = daftar modul sesi (doc 151 K1). `topic_id` tetap modul PERTAMA supaya W-SL-EV
  /// dan `sl_event.topicId` tidak berubah arti.
  Map<String, dynamic> payload(Map<String, Map<String, dynamic>> uploaded,
      {required int userId, required String username}) => {
    'kind': 'SL',
    'client_submission_id': id,
    'tanggal': date,
    'stream_id': streamId,
    'stream_code': streamCode,
    'topic_id': topicId,
    'topic_label': topicLabel,
    'topik_ids': modules,
    'topik_labels': topicLabels,
    'kampung': kampung.trim(),
    'catatan': notes.trim(),
    'fasilitator': [for (var i = 0; i < facIds.length; i++) {'id': facIds[i], 'nama': i < facNames.length ? facNames[i] : ''}],
    'peserta': [
      for (final p in parts)
        {'petani_id': p.petaniId, 'kebun_id': p.kebunId, 'kode': p.code, 'petani': p.petaniName,
          'stream': p.stream, 'hadir': p.att, 'pre': p.pre, 'post': p.post, 'catatan': p.note.trim()},
    ],
    'lampiran': [for (final f in files) uploaded[f.id]?['id']].whereType<Object>().toList(),
    'submitted_by': {'id': userId, 'username': username},
    'app': appMeta(),
  };
}

/// Cek form sebelum kirim (port slValidate target SAVED). Kosong = lolos.
///
/// `topicId` = modul pertama (kompatibilitas W-SL-EV); `topicIds` = daftar modul sesi (K1).
List<String> slValidate({required String date, required String streamId, required String topicId,
    required String kampung, required List<String> facIds, required num? passing, required List<SlPart> parts,
    required int nFiles, String notes = '', String today = '', List<String> topicIds = const []}) {
  final e = <String>[];
  final mods = [for (final x in topicIds) if (x.isNotEmpty) x];
  if (streamId.isEmpty) e.add('Stream utama wajib dipilih.');
  if (mods.isEmpty && topicId.isEmpty) e.add('Topik wajib dipilih.');
  if (date.trim().isEmpty) {
    e.add('Tanggal pelaksanaan wajib diisi.');
  } else if (today.isNotEmpty && date.compareTo(today) > 0) {
    e.add('Tanggal pelaksanaan tidak boleh setelah hari ini.');
  }
  if (kampung.trim().isEmpty) e.add('Kampung pelaksanaan wajib dipilih.');
  if (facIds.isEmpty) e.add('Minimal 1 fasilitator wajib dipilih.');
  if (passing == null) e.add('Batas lulus aktif tidak terbaca (harus tepat 1). Hubungi admin.');
  if (parts.isEmpty) e.add('Minimal 1 peserta wajib ada.');
  if (nFiles == 0) e.add('Foto kegiatan wajib dilampirkan minimal 1.');
  for (var i = 0; i < parts.length; i++) {
    final r = parts[i];
    final n = 'Peserta ${i + 1} (${r.petaniName.isEmpty ? '?' : r.petaniName})';
    if (r.att != 'PRESENT' && r.att != 'ABSENT') e.add('$n: kehadiran belum diisi.');
    if (r.att == 'ABSENT' && (r.pre != null || r.post != null)) e.add('$n: tidak hadir tapi punya nilai. Kosongkan nilainya.');
    if ((r.pre != null && (r.pre! < 0 || r.pre! > 100)) || (r.post != null && (r.post! < 0 || r.post! > 100))) {
      e.add('$n: nilai harus 0–100.');
    }
    if (r.note.length > slRowNoteMax) e.add('$n: catatan maksimal $slRowNoteMax karakter.');
  }
  if (notes.length > slNoteMax) e.add('Catatan kegiatan maksimal $slNoteMax karakter.');
  return e;
}

/// Peringatan (tidak memblokir): peserta lintas stream, post-test < pre-test.
List<String> slWarnings({required String streamCode, required List<SlPart> parts}) {
  final w = <String>[];
  for (var i = 0; i < parts.length; i++) {
    final r = parts[i];
    if (streamCode.isNotEmpty && r.stream != 'UNKNOWN' && r.stream != streamCode) {
      w.add('Peserta ${i + 1} dari kebun stream ${slStreamLabel[r.stream] ?? r.stream} (lintas stream).');
    }
    if (r.pre != null && r.post != null && r.post! < r.pre!) {
      w.add('Peserta ${i + 1}: post-test (${r.post}) lebih rendah dari pre-test (${r.pre}).');
    }
  }
  return w;
}

/// Peringatan modul di luar bundle stream (doc 151 K6). Tidak memblokir simpan/pengajuan.
///
/// Owner memilih modul stream lain secara sadar; yang penting dia tahu bahwa kelulusan Petani
/// mengikuti daftar modul sesi (K2/K7), bukan bundle stream.
List<String> slModuleWarnings({required List<SlTopic> cross}) => cross.isEmpty
    ? const []
    : [
        'Modul dari stream lain dipilih: ${cross.map((t) => t.label).join(', ')}. '
            'Kelulusan Petani ikut daftar modul sesi, bukan bundle stream — pastikan memang disengaja.'
      ];

/// Pelanggaran catatan event (dipakai form).
String slNotesErr(String notes) => notes.length > slNoteMax ? 'Catatan kegiatan maksimal $slNoteMax karakter.' : '';

String slToday([DateTime? now]) {
  final d = now ?? DateTime.now();
  String two(int v) => v.toString().padLeft(2, '0');
  return '${d.year}-${two(d.month)}-${two(d.day)}';
}

String slNewId() {
  final r = math.Random.secure();
  final b = List<int>.generate(16, (_) => r.nextInt(256));
  b[6] = (b[6] & 0x0f) | 0x40;
  b[8] = (b[8] & 0x3f) | 0x80;
  final h = b.map((x) => x.toRadixString(16).padLeft(2, '0')).join();
  return '${h.substring(0, 8)}-${h.substring(8, 12)}-${h.substring(12, 16)}-'
      '${h.substring(16, 20)}-${h.substring(20)}';
}

/// Unduh master SL + daftar kebun calon peserta (butuh sinyal; hasil di-cache).
Future<(SlMaster, List<SlKebun>)> fetchSlMaster(NocoApi api) async {
  final st = await api.listAll('master_stream',
      fields: ['id', 'stream_code', 'stream_label', 'is_active', 'sort_order'], sort: ['sort_order'], maxRows: 100);
  final tp = await api.listAll('master_sl_topik',
      fields: ['id', 'kode', 'label', 'streamId', 'is_active', 'sort_order'], sort: ['sort_order'], maxRows: 500);
  final cfg = await api.listAll('config_sl_passing',
      filter: {'is_active': {r'$eq': true}}, fields: ['id', 'is_active', 'passing_score'], maxRows: 20);
  final us = await api.listAll('users', filter: {'roles.name': {r'$in': slFacRoles}},
      fields: ['id', 'nickname', 'username'], maxRows: 500);
  final kb = await api.listAll('kebun',
      fields: ['id', 'kode_kebun', 'petaniId', 'kampungId', 'stream_source', 'stream_current', 'stream_override'],
      appends: ['petani', 'kampung'], maxRows: 5000);

  final master = SlMaster(
    fetchedAt: DateTime.now().toIso8601String(),
    streams: [
      for (final s in st)
        if (s['is_active'] != false)
          SlStream(id: '${s['id']}', code: '${s['stream_code'] ?? ''}', label: '${s['stream_label'] ?? s['stream_code'] ?? ''}'),
    ],
    topics: [
      for (final t in tp)
        SlTopic(id: '${t['id']}', code: '${t['kode'] ?? ''}', label: '${t['label'] ?? ''}',
            streamId: t['streamId'] == null ? null : '${t['streamId']}', active: t['is_active'] != false,
            sort: t['sort_order'] is num ? (t['sort_order'] as num).toInt() : 0),
    ],
    passing: _slPassing(cfg),
    fac: [
      for (final u in us)
        SlFac(id: '${u['id']}', name: '${u['nickname'] ?? u['username'] ?? ''}'),
    ]..sort((a, b) => a.name.toLowerCase().compareTo(b.name.toLowerCase())),
  );

  final kebun = <SlKebun>[
    for (final k in kb)
      if (k['petaniId'] != null)
        SlKebun(id: '${k['id']}', code: '${k['kode_kebun'] ?? ''}', petaniId: '${k['petaniId']}',
            petaniName: k['petani'] is Map ? '${(k['petani'] as Map)['nama_lengkap'] ?? ''}' : '',
            kampung: k['kampung'] is Map ? '${(k['kampung'] as Map)['name'] ?? ''}' : '',
            stream: _slStreamOf(k)),
  ];
  return (master, kebun);
}

/// Batas lulus: tepat 1 konfigurasi aktif (web slPassing).
num? _slPassing(List<Map<String, dynamic>> cfg) {
  final a = [for (final c in cfg) if (c['is_active'] == true && c['passing_score'] is num) c];
  if (a.length != 1) return null;
  return a.first['passing_score'] as num;
}

String _slStreamOf(Map<String, dynamic> k) {
  final ov = k['stream_override'];
  final cur = k['stream_current'];
  if (k['stream_source'] == 'OVERRIDE' && ov is Map) return '${ov['stream_code'] ?? 'UNKNOWN'}';
  return cur is Map ? '${cur['stream_code'] ?? 'UNKNOWN'}' : 'UNKNOWN';
}

/// Draft SL (`sl:<uid>`) + master (`slm:<uid>`) + kebun (`slk:<uid>`) di HP.
class SlStore {
  SlStore(this.store, this.userId);
  final DraftStore store;
  final int userId;
  String get _dKey => 'sl:$userId';
  String get _mKey => 'slm:$userId';
  String get _kKey => 'slk:$userId';

  Future<List<SlDraft>> read() async {
    try {
      final j = jsonDecode(await store.read(_dKey) ?? '[]');
      return j is List ? [for (final x in j) ?SlDraft.fromJson(x)] : <SlDraft>[];
    } on FormatException {
      return <SlDraft>[];
    }
  }

  Future<void> write(List<SlDraft> d) => store.write(_dKey, jsonEncode([for (final x in d) x.toJson()]));

  Future<SlMaster?> readMaster() async {
    try {
      return SlMaster.fromJson(jsonDecode(await store.read(_mKey) ?? 'null'));
    } on FormatException {
      return null;
    }
  }

  Future<void> writeMaster(SlMaster m) => store.write(_mKey, jsonEncode(m.toJson()));

  Future<List<SlKebun>> readKebun() async {
    try {
      final j = jsonDecode(await store.read(_kKey) ?? '[]');
      return j is List ? [for (final x in j) ?SlKebun.fromJson(x)] : <SlKebun>[];
    } on FormatException {
      return <SlKebun>[];
    }
  }

  Future<void> writeKebun(List<SlKebun> k) => store.write(_kKey, jsonEncode([for (final x in k) x.toJson()]));
}