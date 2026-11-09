import 'dart:js_interop';
import 'dart:js_interop_unsafe';

import 'package:web/web.dart' as web;

import 'install_prompt.dart';

const _hideKey = 'coco_install_hide';

InstallSupport detectInstall() {
  final w = web.window, nav = w.navigator;
  final standalone = w.matchMedia('(display-mode: standalone)').matches ||
      ((nav as JSObject).getProperty<JSBoolean?>('standalone'.toJS)?.toDart ?? false);
  if (standalone) return const InstallSupport(kind: InstallKind.none);
  final ua = nav.userAgent;
  // iPadOS menyamar sebagai Mac; bedakan lewat layar sentuh.
  final ios = RegExp(r'iPhone|iPad|iPod').hasMatch(ua) || (nav.platform == 'MacIntel' && nav.maxTouchPoints > 1);
  final android = ua.contains('Android');
  if (!ios && !android) return const InstallSupport(kind: InstallKind.none);
  final kind = ios
      ? (RegExp(r'CriOS|FxiOS|EdgiOS|OPiOS|GSA/').hasMatch(ua) ? InstallKind.iosOther : InstallKind.iosSafari)
      : InstallKind.android;
  return InstallSupport(
    kind: kind,
    dismissed: w.localStorage.getItem(_hideKey) == '1',
    onDismiss: () => w.localStorage.setItem(_hideKey, '1'),
    prompt: android ? _prompt : null,
  );
}

/// Event `beforeinstallprompt` ditangkap lebih awal di web/index.html.
Future<bool> _prompt() async {
  final evt = (web.window as JSObject).getProperty<JSObject?>('__cocoInstallEvt'.toJS);
  if (evt == null) return false;
  evt.callMethod('prompt'.toJS);
  final choice = await (evt.getProperty<JSPromise<JSObject>>('userChoice'.toJS)).toDart;
  (web.window as JSObject).setProperty('__cocoInstallEvt'.toJS, null);
  return choice.getProperty<JSString?>('outcome'.toJS)?.toDart == 'accepted';
}
