import 'dart:convert';
import 'app_env.dart';

import 'acquisition_rules.dart' show newClientSubmissionId, uuidV4Pattern;
import 'dop.dart' show witaDay;
import 'evidence.dart';
import 'gap.dart';
import 'main.dart' show DraftStore;
import 'monev_dev.dart';
import 'monev_ext.dart';
import 'server.dart';

/// Kunjungan kebun / Monev (P1c-1 + P1c-2 dampingan/pemanfaatan di monev_ext.dart, doc 111). Port aturan web B9 v29
/// (`js_blocks/kebun/kebun_b9_monev_v29.js`: AVAIL, streamAt, gapScopeFor,
/// validateMonev, purposeSeed) — **pratinjau**; server memvalidasi ulang dan
/// menghitung skor GAP dengan versi rumus saat isi (`seed/p1c_monev.js`).
/// Paritas: test/monev_vectors.json (dibuat dari web + server oleh seed/p1c_parity.test.js).

const monevAvail = {
  // Owner 2026-11-16 (v32): 'dmp' dibuka untuk SEMUA stream, termasuk DEVELOPMENT & UNKNOWN.
  // Master aktivitas dampingan hanya punya baris PRESERVATION & REHABILITATION, tetapi bagian dmp
  // juga memuat hama & penyakit yang TIDAK difilter stream -> untuk stream tanpa master aktivitas,
  // bagian ini tetap dipakai mencatat hama/penyakit; daftar aktivitas tampil dengan keterangan
  // "Belum ada aktivitas aktif untuk stream ini di master" (bukan error).
  // Paritas web B9 v32 + server p1c_monev.js (AVAIL sama persis).
  'DEVELOPMENT': ['lp', 'lt', 'vt', 'util', 'dmp'],
  'PRESERVATION': ['gap', 'req', 'dmp', 'yield', 'util', 'lp', 'lt', 'vt'],
  'REHABILITATION': ['gap', 'req', 'dmp', 'yield', 'util', 'lp', 'lt', 'vt'],
  'UNKNOWN': ['gap', 'req', 'yield', 'util', 'lp', 'lt', 'vt', 'dmp'],
};
/// Bagian yang sudah bisa dikirim dari app (p1c-1 + p1c-2 + p1d).
const monevSupported = ['gap', 'req', 'yield', 'dmp', 'util', 'lp', 'lt', 'vt'];
const monevSecLabel = {
  'gap': 'Assessment GAP', 'req': 'Pengajuan bantuan', 'dmp': 'Aktivitas Dampingan', 'yield': 'Yield / panen',
  'util': 'Pemanfaatan bantuan', 'lp': 'Persiapan lahan', 'lt': 'Lubang tanam', 'vt': 'Verifikasi tertanam',
};
const monevRoles = ['root', 'admin', 'plant_spv', 'admin_laporan', 'plant_fieldCoor', 'plant_ff', 'plantext', 'plantpemandu'];
const monevEvMax = 5;
/// maxLength input web (B9 v29).
const monevLen = (catatan: 1000, gapNote: 1000, reason: 500, note: 500, freq: 60, yNote: 300);
const _streams = ['DEVELOPMENT', 'PRESERVATION', 'REHABILITATION'];

String _s(Object? v) => v == null ? '' : '$v';

/// streamAt web: override bila OVERRIDE, kalau tidak stream current yang dikenal, sisanya UNKNOWN.
String monevStreamAt({required String source, String? override, String? current}) {
  if (source == 'OVERRIDE' && (override ?? '').isNotEmpty) return override!;
  return _streams.contains(current) ? current! : 'UNKNOWN';
}

/// gapScopeFor B9 (beda dengan GAP mandiri B6: Development tidak punya GAP di Monev).
String monevGapScope(String stream, {required bool devFinal, required bool contDone}) =>
    stream == 'PRESERVATION' && devFinal && !contDone ? 'PRES_CONT' : 'FULL';

