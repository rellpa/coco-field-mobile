import 'dart:typed_data';

import 'package:flutter/material.dart';

import 'evidence.dart';
import 'lookups.dart';
import 'theme.dart';

/// Komponen form v2 (mockup Stella s1): pill, label, tile pilihan, sheet
/// pilihan dengan cari, kalender tanam, stepper bernomor, ubin lampiran.

enum PillTone { neutral, ok, warn, bad, info }

/// Alasan daftar kebun kosong di HP, sama untuk GAP & Kunjungan.
/// (Daftar kebun tidak lagi dibatasi kampung akun; [kampungId] tidak dipakai.)
(String, String) noKebunText(String kampungId) =>
    ('Belum ada kebun di HP', 'Perbarui data dari beranda saat ada sinyal.');

/// Tampilan kosong standar (Tugas saya / Kunjungan / GAP).
class EmptyState extends StatelessWidget {
  const EmptyState({super.key, required this.icon, required this.title, required this.body, this.action});
  final IconData icon;
  final String title, body;
  final Widget? action;
  @override
  Widget build(BuildContext context) => Padding(
    padding: const EdgeInsets.fromLTRB(30, 40, 30, 30),
    child: Column(children: [
      Icon(icon, size: 44, color: const Color(0xFF9FD3B4)),
      const SizedBox(height: 8),
      Text(title, textAlign: TextAlign.center,
          style: const TextStyle(fontSize: 15, fontWeight: FontWeight.w700, color: KC.text)),
      const SizedBox(height: 6),
      Text(body, textAlign: TextAlign.center, style: const TextStyle(fontSize: 13, color: KC.muted)),
      if (action != null) ...[const SizedBox(height: 12), action!],
    ]),
  );
}

class Pill extends StatelessWidget {
  const Pill(this.text, {super.key, this.tone = PillTone.neutral, this.color});
  final String text;
  final PillTone tone;
  /// Warna khusus (mis. stream); latar dibuat pudar dari warna ini.
  final Color? color;
  @override
  Widget build(BuildContext context) {
    final (bg, fg) = color != null
        ? (color!.withValues(alpha: 0.12), color!)
        : switch (tone) {
            PillTone.ok => (KC.greenSoft, KC.green),
            PillTone.warn => (KC.warnSoft, KC.warn),
            PillTone.bad => (KC.errorSoft, KC.error),
            PillTone.info => (KC.blueSoft, KC.blue),
            PillTone.neutral => (const Color(0xFFF1F3F6), KC.text2),
          };
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 9, vertical: 3),
      decoration: BoxDecoration(color: bg, borderRadius: BorderRadius.circular(99)),
      child: Text(text, style: TextStyle(fontSize: 11.5, fontWeight: FontWeight.w600, color: fg)),
    );
  }
}

const streamColors = {
  'Development': Color(0xFF6B2FBE),
  'Preservation': Color(0xFF1F6FB2),
  'Rehabilitation': Color(0xFFD46B08),
};

/// Label field: tebal kecil, bintang merah untuk wajib, "(opsional)" abu.
class FieldLabel extends StatelessWidget {
  const FieldLabel(this.text, {super.key, this.required = false, this.optional = false});
  final String text;
  final bool required;
  final bool optional;
  @override
  Widget build(BuildContext context) => Padding(
        padding: const EdgeInsets.only(bottom: 6),
        child: Text.rich(TextSpan(
          style: const TextStyle(fontSize: 12.5, fontWeight: FontWeight.w600, color: KC.text2),
          children: [
            TextSpan(text: text),
            if (required) const TextSpan(text: ' *', style: TextStyle(color: KC.error)),
            if (optional) const TextSpan(text: ' (opsional)', style: TextStyle(fontWeight: FontWeight.w400, color: KC.muted)),
          ],
        )),
      );
}

class Hint extends StatelessWidget {
  const Hint(this.text, {super.key, this.color = KC.muted});
  final String text;
  final Color color;
  @override
  Widget build(BuildContext context) => Padding(
        padding: const EdgeInsets.only(top: 5),
        child: Text(text, style: TextStyle(fontSize: 12, color: color)),
      );
}

/// Satu blok field (label + isi + hint) dengan jarak bawah standar.
class FieldBlock extends StatelessWidget {
  const FieldBlock({super.key, required this.children});
  final List<Widget> children;
  @override
  Widget build(BuildContext context) => Padding(
        padding: const EdgeInsets.only(bottom: 14),
        child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: children),
      );
}

