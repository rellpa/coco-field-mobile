import 'dart:convert';

import 'evidence.dart';
import 'server.dart';

/// Kunjungan kebun P1c-2 (doc 111): Aktivitas Dampingan + Pemanfaatan bantuan.
/// Port aturan web `kebun_dampingan_host_v6.js` (periodKey, stateOf, validate, stagePick)
/// dan `dist_d7_riwayat_v11.js` (utRows, utValidate) — **pratinjau**; server
/// (`seed/p1c_monev.js` dmpEval/utilEval) memvalidasi ulang dengan riwayat terkini.
/// Paritas: test/monev2_vectors.json (dibuat oleh seed/p1c2_parity.test.js).

String _s(Object? v) => v == null ? '' : '$v';
bool _has(Object? v) => v != null && v != '';
int _ord(Map a, Map b) => ((a['sort_order'] as num?) ?? 0).compareTo((b['sort_order'] as num?) ?? 0);
bool _on(Map x) => x['is_active'] != false;
num? _num(Object? v) => v is num ? v : null;

const dmpStatus = [('DONE', 'Sudah dilakukan'), ('NOT_DONE', 'Belum dilakukan'), ('NOT_CHECKED', 'Belum diperiksa')];
const dmpSeverity = [('LOW', 'Ringan'), ('MEDIUM', 'Sedang'), ('HIGH', 'Berat')];
const _bulan = ['Jan', 'Feb', 'Mar', 'Apr', 'Mei', 'Jun', 'Jul', 'Agu', 'Sep', 'Okt', 'Nov', 'Des'];
final _isoRe = RegExp(r'^\d{4}-\d{2}-\d{2}$');
/// maxLength web (host dmp v6 / D7).
const dmpLen = (act: 300, note: 1000);
const utilLen = 1000;
const utilEvMax = 5;

String dmpFmtDate(String? v) {
  final s = _s(v).length >= 10 ? _s(v).substring(0, 10).split('-') : const <String>[];
  return s.length == 3 ? '${s[2]}/${s[1]}/${s[0]}' : '—';
}

String _fmtNum(num n) {
  final s = n == n.roundToDouble() ? n.toInt().toString() : n.toString().replaceAll('.', ',');
  return s.replaceAllMapped(RegExp(r'^(\d+)(\d{3})'), (m) => '${m[1]}.${m[2]}');
}

class DmpAct {
  const DmpAct({required this.id, required this.code, required this.label, required this.stream, required this.type,
      this.reset = 'NONE', this.periodMonths, this.percentStep, this.qtyLabel, this.noteLabel, this.qtyUnitId});
  final String id, code, label, stream, type, reset;
  final num? periodMonths, percentStep;
  final String? qtyLabel, noteLabel, qtyUnitId;
  int get months => ((periodMonths ?? 12).toInt()).clamp(1, 12);
  int get step { final n = (percentStep ?? 25).toInt(); return n > 0 && n <= 100 ? n : 25; }
  bool get lock100 => reset == 'LOCK_AT_100';
  bool get period => reset == 'PERIOD';
}

class DmpPar {
  const DmpPar({required this.id, required this.actId, required this.code, required this.label, this.detail, this.unitId});
  final String id, actId, code, label;
  final String? detail, unitId;
  String get name => detail == null || detail!.isEmpty ? label : '$label · $detail';
}

class DmpPest {
  const DmpPest({required this.id, required this.code, required this.label, required this.cat});
  final String id, code, label, cat;
}

/// Master dampingan + pemanfaatan (aktif, urut sort_order) — dari loadMaster/utMaster web.
class ExtMaster {
  const ExtMaster({required this.acts, required this.parOf, required this.pests, required this.units,
      required this.sts, required this.rsn});
  final List<DmpAct> acts;
  final Map<String, List<DmpPar>> parOf;
  final List<DmpPest> pests;
  /// unit id -> label.
  final Map<String, String> units;
  /// status pemanfaatan (id, code, label), alasan (code, label).
  final List<(String, String, String)> sts;
  final List<(String, String)> rsn;

  List<DmpAct> actsOf(String stream) => [for (final a in acts) if (a.stream == stream) a];
  DmpPest? pest(String id) => pests.where((p) => p.id == id).firstOrNull;
  (String, String, String)? status(String? id) => sts.where((s) => s.$1 == id).firstOrNull;

