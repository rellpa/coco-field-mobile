import 'dart:convert';

import 'evidence.dart';
import 'server.dart';

/// Kunjungan kebun P1d (doc 111): Persiapan lahan (LP), Lubang tanam (LT), Verifikasi tertanam (VT) untuk kebun Development.
/// Port aturan web `kebun_dev_host_v14.js` (lpValidate / ltValidate / vtValidate, loadLtMeta / loadVtMeta) — **pratinjau**;
/// server (`seed/p1c_monev.js` lpEval / ltEval / vtEval) memvalidasi ulang dengan data terkini. Konflik VT saat sampai
/// (sisa sudah dipakai orang lain) dipotong ke sisa oleh server (owner 2026-11-06, opsi B).
/// Paritas: test/monev3_vectors.json (dibuat oleh seed/p1d_parity.test.js).

String _s(Object? v) => v == null ? '' : '$v';
num? _num(Object? v) => v is num ? v : null;
String _day(Object? v) => _s(v).length >= 10 ? _s(v).substring(0, 10) : '';
num _r3(num x) => (x * 1000).round() / 1000;
final _dayRe = RegExp(r'^\d{4}-\d{2}-\d{2}$');

/// Batas web (maxLength / PHOTO / MAX_PTS).
const devLen = (notes: 1000, ev: 300, reason: 500, signer: 120, why: 300);
const devEvMax = 5;
const ltMaxPts = 5000;
/// Titik lubang tanam per halaman daftar (sama dengan web `PTS_PAGE`).
const devPtsPage = 10;
const lpTargetDays = 60;
const vtCond = [('OK', 'Baik'), ('PARTIAL', 'Sebagian'), ('NEEDS_REVIEW', 'Perlu dicek'), ('NOT_AS_EXPECTED', 'Tidak sesuai')];
const vtWhy = [('RUSAK', 'Rusak'), ('MATI_SEBELUM_TANAM', 'Mati sebelum tanam'), ('HILANG', 'Hilang'), ('OTHER', 'Lainnya')];
const lpStatusLabel = {'COMPLETED': 'Selesai', 'IN_PROGRESS': 'Sedang berjalan', 'NOT_STARTED': 'Belum mulai'};
String lpStatusOf(int pct) => pct >= 100 ? 'COMPLETED' : pct > 0 ? 'IN_PROGRESS' : 'NOT_STARTED';

String devFmtNum(num n) {
  final s = n == n.roundToDouble() ? n.toInt().toString() : n.toString().replaceAll('.', ',');
  return s.replaceAllMapped(RegExp(r'^(\d+)(\d{3})'), (m) => '${m[1]}.${m[2]}');
}

String devFmtDate(String? v) {
  final s = _day(v).split('-');
  return s.length == 3 ? '${s[2]}/${s[1]}/${s[0]}' : '—';
}

/* ---------------- geometri (parseGeo / inGeo web) ---------------- */

/// Polygon / MultiPolygon GeoJSON -> daftar polygon, tiap polygon = daftar ring [lng, lat].
List<List<List<List<double>>>>? parseDevGeo(Object? g) {
  var v = g;
  if (v is Map && v['type'] == 'Feature') v = v['geometry'];
  if (v is! Map || v['coordinates'] is! List) return null;
  List<List<double>> ring(Object? r) => [for (final p in (r as List)) [(p as List)[0].toDouble(), p[1].toDouble()]];
  try {
    if (v['type'] == 'Polygon') return [[for (final r in v['coordinates'] as List) ring(r)]];
    if (v['type'] == 'MultiPolygon') return [for (final p in v['coordinates'] as List) [for (final r in p as List) ring(r)]];
  } catch (_) {
    return null;
  }
  return null;
}

