import 'dart:async';
import 'dart:convert';

import 'package:flutter/material.dart';

import 'app_env.dart';
import 'bundle_store.dart';
import 'app_update.dart';
import 'demo_ui.dart';
import 'dop.dart';
import 'gap.dart';
import 'gap_page.dart';
import 'home_page.dart';
import 'install_prompt.dart';
import 'main.dart' show DraftStore;
import 'kebun_geo.dart';
import 'offline_map.dart';
import 'server.dart';
import 'session.dart';
import 'theme.dart';

/// Sesi tersimpan: token + profil user. Password tidak pernah disimpan.
class StoredSession {
  const StoredSession(this.token, this.user);
  final String token;
  final SessionUser user;
  String toRaw() => jsonEncode({'token': token, 'user': user.toJson()});
  static StoredSession? fromRaw(String? raw) {
    if (raw == null || raw.isEmpty) return null;
    try {
      final j = jsonDecode(raw);
      final u = j is Map ? SessionUser.fromJson(j['user']) : null;
      return u != null && j['token'] is String ? StoredSession(j['token'] as String, u) : null;
    } on FormatException {
      return null;
    }
  }
}

class BootstrapGapSource implements GapPackageSource {
  const BootstrapGapSource(this.json);
  final Map<String, dynamic>? json;
  @override
  Future<GapPackage> load() async {
    if (json == null) throw StateError('Belum ada versi GAP aktif di server');
    return GapPackage.fromJson(json!);
  }
}

/// Akar app: login → unduh data kerja → menu. Sesi & data unduhan disimpan,
/// jadi app tetap bisa dipakai offline setelah login pertama.
class AppShell extends StatefulWidget {
  const AppShell({super.key, required this.store, required this.transport, this.mapSaver, this.mapReady,
      this.updateCheck, this.env = CocoEnv.prod, this.onUnlockDemo, this.onExitDemo});
  final DraftStore store;
  final ApiTransport transport;
  /// Server yang dituju. `demo` = staging; strip peringatan selalu tampil.
  final CocoEnv env;
  /// Buka mode demo dengan kode akses (dipasang akar app). Null = fitur mati (tes).
  final Future<bool> Function(String code)? onUnlockDemo;
  /// Kembali ke produksi dari strip demo.
  final Future<void> Function()? onExitDemo;
  /// Penyimpan potongan peta untuk peta offline saat sinkron. Null = fitur mati (tes).
  final TileSaver? mapSaver;
  final bool Function()? mapReady;
  /// Cek rilis APK baru (GitHub Releases). null = tidak dicek (web/test).
  final Future<UpdateInfo?> Function()? updateCheck;
  @override
  State<AppShell> createState() => _AppShellState();
}

class _AppShellState extends State<AppShell> {
  static const _sessionKey = 'session';
  StoredSession? _session;
  BootstrapData? _data;
  bool _loading = true;
  bool _syncing = false;
  String _error = '';
  late final NocoApi _api = NocoApi(widget.transport);
  SubmitService? _submit;
  OfflineMapController? _maps;

  @override
  void initState() {
    super.initState();
    _restore();
    _checkUpdate();
  }

  Future<void> _checkUpdate() async {
    final u = await widget.updateCheck?.call();
    if (u == null || !mounted) return;
    await showUpdateDialog(context, u);
  }

  Future<void> _restore() async {
    final s = StoredSession.fromRaw(await widget.store.read(_sessionKey).catchError((_) => null));
    if (s != null) {
      _api.token = s.token;
      final b = BootstrapData.fromJson(_decode(await widget.store.read('bootstrap:${s.user.id}')));
      await _startSession(s, b);
    }
    if (mounted) setState(() => _loading = false);
  }

  static Object? _decode(String? raw) {
    if (raw == null) return null;
    try {
      return jsonDecode(raw);
    } on FormatException {
      return null;
    }
  }

  Future<void> _startSession(StoredSession s, BootstrapData? b) async {
    final svc = SubmitService(api: _api, store: widget.store, userId: s.user.id, onUnauthorized: _expired);
    await svc.load();
    if (!mounted) return;
    _maps?.stop();
    final saver = widget.mapSaver;
    final maps = saver == null ? null : OfflineMapController(store: widget.store, userId: s.user.id, saver: saver);
    setState(() { _session = s; _data = b; _submit = svc; _maps = maps; });
  }