  static ExtMaster fromRows({required List<Map<String, dynamic>> acts, required List<Map<String, dynamic>> pars,
      required List<Map<String, dynamic>> pests, required List<Map<String, dynamic>> units,
      required List<Map<String, dynamic>> sts, required List<Map<String, dynamic>> rsn}) {
    final pOf = <String, List<DmpPar>>{};
    for (final p in [for (final x in pars) if (_on(x)) x]..sort(_ord)) {
      (pOf[_s(p['activityId'])] ??= []).add(DmpPar(id: _s(p['id']), actId: _s(p['activityId']), code: _s(p['parameter_code']),
          label: _s(p['parameter_label']), detail: p['detail_label'] as String?, unitId: p['unitId'] as String?));
    }
    return ExtMaster(
      acts: [for (final a in [for (final x in acts) if (_on(x)) x]..sort(_ord))
        DmpAct(id: _s(a['id']), code: _s(a['activity_code']), label: _s(a['activity_label']), stream: _s(a['stream_code']),
            type: _s(a['input_type']), reset: _s(a['reset_rule']).isEmpty ? 'NONE' : _s(a['reset_rule']),
            periodMonths: _num(a['period_months']), percentStep: _num(a['percent_step']), qtyLabel: a['qty_label'] as String?,
            noteLabel: a['note_label'] as String?, qtyUnitId: a['qtyUnitId'] as String?)],
      parOf: pOf,
      pests: [for (final p in [for (final x in pests) if (_on(x)) x]..sort(_ord))
        DmpPest(id: _s(p['id']), code: _s(p['pest_disease_code']), label: _s(p['pest_disease_label']), cat: _s(p['category']))],
      units: {for (final u in units) _s(u['id']): _s(u['unit_label'])},
      sts: [for (final s in [for (final x in sts) if (_on(x)) x]..sort(_ord)) (_s(s['id']), _s(s['status_code']), _s(s['status_label']))],
      rsn: [for (final r in [for (final x in rsn) if (_on(x)) x]..sort(_ord)) (_s(r['reason_code']), _s(r['reason_label']))],
    );
  }

  static const _acts = ['id', 'activity_code', 'activity_label', 'stream_code', 'input_type', 'reset_rule', 'period_months',
    'percent_step', 'note_label', 'qty_label', 'qtyUnitId', 'is_active', 'sort_order'];

  Map<String, dynamic> toJson() => {
    'version': 1,
    'acts': [for (final a in acts) {'id': a.id, 'activity_code': a.code, 'activity_label': a.label, 'stream_code': a.stream,
      'input_type': a.type, 'reset_rule': a.reset, 'period_months': a.periodMonths, 'percent_step': a.percentStep,
      'qty_label': a.qtyLabel, 'note_label': a.noteLabel, 'qtyUnitId': a.qtyUnitId}],
    'pars': [for (final l in parOf.values) for (final p in l) {'id': p.id, 'activityId': p.actId, 'parameter_code': p.code,
      'parameter_label': p.label, 'detail_label': p.detail, 'unitId': p.unitId}],
    'pests': [for (final p in pests) {'id': p.id, 'pest_disease_code': p.code, 'pest_disease_label': p.label, 'category': p.cat}],
    'units': [for (final e in units.entries) {'id': e.key, 'unit_label': e.value}],
    'sts': [for (final s in sts) {'id': s.$1, 'status_code': s.$2, 'status_label': s.$3}],
    'rsn': [for (final r in rsn) {'reason_code': r.$1, 'reason_label': r.$2}],
  };

  static ExtMaster? fromJson(Object? j) {
    if (j is! Map || j['version'] != 1) return null;
    List<Map<String, dynamic>> rows(String k) => [for (final x in (j[k] as List? ?? const [])) if (x is Map) x.cast<String, dynamic>()];
    return fromRows(acts: rows('acts'), pars: rows('pars'), pests: rows('pests'), units: rows('units'), sts: rows('sts'), rsn: rows('rsn'));
  }
}

Future<ExtMaster> fetchExtMaster(NocoApi api) async {
  final r = await Future.wait([
    api.listAll('master_dampingan_activity', fields: ExtMaster._acts, maxRows: 500),
    api.listAll('master_dampingan_parameter', fields: ['id', 'activityId', 'parameter_code', 'parameter_label', 'detail_label',
      'unitId', 'is_active', 'sort_order'], maxRows: 1000),
    api.listAll('master_pest_disease', fields: ['id', 'pest_disease_code', 'pest_disease_label', 'category', 'is_active', 'sort_order'], maxRows: 500),
    api.listAll('master_unit', fields: ['id', 'unit_label'], maxRows: 500),
    api.listAll('master_pemanfaatan_status', fields: ['id', 'status_code', 'status_label', 'is_active', 'sort_order'], maxRows: 100),
    api.listAll('master_pemanfaatan_reason', fields: ['id', 'reason_code', 'reason_label', 'is_active', 'sort_order'], maxRows: 100),
  ]);
  return ExtMaster.fromRows(acts: r[0], pars: r[1], pests: r[2], units: r[3], sts: r[4], rsn: r[5]);
}