bool _inRing(List<double> pt, List<List<double>> ring) {
  var c = false;
  for (var i = 0, j = ring.length - 1; i < ring.length; j = i++) {
    final a = ring[i], b = ring[j];
    if (((a[1] > pt[1]) != (b[1] > pt[1])) && (pt[0] < ((b[0] - a[0]) * (pt[1] - a[1])) / (b[1] - a[1]) + a[0])) c = !c;
  }
  return c;
}

bool devInGeo(List<double> pt, List<List<List<List<double>>>> g) =>
    g.any((p) => p.isNotEmpty && _inRing(pt, p[0]) && !p.skip(1).any((h) => _inRing(pt, h)));

int devOutCount(List<List<double>> pts, List<List<List<List<double>>>>? g) => g == null ? 0 : pts.where((p) => !devInGeo(p, g)).length;

/* ---------------- data kebun (loadLpMeta / loadLtMeta / loadVtMeta web) ---------------- */

class LtSpec {
  const LtSpec(this.id, this.type, this.label);
  final String id, type, label;
  Map<String, dynamic> toJson() => {'id': id, 't': type, 'l': label};
  static LtSpec fromJson(Map j) => LtSpec(_s(j['id']), _s(j['t']), _s(j['l']));
}

/// Baris tanda terima bibit kebun. sisa = diterima - retur - sudah tercatat di VT resmi.
class VtLine {
  const VtLine({required this.id, required this.code, required this.label, required this.qty, this.ret = 0, this.used = 0,
      this.date = '', this.unit = 'BIBIT'});
  final String id, code, label, date, unit;
  final num qty, ret, used;
  num get sisa => _r3(qty - ret - used);
  Map<String, dynamic> toJson() => {'id': id, 'code': code, 'label': label, 'qty': qty, 'ret': ret, 'used': used, 'date': date, 'unit': unit};
  static VtLine fromJson(Map j) => VtLine(id: _s(j['id']), code: _s(j['code']), label: _s(j['label']), qty: _num(j['qty']) ?? 0,
      ret: _num(j['ret']) ?? 0, used: _num(j['used']) ?? 0, date: _s(j['date']), unit: _s(j['unit']).isEmpty ? 'BIBIT' : _s(j['unit']));
}

/// Satu catatan lubang tanam yang sudah tersimpan di kebun (untuk history + koreksi).
class LtHist {
  const LtHist({this.id = '', this.code = '', this.date = '', this.n, this.size, this.dist, this.reason = '',
      this.notes = '', this.pts = const [], this.status = 'SAVED', this.voidReason = '', this.createdAt = ''});
  final String id, code, date, reason, notes, status, voidReason, createdAt;
  final int? n;
  final String? size, dist;
  /// Titik [lng, lat] seperti tersimpan di `lt_points` (GeoJSON MultiPoint).
  final List<List<double>> pts;
  bool get alive => status != 'VOIDED';
  Map<String, dynamic> toJson() => {'id': id, 'code': code, 'date': date, 'n': n, 'size': size, 'dist': dist,
    'reason': reason, 'notes': notes, 'pts': pts, 'status': status, 'voidReason': voidReason, 'createdAt': createdAt};
  /// Dari baris `lubang_tanam_actual` apa adanya (nama field server).
  factory LtHist.fromRow(Map r) => LtHist(
        id: _s(r['id']), code: _s(r['lt_code']), date: _day(r['tanggal_lt_actual']),
        n: _num(r['jumlah_lt_aktual'])?.toInt(), size: r['ltSizeSpecId'] as String?, dist: r['ltDistanceSpecId'] as String?,
        reason: _s(r['change_reason']), notes: _s(r['catatan_lt']), pts: _ptsOf(r['lt_points']),
        status: _s(r['status']).isEmpty ? 'SAVED' : _s(r['status']), voidReason: _s(r['void_reason']),
        createdAt: _s(r['createdAt']),
      );
  static LtHist fromJson(Map j) => LtHist(id: _s(j['id']), code: _s(j['code']), date: _s(j['date']), n: _num(j['n'])?.toInt(),
      size: j['size'] as String?, dist: j['dist'] as String?, reason: _s(j['reason']), notes: _s(j['notes']),
      pts: [for (final p in (j['pts'] as List? ?? const [])) if (p is List && p.length >= 2 && p[0] is num && p[1] is num)
        [(p[0] as num).toDouble(), (p[1] as num).toDouble()]],
      status: _s(j['status']).isEmpty ? 'SAVED' : _s(j['status']), voidReason: _s(j['voidReason']), createdAt: _s(j['createdAt']));
}