/// Stream tim (doc 74, kbCanEditByStream): team null = tanpa tim (tolak), '*' = tim tanpa stream (bebas).
bool monevStreamOk(String streamCurrent, String? team, bool limited) {
  if (!limited) return true;
  if (team == null) return false;
  if (team == '*' || streamCurrent.isEmpty || streamCurrent == 'UNKNOWN') return true;
  return team == streamCurrent;
}

/// Owner 2026-11-10: di HP pembatasan stream tim dimatikan (bebas isi, diverifikasi
/// coordinator). Server/web tetap memakai aturan doc 111. Set true untuk mengaktifkan lagi.
const monevHpStreamGate = false;

/// PFF/PFC tanpa SUP/AL dibatasi stream tim; Pemandu & External terbuka (doc 111 §4–5).
bool monevLimited(List<String> roles) =>
    roles.any((r) => r == 'plant_fieldCoor' || r == 'plant_ff') &&
    !roles.any((r) => const ['root', 'admin', 'plant_spv', 'admin_laporan', 'plantext', 'plantpemandu'].contains(r));

class MonevItem {
  const MonevItem({required this.id, required this.code, required this.label, this.unitId, this.cat = ''});
  final String id, code, label;
  final String? unitId;
  final String cat;
  /// purposeSeed web: bibit kakao / penaung punya tujuan penanaman.
  bool get seed => cat == 'COCOA_SEEDLING' || cat == 'SHADE_SEEDLING';
}

class MonevRef {
  const MonevRef(this.id, this.code, this.label, {this.unitId});
  final String id, code, label;
  final String? unitId;
}

/// Master untuk form (hanya aktif, urut sort_order). Diunduh saat buka layar, disimpan di HP.
class MonevMaster {
  const MonevMaster({required this.items, required this.units, required this.types, this.team, this.fetchedAt = ''});
  final List<MonevItem> items;
  final List<MonevRef> units, types;
  /// Stream tim user: null = tanpa tim, '*' = tim tanpa stream.
  final String? team;
  final String fetchedAt;

  MonevItem? item(String? id) => items.where((x) => x.id == id).firstOrNull;
  MonevRef? unit(String? id) => units.where((x) => x.id == id).firstOrNull;
  MonevRef? type(String? id) => types.where((x) => x.id == id).firstOrNull;

  Map<String, dynamic> toJson() => {
    'version': 1, 'at': fetchedAt, 'team': team,
    'items': [for (final x in items) {'id': x.id, 'c': x.code, 'l': x.label, 'u': x.unitId, 'k': x.cat}],
    'units': [for (final x in units) {'id': x.id, 'c': x.code, 'l': x.label}],
    'types': [for (final x in types) {'id': x.id, 'c': x.code, 'l': x.label, 'u': x.unitId}],
  };

  static MonevMaster? fromJson(Object? j) {
    if (j is! Map || j['version'] != 1) return null;
    List<Map> rows(String k) => j[k] is List ? [for (final x in j[k] as List) if (x is Map) x] : const [];
    return MonevMaster(
      fetchedAt: _s(j['at']), team: j['team'] as String?,
      items: [for (final x in rows('items')) MonevItem(id: _s(x['id']), code: _s(x['c']), label: _s(x['l']), unitId: x['u'] as String?, cat: _s(x['k']))],
      units: [for (final x in rows('units')) MonevRef(_s(x['id']), _s(x['c']), _s(x['l']))],
      types: [for (final x in rows('types')) MonevRef(_s(x['id']), _s(x['c']), _s(x['l']), unitId: x['u'] as String?)],
    );
  }
}

int _ord(Map<String, dynamic> a, Map<String, dynamic> b) =>
    ((a['sort_order'] as num?) ?? 0).compareTo((b['sort_order'] as num?) ?? 0);