/* ---------------- riwayat dampingan (loadHist web) ---------------- */

class DmpObs {
  const DmpObs({required this.id, required this.actId, required this.date, this.status, this.pct, this.pk, this.stageId, this.noteValue});
  final String id, actId, date;
  final String? status, pk, stageId, noteValue;
  final num? pct;
  Map<String, dynamic> toJson() => {'id': id, 'activityId': actId, 'date': date, 'activity_status': status, 'percent_value': pct,
    'period_key': pk, 'stageParameterId': stageId, 'note_value': noteValue};
  static DmpObs fromJson(Map j) => DmpObs(id: _s(j['id']), actId: _s(j['activityId']), date: _s(j['date']),
      status: j['activity_status'] as String?, pct: _num(j['percent_value']), pk: j['period_key'] as String?,
      stageId: j['stageParameterId'] as String?, noteValue: j['note_value'] as String?);
}

class DmpParObs {
  const DmpParObs({required this.obsId, required this.parId, required this.actId, required this.date, this.pk});
  final String obsId, parId, actId, date;
  final String? pk;
  Map<String, dynamic> toJson() => {'activityObservationId': obsId, 'parameterId': parId, 'activityId': actId, 'date': date, 'period_key': pk};
  static DmpParObs fromJson(Map j) => DmpParObs(obsId: _s(j['activityObservationId']), parId: _s(j['parameterId']),
      actId: _s(j['activityId']), date: _s(j['date']), pk: j['period_key'] as String?);
}

class DmpHist {
  const DmpHist({this.obs = const [], this.par = const []});
  final List<DmpObs> obs;
  final List<DmpParObs> par;
  Map<String, dynamic> toJson() => {'obs': [for (final o in obs) o.toJson()], 'par': [for (final p in par) p.toJson()]};
  static DmpHist fromJson(Object? j) => j is Map
      ? DmpHist(obs: [for (final o in (j['obs'] as List? ?? const [])) if (o is Map) DmpObs.fromJson(o)],
          par: [for (final p in (j['par'] as List? ?? const [])) if (p is Map) DmpParObs.fromJson(p)])
      : const DmpHist();
}

String _day(Object? v) => _s(v).length >= 10 ? _s(v).substring(0, 10) : '';

/// Riwayat SAVED kebun (observasi dari header/Monev batal diabaikan) + baseline import PRES (impPres).
Future<DmpHist> fetchDmpHist(NocoApi api, String kebunId, ExtMaster m) async {
  final f = {'kebunId': {r'$eq': kebunId}, 'status': {r'$eq': 'SAVED'}};
  final r = await Future.wait([
    api.listAll('dampingan_monitoring', filter: f, fields: ['id', 'monitoring_date', 'monevId'], maxRows: 2000),
    api.listAll('dampingan_activity_observation', filter: f, fields: ['id', 'dampinganMonitoringId', 'activityId', 'activity_status',
      'percent_value', 'period_key', 'stageParameterId', 'note_value'], maxRows: 5000),
    api.listAll('dampingan_parameter_observation', filter: {...f, 'is_checked': {r'$eq': true}},
        fields: ['id', 'activityObservationId', 'parameterId'], maxRows: 5000),
  ]);
  final mIds = {for (final x in r[0]) if (_has(x['monevId'])) _s(x['monevId'])};
  final bad = <String>{};
  if (mIds.isNotEmpty) {
    for (final x in await api.listAll('monev', filter: {'id': {r'$in': mIds.toList()}}, fields: ['id', 'status'], maxRows: 2000)) {
      if (x['status'] == 'VOIDED') bad.add(_s(x['id']));
    }
  }
  final date = {for (final x in r[0]) if (!bad.contains(_s(x['monevId']))) _s(x['id']): _day(x['monitoring_date'])};
  final obs = [for (final o in r[1]) if (date.containsKey(_s(o['dampinganMonitoringId'])))
    DmpObs(id: _s(o['id']), actId: _s(o['activityId']), date: date[_s(o['dampinganMonitoringId'])]!, status: o['activity_status'] as String?,
        pct: _num(o['percent_value']), pk: o['period_key'] as String?, stageId: o['stageParameterId'] as String?, noteValue: o['note_value'] as String?)];
  final par = <DmpParObs>[];
  List<Map<String, dynamic>> imp = const [];
  try {
    imp = await api.listAll('kebun_data_awal', filter: {'kebunId': {r'$eq': kebunId}, 'jenis': {r'$eq': 'PRES'}, 'status': {r'$eq': 'SAVED'},
      'batch.status': {r'$eq': 'SAVED'}}, fields: ['id', 'record_key', 'createdAt', 'tanggal', 'dampingan_isian'], maxRows: 500);
  } on ApiException catch (e) {
    if (e is ApiOffline || e is ApiUnauthorized) rethrow; // web: impPres gagal -> tanpa baseline
  }
  final impH = dmpImpPres(imp, m);
  obs.addAll(impH.obs);
  obs.sort((a, b) => a.date.compareTo(b.date));
  final byId = {for (final o in obs) o.id: o};
  for (final p in r[2]) {
    final o = byId[_s(p['activityObservationId'])];
    if (o != null) par.add(DmpParObs(obsId: o.id, parId: _s(p['parameterId']), actId: o.actId, date: o.date, pk: o.pk));
  }
  return DmpHist(obs: obs, par: [...par, ...impH.par]);
}

