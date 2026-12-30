import 'dart:convert';

import 'main.dart' show DraftStore;
import 'app_update.dart' show appBuild, appVersion;

/// Server yang dituju app.
///
/// Satu APK untuk semua (owner 2026-11-14) — mode demo **tidak** dipilih lewat
/// dropdown, tapi harus dibuka dengan kode akses di layar login. Ini pengganti
/// keamanan "build terpisah": user lapangan secara struktural tidak punya jalan
/// ke staging, karena base URL tidak bisa diketik bebas dan defaultnya produksi.
enum CocoEnv {
  prod('prod', 'Produksi'),
  demo('demo', 'Demo');

  const CocoEnv(this.id, this.label);
  final String id;
  final String label;
}

const _stgBase = 'https://noco-scm-stg.beraucoal.co.id/api';
const _prodBase = 'https://noco-scm.beraucoal.co.id/api';
const _isWeb = bool.fromEnvironment('dart.library.js_interop');

/// Uji lokal: tanpa dampak lagi. Web (rilis maupun uji) memakai model yang sama
/// dengan APK: satu URL, default produksi, staging hanya lewat kode DEMO.
/// Base demo di web berupa path `demo-api` yang diteruskan reverse proxy ke staging.

/// Base normal. Default APK = **produksi** (fail-safe: build tanpa define tetap
/// tidak menembak staging). Build uji/dev yang memang mau staging harus eksplisit:
/// `--dart-define=API_BASE=https://noco-scm-stg.beraucoal.co.id/api`.
/// Web (PWA): `api` = origin sendiri, diteruskan reverse proxy ke NocoBase.
const prodBaseUrl = String.fromEnvironment('API_BASE', defaultValue: _isWeb ? 'api' : _prodBase);

/// Base mode demo: selalu staging, tidak pernah bisa diubah dari UI.
/// Di web hanya dipakai build uji (`ALLOW_WEB_DEMO`), lewat path `demo-api`.
const demoBaseUrl = String.fromEnvironment('DEMO_BASE', defaultValue: _isWeb ? 'demo-api' : _stgBase);

/// Kode pembuka mode demo. Cuma dibagikan internal; bisa diganti per build.
const demoUnlockCode = String.fromEnvironment('DEMO_UNLOCK_CODE', defaultValue: 'DEMO');

/// Mode demo mati sendiri supaya HP tidak "kelupaan" di server demo.
const demoMaxAge = Duration(days: 3);

/// Web rilis kini mengikuti model APK: satu URL untuk dua environment —
/// default produksi, staging hanya dibuka dengan kode DEMO di layar login.
const cocoInspectionStaging = bool.fromEnvironment('COCO_INSPECTION_STAGING');
bool get envSwitchable => !cocoInspectionStaging;

String baseFor(CocoEnv e) =>
    cocoInspectionStaging ? _stgBase : (e == CocoEnv.demo ? demoBaseUrl : prodBaseUrl);

/// Tag env yang ikut di setiap payload (`app.env`). Di-set akar app saat start.
String appEnvTag = CocoEnv.prod.id;

/// Metadata app di payload: dipakai cek-awal server (tolak versi lama / data demo).
Map<String, dynamic> appMeta() => {'version': appVersion, 'build': appBuild, 'env': appEnvTag};

const envStoreKey = 'coco:env';

/// Kapan mode demo dibuka (untuk auto-exit).
const envSinceKey = 'coco:env_since';

bool demoCodeOk(String input) => input.trim().toLowerCase() == demoUnlockCode.toLowerCase();

bool demoExpired(DateTime since, DateTime now) => now.difference(since) > demoMaxAge;

/// Kill switch: `version.json` dapat `"demo_allowed": false` → semua HP kembali ke produksi.
/// Field tidak ada / file rusak / offline = tetap boleh (default aman: produksi).
bool demoAllowedFrom(Object? raw) {
  Object? j = raw;
  if (j is String && j.trim().isNotEmpty) {
    try {
      j = jsonDecode(j);
    } on FormatException {
      return true;
    }
  }
  if (j is! Map) return true;
  final v = j['demo_allowed'];
  if (v == null) return true;
  if (v is bool) return v;
  return '$v'.trim().toLowerCase() == 'true';
}

/// Env tersimpan. Baca/tulis lewat store dasar (tanpa prefix).
Future<CocoEnv> readEnv(DraftStore base) async {
  final raw = await base.read(envStoreKey);
  return raw == CocoEnv.demo.id ? CocoEnv.demo : CocoEnv.prod;
}

Future<void> writeEnv(DraftStore base, CocoEnv env, {DateTime? now}) async {
  await base.write(envStoreKey, env.id);
  await base.write(envSinceKey, env == CocoEnv.demo ? (now ?? DateTime.now()).toUtc().toIso8601String() : '');
}

Future<DateTime?> readEnvSince(DraftStore base) async {
  final raw = await base.read(envSinceKey);
  if (raw == null || raw.isEmpty) return null;
  return DateTime.tryParse(raw)?.toUtc();
}

/// Semua data kerja di HP dipisah per env supaya draft demo tidak nyebrang ke
/// produksi (dan sebaliknya). Produksi tetap tanpa prefix: instalasi lama aman.
class EnvScopedStore implements DraftStore {
  const EnvScopedStore(this.inner, this.env);

  final DraftStore inner;
  final CocoEnv env;

  String key(String owner) => env == CocoEnv.demo ? 'demo:$owner' : owner;

  @override
  Future<String?> read(String owner) => inner.read(key(owner));

  @override
  Future<void> write(String owner, String value) => inner.write(key(owner), value);
}
