import 'package:flutter_secure_storage/flutter_secure_storage.dart';

import 'main.dart' show DraftStore;

/// Android: draft, sesi, outbox, dan data kerja di secure storage (Keystore).
/// Pasangan web: draft_store_web.dart.
DraftStore platformDraftStore() => const SecureDraftStore();

class SecureDraftStore implements DraftStore {
  const SecureDraftStore();
  static const _storage = FlutterSecureStorage();
  String _key(String owner) => 'local_acquisition_draft:$owner';
  @override
  Future<String?> read(String owner) => _storage.read(key: _key(owner));
  @override
  Future<void> write(String owner, String value) =>
      _storage.write(key: _key(owner), value: value);
}