Future<MonevMaster> fetchMonevMaster(NocoApi api, int me, {DateTime? now}) async {
  final items = await api.listAll('master_distribution_item',
      fields: ['id', 'kode_item', 'item_label', 'categoryId', 'defaultUnitId', 'is_active', 'sort_order'], maxRows: 2000);
  final cats = await api.listAll('master_distribution_item_category', fields: ['id', 'category_code'], maxRows: 500);
  final units = await api.listAll('master_unit', fields: ['id', 'unit_code', 'unit_label', 'is_active', 'sort_order'], maxRows: 500);
  final types = await api.listAll('master_yield_product_type',
      fields: ['id', 'product_type_code', 'product_type_label', 'unitId', 'is_active', 'sort_order'], maxRows: 500);
  final team = await api.listAll('stream_team_member', filter: {'userId': {r'$eq': me}, 'is_active': {r'$eq': true}},
      fields: ['id', 'streamId'], maxRows: 5);
  final streams = await api.listAll('master_stream', fields: ['id', 'stream_code'], maxRows: 50);
  final catById = {for (final c in cats) _s(c['id']): _s(c['category_code'])};
  final sCode = {for (final s in streams) _s(s['id']): _s(s['stream_code'])};
  bool act(Map x) => x['is_active'] != false;
  final it = [for (final x in items) if (act(x)) x]..sort(_ord);
  final un = [for (final x in units) if (act(x)) x]..sort(_ord);
  final ty = [for (final x in types) if (act(x)) x]..sort(_ord);
  if (un.isEmpty) throw const ApiException(0, 'Master satuan kosong atau tidak terbaca.');
  return MonevMaster(
    fetchedAt: (now ?? DateTime.now()).toIso8601String(),
    team: team.isEmpty ? null : (team.first['streamId'] == null ? '*' : sCode[_s(team.first['streamId'])] ?? ''),
    items: [for (final x in it) MonevItem(id: _s(x['id']), code: _s(x['kode_item']), label: _s(x['item_label']),
        unitId: x['defaultUnitId'] as String?, cat: catById[_s(x['categoryId'])] ?? '')],
    units: [for (final x in un) MonevRef(_s(x['id']), _s(x['unit_code']), _s(x['unit_label']))],
    types: [for (final x in ty) MonevRef(_s(x['id']), _s(x['product_type_code']), _s(x['product_type_label']), unitId: x['unitId'] as String?)],
  );
}

/// Kebun yang dikunjungi (dari bootstrap: stream efektif + riwayat GAP ringkas).
class MonevKebun {
  const MonevKebun({required this.id, required this.label, required this.stream, this.streamCurrent = '',
      this.devFinal = false, this.contDone = false});
  final String id, label;
  /// Stream efektif (streamAt) — menentukan bagian.
  final String stream;
  /// stream_current — dipakai cek stream tim (sama dengan web k74ok(streamCurrentId)).
  final String streamCurrent;
  final bool devFinal, contDone;
  List<String> get avail => monevAvail[stream] ?? const [];
  String get gapScope => monevGapScope(stream, devFinal: devFinal, contDone: contDone);
}

List<MonevKebun> monevKebunFrom(List<Map<String, dynamic>> kebun) => [
  for (final k in kebun)
    MonevKebun(id: _s(k['id']), label: _s(k['label']), stream: _s(k['stream']).isEmpty ? 'UNKNOWN' : _s(k['stream']),
        streamCurrent: _s(k['streamCurrent'] ?? k['stream']), devFinal: k['devFinal'] == true, contDone: k['contDone'] == true),
];

class MonevReq {
  MonevReq({this.itemId, this.qty, this.reason = '', this.note = '', this.purpose});
  String? itemId;
  num? qty;
  String reason, note;
  /// SULAMAN | TANAM_BARU (hanya item bibit).
  String? purpose;
  Map<String, dynamic> toJson() => {'item_id': itemId, 'qty': qty, 'reason': reason, 'note': note, 'planting_purpose': purpose};
  static MonevReq fromJson(Map j) => MonevReq(itemId: j['item_id'] as String?, qty: j['qty'] as num?,
      reason: _s(j['reason']), note: _s(j['note']), purpose: j['planting_purpose'] as String?);
}