/// Tampilan "dropdown": kotak 48 px, isi/placeholder, ikon kanan.
class PickTile extends StatelessWidget {
  const PickTile({super.key, required this.placeholder, required this.onTap,
      this.value = '', this.sub = '', this.subColor = KC.muted,
      this.icon = Icons.expand_more, this.ok = false, this.error = false});
  final String placeholder;
  final String value;
  final String sub;
  final Color subColor;
  final IconData icon;
  final bool ok;
  final bool error;
  final VoidCallback? onTap;
  @override
  Widget build(BuildContext context) {
    final empty = value.isEmpty;
    return Material(
      color: Colors.white,
      shape: RoundedRectangleBorder(
        borderRadius: BorderRadius.circular(12),
        side: BorderSide(color: error ? KC.error : KC.border, width: 1.5),
      ),
      child: InkWell(
        borderRadius: BorderRadius.circular(12),
        onTap: onTap,
        child: ConstrainedBox(
          constraints: const BoxConstraints(minHeight: 48),
          child: Padding(
            padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 8),
            child: Row(children: [
              Expanded(child: Column(crossAxisAlignment: CrossAxisAlignment.start,
                  mainAxisSize: MainAxisSize.min, children: [
                Text(empty ? placeholder : value, maxLines: 2, overflow: TextOverflow.ellipsis,
                    style: TextStyle(fontSize: 15, color: empty ? KC.faint : KC.text,
                        fontWeight: sub.isNotEmpty && !empty ? FontWeight.w700 : FontWeight.w400)),
                if (sub.isNotEmpty && !empty)
                  Text(sub, maxLines: 2, overflow: TextOverflow.ellipsis,
                      style: TextStyle(fontSize: 12, color: subColor)),
              ])),
              if (ok) const Padding(padding: EdgeInsets.only(right: 4),
                  child: Icon(Icons.check_circle_outline, size: 18, color: KC.green)),
              Icon(icon, size: 20, color: KC.muted),
            ]),
          ),
        ),
      ),
    );
  }
}

/// Kerangka bottom sheet: pegangan, judul + Tutup, isi.
class SheetFrame extends StatelessWidget {
  const SheetFrame({super.key, required this.title, required this.child, this.tall = true});
  final String title;
  final Widget child;
  final bool tall;
  @override
  Widget build(BuildContext context) {
    final h = MediaQuery.sizeOf(context).height;
    return Padding(
      padding: EdgeInsets.only(bottom: MediaQuery.viewInsetsOf(context).bottom),
      child: ConstrainedBox(
        constraints: BoxConstraints(maxHeight: h * 0.85, minHeight: tall ? h * 0.6 : 0),
        child: Column(mainAxisSize: MainAxisSize.min, children: [
          Container(width: 42, height: 5, margin: const EdgeInsets.only(top: 8, bottom: 4),
              decoration: BoxDecoration(color: const Color(0xFFCBD2DC), borderRadius: BorderRadius.circular(3))),
          Padding(
            padding: const EdgeInsets.fromLTRB(16, 4, 8, 6),
            child: Row(children: [
              Expanded(child: Text(title, style: const TextStyle(fontSize: 16, fontWeight: FontWeight.w700))),
              TextButton(onPressed: () => Navigator.pop(context), child: const Text('Tutup')),
            ]),
          ),
          Flexible(child: child),
        ]),
      ),
    );
  }
}

Future<T?> showKSheet<T>(BuildContext context, WidgetBuilder builder) => showModalBottomSheet<T>(
      context: context,
      isScrollControlled: true,
      useSafeArea: true,
      backgroundColor: Colors.white,
      shape: const RoundedRectangleBorder(borderRadius: BorderRadius.vertical(top: Radius.circular(22))),
      builder: builder,
    );

/// Sheet pilih satu item. Kolom cari muncul kalau item > 8 atau [search]
/// dipakai. [footer] dipanggil dengan teks cari (mis. tombol tambah baru).
class PickSheet extends StatefulWidget {
  const PickSheet({super.key, required this.title, required this.search,
      this.selectedId = '', this.hintText = 'Cari', this.emptyText = 'Tidak ada yang cocok',
      this.showSearch = true, this.footer, this.extra, this.keyPrefix = 'opt'});
  final String title;
  final List<LookupItem> Function(String q) search;
  final String selectedId;
  final String hintText;
  final String emptyText;
  final bool showSearch;
  final String keyPrefix;
  final Widget Function(BuildContext context, String q)? footer;
  /// Isi tambahan di atas daftar (mis. hasil server).
  final Widget Function(BuildContext context, String q)? extra;
  @override
  State<PickSheet> createState() => _PickSheetState();
}