class DevMeta {
  const DevMeta({this.lpN = 0, this.lpStart = '', this.lpLastPct, this.lpLastDate = '', this.specs = const [], this.geo,
      this.need = false, this.ltLastN, this.ltLastDate = '', this.lines = const [], this.ltHist = const []});
  final int lpN;
  final String lpStart, lpLastDate, ltLastDate;
  final int? lpLastPct, ltLastN;
  final List<LtSpec> specs;
  /// Polygon kebun (Polygon/MultiPolygon GeoJSON mentah) atau null.
  final Map<String, dynamic>? geo;
  /// Kebun sudah punya plan / tanda terima distribusi -> alasan LT wajib.
  final bool need;
  final List<VtLine> lines;
  /// Riwayat catatan lubang tanam, terbaru dulu. Dipakai untuk koreksi (opsi A):
  /// catatan lama tidak diubah, nilai terakhir dipakai sebagai titik awal isian baru.
  final List<LtHist> ltHist;
  List<VtLine> get open => [for (final l in lines) if (l.sisa > 0) l];
  List<List<List<List<double>>>>? get rings => parseDevGeo(geo);
  Map<String, VtLine> get lineBy => {for (final l in lines) l.id: l};
  /// Catatan LT terbaru yang masih berlaku (status SAVED, belum VOIDED).
  LtHist? get ltLast => firstAlive(ltHist);
  /// Jumlah LT berjalan: diturunkan dari riwayat (bukan field terpisah) supaya tidak bisa
  /// tidak sinkron dengan daftar yang ditampilkan.
  int? get ltLastNNow => ltLast?.n ?? ltLastN;

  /// Cari catatan pertama yang masih berlaku. Catatan VOIDED tidak dipakai sebagai acuan.
  static LtHist? firstAlive(List<LtHist> h) {
    for (final x in h) {
      if (x.alive) return x;
    }
    return null;
  }

  Map<String, dynamic> toJson() => {'lpN': lpN, 'lpStart': lpStart, 'lpLastPct': lpLastPct, 'lpLastDate': lpLastDate,
    'specs': [for (final s in specs) s.toJson()], 'geo': geo, 'need': need, 'ltLastN': ltLastN, 'ltLastDate': ltLastDate,
    'lines': [for (final l in lines) l.toJson()], 'ltHist': [for (final h in ltHist) h.toJson()]};
  static DevMeta? fromJson(Object? j) => j is Map
      ? DevMeta(lpN: (_num(j['lpN']) ?? 0).toInt(), lpStart: _s(j['lpStart']), lpLastPct: _num(j['lpLastPct'])?.toInt(),
          lpLastDate: _s(j['lpLastDate']), specs: [for (final s in (j['specs'] as List? ?? const [])) if (s is Map) LtSpec.fromJson(s)],
          geo: j['geo'] is Map ? (j['geo'] as Map).cast<String, dynamic>() : null, need: j['need'] == true,
          ltLastN: _num(j['ltLastN'])?.toInt(), ltLastDate: _s(j['ltLastDate']),
          lines: [for (final l in (j['lines'] as List? ?? const [])) if (l is Map) VtLine.fromJson(l)],
          ltHist: [for (final h in (j['ltHist'] as List? ?? const [])) if (h is Map) LtHist.fromJson(h)])
      : null;

