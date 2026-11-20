import 'dart:convert';

import 'acquisition_rules.dart' show newClientSubmissionId, uuidV4Pattern;
import 'evidence.dart';

/// Batas evidence GAP = evidence Monev B9 (5 file × 5 MB, foto/PDF).
const gapEvMax = 5;

/// Paket form GAP (doc 101 §1): katalog parameter/rubrik + rumus aktif.
/// Kelak diunduh dari server setelah login; sekarang dari asset fixture yang
/// diekspor read-only dari `gap_formula_config` staging. Tidak ada katalog
/// yang ditulis tangan di app.
class GapRubric {
  const GapRubric(this.id, this.label, this.score, this.max);
  final String id;
  final String label;
  final num score;
  final num max;
}

class GapParam {
  const GapParam(this.id, this.code, this.label, this.aspectCode, this.rubrics);
  final String id;
  final String code;
  final String label;
  final String aspectCode;
  final List<GapRubric> rubrics;
}

class GapAspect {
  const GapAspect(this.code, this.key, this.label);
  final String code; // A01..
  final String key; // KSL..
  final String label;
}

class GapFormula {
  const GapFormula({this.aspect = 'avg', this.finalMode = 'param',
      this.weights = const {}, this.minFill = 0, this.round = 4});
  final String aspect;
  final String finalMode;
  final Map<String, Map<String, num>> weights;
  final num minFill;
  final int round;

  /// Normalisasi sama dengan gfNorm (B6 v14 / B9 v29).
  factory GapFormula.fromJson(Map<String, dynamic> j) {
    var aspect = const {'avg', 'min', 'median'}.contains(j['aspect']) ? j['aspect'] as String : 'avg';
    final fin = const {'param', 'aspect', 'weighted'}.contains(j['final']) ? j['final'] as String : 'param';
    if (fin == 'param') aspect = 'avg';
    final w = <String, Map<String, num>>{};
    if (j['weights'] is Map) {
      (j['weights'] as Map).forEach((s, m) {
        if (m is Map) {
          w['$s'] = {for (final e in m.entries) if (e.value is num) '${e.key}': e.value as num};
        }
      });
    }
    final mf = (j['min_fill'] is num ? j['min_fill'] as num : 0).clamp(0, 100);
    return GapFormula(aspect: aspect, finalMode: fin, weights: w, minFill: mf,
        round: j['round'] == 2 ? 2 : 4);
  }
}

class GapPackage {
  GapPackage({required this.versionNo, required this.configId, required this.formula,
      required this.aspects, required this.scopes, required this.params});
  final int versionNo;
  final String configId;
  final GapFormula formula;
  final List<GapAspect> aspects;
  /// scope_code -> parameter id terurut.
  final Map<String, List<String>> scopes;
  final Map<String, GapParam> params;

  static const scopeLabels = {
    'DEV': 'Development GAP',
    'PRES_CONT': 'GAP continuation Preservation',
    'FULL': 'GAP lengkap (9 aspek)',
  };

  List<GapParam> paramsFor(String scope) =>
      [for (final id in scopes[scope] ?? const <String>[]) if (params[id] != null) params[id]!];

  factory GapPackage.fromJson(Map<String, dynamic> j) {
    final p = <String, GapParam>{};
    (j['params'] as Map).forEach((id, v) {
      final m = v as Map;
      p['$id'] = GapParam('$id', m['c'] as String, m['l'] as String, m['a'] as String, [
        for (final r in m['r'] as List)
          GapRubric((r as Map)['i'] as String, r['l'] as String, r['s'] as num, r['x'] as num),
      ]);
    });
    return GapPackage(
      versionNo: j['version_no'] as int,
      configId: j['config_id'] as String,
      formula: GapFormula.fromJson((j['formula'] as Map).cast<String, dynamic>()),
      aspects: [
        for (final a in j['aspects'] as List)
          GapAspect((a as Map)['c'] as String, a['k'] as String, a['l'] as String),
      ],
      scopes: {
        for (final e in (j['scopes'] as Map).entries)
          '${e.key}': [for (final x in e.value as List) '$x'],
      },
      params: p,
    );
  }
}

/// Riwayat GAP kebun yang dibutuhkan auto-scope B9 (`gapScopeFor`).
/// Kelak dari server; HP tidak menentukan sendiri.
class GapKebunContext {
  const GapKebunContext({required this.id, required this.label, required this.stream,
      this.devFinal = false, this.contDone = false, this.hint = ''});
  final String id;
  final String label;
  final String stream; // DEVELOPMENT | PRESERVATION | REHABILITATION
  final bool devFinal;
  final bool contDone;
  final String hint;
}