class _PickSheetState extends State<PickSheet> {
  String _q = '';
  @override
  Widget build(BuildContext context) {
    final rows = widget.search(_q);
    return SheetFrame(
      title: widget.title,
      tall: widget.showSearch,
      child: Column(mainAxisSize: MainAxisSize.min, children: [
        if (widget.showSearch)
          Padding(
            padding: const EdgeInsets.fromLTRB(16, 0, 16, 10),
            child: TextField(
              key: const Key('sheetSearch'),
              autofocus: false,
              onChanged: (v) => setState(() => _q = v),
              decoration: InputDecoration(hintText: widget.hintText,
                  prefixIcon: const Icon(Icons.search, color: KC.faint)),
            ),
          ),
        ?widget.extra?.call(context, _q),
        Flexible(
          child: rows.isEmpty
              ? Padding(padding: const EdgeInsets.fromLTRB(18, 16, 18, 16),
                  child: Text(widget.emptyText, key: const Key('sheetEmpty'),
                      style: const TextStyle(fontSize: 14, color: KC.text2)))
              : ListView.separated(
                  shrinkWrap: true,
                  itemCount: rows.length,
                  separatorBuilder: (_, _) => const Divider(height: 1, color: KC.border2),
                  itemBuilder: (c, i) {
                    final r = rows[i];
                    final on = r.id == widget.selectedId;
                    final sub = [if (r.hint.isNotEmpty) r.hint, if (r.code.isNotEmpty && r.code != r.label) r.code]
                        .join(' · ');
                    return ListTile(
                      key: Key('${widget.keyPrefix}-${r.id}'),
                      contentPadding: const EdgeInsets.symmetric(horizontal: 18),
                      title: Text(r.label, style: TextStyle(fontSize: 15,
                          fontWeight: on ? FontWeight.w700 : FontWeight.w400, color: on ? KC.green : KC.text)),
                      subtitle: sub.isEmpty ? null : Text(sub, style: const TextStyle(fontSize: 12, color: KC.muted)),
                      trailing: on ? const Icon(Icons.check, color: KC.green) : null,
                      onTap: () => Navigator.pop(c, r),
                    );
                  },
                ),
        ),
        if (widget.footer != null)
          Container(
            decoration: const BoxDecoration(border: Border(top: BorderSide(color: KC.border2))),
            padding: const EdgeInsets.fromLTRB(16, 10, 16, 12),
            child: widget.footer!(context, _q),
          ),
      ]),
    );
  }
}

const bulanId = ['Januari', 'Februari', 'Maret', 'April', 'Mei', 'Juni', 'Juli', 'Agustus',
  'September', 'Oktober', 'November', 'Desember'];

/// Teks tampilan untuk nilai tahun tanam tersimpan (`2023` / `2023-03-14`).
String tanamDisplay(String v) {
  final s = v.trim();
  if (RegExp(r'^\d{4}$').hasMatch(s)) return 'Tahun $s';
  final m = RegExp(r'^(\d{4})-(\d{2})-(\d{2})$').firstMatch(s);
  if (m != null) {
    final mo = int.parse(m[2]!);
    if (mo >= 1 && mo <= 12) return '${int.parse(m[3]!)} ${bulanId[mo - 1]} ${m[1]}';
  }
  return s;
}

/// Kalender tanam: tab "Tanggal lengkap" / "Hanya tahun". Masa depan
/// dikunci. Hasil: `yyyy-mm-dd` atau `yyyy`.
class TanamSheet extends StatefulWidget {
  const TanamSheet({super.key, required this.value, required this.today});
  final String value;
  final DateTime today;
  @override
  State<TanamSheet> createState() => _TanamSheetState();
}

class _TanamSheetState extends State<TanamSheet> {
  late bool _yearOnly = RegExp(r'^\d{4}$').hasMatch(widget.value.trim());
  late DateTime _month;
  DateTime? _sel;

  @override
  void initState() {
    super.initState();
    final m = RegExp(r'^(\d{4})-(\d{2})-(\d{2})$').firstMatch(widget.value.trim());
    if (m != null) _sel = DateTime(int.parse(m[1]!), int.parse(m[2]!), int.parse(m[3]!));
    final base = _sel ?? widget.today;
    _month = DateTime(base.year, base.month);
  }

  String _iso(DateTime d) =>
      '${d.year}-${d.month.toString().padLeft(2, '0')}-${d.day.toString().padLeft(2, '0')}';

  Widget _tabs() => Container(
        margin: const EdgeInsets.fromLTRB(16, 0, 16, 12),
        padding: const EdgeInsets.all(4),
        decoration: BoxDecoration(color: const Color(0xFFF1F3F6), borderRadius: BorderRadius.circular(12)),
        child: Row(children: [
          for (final (yo, label) in const [(false, 'Tanggal lengkap'), (true, 'Hanya tahun')])
            Expanded(child: GestureDetector(
              key: Key(yo ? 'tanamModeYear' : 'tanamModeDate'),
              onTap: () => setState(() => _yearOnly = yo),
              child: AnimatedContainer(
                duration: const Duration(milliseconds: 150),
                height: 36,
                alignment: Alignment.center,
                decoration: BoxDecoration(
                  color: _yearOnly == yo ? Colors.white : Colors.transparent,
                  borderRadius: BorderRadius.circular(9),
                  boxShadow: _yearOnly == yo
                      ? const [BoxShadow(color: Color(0x1F000000), blurRadius: 3, offset: Offset(0, 1))] : null,
                ),
                child: Text(label, style: TextStyle(fontSize: 13.5, fontWeight: FontWeight.w600,
                    color: _yearOnly == yo ? KC.green : KC.text2)),
              ),
            )),
        ]),
      );