  void _expired() {
    if (mounted) setState(() => _error = 'Sesi login habis. Login ulang untuk mengirim; draft tetap aman.');
  }

  Future<void> _onLogin(String account, String password) async {
    if (widget.env == CocoEnv.demo) {
      if (!await confirmDemoLogin(context)) return;
    }
    final (token, user) = await _api.signIn(account, password);
    if (!user.roles.any(submitterRoles.contains)) {
      await _api.signOut();
      throw const ApiForbidden('Akun ini bukan petugas lapangan (Field Facilitator / Pemandu)');
    }
    final prev = _session;
    final s = StoredSession(token, user);
    await widget.store.write(_sessionKey, s.toRaw());
    // Login ulang user yang sama: pakai data lama dulu, lalu segarkan.
    final cached = prev?.user.id == user.id ? _data
        : BootstrapData.fromJson(_decode(await widget.store.read('bootstrap:${user.id}')));
    await _startSession(s, cached);
    setState(() => _error = '');
    await _sync();
  }

  Future<void> _sync() async {
    final s = _session;
    if (s == null || _syncing) return;
    setState(() { _syncing = true; _error = ''; });
    BootstrapData? fresh;
    try {
      // Bundel kebun baru (doc 140 §6.2): kebun yang belum terdaftar di server tetap tampil di
      // daftar pilih kebun. Gagal baca bundel tidak boleh menggagalkan unduhan data server.
      var bundles = const <KebunBundle>[];
      try {
        bundles = await BundleStore(store: widget.store, userId: s.user.id).load();
      } catch (_) {
        // pakai daftar kosong: perilaku lama (tanpa bundel)
      }
      final b = await fetchBootstrap(_api, s.user, bundles: bundles);
      await widget.store.write('bootstrap:${s.user.id}', jsonEncode(b.toJson()));
      if (mounted) setState(() => _data = b);
      fresh = b;
      // Status review pengajuan terkirim (gagal di sini tidak membatalkan unduhan).
      try {
        await _submit?.refreshReview();
      } on ApiUnauthorized {
        rethrow;
      } on ApiException {
        // dicoba lagi saat perbarui berikutnya
      }
      // Tugas DOP untuk dipakai offline (gagal di sini juga tidak membatalkan unduhan).
      try {
        await syncDopTasks(_api, widget.store, s.user.id);
      } on ApiUnauthorized {
        rethrow;
      } on ApiException {
        // layar Tugas saya bisa memperbarui sendiri
      }
      // Boundary kebun untuk Peta kebun & cek lokasi form (gagal → pakai data lama).
      try {
        final kg = await fetchKebunGeo(_api,
            petaniNames: {for (final p in b.petani) '${p['id']}': '${p['nama_lengkap'] ?? ''}'});
        await writeKebunGeo(widget.store, s.user.id, kg, DateTime.now().toIso8601String());
      } on ApiUnauthorized {
        rethrow;
      } on ApiException {
        // dicoba lagi saat perbarui berikutnya
      }
    } on ApiUnauthorized {
      _expired();
    } on ApiException catch (e) {
      if (mounted) setState(() => _error = 'Gagal unduh data: ${e.message}');
    } finally {
      if (mounted) setState(() => _syncing = false);
    }
    // Setelah sinkron selesai (spinner berhenti) baru tawarkan peta offline.
    // Tidak ditunggu: login/perbarui selesai tanpa menunggu jawaban dialog.
    if (fresh != null && mounted) unawaited(_offerMaps(fresh));
  }