/// Kebijakan scope GAP (owner 2026-11-20): default **otomatis per stream** seperti semula,
/// tapi boleh **ditimpa** petugas dengan penjagaan. Dipakai form GAP mandiri (B6 web + GAP
/// mandiri COCO); bagian GAP di dalam Monev (B9) tetap otomatis.
///
/// Cerminan `gapScopeOptions` di `GAP_FORMULA_LIB` (web/server). Uji paritas:
/// `seed/gap_scope_parity.test.js` → `test/gap_scope_vectors.json` → test ini.
class GapScopeOptions {
  const GapScopeOptions({required this.auto, required this.allowed, required this.reason});
  /// Scope default dari stream (perilaku lama).
  final String auto;
  /// Scope yang boleh dipilih, default selalu di depan.
  final List<String> allowed;
  /// Alasan kenapa sebuah scope tidak ditawarkan (untuk ditampilkan di UI).
  final Map<String, String> reason;

  bool allows(String scope) => allowed.contains(scope);
  String blockReason(String scope) =>
      allows(scope) ? '' : (reason[scope] ?? 'Scope ini tidak tersedia untuk kebun tersebut.');
  static String labelOf(String scope) => GapPackage.scopeLabels[scope] ?? scope;
}

/// DEV untuk Development; PRES_CONT hanya Preservation + GAP Development sudah FINAL +
/// belum ada continuation; selain itu FULL.
String gapScopeAuto(GapKebunContext k) {
  if (k.stream == 'DEVELOPMENT') return 'DEV';
  if (k.stream == 'PRESERVATION' && k.devFinal && !k.contDone) return 'PRES_CONT';
  return 'FULL';
}

GapScopeOptions gapScopeOptions(GapKebunContext k) {
  final reason = <String, String>{};
  var allowed = <String>['FULL'];
  if (k.stream == 'DEVELOPMENT') {
    allowed = ['DEV', 'FULL'];
  } else if (k.stream == 'PRESERVATION' || k.stream == 'REHABILITATION') {
    allowed = ['FULL'];
    if (k.stream == 'PRESERVATION' && k.devFinal && !k.contDone) allowed = ['PRES_CONT', 'FULL'];
    reason['DEV'] = 'Kebun sudah lewat fase Development (stream ${k.stream}).';
    if (!k.devFinal) {
      reason['PRES_CONT'] = 'Continuation butuh GAP Development yang sudah FINAL.';
    } else if (k.contDone) {
      reason['PRES_CONT'] = 'Continuation untuk kebun ini sudah ada.';
    }
  } else {
    // UNKNOWN: HP tidak tahu streamnya, petugas boleh menyatakan kebun baru (owner 2026-11-20).
    allowed = ['FULL', 'DEV'];
  }
  final auto = gapScopeAuto(k);
  final i = allowed.indexOf(auto);
  if (i > 0) {
    allowed
      ..removeAt(i)
      ..insert(0, auto);
  }
  return GapScopeOptions(auto: auto, allowed: allowed, reason: reason);
}

/// Scope default kebun (perilaku lama, tidak berubah).
String gapScopeFor(GapKebunContext k) => gapScopeAuto(k);

class GapAspectScore {
  const GapAspectScore(this.n, this.value);
  final int n;
  final double? value;
}

class GapPreview {
  const GapPreview({required this.answered, required this.expected, required this.finalScore,
      required this.completenessPct, required this.status, required this.low,
      required this.perAspect, required this.missingAspects});
  final int answered;
  final int expected;
  final double? finalScore;
  final double completenessPct;
  final String status;
  final bool low;
  final Map<String, GapAspectScore> perAspect;
  final List<String> missingAspects;
}

double? _agg(List<double> v, String how) {
  if (v.isEmpty) return null;
  if (how == 'min') return v.reduce((a, b) => a < b ? a : b);
  if (how == 'median') {
    final s = [...v]..sort();
    final k = s.length ~/ 2;
    return s.length.isOdd ? s[k] : (s[k - 1] + s[k]) / 2;
  }
  return v.reduce((a, b) => a + b) / v.length;
}

double _round(double v, int d) {
  final m = d == 2 ? 100 : 10000;
  return (v * m).round() / m;
}