class MonevYield {
  MonevYield({this.date = '', this.qty, this.typeId, this.unitId, this.freq = '', this.note = ''});
  String date;
  num? qty;
  String? typeId, unitId;
  String freq, note;
  Map<String, dynamic> toJson() => {'date': date, 'qty': qty, 'type_id': typeId, 'unit_id': unitId, 'freq': freq, 'note': note};
  static MonevYield fromJson(Map j) => MonevYield(date: _s(j['date']), qty: j['qty'] as num?, typeId: j['type_id'] as String?,
      unitId: j['unit_id'] as String?, freq: _s(j['freq']), note: _s(j['note']));
}

/// newYield web: default buah basah (COCOA_WET_POD) + satuan bawaan produk.
MonevYield monevNewYield(MonevMaster m, String date) {
  final t = m.types.where((x) => x.code == 'COCOA_WET_POD').firstOrNull ?? m.types.firstOrNull;
  return MonevYield(date: date, typeId: t?.id, unitId: t?.unitId);
}

/// Draft Monev lokal. id = client_submission_id = folder evidence (tetap saat kirim ulang).
class MonevDraft {
  MonevDraft({required this.id, required this.kebunId, required this.kebunLabel, required this.stream,
      required this.date, this.sections = const {}, this.catatan = '', this.gapVersion = 0, this.gapScope = 'FULL',
      Map<String, String>? gapAns, this.gapNote = '', List<MonevReq>? req, List<MonevYield>? yld,
      this.evidence = const [], this.at = '', this.state = 'DRAFT', this.error = '', DmpDraft? dmp, List<UtilVal>? util, this.geo,
      LpDraft? lp, LtDraft? lt, VtDraft? vt})
      : gapAns = gapAns ?? {}, req = req ?? [], yld = yld ?? [], dmp = dmp ?? DmpDraft(), util = util ?? [],
        lp = lp ?? LpDraft(date: date), lt = lt ?? LtDraft(date: date), vt = vt ?? VtDraft(date: date);
  final String id, kebunId, kebunLabel, stream;
  String date, catatan, gapScope, gapNote;
  Set<String> sections;
  int gapVersion;
  /// parameter id -> rubric id.
  final Map<String, String> gapAns;
  List<MonevReq> req;
  List<MonevYield> yld;
  List<EvidenceFile> evidence;
  /// Aktivitas dampingan (host dmp web) dan pemanfaatan per baris tanda terima (D7 web).
  DmpDraft dmp;
  List<UtilVal> util;
  /// P1d development: persiapan lahan, lubang tanam, verifikasi tertanam (kebun_dev_host_v14 web).
  LpDraft lp;
  LtDraft lt;
  VtDraft vt;
  /// Semua file yang perlu diunggah (evidence Monev + foto pemanfaatan + evidence LP/LT/VT + tanda tangan VT).
  List<EvidenceFile> get allFiles {
    final on = activeSections;
    return [...evidence, if (on.contains('util')) for (final u in util) ...u.files, if (on.contains('lp')) ...lp.files,
      if (on.contains('lt')) ...lt.files, if (on.contains('vt')) ...vt.files, if (on.contains('vt') && vt.sig != null) vt.sig!];
  }
  /// Waktu simpan terakhir (UTC ISO) = captured_at.
  String at;
  /// DRAFT | QUEUED | SENT | REJECTED.
  String state;
  String error;
  /// Cek lokasi terbaik saat simpan (kebun_geo.dart), dikirim sebagai `geo_check`.
  Map<String, dynamic>? geo;

  static MonevDraft create(MonevKebun k, {required String today, int gapVersion = 0, String? id}) => MonevDraft(
      id: id ?? newClientSubmissionId(), kebunId: k.id, kebunLabel: k.label, stream: k.stream, date: today,
      gapVersion: gapVersion, gapScope: k.gapScope);

  Map<String, dynamic> toJson() => {
    'id': id, 'kebunId': kebunId, 'kebunLabel': kebunLabel, 'stream': stream, 'date': date,
    'sections': sections.toList(), 'catatan': catatan, 'gapVersion': gapVersion, 'gapScope': gapScope,
    'gapAns': gapAns, 'gapNote': gapNote, 'req': [for (final r in req) r.toJson()], 'yld': [for (final y in yld) y.toJson()],
    'evidence': [for (final e in evidence) e.toJson()], 'at': at, 'state': state, 'error': error,
    'dmp': dmp.toJson(), 'util': [for (final u in util) u.toJson()],
    'lp': lp.toJson(), 'lt': lt.toJson(), 'vt': vt.toJson(), 'geo': geo,
  };

