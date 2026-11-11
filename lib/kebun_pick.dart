// Pemilih kebun bersama: SATU tampilan untuk Peta kebun, Kunjungan kebun, GAP, dan
// tugas DOP (owner 2026-11-11: "disamain semua sesuai yg kayak di menu Peta kebun").
// Pola = daftar Peta kebun: cari, jumlah + "urut dari yang terdekat", titik warna
// stream, kode tebal, petani · kampung, jarak di kanan.
import 'package:flutter/material.dart';

import 'kebun_geo.dart';
import 'kebun_map_page.dart' show fmtDist, streamColor;
import 'main.dart' show DraftStore;
import 'polygon_editor.dart' show LocationSource;
import 'theme.dart';

class KebunPickItem {
  const KebunPickItem({required this.id, required this.code, this.sub = '', this.stream = '', this.note = '',
      this.why = ''});
  /// Dari label `KODE · petani · kampung` (format data kebun HP).
  factory KebunPickItem.fromLabel(String id, String label, {String stream = '', String note = '', String why = ''}) {
    final i = label.indexOf(' · ');
    return KebunPickItem(id: id, code: i < 0 ? label : label.substring(0, i), sub: i < 0 ? '' : label.substring(i + 3),
        stream: stream, note: note, why: why);
  }
  final String id, code;
  /// petani · kampung.
  final String sub;
  final String stream;
  /// Info tambahan baris kedua (mis. jenis GAP).
  final String note;
  /// Alasan tidak bisa dipilih ('' = bisa).
  final String why;
}

/// Jarak user ke tiap kebun (meter) dari batas kebun yang sudah diunduh. Kosong bila
/// lokasi/batas tidak ada (daftar tetap urut kode).
Future<Map<String, double>> kebunDistances(DraftStore store, int userId, LocationSource? loc) async {
  try {
    final (all, _) = await readKebunGeo(store, userId);
    if (all.isEmpty) return const {};
    final f = await (loc ?? fieldLocation).current();
    return {
      for (final k in all) k.id: ?distanceToKebun(f.lat, f.lng, k),
    };
  } catch (_) {
    return const {};
  }
}

/// Buka pemilih kebun (bottom sheet). Mengembalikan id kebun atau null.
Future<String?> pickKebun(BuildContext context, {required List<KebunPickItem> items, String title = '',
    Map<String, double?> dist = const {}, Future<Map<String, double>>? distances, String scopeNote = '',
    String Function(String id)? rowKey, Key queryKey = const Key('kebunQuery')}) =>
  showModalBottomSheet<String>(context: context, isScrollControlled: true, builder: (_) => KebunPickSheet(
      items: items, title: title, dist: dist, distances: distances, scopeNote: scopeNote, rowKey: rowKey, queryKey: queryKey));

class KebunPickSheet extends StatefulWidget {
  const KebunPickSheet({super.key, required this.items, this.title = '', this.dist = const {}, this.distances,
      this.scopeNote = '', this.rowKey, this.queryKey = const Key('kebunQuery')});
  final List<KebunPickItem> items;
  final String title;
  final Map<String, double?> dist;
  /// Jarak yang datang belakangan (GPS); daftar diurut ulang saat tiba.
  final Future<Map<String, double>>? distances;
  /// Tambahan teks baris jumlah (mis. " · kampung saya").
  final String scopeNote;
  final String Function(String id)? rowKey;
  final Key queryKey;
  @override
  State<KebunPickSheet> createState() => _KebunPickSheetState();
}

class _KebunPickSheetState extends State<KebunPickSheet> {
  String _q = '';
  late Map<String, double?> _dist = widget.dist;

  @override
  void initState() {
    super.initState();
    widget.distances?.then((d) { if (mounted && d.isNotEmpty) setState(() => _dist = {..._dist, ...d}); });
  }

  @override
  Widget build(BuildContext context) {
    final ql = _q.trim().toLowerCase();
    final rows = [
      for (final k in widget.items)
        if (ql.isEmpty || k.code.toLowerCase().contains(ql) || k.sub.toLowerCase().contains(ql)) k,
    ];
    final near = rows.any((k) => _dist[k.id] != null);
    rows.sort((a, b) {
      final da = _dist[a.id], db = _dist[b.id];
      if (da != null && db != null) return da.compareTo(db);
      if (da != null) return -1;
      if (db != null) return 1;
      return a.code.compareTo(b.code);
    });
    return SafeArea(child: SizedBox(height: MediaQuery.of(context).size.height * .8, child: Column(children: [
      if (widget.title.isNotEmpty)
        Padding(padding: const EdgeInsets.fromLTRB(16, 14, 16, 0), child: Align(alignment: Alignment.centerLeft,
            child: Text(widget.title, style: const TextStyle(fontSize: 16, fontWeight: FontWeight.w800, color: KC.text)))),
      Padding(padding: const EdgeInsets.fromLTRB(16, 14, 16, 8), child: TextField(
        key: widget.queryKey,
        decoration: const InputDecoration(prefixIcon: Icon(Icons.search), hintText: 'Cari kode kebun, petani, kampung', isDense: true),
        onChanged: (v) => setState(() => _q = v),
      )),
      Padding(padding: const EdgeInsets.fromLTRB(16, 0, 16, 6), child: Align(alignment: Alignment.centerLeft, child: Text(
          '${rows.length} kebun${near ? ' · urut dari yang terdekat' : ''}${widget.scopeNote}',
          style: const TextStyle(fontSize: 12, color: KC.text2)))),
      Expanded(child: rows.isEmpty
          ? const Center(child: Text('Tidak ada kebun yang cocok.', style: TextStyle(color: KC.muted)))
          : ListView.separated(
              key: const Key('kebunListView'),
              itemCount: rows.length, separatorBuilder: (_, _) => const Divider(height: 1),
              itemBuilder: (_, i) {
                final k = rows[i], d = _dist[k.id];
                final line2 = [k.sub, k.note, k.why].where((s) => s.isNotEmpty).join(' · ');
                return ListTile(
                  key: Key(widget.rowKey?.call(k.id) ?? 'kebunRow_${k.id}'), dense: true, enabled: k.why.isEmpty,
                  leading: CircleAvatar(radius: 7, backgroundColor: streamColor(k.stream)),
                  title: Text(k.code, style: const TextStyle(fontWeight: FontWeight.w700)),
                  subtitle: line2.isEmpty ? null : Text(line2),
                  trailing: d == null ? null : Text(d == 0 ? 'di sini' : fmtDist(d),
                      style: const TextStyle(fontSize: 12.5, fontWeight: FontWeight.w700, color: KC.blue)),
                  onTap: () => Navigator.pop(context, k.id),
                );
              },
            )),
    ])));
  }
}
