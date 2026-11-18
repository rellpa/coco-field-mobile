import 'package:flutter/material.dart';

import 'home_page.dart' show HomeSort, ItemKind, homeSortLabels;
import 'theme.dart';

/// Bar filter untuk daftar pengajuan: pilih jenis (semua / akuisisi / GAP / bundle) + urutan.
///
/// Kenapa dipisah dari `StatFilterCard`: chip angka di atas menjawab "berapa yang perlu tindakan",
/// bar ini menjawab "yang mana yang mau saya lihat". Dua pertanyaan berbeda, jadi dua kontrol —
/// kalau digabung, empat kotak angka harus menampung dua dimensi sekaligus.
///
/// Owner 2026-11-18: bundle digabung ke daftar pengajuan ("biar ga bingung"), jadi jenis perlu
/// bisa dipisah lagi supaya daftar tetap enak dinavigasi saat isinya banyak.
class PengajuanFilterBar extends StatelessWidget {
  const PengajuanFilterBar({
    super.key,
    required this.kind,
    required this.sort,
    required this.onKind,
    required this.onSort,
    this.counts = const {},
    this.showSort = true,
  });

  /// `null` = semua jenis.
  final ItemKind? kind;
  final HomeSort sort;
  final ValueChanged<ItemKind?> onKind;
  final ValueChanged<HomeSort> onSort;

  /// Jumlah baris per jenis — supaya chip kosong (mis. belum ada bundle) tetap terbaca sebagai nol,
  /// bukan disembunyikan dan membuat petugas mengira filternya rusak.
  final Map<ItemKind, int> counts;

  final bool showSort;

  static const _labels = <ItemKind?, String>{
    null: 'Semua',
    ItemKind.akuisisi: 'Akuisisi',
    ItemKind.gap: 'GAP',
    ItemKind.bundle: 'Bundle',
  };

  @override
  Widget build(BuildContext context) => Row(
        children: [
          Expanded(
            child: SizedBox(
              height: 30,
              child: ListView(
                scrollDirection: Axis.horizontal,
                padding: EdgeInsets.zero,
                children: [
                  for (final e in _labels.entries) ...[
                    _chip(
                      key: Key('kind-${e.key?.name ?? 'semua'}'),
                      label: e.value,
                      n: e.key == null ? null : counts[e.key],
                      on: kind == e.key,
                      onTap: () => onKind(e.key),
                    ),
                    const SizedBox(width: 6),
                  ],
                ],
              ),
            ),
          ),
          if (showSort) _sortButton(context),
        ],
      );

  Widget _chip({
    required Key key,
    required String label,
    required int? n,
    required bool on,
    required VoidCallback onTap,
  }) =>
      GestureDetector(
        key: key,
        onTap: onTap,
        child: Container(
          padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 5),
          decoration: BoxDecoration(
            color: on ? KC.green : Colors.white,
            borderRadius: BorderRadius.circular(99),
            border: Border.all(color: on ? KC.green : KC.border2),
          ),
          child: Row(mainAxisSize: MainAxisSize.min, children: [
            Text(
              label,
              style: TextStyle(
                fontSize: 11.5,
                fontWeight: FontWeight.w700,
                color: on ? Colors.white : KC.text2,
              ),
            ),
            if (n != null && n > 0) ...[
              const SizedBox(width: 4),
              Text(
                '$n',
                style: TextStyle(
                  fontSize: 11,
                  fontWeight: FontWeight.w800,
                  color: on ? Colors.white70 : KC.faint,
                ),
              ),
            ],
          ]),
        ),
      );

  Widget _sortButton(BuildContext context) => PopupMenuButton<HomeSort>(
        key: const Key('sortMenu'),
        initialValue: sort,
        onSelected: onSort,
        tooltip: 'Urutkan',
        position: PopupMenuPosition.under,
        itemBuilder: (_) => [
          for (final e in homeSortLabels.entries)
            PopupMenuItem(
              key: Key('sort-${e.key.name}'),
              value: e.key,
              child: Row(children: [
                Icon(
                  e.key == sort ? Icons.check : Icons.remove,
                  size: 15,
                  color: e.key == sort ? KC.green : Colors.transparent,
                ),
                const SizedBox(width: 7),
                Text(e.value, style: const TextStyle(fontSize: 13)),
              ]),
            ),
        ],
        child: Container(
          margin: const EdgeInsets.only(left: 6),
          padding: const EdgeInsets.symmetric(horizontal: 9, vertical: 5),
          decoration: BoxDecoration(
            color: KC.greenSoft,
            borderRadius: BorderRadius.circular(99),
          ),
          child: Row(mainAxisSize: MainAxisSize.min, children: [
            const Icon(Icons.swap_vert, size: 13, color: KC.green),
            const SizedBox(width: 3),
            Text(
              homeSortLabels[sort]!,
              style: const TextStyle(fontSize: 11, fontWeight: FontWeight.w700, color: KC.green),
            ),
          ]),
        ),
      );
}