  static MonevDraft? fromJson(Object? j) {
    if (j is! Map || j['id'] is! String || !uuidV4Pattern.hasMatch(j['id'] as String)) return null;
    return MonevDraft(
      id: j['id'] as String, kebunId: _s(j['kebunId']), kebunLabel: _s(j['kebunLabel']), stream: _s(j['stream']),
      date: _s(j['date']), sections: {for (final s in (j['sections'] as List? ?? const [])) '$s'}, catatan: _s(j['catatan']),
      gapVersion: (j['gapVersion'] as num?)?.toInt() ?? 0, gapScope: _s(j['gapScope']).isEmpty ? 'FULL' : _s(j['gapScope']),
      gapAns: {for (final e in ((j['gapAns'] as Map?) ?? const {}).entries) '${e.key}': '${e.value}'}, gapNote: _s(j['gapNote']),
      req: [for (final r in (j['req'] as List? ?? const [])) if (r is Map) MonevReq.fromJson(r)],
      yld: [for (final y in (j['yld'] as List? ?? const [])) if (y is Map) MonevYield.fromJson(y)],
      evidence: [for (final e in (j['evidence'] as List? ?? const [])) ?EvidenceFile.fromJson(e)],
      at: _s(j['at']), state: _s(j['state']).isEmpty ? 'DRAFT' : _s(j['state']), error: _s(j['error']),
      dmp: DmpDraft.fromJson(j['dmp']), util: [for (final u in (j['util'] as List? ?? const [])) if (u is Map) UtilVal.fromJson(u)],
      lp: j['lp'] is Map ? LpDraft.fromJson(j['lp']) : null, lt: j['lt'] is Map ? LtDraft.fromJson(j['lt']) : null,
      vt: j['vt'] is Map ? VtDraft.fromJson(j['vt']) : null,
      geo: j['geo'] is Map ? Map<String, dynamic>.from(j['geo'] as Map) : null,
    );
  }

  /// Bagian aktif = dipilih ∩ tersedia untuk stream (web: Object.keys(s.on) ∩ AVAIL).
  List<String> get activeSections => [for (final s in monevAvail[stream] ?? const <String>[]) if (sections.contains(s)) s];

  /// Payload `mobile_submission` (field yang dibaca server p1c_monev.js).
  ///
  /// [taskId] (`dop_task_id`) hanya diisi kalau form dibuka DARI task DOP: server menutup task itu
  /// di transaksi yang sama (`DONE_AUTO`, doc 192). Form dari halaman kebun tidak mengisinya →
  /// field tidak ikut terkirim.
  Map<String, dynamic> payload(Map<String, Map<String, dynamic>> uploaded, {required int userId,
      required String username, String? taskId}) {
    final on = activeSections;
    return {
      'kind': 'MONEV',
      'client_submission_id': id,
      'kebun_id': kebunId,
      if (taskId != null && taskId.isNotEmpty) 'dop_task_id': taskId,
      'tanggal_monev': date,
      'geo_check': ?geo,
      'sections': on,
      'catatan': catatan.trim(),
      if (on.contains('gap')) 'gap': {'version_no': gapVersion, 'scope': gapScope, 'answers': gapAns, 'note': gapNote.trim()},
      if (on.contains('req')) 'req': [for (final r in req) r.toJson()],
      if (on.contains('yield')) 'yield': [for (final y in yld) y.toJson()],
      if (on.contains('dmp')) 'dmp': dmp.payload(),
      if (on.contains('util')) 'util': [for (final u in util) u.payload(uploaded)],
      if (on.contains('lp')) 'lp': lp.payload(uploaded),
      if (on.contains('lt')) 'lt': lt.payload(uploaded),
      if (on.contains('vt')) 'vt': vt.payload(uploaded),
      // `?` — penyerapan ke bundel memanggil payload ini dengan peta kosong (evidence baru
      // di-upload saat "Ajukan bundel"). Dulu `uploaded[e.id]!` meledak di situ sehingga
      // "Simpan & kembali" gagal dengan "Null check operator used on a null value" dan isian
      // modul tidak pernah tersimpan (laporan owner 2026-11-23).
      'lampiran': [for (final e in evidence) ?uploaded[e.id]?['id']],
      'submitted_by': {'id': userId, 'username': username},
      'app': appMeta(),
    };
  }
}