  /// Tawarkan unduh peta offline (Esri) di sekitar titik petani: tampilkan
  /// ukuran dulu supaya pengguna bisa memilih unduh lewat Wi-Fi. Hanya potongan
  /// yang belum tersimpan yang ditawarkan.
  Future<void> _offerMaps(BootstrapData b) async {
    final maps = _maps;
    if (maps == null || maps.running || !(widget.mapReady?.call() ?? true)) return;
    final (kebun, _) = await readKebunGeo(widget.store, b.userId);
    final missing = await maps.missingFor(b.petani, kebun: kebun, kampungId: _session?.user.kampungId ?? '');
    if (missing.isEmpty || !mounted) return;
    final first = maps.savedCount == 0;
    final pts = petaniPoints(b.petani).length;
    final kb = kebun.where((k) => k.bounds != null).length;
    final ok = await showDialog<bool>(context: context, builder: (c) => AlertDialog(
      key: const Key('mapOffer'),
      icon: const Icon(Icons.download_for_offline_outlined, color: KC.green, size: 32),
      title: Text(first ? 'Unduh peta offline?' : 'Perbarui peta offline?'),
      content: Column(mainAxisSize: MainAxisSize.min, crossAxisAlignment: CrossAxisAlignment.start, children: [
        Text(first
            ? 'Peta satelit di sekitar $pts titik petani (radius ${prefetchRadiusM.round()} m) dan $kb kebun '
              '(detail tertinggi, bisa di-zoom dekat) disimpan di HP, supaya peta tetap tampil di kebun tanpa sinyal.'
            : 'Ada peta baru yang belum tersimpan (petani/kebun baru atau unduhan sebelumnya belum selesai).'),
        const SizedBox(height: 12),
        Container(
          padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 10),
          decoration: BoxDecoration(color: KC.greenSoft, borderRadius: BorderRadius.circular(10)),
          child: Row(children: [
            const Icon(Icons.sd_storage_outlined, size: 20, color: KC.green),
            const SizedBox(width: 10),
            Expanded(child: Text('Ukuran unduhan ${fmtTileSize(missing.length)} (${missing.length} potongan)',
                key: const Key('mapOfferSize'), style: const TextStyle(fontWeight: FontWeight.w700, color: KC.text))),
          ]),
        ),
        const SizedBox(height: 10),
        const Text('Sebaiknya pakai Wi-Fi. Unduhan berjalan di latar, app tetap bisa dipakai dan bisa dihentikan.',
            style: TextStyle(fontSize: 12.5, color: KC.text2)),
      ]),
      actions: [
        TextButton(key: const Key('mapOfferLater'), onPressed: () => Navigator.pop(c, false), child: const Text('Nanti')),
        FilledButton(key: const Key('mapOfferGo'), onPressed: () => Navigator.pop(c, true), child: const Text('Unduh peta')),
      ],
    ));
    if (ok == true) maps.run(missing);
  }

  Future<void> _logout() async {
    final ok = await showDialog<bool>(context: context, builder: (c) => AlertDialog(
      title: const Text('Keluar?'),
      content: const Text('Draft di perangkat tidak dihapus dan muncul lagi saat login dengan akun yang sama.'),
      actions: [
        TextButton(onPressed: () => Navigator.pop(c, false), child: const Text('Batal')),
        TextButton(key: const Key('confirmLogout'), onPressed: () => Navigator.pop(c, true), child: const Text('Keluar')),
      ],
    ));
    if (ok != true) return;
    _maps?.stop();
    await _api.signOut();
    await widget.store.write(_sessionKey, '');
    if (mounted) setState(() { _session = null; _data = null; _submit = null; _error = ''; });
  }

  @override
  Widget build(BuildContext context) {
    final content = _content();
    if (widget.env != CocoEnv.demo) return content;
    final exit = widget.onExitDemo;
    return Column(children: [
      DemoBar(onExit: exit == null ? null : () async {
        if (!await confirmExitDemo(context)) return;
        await exit();
      }),
      Expanded(child: content),
    ]);
  }

  Widget _content() {
    if (_loading) return const Scaffold(body: Center(child: CircularProgressIndicator()));
    final s = _session;
    if (s == null) {
      return LoginPage(onLogin: _onLogin, env: widget.env,
          onUnlockDemo: widget.onUnlockDemo, onExitDemo: widget.onExitDemo);
    }
    final b = _data;
    return HomePage(
      owner: 'u${s.user.id}', store: widget.store,
      user: s.user, data: b, api: _api, submit: _submit,
      syncing: _syncing, error: _error, onSync: _sync, onLogout: _logout, offlineMap: _maps,
      demo: widget.env == CocoEnv.demo,
      onRelogin: () async {
        final ok = await Navigator.push<bool>(context, MaterialPageRoute(
            builder: (_) => LoginPage(onLogin: _onLogin, account: s.user.username, popOnSuccess: true)));
        if (ok == true && mounted) setState(() => _error = '');
      },
    );
  }
}