  /// lpSumText web.
  String lpSummary(String today) {
    if (lpN == 0) return 'Belum ada catatan persiapan lahan. Catatan pertama menjadi tanggal mulai.';
    final d = DateTime.parse(today).difference(DateTime.parse(lpStart)).inDays + 1;
    final pct = lpLastPct;
    return 'Progres terakhir ${pct == null ? '—' : '$pct%'} (${devFmtDate(lpLastDate)}) · mulai ${devFmtDate(lpStart)}'
        '${(pct ?? 0) >= 100 ? '' : ' · hari ke-$d dari target ~$lpTargetDays hari${d > lpTargetDays ? ' (lewat target)' : ''}'}';
  }
}

int _byNewest(Map a, Map b) => _s(b['createdAt']).compareTo(_s(a['createdAt']));

/// Unduh data pendukung LP/LT/VT satu kebun (dipanggil saat kunjungan dibuka online; disimpan di HP untuk isi offline).
Future<DevMeta> fetchDevMeta(NocoApi api, String kebunId) async {
  final kf = {'kebunId': {r'$eq': kebunId}};
  final lps = await api.listAll('land_preparation_record', filter: {...kf, 'is_voided': {r'$ne': true}},
      fields: ['id', 'activity_date', 'progress_pct', 'createdAt'], maxRows: 2000);
  lps.sort((a, b) => _s(a['activity_date']).compareTo(_s(b['activity_date'])) != 0
      ? _s(a['activity_date']).compareTo(_s(b['activity_date'])) : _s(a['createdAt']).compareTo(_s(b['createdAt'])));
  final specs = await api.listAll('master_lt_spec', filter: {'is_active': {r'$eq': true}},
      fields: ['id', 'spec_type', 'spec_label', 'sort_order'], maxRows: 200);
  specs.sort((a, b) => ((_num(a['sort_order']) ?? 0)).compareTo(_num(b['sort_order']) ?? 0));
  final poly = await api.listAll('kebun_polygon', filter: {...kf, 'is_current': {r'$eq': true}}, fields: ['id', 'geometry_geojson'], maxRows: 1);
  final (_, nPlan) = await api.list('distribution_plan_line', filter: kf, fields: ['id'], pageSize: 1);
  final rcs = await api.listAll('delivery_receipt', filter: {...kf, 'receipt_status': {r'$in': ['SAVED', 'CORRECTED']}},
      fields: ['id', 'receipt_code', 'delivery_date_actual'], maxRows: 500);
  final lts = await api.listAll('lubang_tanam_actual', filter: kf,
      fields: ['id', 'lt_code', 'jumlah_lt_aktual', 'tanggal_lt_actual', 'status', 'void_reason', 'change_reason',
        'catatan_lt', 'lt_points', 'ltSizeSpecId', 'ltDistanceSpecId', 'createdAt'], maxRows: 500)
    ..sort(_byNewest);
  var lines = <VtLine>[];
  if (rcs.isNotEmpty) {
    final rcBy = {for (final r in rcs) _s(r['id']): r};
    final ls = [
      for (final l in await api.listAll('delivery_receipt_line', filter: {'receiptId': {r'$in': rcBy.keys.toList()}, 'unit_code_snapshot': {r'$eq': 'BIBIT'}},
          fields: ['id', 'receiptId', 'actual_item_code_snapshot', 'actual_item_label_snapshot', 'actual_qty', 'unit_code_snapshot'], maxRows: 2000))
        if (_s(l['unit_code_snapshot']).toUpperCase() == 'BIBIT') l
    ];
    final ids = [for (final l in ls) _s(l['id'])];
    final ret = <String, num>{}, used = <String, num>{};
    if (ids.isNotEmpty) {
      for (final r in await api.listAll('distribution_return', filter: {'receiptLineId': {r'$in': ids}}, fields: ['receiptLineId', 'return_qty'], maxRows: 5000)) {
        ret[_s(r['receiptLineId'])] = (ret[_s(r['receiptLineId'])] ?? 0) + (_num(r['return_qty']) ?? 0);
      }
      final vts = await api.listAll('verifikasi_tertanam', filter: {...kf, 'status': {r'$eq': 'SAVED'}}, fields: ['id'], maxRows: 2000);
      if (vts.isNotEmpty) {
        for (final x in await api.listAll('verifikasi_tertanam_receipt_link',
            filter: {'receiptLineId': {r'$in': ids}, 'verifikasiId': {r'$in': [for (final v in vts) _s(v['id'])]}},
            fields: ['receiptLineId', 'qty_hidup', 'qty_mati', 'qty_tidak_ditanam'], maxRows: 5000)) {
          used[_s(x['receiptLineId'])] = (used[_s(x['receiptLineId'])] ?? 0) + (_num(x['qty_hidup']) ?? 0) + (_num(x['qty_mati']) ?? 0) +
              (_num(x['qty_tidak_ditanam']) ?? 0);
        }
      }
    }
    lines = [
      for (final l in ls)
        VtLine(id: _s(l['id']), code: _s(rcBy[_s(l['receiptId'])]?['receipt_code']).isEmpty ? '—' : _s(rcBy[_s(l['receiptId'])]?['receipt_code']),
            date: _day(rcBy[_s(l['receiptId'])]?['delivery_date_actual']), qty: _num(l['actual_qty']) ?? 0,
            ret: _r3(ret[_s(l['id'])] ?? 0), used: _r3(used[_s(l['id'])] ?? 0),
            label: [l['actual_item_label_snapshot'], l['actual_item_code_snapshot']].map(_s).firstWhere((x) => x.isNotEmpty, orElse: () => '—')),
    ]..sort((a, b) => b.date != a.date ? b.date.compareTo(a.date) : a.label.compareTo(b.label));
  }
  var g = poly.isEmpty ? null : poly.first['geometry_geojson'];
  if (g is String) {
    try {
      g = jsonDecode(g);
    } on FormatException {
      g = null;
    }
  }
  // Riwayat LT: catatan terbaru dulu. Hanya yang SAVED dipakai sebagai acuan nilai berjalan;
  // yang VOIDED tetap ditampilkan sebagai jejak, tapi tidak dipakai prefill.
  final ltHist = <LtHist>[for (final r in lts) LtHist.fromRow(r)];
  final alive = ltHist.where((h) => h.alive).toList();
  return DevMeta(
    lpN: lps.length, lpStart: lps.isEmpty ? '' : _day(lps.first['activity_date']),
    lpLastPct: lps.isEmpty ? null : _num(lps.last['progress_pct'])?.toInt(), lpLastDate: lps.isEmpty ? '' : _day(lps.last['activity_date']),
    specs: [for (final s in specs) LtSpec(_s(s['id']), _s(s['spec_type']), _s(s['spec_label']))],
    geo: g is Map ? g.cast<String, dynamic>() : null, need: nPlan + rcs.length > 0,
    ltLastN: alive.isEmpty ? null : alive.first.n, ltLastDate: alive.isEmpty ? '' : alive.first.date,
    lines: lines, ltHist: ltHist,
  );
}