  Widget _years() {
    final now = widget.today.year;
    final sel = widget.value.trim();
    return Column(mainAxisSize: MainAxisSize.min, crossAxisAlignment: CrossAxisAlignment.stretch, children: [
      const Padding(padding: EdgeInsets.fromLTRB(18, 0, 18, 8),
          child: Text('Dipakai kalau hanya tahunnya yang diketahui. Perkiraan stream dihitung dari 1 Januari tahun tersebut.',
              style: TextStyle(fontSize: 12, color: KC.muted))),
      Flexible(child: GridView.count(
        shrinkWrap: true,
        crossAxisCount: 4, mainAxisSpacing: 8, crossAxisSpacing: 8, childAspectRatio: 1.9,
        padding: const EdgeInsets.symmetric(horizontal: 16),
        children: [
          for (var y = now; y > now - 40; y--)
            OutlinedButton(
              key: Key('year-$y'),
              style: OutlinedButton.styleFrom(
                padding: EdgeInsets.zero, minimumSize: const Size(0, 40),
                backgroundColor: '$y' == sel ? KC.green : Colors.white,
                foregroundColor: '$y' == sel ? Colors.white : KC.text,
                side: BorderSide(color: '$y' == sel ? KC.green : KC.border, width: 1.5),
                shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(10)),
              ),
              onPressed: () => Navigator.pop(context, '$y'),
              child: Text('$y', style: const TextStyle(fontWeight: FontWeight.w600)),
            ),
        ],
      )),
    ]);
  }

  Widget _calendar() {
    final t = widget.today;
    final today = DateTime(t.year, t.month, t.day);
    final first = DateTime(_month.year, _month.month, 1);
    final lead = (first.weekday + 6) % 7; // Senin = 0
    final days = DateTime(_month.year, _month.month + 1, 0).day;
    final nextOk = !DateTime(_month.year, _month.month + 1, 1).isAfter(today);
    final years = [for (var y = t.year; y > t.year - 40; y--) y];
    return Column(mainAxisSize: MainAxisSize.min, children: [
      Padding(
        padding: const EdgeInsets.fromLTRB(8, 0, 8, 6),
        child: Row(children: [
          IconButton(key: const Key('monthPrev'), icon: const Icon(Icons.chevron_left),
              onPressed: () => setState(() => _month = DateTime(_month.year, _month.month - 1))),
          Expanded(flex: 14, child: KDropdown<int>(
            key: const Key('monthPick'),
            value: _month.month,
            items: [for (var i = 1; i <= 12; i++) (i, bulanId[i - 1])],
            onChanged: (m) => setState(() => _month = DateTime(_month.year, m)),
          )),
          const SizedBox(width: 6),
          Expanded(flex: 10, child: KDropdown<int>(
            key: const Key('yearPick'),
            value: years.contains(_month.year) ? _month.year : null,
            items: [for (final y in years) (y, '$y')],
            onChanged: (y) => setState(() => _month = DateTime(y, _month.month)),
          )),
          IconButton(key: const Key('monthNext'), icon: const Icon(Icons.chevron_right),
              onPressed: nextOk ? () => setState(() => _month = DateTime(_month.year, _month.month + 1)) : null),
        ]),
      ),
      Padding(
        padding: const EdgeInsets.symmetric(horizontal: 14),
        child: GridView.count(
          shrinkWrap: true,
          physics: const NeverScrollableScrollPhysics(),
          crossAxisCount: 7, mainAxisSpacing: 2, crossAxisSpacing: 2, childAspectRatio: 1.15,
          children: [
            for (final d in const ['Sn', 'Sl', 'Rb', 'Km', 'Jm', 'Sb', 'Mg'])
              Center(child: Text(d, style: const TextStyle(fontSize: 11.5, color: KC.muted, fontWeight: FontWeight.w600))),
            for (var i = 0; i < lead; i++) const SizedBox.shrink(),
            for (var d = 1; d <= days; d++) _day(DateTime(_month.year, _month.month, d), today),
          ],
        ),
      ),
    ]);
  }

  Widget _day(DateTime d, DateTime today) {
    final future = d.isAfter(today);
    final on = _sel != null && _sel == d;
    final isToday = d == today;
    return InkWell(
      key: Key('day-${_iso(d)}'),
      customBorder: const CircleBorder(),
      onTap: future ? null : () => Navigator.pop(context, _iso(d)),
      child: Container(
        alignment: Alignment.center,
        decoration: BoxDecoration(
          shape: BoxShape.circle,
          color: on ? KC.green : null,
          border: isToday && !on ? Border.all(color: KC.green, width: 1.5) : null,
        ),
        child: Text('${d.day}', style: TextStyle(fontSize: 14,
            fontWeight: on ? FontWeight.w700 : FontWeight.w400,
            color: on ? Colors.white : future ? const Color(0xFFC9D0D9) : isToday ? KC.green : KC.text)),
      ),
    );
  }

  @override
  Widget build(BuildContext context) => SheetFrame(
        title: 'Tanggal tanam',
        tall: false,
        child: SingleChildScrollView(child: Column(mainAxisSize: MainAxisSize.min, children: [
          _tabs(),
          if (_yearOnly) _years() else _calendar(),
          const Padding(padding: EdgeInsets.fromLTRB(18, 12, 18, 12),
              child: Align(alignment: Alignment.centerLeft,
                  child: Text('Tanggal setelah hari ini tidak bisa dipilih.',
                      style: TextStyle(fontSize: 12, color: KC.muted)))),
        ])),
      );
}