/// Port gfCalc (B6 v14 / B9 v29) — **hanya pratinjau**; server menghitung ulang.
GapPreview gapCalc(GapFormula c, String scope, List<GapParam> params, Map<String, num?> score) {
  final by = <String, List<double>>{};
  final all = <double>[];
  for (final p in params) {
    by.putIfAbsent(p.aspectCode, () => []);
    final v = score[p.id];
    if (v != null) {
      by[p.aspectCode]!.add(v.toDouble());
      all.add(v.toDouble());
    }
  }
  final per = {for (final e in by.entries) e.key: GapAspectScore(e.value.length, _agg(e.value, c.aspect))};
  final w = c.weights[scope] ?? const <String, num>{};
  final miss = [
    for (final e in per.entries)
      if (e.value.value == null && (c.finalMode != 'weighted' || (w[e.key] ?? 0) > 0)) e.key,
  ];
  double? fin;
  if (c.finalMode == 'param') {
    fin = _agg(all, 'avg');
  } else if (c.finalMode == 'aspect') {
    fin = _agg([for (final s in per.values) if (s.value != null) s.value!], 'avg');
  } else if (miss.isEmpty) {
    num sw = 0;
    double s = 0;
    per.forEach((a, x) {
      final k = w[a] ?? 0;
      if (x.value != null && k > 0) { sw += k; s += k * x.value!; }
    });
    fin = sw > 0 ? s / sw : null;
  }
  final n = all.length;
  final pct = params.isEmpty ? 0.0 : (n / params.length * 10000).round() / 100;
  final low = n > 0 && pct < c.minFill;
  return GapPreview(
    answered: n, expected: params.length,
    finalScore: fin == null ? null : _round(fin.clamp(0, 3).toDouble(), c.round),
    completenessPct: pct,
    status: n == 0 ? 'UNAVAILABLE_NO_ANSWERS' : (low || fin == null) ? 'NEEDS_REVIEW' : 'CALCULATED',
    low: low, perAspect: per, missingAspects: miss,
  );
}

/// Draft GAP lokal. Jawaban disimpan per parameter id -> rubric id beserta
/// versi paket, supaya reviewer tahu versi yang dilihat petugas (doc 101 §2).
class GapDraft {
  GapDraft({String? id, required this.kebunId, required this.kebunLabel, required this.scope,
      required this.packageVersion, required this.configId, this.date = '', this.notes = '',
      Map<String, String>? answers, String? createdAt, this.evidence = const [], this.geo,
      this.scopeSource = 'AUTO', this.scopeReason = ''})
      : id = id ?? newClientSubmissionId(),
        answers = answers ?? {},
        createdAt = createdAt ?? DateTime.now().toIso8601String();
  final String id;
  final String kebunId;
  final String kebunLabel;
  /// Paket penilaian yang dipakai (boleh ditukar petugas, lihat [switchScope]).
  String scope;
  final int packageVersion;
  final String configId;
  /// `AUTO` = ikut stream kebun; `OVERRIDE` = dipilih sendiri oleh petugas (owner 2026-11-20).
  String scopeSource;
  /// Alasan petugas memilih paket lain (opsional, ikut ke pengajuan).
  String scopeReason;
  String date;
  String notes;
  final Map<String, String> answers;
  final String createdAt;
  /// Evidence GAP (foto kebun/PDF), opsional, maks [gapEvMax] (B9: 5 × 5 MB).
  List<EvidenceFile> evidence;
  /// Cek lokasi terbaik saat simpan (kebun_geo.dart), dikirim sebagai `geo_check`.
  Map<String, dynamic>? geo;

  /// Tukar paket penilaian atas pilihan petugas: jawaban milik parameter yang tidak ada
  /// di paket baru **dilepas** (supaya skor tidak dihitung dari jawaban asing), lalu
  /// `scopeSource` di-set `AUTO` bila pilihannya sama dengan default stream.
  /// Kembalian = jumlah jawaban yang dilepas (untuk diberitahukan ke petugas).
  int switchScope(GapPackage pkg, String scopeBaru, {required String auto}) {
    if (scopeBaru == scope) return 0;
    scope = scopeBaru;
    scopeSource = scopeBaru == auto ? 'AUTO' : 'OVERRIDE';
    if (scopeSource == 'AUTO') scopeReason = '';
    final sah = {for (final p in pkg.paramsFor(scopeBaru)) p.id};
    final buang = [for (final k in answers.keys) if (!sah.contains(k)) k];
    for (final k in buang) {
      answers.remove(k);
    }
    return buang.length;
  }