/// `lt_points` bisa Map GeoJSON MultiPoint {coordinates:[[lng,lat],...]} atau string JSON.
List<List<double>> _ptsOf(Object? v) {
  var x = v;
  if (x is String) {
    try {
      x = jsonDecode(x);
    } on FormatException {
      return const [];
    }
  }
  if (x is! Map) return const [];
  final c = x['coordinates'];
  if (c is! List) return const [];
  return [
    for (final p in c)
      if (p is List && p.length >= 2 && p[0] is num && p[1] is num) [(p[0] as num).toDouble(), (p[1] as num).toDouble()],
  ];
}

/* ---------------- isian ---------------- */

List<EvidenceFile> _files(Object? v) => [for (final f in (v as List? ?? const [])) ?EvidenceFile.fromJson(f)];
List<Object> _ids(List<EvidenceFile> fs, Map<String, Map<String, dynamic>> up) =>
    // Evidence bundel di-upload saat "Ajukan bundle" (butuh jaringan), jadi saat modul diserap ke
    // bundel file-nya BELUM punya id server. Dulu `up[f.id]!` melempar Null check di sini, sehingga
    // menyimpan modul yang ada fotonya gagal tanpa penjelasan. Yang belum ter-upload dilewati saja.
    [for (final f in fs) if (up[f.id] != null) up[f.id]!['id'] as Object];