/// Port validateMonev (B9 v29). Return map key -> pesan (kosong = lolos), urutan sama dengan web.
/// [params] = parameter GAP scope draft pada versi paket; [minFill] = rumus versi itu.
/// [ext] = master dampingan/pemanfaatan, [kx] = riwayat dampingan + baris tanda terima kebun (dmp/util).
Map<String, String> monevValidate(MonevDraft d, String today, {List<GapParam> params = const [], num minFill = 0,
    int gapVersion = 1, MonevMaster? master, ExtMaster? ext, KebunExt? kx, DevMeta? dev}) {
  final e = <String, String>{};
  if (d.date.isEmpty) {
    e['date'] = 'Tanggal Monev wajib diisi';
  } else if (d.date.compareTo(today) > 0) {
    e['date'] = 'Tanggal Monev tidak boleh setelah hari ini';
  }
  final avail = monevAvail[d.stream] ?? const <String>[];
  final secs = d.activeSections;
  if (secs.isEmpty) e['sections'] = avail.isNotEmpty ? 'Pilih minimal satu bagian' : 'Belum ada bagian Monev yang tersedia untuk stream ini';
  // web: cek per bagian memakai pilihan mentah (s.on), bukan irisan stream.
  final on = d.sections;
  // web: urutan bus XS = vt, lt, lp, util, dmp
  if (on.contains('vt')) e.addAll(vtValidate(d.vt, dev, today));
  if (on.contains('lt')) e.addAll(ltValidate(d.lt, dev, today));
  if (on.contains('lp')) e.addAll(lpValidate(d.lp, today));
  if (on.contains('util')) {
    if (ext == null || kx == null) {
      e['util'] = 'Data pemanfaatan belum terunduh. Buka kunjungan ini saat ada sinyal.';
    } else {
      e.addAll(utilValidate(d.util, ext, kx.lineBy));
    }
  }
  if (on.contains('dmp')) {
    if (ext == null || kx == null) {
      e['dmp'] = 'Data aktivitas dampingan belum terunduh. Buka kunjungan ini saat ada sinyal.';
    } else {
      e.addAll(dmpValidate(d.dmp, ext, kx.hist, d.stream, d.date, d.evidence.length));
    }
  }
  if (on.contains('gap')) {
    final n = params.where((p) => (d.gapAns[p.id] ?? '').isNotEmpty).length;
    if (n == 0) {
      e['gap'] = 'Isi minimal satu parameter GAP (parameter lain boleh kosong)';
    } else if (minFill > 0 && n / params.length * 100 < minFill) {
      e['gap'] = 'Parameter GAP terisi ${(n / params.length * 100).round()}%, GAP v$gapVersion mensyaratkan minimal $minFill%';
    }
  }
  if (on.contains('req')) {
    if (d.req.isEmpty) e['req'] = 'Tambahkan minimal satu item bantuan';
    for (var i = 0; i < d.req.length; i++) {
      final r = d.req[i];
      final m = <String>[];
      final unitId = master?.item(r.itemId)?.unitId;
      if ((r.itemId ?? '').isEmpty) m.add('item');
      if (!((r.qty ?? 0) > 0)) m.add('qty > 0');
      if ((r.itemId ?? '').isNotEmpty && master != null && (unitId ?? '').isEmpty) m.add('satuan item di master');
      if (r.reason.trim().isEmpty) m.add('alasan');
      if (m.isNotEmpty) e['req$i'] = 'Lengkapi: ${m.join(', ')}';
    }
  }
  if (on.contains('yield')) {
    if (d.yld.isEmpty) e['yield'] = 'Tambahkan minimal satu catatan panen';
    for (var i = 0; i < d.yld.length; i++) {
      final y = d.yld[i];
      final m = <String>[];
      if (y.date.isEmpty) {
        m.add('tanggal panen');
      } else if (y.date.compareTo(today) > 0) {
        m.add('tanggal panen tidak boleh setelah hari ini');
      }
      if (!((y.qty ?? 0) > 0)) m.add('jumlah > 0');
      if ((y.typeId ?? '').isEmpty) m.add('bentuk produk');
      if ((y.unitId ?? '').isEmpty) m.add('satuan');
      if (m.isNotEmpty) e['yld$i'] = 'Lengkapi: ${m.join(', ')}';
    }
  }
  if (d.catatan.trim().length > monevLen.catatan) e['catatan'] = 'Catatan Monev maksimal ${monevLen.catatan} karakter.';
  if (d.evidence.length > monevEvMax) e['evidence'] = 'Evidence kegiatan maksimal $monevEvMax file.';
  return e;
}