/// impPres web: baris import DAMPINGAN PRES versi aktif per record_key -> observasi sintetis.
DmpHist dmpImpPres(List<Map<String, dynamic>> rows, ExtMaster m) {
  final last = <String, Map<String, dynamic>>{};
  for (final x in rows) {
    final c = last[_s(x['record_key'])];
    if (c == null || _s(x['createdAt']).compareTo(_s(c['createdAt'])) > 0) last[_s(x['record_key'])] = x;
  }
  final a = {for (final x in m.acts) x.code: x};
  final obs = <DmpObs>[], par = <DmpParObs>[];
  for (final x in last.values) {
    final raw = x['dampingan_isian'];
    final o = raw is Map ? raw : (raw is String ? (jsonDecode(raw) as Map? ?? const {}) : const {});
    final d = _day(x['tanggal']);
    if (d.isEmpty) continue;
    DmpObs? add(String c, {String? status, num? pct, String? stage}) {
      final act = a['PRES_$c'];
      if (act == null) return null;
      final r = DmpObs(id: 'imp${x['id']}$c${obs.length}', actId: act.id, date: d, status: status, pct: pct, pk: dmpPeriodKey(act, d), stageId: stage);
      obs.add(r);
      return r;
    }
    void chk(String c, Object? codes) {
      final act = a['PRES_$c'];
      if (act == null || codes is! List || codes.isEmpty) return;
      final r = add(c, status: 'DONE')!;
      for (final p in m.parOf[act.id] ?? const <DmpPar>[]) {
        if (codes.contains(p.code)) par.add(DmpParObs(obsId: r.id, parId: p.id, actId: act.id, date: d, pk: r.pk));
      }
    }
    if (_has(o['tunas'])) add('WATER_SHOOT_PRUNING', pct: _num(o['tunas']));
    if (_has(o['bentuk'])) add('SHAPE_PRUNING', pct: _num(o['bentuk']));
    if (o['buah'] is bool) add('FRUITING_STARTED', status: o['buah'] == true ? 'DONE' : 'NOT_DONE');
    final fe = a['PRES_FERTILIZATION'];
    final n = _num(o['pupuk']) ?? 0;
    if (fe != null && n > 0) {
      for (final p in (m.parOf[fe.id] ?? const <DmpPar>[]).take(n.toInt())) {
        add('FERTILIZATION', stage: p.id);
      }
    }
    chk('MAINTENANCE_PRUNING', o['pml']);
    chk('ORGANIC_FERTILIZATION', o['org']);
  }
  return DmpHist(obs: obs, par: par);
}

/* ---------------- periode & state (salinan host dmp v6) ---------------- */

String? dmpPeriodKey(DmpAct a, String iso) {
  if (!a.period || iso.length < 7) return null;
  final y = iso.substring(0, 4), n = a.months;
  return n >= 12 ? y : '$y-P${(int.parse(iso.substring(5, 7)) - 1) ~/ n + 1}';
}

String? dmpPStart(DmpAct a, String? key) {
  if (key == null) return null;
  final n = a.months, y = key.substring(0, 4);
  if (n >= 12 || !key.contains('-P')) return '$y-01-01';
  return '$y-${((int.parse(key.split('-P')[1]) - 1) * n + 1).toString().padLeft(2, '0')}-01';
}

String dmpPeriodLabel(DmpAct a, String? key) {
  if (key == null) return '';
  final n = a.months;
  if (n >= 12) return 'tahun $key';
  final s = (int.parse(key.split('-P')[1]) - 1) * n, e = (s + n - 1).clamp(0, 11);
  return '${_bulan[s]}${e > s ? '–${_bulan[e]}' : ''} ${key.substring(0, 4)}';
}