class LpDraft {
  LpDraft({this.date = '', this.pct, this.notes = '', this.evNote = '', List<EvidenceFile>? files}) : files = files ?? [];
  String date, notes, evNote;
  int? pct;
  List<EvidenceFile> files;
  Map<String, dynamic> toJson() => {'date': date, 'pct': pct, 'notes': notes, 'evNote': evNote, 'files': [for (final f in files) f.toJson()]};
  static LpDraft fromJson(Object? j) => j is Map
      ? LpDraft(date: _s(j['date']), pct: _num(j['pct'])?.toInt(), notes: _s(j['notes']), evNote: _s(j['evNote']), files: _files(j['files']))
      : LpDraft();
  Map<String, dynamic> payload(Map<String, Map<String, dynamic>> up) => {
    'date': date, 'pct': pct, 'notes': notes.trim(), if (files.isNotEmpty && evNote.trim().isNotEmpty) 'ev_note': evNote.trim(),
    'lampiran': _ids(files, up)};
}

class LtDraft {
  LtDraft({this.date = '', this.n, this.size, this.dist, this.reason = '', this.notes = '', this.evNote = '', List<EvidenceFile>? files,
      List<List<double>>? pts})
      : files = files ?? [], pts = pts ?? [];
  String date, reason, notes, evNote;
  int? n;
  String? size, dist;
  List<EvidenceFile> files;
  /// Titik lubang tanam [lng, lat] (opsional).
  List<List<double>> pts;
  Map<String, dynamic> toJson() => {'date': date, 'n': n, 'size': size, 'dist': dist, 'reason': reason, 'notes': notes, 'evNote': evNote,
    'files': [for (final f in files) f.toJson()], 'pts': pts};
  static LtDraft fromJson(Object? j) => j is Map
      ? LtDraft(date: _s(j['date']), n: _num(j['n'])?.toInt(), size: j['size'] as String?, dist: j['dist'] as String?, reason: _s(j['reason']),
          notes: _s(j['notes']), evNote: _s(j['evNote']), files: _files(j['files']),
          pts: [for (final p in (j['pts'] as List? ?? const [])) if (p is List && p.length >= 2 && p[0] is num && p[1] is num) [(p[0] as num).toDouble(), (p[1] as num).toDouble()]])
      : LtDraft();
  Map<String, dynamic> payload(Map<String, Map<String, dynamic>> up) => {
    'date': date, 'n': n, if (size != null) 'size_id': size, if (dist != null) 'dist_id': dist,
    if (reason.trim().isNotEmpty) 'reason': reason.trim(), if (notes.trim().isNotEmpty) 'notes': notes.trim(),
    if (files.isNotEmpty && evNote.trim().isNotEmpty) 'ev_note': evNote.trim(), 'points': pts, 'lampiran': _ids(files, up)};
}

class VtQ {
  VtQ({this.on = true, this.h, this.m, this.t, this.why, this.note = ''});
  bool on;
  int? h, m, t;
  String? why;
  String note;
  int get sum => (h ?? 0) + (m ?? 0) + (t ?? 0);
  Map<String, dynamic> toJson() => {'on': on, 'h': h, 'm': m, 't': t, 'why': why, 'note': note};
  static VtQ fromJson(Map j) => VtQ(on: j['on'] != false, h: _num(j['h'])?.toInt(), m: _num(j['m'])?.toInt(), t: _num(j['t'])?.toInt(),
      why: j['why'] as String?, note: _s(j['note']));
}