/// Pratinjau skor GAP draft (server menghitung ulang).
GapPreview? monevGapPreview(MonevDraft d, GapPackage pkg) {
  if (!d.activeSections.contains('gap')) return null;
  final ps = pkg.paramsFor(d.gapScope);
  final sc = <String, num?>{};
  for (final p in ps) {
    final r = p.rubrics.where((x) => x.id == d.gapAns[p.id]).firstOrNull;
    if (r != null) sc[p.id] = r.score;
  }
  return gapCalc(pkg.formula, d.gapScope, ps, sc);
}

/// Draft (`monev:<uid>`) + master (`monevm:<uid>`) di HP.
class MonevStore {
  MonevStore(this.store, this.userId);
  final DraftStore store;
  final int userId;
  String get _dKey => 'monev:$userId';
  String get _mKey => 'monevm:$userId';
  String get _xKey => 'monevx:$userId';
  String _kKey(String kebunId) => 'monevk:$userId:$kebunId';

  Future<List<MonevDraft>> read() async {
    try {
      final j = jsonDecode(await store.read(_dKey) ?? '[]');
      return j is List ? [for (final x in j) ?MonevDraft.fromJson(x)] : <MonevDraft>[];
    } on FormatException {
      return <MonevDraft>[];
    }
  }

  Future<void> write(List<MonevDraft> d) => store.write(_dKey, jsonEncode([for (final x in d) x.toJson()]));

  Future<MonevMaster?> readMaster() async {
    try {
      return MonevMaster.fromJson(jsonDecode(await store.read(_mKey) ?? 'null'));
    } on FormatException {
      return null;
    }
  }

  Future<void> writeMaster(MonevMaster m) => store.write(_mKey, jsonEncode(m.toJson()));

  Future<ExtMaster?> readExt() async {
    try {
      return ExtMaster.fromJson(jsonDecode(await store.read(_xKey) ?? 'null'));
    } on FormatException {
      return null;
    }
  }

  Future<void> writeExt(ExtMaster m) => store.write(_xKey, jsonEncode(m.toJson()));

  Future<KebunExt?> readKebun(String kebunId) async {
    try {
      return KebunExt.fromJson(jsonDecode(await store.read(_kKey(kebunId)) ?? 'null'));
    } on FormatException {
      return null;
    }
  }

  Future<void> writeKebun(String kebunId, KebunExt k) => store.write(_kKey(kebunId), jsonEncode(k.toJson()));

  String _devKey(String kebunId) => 'monevdev:$userId:$kebunId';
  Future<DevMeta?> readDev(String kebunId) async {
    try {
      return DevMeta.fromJson(jsonDecode(await store.read(_devKey(kebunId)) ?? 'null'));
    } on FormatException {
      return null;
    }
  }

  Future<void> writeDev(String kebunId, DevMeta m) => store.write(_devKey(kebunId), jsonEncode(m.toJson()));
}

String monevToday(DateTime now) => witaDay(now);