class DmpState {
  DmpState({this.last, this.pk, required this.iso});
  final DmpObs? last;
  final String? pk;
  final String iso;
  num pct = 0;
  String? pctAt, lockedAt;
  final Map<String, String> checked = {}, stages = {};
}

String _stDate(DmpObs o) => _isoRe.hasMatch(o.noteValue ?? '') ? o.noteValue! : o.date;

/// stateOf web: status turunan aktivitas pada tanggal [iso] dari riwayat.
DmpState dmpStateOf(DmpAct a, DmpHist h, String iso) {
  final list = [for (final o in h.obs) if (o.actId == a.id && (iso.isEmpty || o.date.compareTo(iso) <= 0)) o];
  final r = DmpState(last: list.lastOrNull, pk: dmpPeriodKey(a, iso), iso: iso);
  if (a.type == 'PERCENT') {
    final pts = [for (final o in list) if (o.pct != null) o];
    r.pct = pts.lastOrNull?.pct ?? 0;
    r.pctAt = pts.lastOrNull?.date;
    final full = pts.where((o) => o.pct! >= 100).firstOrNull;
    r.lockedAt = a.lock100 && full != null ? full.date : null;
  }
  if (a.type == 'DONE_NOTE') {
    final done = list.where((o) => o.status == 'DONE').firstOrNull;
    r.lockedAt = a.lock100 && done != null ? done.date : null;
  }
  if (a.type == 'CHECKLIST' && a.period) {
    for (final p in h.par) {
      if (p.actId == a.id && p.pk == r.pk && (iso.isEmpty || p.date.compareTo(iso) <= 0)) {
        final c = r.checked[p.parId];
        if (c == null || p.date.compareTo(c) < 0) r.checked[p.parId] = p.date;
      }
    }
  }
  if (a.type == 'STAGE') {
    for (final o in list) {
      if (o.pk == r.pk && o.stageId != null) r.stages.putIfAbsent(o.stageId!, () => _stDate(o));
    }
  }
  return r;
}

String dmpLockText(DmpAct a, String d) => 'Sudah ${a.label.toLowerCase()} sejak ${dmpFmtDate(d)}';
List<DmpPar> dmpOpenStages(DmpAct a, ExtMaster m, DmpState st) => [for (final p in m.parOf[a.id] ?? const <DmpPar>[]) if (!st.stages.containsKey(p.id)) p];
/// stagePick web: pilih tahap ke-i = semua tahap belum tercatat s.d. i ikut.
List<String> dmpStagePick(DmpAct a, ExtMaster m, DmpState st, String id, bool on) {
  final o = dmpOpenStages(a, m, st);
  final i = o.indexWhere((p) => p.id == id);
  return [for (final p in o.take(on ? i + 1 : i)) p.id];
}
bool dmpStageOk(DmpAct a, ExtMaster m, DmpState st, List<String> sel) {
  final o = [for (final p in dmpOpenStages(a, m, st).take(sel.length)) p.id];
  return o.length == sel.length && o.every(sel.contains);
}
String? dmpStageDateErr(DmpAct a, ExtMaster m, DmpState st, List<String> sel, Map<String, String> sd) {
  final lo = dmpPStart(a, st.pk);
  final done = st.stages.values.toList()..sort();
  var prev = done.lastOrNull ?? lo ?? '';
  for (final p in dmpOpenStages(a, m, st).take(sel.length)) {
    final d = _has(sd[p.id]) ? sd[p.id]! : st.iso;
    final nm = p.label;
    if (!_isoRe.hasMatch(d)) return 'Tanggal $nm belum diisi';
    if (st.iso.isNotEmpty && d.compareTo(st.iso) > 0) return 'Tanggal $nm tidak boleh setelah tanggal Monev';
    if (lo != null && d.compareTo(lo) < 0) return 'Tanggal $nm di luar periode ${dmpPeriodLabel(a, st.pk)}';
    if (prev.isNotEmpty && d.compareTo(prev) < 0) return 'Tanggal $nm tidak boleh sebelum tahap sebelumnya (${dmpFmtDate(prev)})';
    prev = d;
  }
  return null;
}

/* ---------------- isian draft ---------------- */

/// Isian satu aktivitas (u.a[actId] web).
class DmpVal {
  DmpVal({this.status, this.note = '', this.qty, this.pct, Map<String, bool>? chk, Map<String, num?>? pqty, List<String>? stages,
      Map<String, String>? sd}) : chk = chk ?? {}, pqty = pqty ?? {}, stages = stages ?? [], sd = sd ?? {};
  String? status;
  String note;
  num? qty, pct;
  final Map<String, bool> chk;
  /// qty per parameter (checklist organik).
  final Map<String, num?> pqty;
  List<String> stages;
  final Map<String, String> sd;