class VtDraft {
  VtDraft({this.date = '', this.cond = 'OK', this.notes = '', this.signer = '', List<EvidenceFile>? files, this.sig,
      Map<String, VtQ>? q, this.init = false})
      : files = files ?? [], q = q ?? {};
  String date, cond, notes, signer;
  List<EvidenceFile> files;
  /// PNG tanda tangan (disimpan di folder draft, diunggah ke verifikasi_signature_files saat kirim).
  EvidenceFile? sig;
  /// id baris tanda terima -> isian.
  Map<String, VtQ> q;
  bool init;
  Map<String, dynamic> toJson() => {'date': date, 'cond': cond, 'notes': notes, 'signer': signer, 'files': [for (final f in files) f.toJson()],
    'sig': sig?.toJson(), 'q': {for (final e in q.entries) e.key: e.value.toJson()}, 'init': init};
  static VtDraft fromJson(Object? j) => j is Map
      ? VtDraft(date: _s(j['date']), cond: _s(j['cond']).isEmpty ? 'OK' : _s(j['cond']), notes: _s(j['notes']), signer: _s(j['signer']),
          files: _files(j['files']), sig: EvidenceFile.fromJson(j['sig']), init: j['init'] == true,
          q: {for (final e in ((j['q'] as Map?) ?? const {}).entries) if (e.value is Map) '${e.key}': VtQ.fromJson(e.value as Map)})
      : VtDraft();
  /// Baris dipilih yang masih terbuka di data kebun (vtPicked web).
  List<(VtLine, VtQ)> picked(DevMeta m) => [for (final l in m.open) if (q[l.id]?.on == true) (l, q[l.id]!)];
  Map<String, dynamic> payload(Map<String, Map<String, dynamic>> up) => {
    'date': date, 'cond': cond, if (notes.trim().isNotEmpty) 'notes': notes.trim(), if (signer.trim().isNotEmpty) 'signer': signer.trim(),
    'signature': sig == null ? null : up[sig!.id]?['id'], 'lampiran': _ids(files, up),
    'lines': [
      for (final e in q.entries)
        if (e.value.on)
          {'line_id': e.key, 'h': e.value.h ?? 0, 'm': e.value.m ?? 0, 't': e.value.t ?? 0,
            if ((e.value.t ?? 0) > 0) 'why': e.value.why, if ((e.value.t ?? 0) > 0 && e.value.note.trim().isNotEmpty) 'note': e.value.note.trim()},
    ]};
}

/* ---------------- validasi (web) ---------------- */

String _dateErr(String v, String what, String today) {
  if (v.isEmpty) return '$what wajib diisi';
  if (!_dayRe.hasMatch(v) || DateTime.tryParse(v) == null || DateTime.parse(v).toIso8601String().substring(0, 10) != v) return '$what tidak valid';
  if (v.compareTo(today) > 0) return '$what tidak boleh setelah hari ini';
  return '';
}

/// lpValidate web. Kunci: lp, lp_date, lp_pct, lp_notes, lp_files.
Map<String, String> lpValidate(LpDraft u, String today) {
  final e = <String, String>{};
  final de = _dateErr(u.date, 'Tanggal kegiatan', today);
  if (de.isNotEmpty) e['lp_date'] = de;
  if (u.pct == null || u.pct! < 0 || u.pct! > 100) e['lp_pct'] = 'Perkiraan progres wajib diisi (0–100%)';
  if (u.notes.trim().isEmpty) e['lp_notes'] = 'Kegiatan yang dikerjakan wajib diisi';
  if (u.files.length > devEvMax) e['lp_files'] = 'Maksimal $devEvMax file';
  if (e.isNotEmpty) e['lp'] = 'Lengkapi isian persiapan lahan yang ditandai.';
  return e;
}