/// Stepper lingkaran bernomor (opsi B). Status: ok (centang), warn (!),
/// kosong (angka). Lingkaran bisa diketuk.
enum StepState2 { none, ok, warn }

class KStepper extends StatelessWidget {
  const KStepper({super.key, required this.labels, required this.states, required this.current, required this.onTap,
      this.ids});
  final List<String> labels;
  /// Id langkah untuk key `step-<id>` (default indeks).
  final List<String>? ids;
  final List<StepState2> states;
  final int current;
  final ValueChanged<int> onTap;

  bool _okLine(int a, int b) => states[a] == StepState2.ok && states[b] == StepState2.ok;

  @override
  Widget build(BuildContext context) {
    final n = labels.length;
    return Container(
      color: Colors.white,
      padding: const EdgeInsets.fromLTRB(6, 12, 6, 10),
      child: n <= 5
          ? Row(crossAxisAlignment: CrossAxisAlignment.start, children: [
              for (var j = 0; j < n; j++) Expanded(child: _cell(j, n)),
            ])
          // Banyak langkah (Kunjungan kebun): lebar tetap + geser.
          : SingleChildScrollView(scrollDirection: Axis.horizontal, child: Row(
              crossAxisAlignment: CrossAxisAlignment.start, children: [
                for (var j = 0; j < n; j++) SizedBox(width: 68, child: _cell(j, n)),
              ])),
    );
  }

  Widget _cell(int j, int n) {
    final st = states[j];
    final on = j == current;
    final (bg, border, fg) = switch (st) {
      StepState2.ok => (KC.green, KC.green, Colors.white),
      StepState2.warn => (KC.warnSoft, const Color(0xFFE9C25B), KC.warn),
      StepState2.none => (Colors.white, on ? KC.green : KC.line, on ? KC.green : KC.muted),
    };
    Widget half(bool show, bool ok) => Expanded(child: Container(height: 2,
        color: show ? (ok ? KC.green : KC.line) : Colors.transparent));
    return Semantics(
      button: true,
      label: 'Langkah ${j + 1} ${labels[j]}',
      child: InkWell(
        key: Key('step-${ids?[j] ?? j}'),
        borderRadius: BorderRadius.circular(8),
        onTap: () => onTap(j),
        child: Column(children: [
          SizedBox(height: 30, child: Stack(alignment: Alignment.center, children: [
            // garis penghubung menerus dari tengah sel ke tengah sel tetangga
            Row(children: [half(j > 0, j > 0 && _okLine(j - 1, j)), half(j < n - 1, j < n - 1 && _okLine(j, j + 1))]),
            Container(
              width: 30, height: 30,
              alignment: Alignment.center,
              decoration: BoxDecoration(
                shape: BoxShape.circle, color: bg,
                border: Border.all(color: border, width: 2),
                boxShadow: on ? const [BoxShadow(color: KC.greenSoft, spreadRadius: 4)] : null,
              ),
              child: st == StepState2.ok
                  ? const Icon(Icons.check, size: 16, color: Colors.white)
                  : Text(st == StepState2.warn ? '!' : '${j + 1}',
                      style: TextStyle(fontSize: 13, fontWeight: FontWeight.w700, color: fg)),
            ),
          ])),
          const SizedBox(height: 5),
          Text(labels[j], style: TextStyle(fontSize: 11,
              color: on ? KC.green : KC.muted, fontWeight: on ? FontWeight.w700 : FontWeight.w500)),
        ]),
      ),
    );
  }
}

