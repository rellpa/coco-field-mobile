import 'dart:async';
import 'dart:js_interop';
import 'dart:typed_data';

import 'package:web/web.dart' as web;

import 'acquisition_rules.dart' show uuidV4Pattern;
import 'evidence.dart';

/// Penyimpanan file evidence web (PWA): IndexedDB `coco_evidence`, store `files`,
/// key `<folder>/<draftId>/<storedName>`. Pasangan Android: evidence_store_io.dart
/// (folder privat app). Semantik put/read/prune/removeOrphans sama.
class AppDirEvidenceStore implements EvidenceStore {
  const AppDirEvidenceStore({this.folder = 'evidence'});
  final String folder;

  static const _db = 'coco_evidence', _store = 'files';
  static Future<web.IDBDatabase>? _open;

  /// Lihat `IdbDraftStore._opTimeout`: IndexedDB tanpa batas waktu bisa menggantung
  /// selamanya (koneksi diblokir / transaksi tak pernah tutup) dan membuat upload
  /// evidence berhenti tanpa pesan apa pun.
  static const _opTimeout = Duration(seconds: 20);

  static Future<T> _guard<T>(Future<T> f) => f.timeout(_opTimeout,
      onTimeout: () => throw StateError('Penyimpanan file browser tidak menjawab (IndexedDB)'));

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
    r.onblocked = ((web.Event _) {
      _open = null;
    }).toJS;
    return _guard(_req<web.IDBDatabase>(r)).catchError((Object e) {
      _open = null;
      throw e;
    });
  }();

  static Future<void> _done(web.IDBTransaction t) {
    final c = Completer<void>();
    t.oncomplete = ((web.Event _) {
      if (!c.isCompleted) c.complete();
    }).toJS;
    t.onerror = ((web.Event _) {
      if (!c.isCompleted) c.completeError(StateError('IndexedDB: ${t.error?.message}'));
    }).toJS;
    t.onabort = ((web.Event _) {
      if (!c.isCompleted) c.completeError(StateError('IndexedDB dibatalkan (penyimpanan penuh?)'));
    }).toJS;
    return _guard(c.future);
  }

  String _prefix(String draftId) {
    if (!uuidV4Pattern.hasMatch(draftId)) throw ArgumentError('draftId');
    return '$folder/$draftId/';
  }

  /// Semua key berawalan [prefix] (rentang IDBKeyRange [prefix, prefix+'\uffff']).
  Future<List<String>> _keys(String prefix) async {
    final db = await _dbf();
    final s = db.transaction(_store.toJS, 'readonly').objectStore(_store);
    final range = web.IDBKeyRange.bound(prefix.toJS, '$prefix\uffff'.toJS);
    final res = await _req<JSArray<JSAny?>>(s.getAllKeys(range));
    return [for (final k in res.toDart) (k as JSString).toDart];
  }

  Future<void> _delete(List<String> keys) async {
    if (keys.isEmpty) return;
    final db = await _dbf();
    final t = db.transaction(_store.toJS, 'readwrite');
    final s = t.objectStore(_store);
    for (final k in keys) {
      s.delete(k.toJS);
    }
    await _done(t);
  }

  @override
  Future<void> put(String draftId, EvidenceFile f, Uint8List bytes) async {
    final db = await _dbf();
    final t = db.transaction(_store.toJS, 'readwrite');
    t.objectStore(_store).put(bytes.toJS, '${_prefix(draftId)}${f.storedName}'.toJS);
    await _done(t);
  }

  @override
  Future<Uint8List?> read(String draftId, EvidenceFile f) async {
    final db = await _dbf();
    final s = db.transaction(_store.toJS, 'readonly').objectStore(_store);
    final v = await _req<JSAny?>(s.get('${_prefix(draftId)}${f.storedName}'.toJS));
    return v == null ? null : (v as JSUint8Array).toDart;
  }

  Future<void> discardPending(String draftId, EvidenceFile file) =>
      _delete(['${_prefix(draftId)}${file.storedName}']);

  @override
  Future<void> prune(String draftId, Set<String> keepIds) async {
    final p = _prefix(draftId);
    final keys = await _keys(p);
    await _delete([for (final k in keys) if (!keepIds.contains(k.substring(p.length).split('.').first)) k]);
  }

  @override
  Future<void> removeOrphans(Set<String> liveIds) async {
    final keys = await _keys('$folder/');
    await _delete([
      for (final k in keys)
        if (k.split('/') case [_, final id, _] when uuidV4Pattern.hasMatch(id) && !liveIds.contains(id)) k,
    ]);
  }
}