/// ltValidate web. [m] = data kebun (null = belum terunduh). Kunci: lt, lt_meta, lt_date, lt_n, lt_reason, lt_pts, lt_files.
Map<String, String> ltValidate(LtDraft u, DevMeta? m, String today) {
  final e = <String, String>{};
  if (m == null) e['lt_meta'] = 'Data lubang tanam kebun ini belum terunduh. Buka kunjungan ini saat ada sinyal.';
  final de = _dateErr(u.date, 'Tanggal lubang tanam', today);
  if (de.isNotEmpty) e['lt_date'] = de;
  if (u.n == null || u.n! < 1) e['lt_n'] = 'Jumlah lubang tanam wajib bilangan bulat lebih dari 0';
  if (m != null && m.need && u.reason.trim().isEmpty) e['lt_reason'] = 'Kebun ini sudah punya plan/tanda terima distribusi. Alasan pencatatan wajib diisi';
  final out = devOutCount(u.pts, m?.rings);
  if (u.pts.length > ltMaxPts) {
    e['lt_pts'] = 'Titik terlalu banyak (maks $ltMaxPts)';
  } else if (out > 0) {
    e['lt_pts'] = '$out titik di luar polygon kebun (merah). Hapus atau tandai ulang.';
  }
  if (u.files.length > devEvMax) e['lt_files'] = 'Maksimal $devEvMax file';
  if (e.isNotEmpty) e['lt'] = 'Lengkapi isian lubang tanam yang ditandai.';
  return e;
}

/// vtValidate web. Kunci: vt, vt_meta, vt_date, vt_files, vt_sig, vt_links, `vt_q{lineId}`.
Map<String, String> vtValidate(VtDraft u, DevMeta? m, String today) {
  final e = <String, String>{};
  if (m == null) e['vt_meta'] = 'Data tanda terima bibit kebun ini belum terunduh. Buka kunjungan ini saat ada sinyal.';
  final de = _dateErr(u.date, 'Tanggal verifikasi', today);
  if (de.isNotEmpty) e['vt_date'] = de;
  if (u.files.isEmpty) {
    e['vt_files'] = 'Evidence tanam wajib minimal 1';
  } else if (u.files.length > devEvMax) {
    e['vt_files'] = 'Maksimal $devEvMax file';
  }
  if (u.sig == null) e['vt_sig'] = 'Tanda tangan wajib diisi';
  if (m != null) {
    if (m.open.isEmpty) e['vt_links'] = 'Semua bibit yang diterima kebun ini sudah tercatat. Tidak ada yang perlu diverifikasi.';
    final rows = u.picked(m);
    if (m.open.isNotEmpty && rows.isEmpty) e['vt_links'] = 'Pilih minimal 1 penerimaan bibit';
    for (final (l, x) in rows) {
      final k = 'vt_q${l.id}';
      if ([x.h, x.m, x.t].any((v) => v != null && v < 0)) {
        e[k] = 'Jumlah wajib bilangan bulat 0 atau lebih';
      } else if (x.sum <= 0) {
        e[k] = 'Isi minimal 1 jumlah (hidup, mati, atau tidak ditanam)';
      } else if (x.sum > l.sisa + 1e-9) {
        e[k] = 'Total ${devFmtNum(x.sum)} melebihi sisa ${devFmtNum(l.sisa)}';
      } else if ((x.t ?? 0) > 0 && (x.why ?? '').isEmpty) {
        e[k] = 'Alasan tidak ditanam wajib dipilih';
      } else if ((x.t ?? 0) > 0 && x.why == 'OTHER' && x.note.trim().isEmpty) {
        e[k] = 'Alasan "Lainnya" wajib disertai keterangan';
      }
    }
  }
  if (e.isNotEmpty) e['vt'] = 'Lengkapi isian verifikasi tertanam yang ditandai.';
  return e;
}