/// Kartu putih membulat di atas latar abu.
class FormCard extends StatelessWidget {
  const FormCard({super.key, required this.child, this.padding = const EdgeInsets.fromLTRB(16, 16, 16, 4)});
  final Widget child;
  final EdgeInsets padding;
  @override
  Widget build(BuildContext context) => Container(
        margin: const EdgeInsets.fromLTRB(14, 12, 14, 0),
        padding: padding,
        decoration: BoxDecoration(color: Colors.white, borderRadius: BorderRadius.circular(16),
            border: Border.all(color: KC.border2)),
        child: child,
      );
}

/// Baris label–nilai di ringkasan.
class KvRow extends StatelessWidget {
  const KvRow(this.label, this.value, {super.key, this.trailing});
  final String label;
  final String value;
  final Widget? trailing;
  @override
  Widget build(BuildContext context) => Container(
        padding: const EdgeInsets.symmetric(vertical: 9),
        decoration: const BoxDecoration(border: Border(bottom: BorderSide(color: KC.border2))),
        child: Row(crossAxisAlignment: CrossAxisAlignment.start, children: [
          Text(label, style: const TextStyle(fontSize: 14, color: KC.muted)),
          const SizedBox(width: 10),
          Expanded(child: Wrap(alignment: WrapAlignment.end, spacing: 6, runSpacing: 4,
              crossAxisAlignment: WrapCrossAlignment.center, children: [
            Text(value, textAlign: TextAlign.right,
                style: const TextStyle(fontSize: 14, fontWeight: FontWeight.w700, color: KC.text)),
            ?trailing,
          ])),
        ]),
      );
}

/// Grid 3 kolom ubin persegi.
class TileGrid extends StatelessWidget {
  const TileGrid({super.key, required this.children});
  final List<Widget> children;
  @override
  Widget build(BuildContext context) => GridView.count(
        shrinkWrap: true,
        physics: const NeverScrollableScrollPhysics(),
        crossAxisCount: 3, mainAxisSpacing: 8, crossAxisSpacing: 8,
        children: children,
      );
}

/// Ubin file terisi: thumbnail gambar / label PDF, tombol lepas di pojok.
class FileTile extends StatefulWidget {
  const FileTile({super.key, required this.file, required this.caption, required this.bytes,
      required this.onTap, required this.onRemove, required this.removeTooltip, this.removeKey});
  final Key? removeKey;
  final EvidenceFile file;
  final String caption;
  final Future<Uint8List?> Function() bytes;
  final VoidCallback onTap;
  final VoidCallback? onRemove;
  final String removeTooltip;
  @override
  State<FileTile> createState() => _FileTileState();
}

class _FileTileState extends State<FileTile> {
  late Future<Uint8List?> _b = widget.file.isImage ? widget.bytes() : Future.value(null);
  @override
  void didUpdateWidget(covariant FileTile old) {
    super.didUpdateWidget(old);
    if (old.file.id != widget.file.id) _b = widget.file.isImage ? widget.bytes() : Future.value(null);
  }

  @override
  Widget build(BuildContext context) {
    final f = widget.file;
    return ClipRRect(
      borderRadius: BorderRadius.circular(12),
      child: Stack(fit: StackFit.expand, children: [
        Material(
          color: f.isImage ? const Color(0xFF6E8F5C) : const Color(0xFFF1F3F6),
          child: InkWell(
            onTap: widget.onTap,
            child: f.isImage
                ? FutureBuilder<Uint8List?>(
                    future: _b,
                    builder: (_, s) => s.data == null
                        ? const SizedBox.expand()
                        : Image.memory(s.data!, fit: BoxFit.cover, gaplessPlayback: true,
                            errorBuilder: (_, _, _) => const SizedBox.expand()))
                : const Center(child: Text('PDF',
                    style: TextStyle(fontWeight: FontWeight.w700, fontSize: 13, color: KC.text2))),
          ),
        ),
        Positioned(left: 0, right: 0, bottom: 0, child: IgnorePointer(child: Container(
          padding: const EdgeInsets.fromLTRB(6, 10, 6, 5),
          decoration: BoxDecoration(gradient: f.isImage
              ? const LinearGradient(begin: Alignment.topCenter, end: Alignment.bottomCenter,
                  colors: [Color(0x00000000), Color(0x99000000)]) : null),
          child: Text(widget.caption, maxLines: 1, overflow: TextOverflow.ellipsis,
              style: TextStyle(fontSize: 11, color: f.isImage ? Colors.white : KC.text2)),
        ))),
        Positioned(right: 3, top: 3, child: SizedBox(width: 28, height: 28, child: IconButton(
          key: widget.removeKey,
          tooltip: widget.removeTooltip,
          padding: EdgeInsets.zero,
          style: IconButton.styleFrom(backgroundColor: const Color(0x80000000), foregroundColor: Colors.white),
          icon: const Icon(Icons.close, size: 15),
          onPressed: widget.onRemove,
        ))),
      ]),
    );
  }
}