  bool get filled => (status != null && status != 'NOT_CHECKED') || pct != null || stages.isNotEmpty || chk.values.any((x) => x);

  Map<String, dynamic> toJson() => {
    if (status != null) 'status': status, if (note.isNotEmpty) 'note': note, if (qty != null) 'qty': qty, if (pct != null) 'pct': pct,
    if (chk.isNotEmpty) 'chk': chk, if (pqty.isNotEmpty) 'pqtyp': pqty, if (stages.isNotEmpty) 'stages': stages, if (sd.isNotEmpty) 'sd': sd,
  };
  /// Bentuk payload server/web (checklist organik: qty = map parameter -> jumlah).
  Map<String, dynamic> toPayload() {
    final pq = {for (final e in pqty.entries) if (e.value != null && chk[e.key] == true) e.key: e.value};
    return {
      if (status != null) 'status': status, if (note.trim().isNotEmpty) 'note': note.trim(),
      if (pq.isNotEmpty) 'qty': pq
      else if (qty != null) 'qty': qty,
      if (pct != null) 'pct': pct,
      if (chk.isNotEmpty) 'chk': {for (final e in chk.entries) if (e.value) e.key: true},
      if (stages.isNotEmpty) 'stages': stages, if (sd.isNotEmpty) 'sd': sd,
    };
  }
  static DmpVal fromJson(Map j) => DmpVal(status: j['status'] as String?, note: _s(j['note']),
      qty: j['qty'] is num ? j['qty'] as num : null, pct: _num(j['pct']),
      chk: {for (final e in ((j['chk'] as Map?) ?? const {}).entries) '${e.key}': e.value == true},
      pqty: {for (final e in (((j['pqtyp'] ?? (j['qty'] is Map ? j['qty'] : null)) as Map?) ?? const {}).entries) '${e.key}': _num(e.value)},
      stages: [for (final s in (j['stages'] as List? ?? const [])) '$s'],
      sd: {for (final e in ((j['sd'] as Map?) ?? const {}).entries) '${e.key}': '${e.value}'});
}

class DmpDraft {
  DmpDraft({Map<String, DmpVal>? a, List<String>? pests, Map<String, String>? sev, this.note = ''})
      : a = a ?? {}, pests = pests ?? [], sev = sev ?? {};
  final Map<String, DmpVal> a;
  List<String> pests;
  final Map<String, String> sev;
  String note;
  DmpVal v(String actId) => a[actId] ??= DmpVal();

  Map<String, dynamic> toJson() => {'a': {for (final e in a.entries) e.key: e.value.toJson()}, 'pests': pests, 'sev': sev, 'note': note};
  static DmpDraft fromJson(Object? j) => j is Map
      ? DmpDraft(a: {for (final e in ((j['a'] as Map?) ?? const {}).entries) if (e.value is Map) '${e.key}': DmpVal.fromJson(e.value as Map)},
          pests: [for (final p in (j['pests'] as List? ?? const [])) '$p'],
          sev: {for (final e in ((j['sev'] as Map?) ?? const {}).entries) '${e.key}': '${e.value}'}, note: _s(j['note']))
      : DmpDraft();
  Map<String, dynamic> payload() {
    return {
      'a': {for (final e in a.entries) if (e.value.toPayload().isNotEmpty) e.key: e.value.toPayload()},
      'pests': pests, 'sev': {for (final e in sev.entries) if (pests.contains(e.key) && e.value.isNotEmpty) e.key: e.value},
      'note': note.trim(),
    };
  }
}

