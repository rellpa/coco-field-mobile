import 'dart:io';
import 'dart:typed_data';

import 'package:path_provider/path_provider.dart';

import 'acquisition_rules.dart' show uuidV4Pattern;
import 'evidence.dart';

/// Penyimpanan file evidence Android: folder privat app. Pasangan web:
/// evidence_store_web.dart (IndexedDB).
class AppDirEvidenceStore implements EvidenceStore {
  /// [folder] memisahkan ruang lampiran per jenis draft (akuisisi vs GAP),
  /// supaya pembersihan yatim satu halaman tidak menghapus milik halaman lain.
  const AppDirEvidenceStore({this.folder = 'evidence'});
  final String folder;

  Future<Directory> _dir(String draftId) async {
    if (!uuidV4Pattern.hasMatch(draftId)) throw ArgumentError('draftId');
    final base = await getApplicationSupportDirectory();
    return Directory('${base.path}/$folder/$draftId').create(recursive: true);
  }

  @override
  Future<void> put(String draftId, EvidenceFile f, Uint8List bytes) async {
    final d = await _dir(draftId);
    final tmp = File('${d.path}/${f.storedName}.part');
    await tmp.writeAsBytes(bytes, flush: true);
    await tmp.rename('${d.path}/${f.storedName}');
  }

  @override
  Future<Uint8List?> read(String draftId, EvidenceFile f) async {
    final file = File('${(await _dir(draftId)).path}/${f.storedName}');
    return await file.exists() ? file.readAsBytes() : null;
  }

  Future<void> discardPending(String draftId, EvidenceFile file) async {
    final dir = await _dir(draftId);
    final target = File('${dir.path}/${file.storedName}');
    if (await target.exists()) await target.delete();
  }

  @override
  Future<void> prune(String draftId, Set<String> keepIds) async {
    final d = await _dir(draftId);
    await for (final e in d.list()) {
      if (e is! File) continue;
      final base = e.uri.pathSegments.last.split('.').first;
      if (!keepIds.contains(base)) await e.delete();
    }
  }

  @override
  Future<void> removeOrphans(Set<String> liveIds) async {
    final root = Directory('${(await getApplicationSupportDirectory()).path}/$folder');
    if (!await root.exists()) return;
    await for (final e in root.list()) {
      final name = e.uri.pathSegments.where((x) => x.isNotEmpty).last;
      // Hanya folder ber-ID UUID milik app yang boleh dihapus.
      if (e is Directory && uuidV4Pattern.hasMatch(name) && !liveIds.contains(name)) {
        await e.delete(recursive: true);
      }
    }
  }
}