/// Ubin tambah: garis putus (ditiru dengan border tipis), ikon hijau + label.
class AddTile extends StatelessWidget {
  const AddTile({super.key, required this.icon, required this.label, required this.onPressed});
  final IconData icon;
  final String label;
  final VoidCallback? onPressed;
  @override
  Widget build(BuildContext context) => OutlinedButton(
        onPressed: onPressed,
        style: OutlinedButton.styleFrom(
          padding: const EdgeInsets.all(4),
          minimumSize: Size.zero,
          foregroundColor: KC.green,
          backgroundColor: Colors.white,
          side: const BorderSide(color: KC.line, width: 1.5),
          shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(12)),
        ),
        child: Column(mainAxisAlignment: MainAxisAlignment.center, children: [
          Icon(icon, size: 24),
          const SizedBox(height: 4),
          Text(label, textAlign: TextAlign.center, maxLines: 2,
              style: const TextStyle(fontSize: 12.5, fontWeight: FontWeight.w600)),
        ]),
      );
}

/// Baris slot dokumen (F1 · Daftar slot, owner 2026-11-04): ikon/thumbnail, nama
/// jenis, status file, tombol Foto & File (kosong) atau lepas (terisi).
class DocSlotRow extends StatelessWidget {
  const DocSlotRow({super.key, required this.code, required this.label, required this.icon,
      required this.busy, required this.onPick, this.file, this.bytes, this.onTap, this.onRemove,
      this.last = false});
  final String code;
  final String label;
  final IconData icon;
  final bool busy;
  final void Function(bool camera) onPick;
  final EvidenceFile? file;
  final Future<Uint8List?> Function()? bytes;
  final VoidCallback? onTap;
  final VoidCallback? onRemove;
  final bool last;

  static String size(int b) => b >= 1024 * 1024
      ? '${(b / 1024 / 1024).toStringAsFixed(1)} MB' : '${(b / 1024).ceil()} KB';

  Widget _lead() {
    final f = file;
    final box = BoxDecoration(borderRadius: BorderRadius.circular(10));
    if (f == null) {
      return Container(width: 44, height: 44, decoration: box.copyWith(color: KC.greenSoft),
          child: Icon(icon, size: 21, color: KC.green));
    }
    if (!f.isImage) {
      return Container(width: 44, height: 44, alignment: Alignment.center, decoration: box.copyWith(color: KC.errorSoft),
          child: const Text('PDF', style: TextStyle(fontSize: 11, fontWeight: FontWeight.w800, color: KC.error)));
    }
    return ClipRRect(borderRadius: BorderRadius.circular(10), child: SizedBox(width: 44, height: 44,
        child: ColoredBox(color: const Color(0xFF6E8F5C), child: _Thumb(id: f.id, bytes: bytes!))));
  }

  @override
  Widget build(BuildContext context) {
    final f = file;
    Widget btn(Key k, IconData ic, String l, bool cam) => OutlinedButton.icon(
          key: k, onPressed: busy ? null : () => onPick(cam),
          icon: Icon(ic, size: 17), label: Text(l),
          style: OutlinedButton.styleFrom(
            foregroundColor: KC.green, minimumSize: const Size(0, 36),
            padding: const EdgeInsets.symmetric(horizontal: 10),
            textStyle: const TextStyle(fontSize: 13, fontWeight: FontWeight.w700),
            side: const BorderSide(color: KC.line), shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(10)),
          ),
        );
    return Container(
      padding: const EdgeInsets.symmetric(vertical: 9),
      decoration: BoxDecoration(border: last ? null : const Border(bottom: BorderSide(color: KC.border2))),
      child: Row(crossAxisAlignment: f == null ? CrossAxisAlignment.start : CrossAxisAlignment.center, children: [
        InkWell(key: Key('doc-$code'), borderRadius: BorderRadius.circular(10), onTap: f == null ? null : onTap,
            child: _lead()),
        const SizedBox(width: 10),
        Expanded(child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
          Text(label, maxLines: 2, overflow: TextOverflow.ellipsis,
              style: const TextStyle(fontSize: 13.5, height: 1.25, fontWeight: FontWeight.w700, color: KC.text)),
          const SizedBox(height: 1),
          Text(f == null ? 'Belum ada' : '${f.name} · ${size(f.sizeBytes)}', maxLines: 1, overflow: TextOverflow.ellipsis,
              style: TextStyle(fontSize: 12, color: f == null ? KC.muted : KC.text2)),
          // Tombol di bawah nama supaya nama jenis dokumen tidak terpotong di layar kecil.
          if (f == null) Padding(padding: const EdgeInsets.only(top: 7), child: Row(children: [
            btn(Key('docCamera-$code'), Icons.photo_camera_outlined, 'Foto', true),
            const SizedBox(width: 8),
            btn(Key('docFile-$code'), Icons.attach_file, 'File', false),
          ])),
        ])),
        if (f != null) ...[
          const Icon(Icons.check_circle, size: 20, color: KC.green),
          IconButton(key: Key('docRemove-$code'), tooltip: 'Lepas $label', onPressed: onRemove,
              visualDensity: VisualDensity.compact, color: KC.muted, icon: const Icon(Icons.close, size: 20)),
        ],
      ]),
    );
  }
}