/// validate web host dmp v6. [files] = jumlah evidence Monev. Kunci: `dmp`, `dmp_<actId>`.
Map<String, String> dmpValidate(DmpDraft u, ExtMaster m, DmpHist h, String stream, String date, int files) {
  final e = <String, String>{};
  var any = u.pests.isNotEmpty;
  for (final a in m.actsOf(stream)) {
    final v = u.a[a.id] ?? DmpVal();
    final st = dmpStateOf(a, h, date);
    final k = 'dmp_${a.id}';
    final t = a.type;
    if (t == 'DONE_NOTE' && a.lock100) {
      if (v.status == 'DONE') {
        if (st.lockedAt != null) {
          e[k] = '${dmpLockText(a, st.lockedAt!)}, tidak perlu dicatat lagi';
        } else if (files == 0) {
          e[k] = 'Foto bukti wajib: lampirkan foto di Evidence kegiatan Monev untuk centang pertama "${a.label}"';
        } else {
          any = true;
        }
      }
    } else if (t == 'STATUS' || t == 'DONE_NOTE') {
      if (v.status != null && v.status != 'NOT_CHECKED') any = true;
      if (v.qty != null && !(v.qty! >= 0)) e[k] = 'Jumlah tidak valid';
      if (t == 'DONE_NOTE' && v.status == 'DONE' && v.note.trim().isEmpty) e[k] = '${a.noteLabel ?? 'Keterangan'} wajib diisi';
    } else if (t == 'PERCENT') {
      if (v.pct != null) {
        if (st.lockedAt != null) {
          e[k] = 'Sudah 100% sejak ${dmpFmtDate(st.lockedAt)}, tidak perlu dicatat lagi';
        } else {
          any = true;
        }
      }
    } else if (t == 'CHECKLIST' && !a.period) {
      if (v.chk.values.any((x) => x)) any = true;
      if (v.pqty.entries.any((x) => v.chk[x.key] == true && x.value != null && !(x.value! >= 0))) e[k] = 'Jumlah tidak valid';
    } else if (t == 'CHECKLIST') {
      if (v.chk.entries.any((x) => x.value && !st.checked.containsKey(x.key))) any = true;
    } else if (t == 'STAGE' && v.stages.isNotEmpty) {
      if (!dmpStageOk(a, m, st, v.stages)) {
        e[k] = 'Tahap periode ${dmpPeriodLabel(a, st.pk)} sudah berubah, pilih ulang';
      } else {
        final de = dmpStageDateErr(a, m, st, v.stages, v.sd);
        if (de != null) { e[k] = de; } else { any = true; }
      }
    }
  }
  if (!any && e.isEmpty) e['dmp'] = 'Isi minimal satu aktivitas atau hama/penyakit teramati';
  return e;
}

/* ---------------- pemanfaatan (D7) ---------------- */

/// Baris tanda terima kebun yang bisa dipilih (utRows): SAVED/CORRECTED, bukan bibit, sisa > 0.
class UtilLine {
  const UtilLine({required this.id, required this.label, required this.rcCode, required this.rcDate, required this.got,
      required this.ret, this.unit = '', this.lastStatus});
  final String id, label, rcCode, rcDate, unit;
  final num got, ret;
  final String? lastStatus;
  num get sisa => ((got - ret) * 1000).round() / 1000;
  Map<String, dynamic> toJson() => {'id': id, 'label': label, 'rc': rcCode, 'rd': rcDate, 'got': got, 'ret': ret, 'unit': unit, 'last': lastStatus};
  static UtilLine fromJson(Map j) => UtilLine(id: _s(j['id']), label: _s(j['label']), rcCode: _s(j['rc']), rcDate: _s(j['rd']),
      got: _num(j['got']) ?? 0, ret: _num(j['ret']) ?? 0, unit: _s(j['unit']), lastStatus: j['last'] as String?);
}

Future<List<UtilLine>> fetchUtilLines(NocoApi api, String kebunId) async {
  final rcs = await api.listAll('delivery_receipt', filter: {'kebunId': {r'$eq': kebunId}, 'receipt_status': {r'$in': ['SAVED', 'CORRECTED']}},
      fields: ['id', 'receipt_code', 'delivery_date_actual'], maxRows: 500);
  if (rcs.isEmpty) return const [];
  final rcBy = {for (final r in rcs) _s(r['id']): r};
  final lines = [for (final l in await api.listAll('delivery_receipt_line', filter: {'receiptId': {r'$in': rcBy.keys.toList()}},
      fields: ['id', 'receiptId', 'actual_qty', 'actual_item_label_snapshot', 'actual_item_code_snapshot', 'planned_item_label_snapshot',
        'unit_code_snapshot'], maxRows: 2000)) if (_s(l['unit_code_snapshot']).toUpperCase() != 'BIBIT') l];
  if (lines.isEmpty) return const [];
  final ids = [for (final l in lines) _s(l['id'])];
  final ret = <String, num>{};
  for (final r in await api.listAll('distribution_return', filter: {'receiptLineId': {r'$in': ids}}, fields: ['id', 'receiptLineId', 'return_qty'], maxRows: 5000)) {
    ret[_s(r['receiptLineId'])] = (ret[_s(r['receiptLineId'])] ?? 0) + (_num(r['return_qty']) ?? 0);
  }
  final out = [
    for (final l in lines)
      UtilLine(id: _s(l['id']), rcCode: _s(rcBy[_s(l['receiptId'])]?['receipt_code']), rcDate: _day(rcBy[_s(l['receiptId'])]?['delivery_date_actual']),
          got: _num(l['actual_qty']) ?? 0, ret: ((ret[_s(l['id'])] ?? 0) * 1000).round() / 1000, unit: _s(l['unit_code_snapshot']),
          label: [l['actual_item_label_snapshot'], l['planned_item_label_snapshot'], l['actual_item_code_snapshot']]
              .map(_s).firstWhere((x) => x.isNotEmpty, orElse: () => '—')),
  ].where((r) => r.sisa > 0).toList()
    ..sort((a, b) => b.rcDate != a.rcDate ? b.rcDate.compareTo(a.rcDate) : a.label.compareTo(b.label));
  return out;
}