class LoginPage extends StatefulWidget {
  const LoginPage({super.key, required this.onLogin, this.account = '', this.popOnSuccess = false, this.install,
      this.env = CocoEnv.prod, this.onUnlockDemo, this.onExitDemo});
  final Future<void> Function(String account, String password) onLogin;
  /// Ajakan pasang di layar utama (web HP). Null = deteksi dari browser.
  final InstallSupport? install;
  final String account;
  final bool popOnSuccess;
  /// Server aktif (demo = tampilkan badge besar + strip).
  final CocoEnv env;
  /// Buka mode demo dengan kode akses. Null = tidak bisa dibuka (web rilis/tes).
  final Future<bool> Function(String code)? onUnlockDemo;
  /// Kembali ke produksi (dipanggil dari pemilih server saat sedang di demo).
  final Future<void> Function()? onExitDemo;
  @override
  State<LoginPage> createState() => _LoginPageState();
}

class _LoginPageState extends State<LoginPage> {
  late final _account = TextEditingController(text: widget.account);
  final _password = TextEditingController();
  bool _busy = false;
  bool _hide = true;
  String _error = '';
  late final InstallSupport _inst = widget.install ?? InstallSupport.detect();
  @override
  void dispose() {
    _account.dispose(); _password.dispose();
    super.dispose();
  }

  /// Pilih server SEBELUM mengisi akun (owner 2026-11-14): akun produksi dan demo
  /// bisa berbeda, jadi server harus jelas lebih dulu. Mode demo tetap butuh kode.
  Future<void> _changeServer() async {
    final target = await pickServer(context, current: widget.env);
    if (!mounted || target == null || target == widget.env) return;
    if (target == CocoEnv.demo) {
      final code = await askDemoCode(context);
      if (!mounted || code == null) return;
      final ok = await widget.onUnlockDemo?.call(code) ?? false;
      if (!mounted) return;
      if (!ok) setState(() => _error = 'Kode akses demo salah, server tidak diganti.');
    } else {
      if (!await confirmExitDemo(context)) return;
      await widget.onExitDemo?.call();
    }
  }