class _Thumb extends StatefulWidget {
  const _Thumb({required this.id, required this.bytes});
  final String id;
  final Future<Uint8List?> Function() bytes;
  @override
  State<_Thumb> createState() => _ThumbState();
}

class _ThumbState extends State<_Thumb> {
  late Future<Uint8List?> _b = widget.bytes();
  @override
  void didUpdateWidget(covariant _Thumb old) {
    super.didUpdateWidget(old);
    if (old.id != widget.id) _b = widget.bytes();
  }

  @override
  Widget build(BuildContext context) => FutureBuilder<Uint8List?>(
        future: _b,
        builder: (_, s) => s.data == null ? const SizedBox.expand()
            : Image.memory(s.data!, fit: BoxFit.cover, gaplessPlayback: true,
                errorBuilder: (_, _, _) => const SizedBox.expand()),
      );
}

/// Bar jumlah lampiran (mis. 2/8) di atas bagian foto & dokumen.
class FilesMeter extends StatelessWidget {
  const FilesMeter({super.key, required this.used, required this.max});
  final int used;
  final int max;
  @override
  Widget build(BuildContext context) => Row(children: [
        const Text('Total lampiran', style: TextStyle(fontSize: 12.5, fontWeight: FontWeight.w600, color: KC.text2)),
        const SizedBox(width: 10),
        Expanded(child: ClipRRect(borderRadius: BorderRadius.circular(3), child: LinearProgressIndicator(
            value: max == 0 ? 0 : used / max, minHeight: 6, backgroundColor: KC.border2,
            color: used >= max ? KC.warn : KC.green))),
        const SizedBox(width: 10),
        Text('$used/$max', style: const TextStyle(fontSize: 12.5, fontWeight: FontWeight.w700, color: KC.text2)),
      ]);
}

/// Dropdown terkontrol bergaya kotak isian (pengganti <select> di mockup).
class KDropdown<T> extends StatelessWidget {
  const KDropdown({super.key, required this.value, required this.items, required this.onChanged,
      this.hint = '', this.enabled = true});
  final T? value;
  final List<(T, String)> items;
  final ValueChanged<T> onChanged;
  final String hint;
  final bool enabled;
  @override
  Widget build(BuildContext context) => InputDecorator(
        decoration: const InputDecoration(contentPadding: EdgeInsets.symmetric(horizontal: 14, vertical: 2)),
        child: DropdownButtonHideUnderline(child: DropdownButton<T>(
          value: items.any((e) => e.$1 == value) ? value : null,
          isExpanded: true,
          icon: const Icon(Icons.expand_more, color: KC.muted),
          hint: Text(hint, style: const TextStyle(color: KC.faint, fontSize: 15)),
          style: const TextStyle(fontSize: 15, color: KC.text),
          borderRadius: BorderRadius.circular(12),
          items: [for (final (v, l) in items) DropdownMenuItem(value: v, child: Text(l, overflow: TextOverflow.ellipsis))],
          onChanged: enabled ? (v) { if (v != null) onChanged(v); } : null,
        )),
      );
}

/// Field tanggal (date picker) YYYY-MM-DD, maks [last].
class KDateField extends StatelessWidget {
  const KDateField({super.key, required this.value, required this.last, required this.onChanged, this.enabled = true, this.label = '',
      this.first});
  final String value, last, label;
  final String? first;
  final bool enabled;
  final ValueChanged<String> onChanged;
  @override
  Widget build(BuildContext context) => InkWell(
    onTap: !enabled ? null : () async {
      final l = DateTime.parse(last);
      final f0 = first == null ? DateTime(l.year - 3) : DateTime.parse(first!);
      final f = f0.isAfter(l) ? l : f0;
      final init = DateTime.tryParse(value) ?? l;
      final p = await showDatePicker(context: context, initialDate: init.isAfter(l) ? l : init.isBefore(f) ? f : init,
          firstDate: f, lastDate: l);
      if (p != null) {
        String two(int v) => v.toString().padLeft(2, '0');
        onChanged('${p.year}-${two(p.month)}-${two(p.day)}');
      }
    },
    child: InputDecorator(
      decoration: InputDecoration(labelText: label.isEmpty ? null : label, suffixIcon: const Icon(Icons.calendar_today_outlined)),
      child: Text(value.isEmpty ? 'Pilih tanggal' : value, style: TextStyle(color: value.isEmpty ? KC.faint : KC.text)),
    ),
  );
}