/// Isian pemanfaatan satu baris tanda terima.
class UtilVal {
  UtilVal({required this.lineId, this.statusId, this.qty, List<String>? reasons, this.note = '', List<EvidenceFile>? files})
      : reasons = reasons ?? [], files = files ?? [];
  final String lineId;
  String? statusId;
  num? qty;
  List<String> reasons;
  String note;
  List<EvidenceFile> files;
  Map<String, dynamic> toJson() => {'line_id': lineId, 'status_id': statusId, 'qty': qty, 'reasons': reasons, 'note': note,
    'files': [for (final f in files) f.toJson()]};
  static UtilVal fromJson(Map j) => UtilVal(lineId: _s(j['line_id']), statusId: j['status_id'] as String?, qty: _num(j['qty']),
      reasons: [for (final r in (j['reasons'] as List? ?? const [])) '$r'], note: _s(j['note']),
      files: [for (final f in (j['files'] as List? ?? const [])) ?EvidenceFile.fromJson(f)]);
  Map<String, dynamic> payload(Map<String, Map<String, dynamic>> up) => {
    'line_id': lineId, 'status_id': statusId, if (qty != null) 'qty': qty, if (reasons.isNotEmpty) 'reasons': reasons,
    if (note.trim().isNotEmpty) 'note': note.trim(),
    // `?` — penyerapan ke bundel memanggil payload dengan peta upload kosong (evidence baru diunggah
    // saat "Ajukan bundel"). Dulu `up[f.id]!` melempar Null check di situ, jadi "Simpan & kembali"
    // pada modul Pemanfaatan gagal dan isiannya tidak pernah masuk bundel (doc 208 §M1).
    if (files.isNotEmpty) 'lampiran': [for (final f in files) ?up[f.id]?['id']],
  };
}

/// utValidate web. [lines] = baris tanda terima kebun (sisa). Kunci: `util`, `util_<lineId>`.
Map<String, String> utilValidate(List<UtilVal> sel, ExtMaster? m, Map<String, UtilLine> lines) {
  final e = <String, String>{};
  if (sel.isEmpty) return {'util': 'Pilih minimal 1 barang yang diterima.'};
  for (final v in sel) {
    final st = m?.status(v.statusId);
    final l = lines[v.lineId];
    var msg = '';
    if (!_has(v.statusId)) {
      msg = 'Status wajib dipilih.';
    } else if (st?.$2 == 'NOT_AS_EXPECTED' && v.reasons.isEmpty) {
      msg = 'Status "${st?.$3 ?? 'Tidak sesuai'}" wajib memilih minimal 1 alasan.';
    } else if (v.reasons.contains('OTHER') && v.note.trim().isEmpty) {
      msg = 'Alasan "Lainnya" wajib disertai catatan.';
    } else if (v.qty != null && v.qty! < 0) {
      msg = 'Jumlah dimanfaatkan tidak valid.';
    } else if (v.qty != null && l != null && v.qty! > l.sisa + 1e-9) {
      msg = 'Jumlah dimanfaatkan maksimal ${_fmtNum(l.sisa)} ${l.unit} (diterima - retur).';
    }
    if (msg.isNotEmpty) e['util_${v.lineId}'] = msg;
  }
  if (e.isNotEmpty) e['util'] = 'Lengkapi isian pemanfaatan yang ditandai.';
  return e;
}

/// Data per kebun untuk dmp/util (riwayat + baris tanda terima), disimpan di HP untuk isi offline.
class KebunExt {
  const KebunExt({this.hist = const DmpHist(), this.lines = const [], this.at = ''});
  final DmpHist hist;
  final List<UtilLine> lines;
  final String at;
  Map<String, UtilLine> get lineBy => {for (final l in lines) l.id: l};
  Map<String, dynamic> toJson() => {'version': 1, 'hist': hist.toJson(), 'lines': [for (final l in lines) l.toJson()], 'at': at};
  static KebunExt? fromJson(Object? j) => j is Map && j['version'] == 1
      ? KebunExt(hist: DmpHist.fromJson(j['hist']), lines: [for (final l in (j['lines'] as List? ?? const [])) if (l is Map) UtilLine.fromJson(l)],
          at: _s(j['at']))
      : null;
}
