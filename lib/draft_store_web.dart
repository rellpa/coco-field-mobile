import 'dart:async';
import 'dart:js_interop';

import 'package:web/web.dart' as web;

import 'main.dart' show DraftStore;

/// Web (PWA): draft, sesi, outbox, dan data kerja di IndexedDB `coco_kv`.
/// Tidak memakai localStorage karena batasnya ±5 MB (data kerja + draft bisa
/// melewati itu). Keputusan owner 2026-11-04: token boleh disimpan di browser
/// supaya bisa offline (tidak setara Keystore Android).
/// Minta penyimpanan persisten supaya tidak mudah dihapus browser.
DraftStore platformDraftStore() {
  web.window.navigator.storage.persist();
  return const IdbDraftStore();
}

/// Batas waktu satu operasi IndexedDB.
///
/// **Jangan dihapus.** IndexedDB tidak punya timeout bawaan: kalau sebuah koneksi
/// diblokir versi lain atau transaksi tidak pernah ditutup, `oncomplete`/`onerror`
/// tidak pernah dipanggil dan `Completer` menggantung **selamanya**. Akibatnya
/// layar tampak "loading terus" tanpa penjelasan, baik online maupun offline.
/// Dengan penjaga ini kegagalan menjadi [StateError] yang bisa ditangkap pemanggil.
const _opTimeout = Duration(seconds: 15);

class IdbDraftStore implements DraftStore {
  const IdbDraftStore();
  static const _db = 'coco_kv', _store = 'kv';
  static Future<web.IDBDatabase>? _open;

  static Future<T> _guard<T>(Future<T> f) => f.timeout(_opTimeout,
      onTimeout: () => throw StateError('Penyimpanan browser tidak menjawab (IndexedDB)'));

  static Future<T> _req<T extends JSAny?>(web.IDBRequest r) {
    final c = Completer<T>();
    r.onsuccess = ((web.Event _) {
      if (!c.isCompleted) c.complete(r.result as T);
    }).toJS;
    r.onerror = ((web.Event _) {
      if (!c.isCompleted) c.completeError(StateError('IndexedDB: ${r.error?.message}'));
    }).toJS;
    return _guard(c.future);
  }

  static Future<web.IDBDatabase> _dbf() => _open ??= () {
    final r = web.window.indexedDB.open(_db, 1);
    r.onupgradeneeded = ((web.Event _) {
      (r.result as web.IDBDatabase).createObjectStore(_store);
    }).toJS;
    // `blocked` = versi lain masih memegang koneksi. Tanpa penanganan ini tidak ada
    // `success` maupun `error` yang datang, jadi jangan biarkan menggantung.
    r.onblocked = ((web.Event _) {
      _open = null;
    }).toJS;
    return _guard(_req<web.IDBDatabase>(r)).catchError((Object e) {
      // Jangan simpan kegagalan: percobaan berikutnya harus membuka ulang.
      _open = null;
      throw e;
    });
  }();

  @override
  Future<String?> read(String owner) async {
    final db = await _dbf();
    final v = await _req<JSAny?>(db.transaction(_store.toJS, 'readonly').objectStore(_store).get(owner.toJS));
    return v == null ? null : (v as JSString).toDart;
  }

  @override
  Future<void> write(String owner, String value) async {
    final db = await _dbf();
    final t = db.transaction(_store.toJS, 'readwrite');
    t.objectStore(_store).put(value.toJS, owner.toJS);
    final c = Completer<void>();
    t.oncomplete = ((web.Event _) {
      if (!c.isCompleted) c.complete();
    }).toJS;
    t.onerror = ((web.Event _) {
      if (!c.isCompleted) c.completeError(StateError('Gagal menyimpan: ${t.error?.message}'));
    }).toJS;
    t.onabort = ((web.Event _) {
      if (!c.isCompleted) c.completeError(StateError('Penyimpanan browser penuh'));
    }).toJS;
    return _guard(c.future);
  }
}