  Future<void> _go() async {
    if (_busy) return;
    if (_account.text.trim().isEmpty || _password.text.isEmpty) {
      setState(() => _error = 'Isi username dan password');
      return;
    }
    setState(() { _busy = true; _error = ''; });
    try {
      await widget.onLogin(_account.text, _password.text);
      _password.clear();
      if (mounted && widget.popOnSuccess) Navigator.pop(context, true);
    } on ApiException catch (e) {
      if (mounted) setState(() => _error = e.message);
    } catch (e) {
      if (mounted) setState(() => _error = 'Login gagal: $e');
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  @override
  Widget build(BuildContext context) => Scaffold(
    backgroundColor: Colors.white,
    body: SafeArea(child: ListView(padding: const EdgeInsets.fromLTRB(24, 48, 24, 24), children: [
      Align(alignment: Alignment.centerLeft, child: ClipRRect(borderRadius: BorderRadius.circular(16),
          child: Image.asset('assets/app_icon.png', width: 64, height: 64))),
      const SizedBox(height: 20),
      const Text('COCO', style: TextStyle(fontSize: 26, fontWeight: FontWeight.w800, color: KC.text)),
      const SizedBox(height: 4),
      Text(widget.env == CocoEnv.demo ? 'Masuk ke SERVER DEMO.' : 'Masuk dengan akun NocoBase kamu.',
          style: TextStyle(fontSize: 15, fontWeight: FontWeight.w500,
              color: widget.env == CocoEnv.demo ? demoInk : KC.text2)),
      if (widget.env == CocoEnv.demo) ...[
        const DemoBadge(),
        const SizedBox(height: 10),
        const Text(demoLoginHint, style: TextStyle(fontSize: 12, color: KC.text2)),
      ],
      if (envSwitchable) ...[
        const SizedBox(height: 20),
        Row(children: [
          const Text('Server', style: TextStyle(fontSize: 13, fontWeight: FontWeight.w600, color: KC.text2)),
          const SizedBox(width: 10),
          OutlinedButton.icon(
            key: const Key('serverChip'),
            onPressed: _changeServer,
            icon: Icon(widget.env == CocoEnv.demo ? Icons.science_outlined : Icons.dns_outlined,
                size: 16, color: widget.env == CocoEnv.demo ? demoInk : null),
            style: OutlinedButton.styleFrom(
                foregroundColor: widget.env == CocoEnv.demo ? demoInk : KC.text,
                backgroundColor: widget.env == CocoEnv.demo ? demoBg.withValues(alpha: 0.25) : null,
                side: BorderSide(color: widget.env == CocoEnv.demo ? demoBg : KC.border),
                padding: const EdgeInsets.symmetric(horizontal: 12),
                minimumSize: const Size(0, 36), tapTargetSize: MaterialTapTargetSize.shrinkWrap),
            label: Text(widget.env.label.toUpperCase(),
                style: const TextStyle(fontWeight: FontWeight.w800, fontSize: 12.5, letterSpacing: 0.4)),
          ),
        ]),
      ],
      const SizedBox(height: 20),
      TextField(key: const Key('loginAccount'), controller: _account, autocorrect: false,
          keyboardType: TextInputType.emailAddress, textInputAction: TextInputAction.next,
          decoration: const InputDecoration(labelText: 'Email atau nama pengguna')),
      const SizedBox(height: 14),
      TextField(key: const Key('loginPassword'), controller: _password, obscureText: _hide,
          autocorrect: false, enableSuggestions: false, onSubmitted: (_) => _go(),
          decoration: InputDecoration(labelText: 'Kata sandi', suffixIcon: IconButton(
              tooltip: _hide ? 'Tampilkan' : 'Sembunyikan',
              icon: Icon(_hide ? Icons.visibility_outlined : Icons.visibility_off_outlined),
              onPressed: () => setState(() => _hide = !_hide)))),
      const SizedBox(height: 12),
      if (_error.isNotEmpty) Container(
        key: const Key('loginError'), padding: const EdgeInsets.all(12),
        decoration: BoxDecoration(color: KC.errorSoft, borderRadius: BorderRadius.circular(10)),
        child: Row(crossAxisAlignment: CrossAxisAlignment.start, children: [
          const Icon(Icons.error_outline, color: KC.error, size: 20), const SizedBox(width: 8),
          Expanded(child: Text(_error, style: const TextStyle(color: KC.error, fontWeight: FontWeight.w500))),
        ]),
      ),
      const SizedBox(height: 16),
      FilledButton(key: const Key('loginSubmit'), onPressed: _busy ? null : _go,
          child: _busy ? const SizedBox(width: 18, height: 18, child: CircularProgressIndicator(strokeWidth: 2, color: Colors.white))
              : const Text('Masuk')),
      const SizedBox(height: 16),
      const Row(children: [
        Icon(Icons.lock_outline, size: 16, color: KC.text2), SizedBox(width: 6),
        Expanded(child: Text('Login pertama perlu sinyal. Setelah itu data kerja bisa dipakai tanpa sinyal.',
            style: TextStyle(color: KC.text2, fontSize: 13))),
      ]),
      // Owner sering menguji beberapa URL (lokal, LAN, demo publik) dan build lama bisa
      // tertinggal di salah satunya. Versi + penanda build di layar login membuat build yang
      // sedang dibuka bisa dipastikan tanpa menebak.
      const SizedBox(height: 10),
      Text('COCO $appVersion+$appBuild · build $appBuildStamp',
          key: const Key('appVersion'),
          textAlign: TextAlign.center,
          style: const TextStyle(color: KC.faint, fontSize: 11)),
      if (_inst.kind != InstallKind.none) ...[
        const SizedBox(height: 20),
        OutlinedButton.icon(key: const Key('installLogin'), onPressed: () => installCoco(context, _inst),
            icon: const Icon(Icons.add_to_home_screen), label: const Text('Pasang COCO di layar utama')),
      ],
    ])),
  );
}
