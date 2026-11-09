// Ajakan "pasang COCO di layar utama" — hanya untuk web yang dibuka dari
// browser HP (terutama iPhone). APK Android / desktop / sudah terpasang → tidak muncul.
import 'install_prompt_io.dart' if (dart.library.js_interop) 'install_prompt_web.dart' as impl;

enum InstallKind {
  /// Tidak perlu ajakan (APK, desktop, atau sudah dibuka dari layar utama).
  none,
  /// iPhone/iPad di Safari: panduan Bagikan → Tambahkan ke Layar Utama.
  iosSafari,
  /// iPhone/iPad di browser lain (Chrome dll).
  iosOther,
  /// Browser Android.
  android,
}

class InstallSupport {
  const InstallSupport({required this.kind, this.prompt, this.dismissed = false, this.onDismiss});
  final InstallKind kind;
  /// Android Chrome: munculkan dialog instal bawaan. null bila browser tidak menyediakan.
  final Future<bool> Function()? prompt;
  final bool dismissed;
  final void Function()? onDismiss;

  static InstallSupport detect() => impl.detectInstall();
}