  Map<String, dynamic> toJson() => {
    'id': id, 'type': 'GAP', 'kebunId': kebunId, 'kebunLabel': kebunLabel, 'scope': scope,
    'scopeSource': scopeSource, 'scopeReason': scopeReason,
    'packageVersion': packageVersion, 'configId': configId, 'date': date, 'notes': notes,
    'answers': answers, 'createdAt': createdAt,
    'evidence': [for (final e in evidence) e.toJson()],
    'geo': geo,
  };

  static GapDraft? fromJson(Object? j) {
    if (j is! Map) return null;
    final id = j['id'];
    if (id is! String || !uuidV4Pattern.hasMatch(id)) return null;
    if (j['kebunId'] is! String || j['scope'] is! String || j['packageVersion'] is! int) return null;
    final a = j['answers'];
    return GapDraft(
      id: id, kebunId: j['kebunId'] as String, kebunLabel: '${j['kebunLabel'] ?? ''}',
      scope: j['scope'] as String, packageVersion: j['packageVersion'] as int,
      configId: '${j['configId'] ?? ''}', date: '${j['date'] ?? ''}', notes: '${j['notes'] ?? ''}',
      scopeSource: '${j['scopeSource'] ?? 'AUTO'}' == 'OVERRIDE' ? 'OVERRIDE' : 'AUTO',
      scopeReason: '${j['scopeReason'] ?? ''}',
      answers: a is Map ? {for (final e in a.entries) if (e.value is String) '${e.key}': e.value as String} : {},
      createdAt: j['createdAt'] is String ? j['createdAt'] as String : null,
      evidence: j['evidence'] is List
          ? [for (final e in j['evidence'] as List) ?EvidenceFile.fromJson(e)].take(gapEvMax).toList()
          : const [],
      geo: j['geo'] is Map ? Map<String, dynamic>.from(j['geo'] as Map) : null,
    );
  }

  /// Skor per parameter dari rubrik paket; jawaban dengan rubrik tak dikenal
  /// (paket berganti versi) diabaikan dan dilaporkan oleh [staleAnswers].
  Map<String, num?> scores(GapPackage pkg) => {
    for (final e in answers.entries)
      e.key: pkg.params[e.key]?.rubrics.where((r) => r.id == e.value).firstOrNull?.score,
  };

  List<String> staleAnswers(GapPackage pkg) => [
    for (final e in answers.entries)
      if (pkg.params[e.key]?.rubrics.any((r) => r.id == e.value) != true) e.key,
  ];
}

/// Validasi lokal sebelum "siap diajukan" (B6: tanggal wajib, tidak di masa
/// depan; minimal satu jawaban; min_fill paket). Final tetap di reviewer.
List<String> gapMissing(GapDraft d, GapPackage pkg, {DateTime? today}) {
  final out = <String>[];
  final now = today ?? DateTime.now();
  final dt = DateTime.tryParse(d.date);
  if (d.date.isEmpty) {
    out.add('Tanggal penilaian');
  } else if (dt == null || !RegExp(r'^\d{4}-\d{2}-\d{2}$').hasMatch(d.date)) {
    out.add('Tanggal penilaian (format YYYY-MM-DD)');
  } else if (dt.isAfter(DateTime(now.year, now.month, now.day))) {
    out.add('Tanggal penilaian (tidak boleh di masa depan)');
  }
  if (d.packageVersion != pkg.versionNo) {
    out.add('Versi GAP berubah (v${d.packageVersion} → v${pkg.versionNo}), periksa ulang jawaban');
  }
  final p = gapCalc(pkg.formula, d.scope, pkg.paramsFor(d.scope), d.scores(pkg));
  if (p.answered == 0) out.add('Minimal satu parameter dijawab');
  if (p.low) out.add('Parameter terisi ${p.completenessPct}% < minimal ${pkg.formula.minFill}%');
  return out;
}

String encodeGapDrafts(List<GapDraft> drafts) =>
    jsonEncode({'version': 1, 'drafts': [for (final d in drafts) d.toJson()]});

List<GapDraft> decodeGapDrafts(String? raw) {
  if (raw == null || raw.isEmpty) return [];
  try {
    final j = jsonDecode(raw);
    if (j is! Map || j['drafts'] is! List) return [];
    return [for (final x in j['drafts'] as List) ?GapDraft.fromJson(x)];
  } on FormatException {
    return [];
  }
}
