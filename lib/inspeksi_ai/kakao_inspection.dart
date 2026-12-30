import 'dart:math';
import 'package:crypto/crypto.dart';
import '../main.dart' show DraftStore;
import 'dart:typed_data';
import 'dart:ui' as ui;

import 'package:flutter/foundation.dart' show kDebugMode;
import 'package:flutter/material.dart';
import 'package:image_picker/image_picker.dart';

import '../server.dart';
import 'package:material_symbols_icons/symbols.dart';
import 'field_review.dart';
import 'field_ui.dart';

const inspectionBase = String.fromEnvironment('COCO_KAKAO_API');
const _usbUat = bool.fromEnvironment('COCO_KAKAO_USB_UAT');
const _inspectionPaper = FieldUI.paper;
const _inspectionForest = FieldUI.forest;
const _inspectionLine = FieldUI.line;
const _inspectionMarker = FieldUI.gold;
bool get inspectionEndpointConfigured =>
    inspectionEndpointAllowed(inspectionBase, usbUat: _usbUat);

bool inspectionEndpointAllowed(String address, {required bool usbUat}) {
  final endpoint = Uri.tryParse(address);
  if (endpoint == null ||
      endpoint.host.isEmpty ||
      endpoint.userInfo.isNotEmpty ||
      endpoint.hasQuery ||
      endpoint.hasFragment ||
      address.endsWith('/')) {
    return false;
  }
  return endpoint.scheme == 'https' ||
      (kDebugMode &&
          usbUat &&
          endpoint.scheme == 'http' &&
          endpoint.host == '127.0.0.1' &&
          endpoint.port == 18778 &&
          endpoint.path.isEmpty);
}

/// Reopen a pending job only for the same account, visit, server and image.
/// Store a fingerprint and UUID, never a copy of the photo or session token.
class PendingInspection {
  PendingInspection(this.store, int userId, String scope)
    : key = 'inspection:$userId:$inspectionBase:$scope';
  final DraftStore store;
  final String key;
  Future<String?> find(Uint8List bytes) async {
    final saved = await store.read(key);
    if (saved == null || !saved.startsWith('${sha256.convert(bytes)}:'))
      return null;
    final id = saved.split(':').last;
    return RegExp(r'^[0-9a-f]{8}(-[0-9a-f]{4}){3}-[0-9a-f]{12}$').hasMatch(id)
        ? id
        : null;
  }

  Future<void> save(Uint8List bytes, String id) =>
      store.write(key, '${sha256.convert(bytes)}:$id');
  Future<void> clear(String id) async {
    if ((await store.read(key))?.endsWith(':$id') == true)
      await store.write(key, '');
  }
}

class KakaoInspectionPage extends StatefulWidget {
  const KakaoInspectionPage({
    super.key,
    required this.api,
    this.transport,
    this.picker,
    this.startCamera,
    this.pending,
    this.plot,
    this.options = const [],
  });
  final bool? startCamera;
  final PendingInspection? pending;
  final String? plot;
  final List<PestChoice> options;
  final NocoApi api;
  final ApiTransport? transport;
  final ImagePicker? picker;

  @override
  State<KakaoInspectionPage> createState() => _KakaoInspectionPageState();
}

class _KakaoInspectionPageState extends State<KakaoInspectionPage> {
  late final String? _token = widget.api.token;
  late final ApiTransport _transport =
      widget.transport ??
      HttpApiTransport(inspectionBase, followRedirects: false);
  Uint8List? _photo;
  Size? _size;
  String? _request;
  String _error = '', _status = '';
  List<Map<String, dynamic>>? _detections;
  Map<String, dynamic>? _conclusion;
  int? _selectedDetection;
  bool _busy = false, _submitted = false;

  String? _model;
  bool _camera = false;
  @override
  void initState() {
    super.initState();
    final camera = widget.startCamera;
    if (camera != null)
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (mounted)
          _pickPhoto(camera ? ImageSource.camera : ImageSource.gallery);
      });
  }

  Future<void> _review(String indication) async {
    final selection = await Navigator.push<FieldFinding>(
      context,
      MaterialPageRoute(
        builder: (_) => FieldReview(
          indication: indication,
          options: widget.options,
          plot: widget.plot!,
          photo: _photo!,
          requestId: _request!,
          camera: _camera,
        ),
      ),
    );
    if (!mounted || selection == null) return;
    if (_token == null || widget.api.token != _token) {
      setState(() => _error = 'Sesi berubah. Buka kembali kunjungan.');
      return;
    }
    Navigator.pop(context, selection);
  }

  String get _session {
    if (_token == null || widget.api.token != _token)
      throw const ApiUnauthorized();
    return _token;
  }

  Map<String, dynamic> _response(
    ApiResponse response, {
    bool submitting = false,
  }) {
    _session; // Discard responses if the user logged out during the request.
    if (response.status == 401) throw const ApiUnauthorized();
    final body = response.body;
    if (inspectionRouteUnavailable(response)) {
      if (submitting) _submitted = false;
      throw const ApiException(
        503,
        'Layanan Analisis Kakao belum aktif di server uji. Coba lagi setelah layanan siap.',
      );
    }
    if (response.status >= 200 && response.status < 300 && body is Map) {
      return Map<String, dynamic>.from(body);
    }
    final message = body is Map ? body['detail'] : null;
    throw ApiException(
      response.status,
      message is String
          ? message
          : 'Server analisis belum tersedia. Coba lagi.',
    );
  }

  Future<void> _run(Future<void> Function() action) async {
    if (_busy) return;
    setState(() {
      _busy = true;
      _error = '';
    });
    try {
      await action();
    } on ApiException catch (error) {
      if (mounted)
        setState(() {
          _status = '';
          _error = error.status == 401
              ? 'Sesi habis. Kembali ke beranda dan masuk lagi.'
              : error.message;
        });
    } catch (_) {
      if (mounted)
        setState(() {
          _status = '';
          _error = 'Proses belum selesai. Coba lagi.';
        });
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  void _resetPhoto() {
    _model = null;
    _photo = null;
    _detections = null;
    _conclusion = null;
    _selectedDetection = null;
    _submitted = false;
    _status = '';
  }

  Future<void> _pickPhoto(ImageSource source) => _run(() async {
    if (_submitted && _detections == null) {
      final proceed = await showDialog<bool>(
        context: context,
        builder: (ctx) => AlertDialog(
          title: const Text('Ganti foto?'),
          content: const Text(
            'Hasil sebelumnya masih tertunda. Jika foto diganti, hasil itu tidak dapat diperiksa dari layar ini.',
          ),
          actions: [
            TextButton(
              onPressed: () => Navigator.pop(ctx, false),
              child: const Text('Kembali'),
            ),
            FilledButton(
              onPressed: () => Navigator.pop(ctx, true),
              child: const Text('Ganti foto'),
            ),
          ],
        ),
      );
      if (proceed != true || !mounted) return;
    }
    final selected = await (widget.picker ?? ImagePicker()).pickImage(
      source: source,
      maxWidth: 1280,
      maxHeight: 1280,
      imageQuality: 88,
    );
    if (selected == null || !mounted) return;
    if (await selected.length() > 16 * 1024 * 1024) {
      throw const ApiException(
        422,
        'Foto terlalu besar. Pilih foto yang lebih kecil.',
      );
    }
    final codec = await ui.instantiateImageCodec(await selected.readAsBytes());
    try {
      final frame = await codec.getNextFrame();
      final image = frame.image;
      try {
        if (max(image.width, image.height) > 1280) {
          throw const ApiException(
            422,
            'Foto terlalu besar. Pilih foto sampai 1280 piksel.',
          );
        }
        final raw = await image.toByteData(format: ui.ImageByteFormat.rawRgba);
        final issue = photoIssue(
          raw!.buffer.asUint8List(),
          image.width,
          image.height,
        );
        if (issue != null) throw ApiException(422, issue);
        final png = await image.toByteData(format: ui.ImageByteFormat.png);
        final bytes = png!.buffer.asUint8List();
        final previous = await widget.pending?.find(bytes);
        if (!mounted) return;
        setState(() {
          _resetPhoto();
          _photo = bytes;
          _size = Size(image.width.toDouble(), image.height.toDouble());
          _request = previous ?? _requestId();
          _submitted = previous != null;
          if (_submitted)
            _status = 'Foto ini pernah dikirim. Ketuk Periksa hasil.';
          _camera = source == ImageSource.camera;
        });
      } finally {
        image.dispose();
      }
    } finally {
      codec.dispose();
    }
  });

  Future<void> _analyze() => _run(() async {
    final path = 'v1/cfm/kakao/$_request';
    var reply = <String, dynamic>{};
    if (!_submitted) {
      setState(() => _status = 'Mengunggah foto…');
      final token = _session;
      await widget.pending?.save(_photo!, _request!);
      if (!mounted) return;
      _session;
      _submitted = true;
      final response = await _transport.upload(
        path,
        filename: 'buah.png',
        mime: 'image/png',
        bytes: _photo!,
        token: token,
      );
      if ([401, 403, 413, 422, 429].contains(response.status))
        _submitted = false;
      reply = _response(response, submitting: true);
    }
    for (var attempt = 0; attempt < 30; attempt++) {
      if (!mounted) return;
      if (reply.isEmpty) {
        final response = await _transport.send('GET', path, token: _session);
        final body = response.body;
        if (response.status == 404 &&
            body is Map &&
            body['detail'] == 'Pengiriman foto belum tercatat.') {
          _submitted = false;
        }
        reply = _response(response);
      }
      if (!mounted) return;
      switch (reply['status']) {
        case 'selesai':
          final result = reply['kesimpulan'];
          final score = result is Map ? result['persen'] : null;
          if (!validDetections(reply['deteksi']) ||
              (score != null &&
                  (score is! num ||
                      !score.isFinite ||
                      score < 0 ||
                      score > 100)) ||
              (reply['id'] != _request)) {
            throw const ApiException(
              502,
              'Hasil belum dapat dibaca. Ketuk Periksa hasil.',
            );
          }
          await widget.pending?.clear(_request!);
          if (!mounted) return;
          _session;
          _model = reply['model_versi']?.toString();
          setState(() {
            _detections =
                (reply['deteksi'] as List?)
                    ?.whereType<Map<String, dynamic>>()
                    .toList() ??
                [];
            _conclusion = result is Map<String, dynamic> ? result : null;
            _status = '';
          });
          return;
        case 'gagal':
          setState(() => _status = '');
          throw const ApiException(
            422,
            'Analisis gagal. Coba foto lain atau hubungi pengelola.',
          );
        case 'menunggu_model':
          setState(() => _status = '');
          throw const ApiException(
            503,
            'Model belum tersedia. Periksa lagi nanti.',
          );
        case 'antre':
          setState(() => _status = 'Foto masuk antrean.');
          break;
        case 'diproses':
          setState(() => _status = 'Model sedang menganalisis.');
          break;
        default:
          throw const ApiException(
            503,
            'Status server tidak dikenali. Periksa lagi.',
          );
      }
      reply = {};
      await Future<void>.delayed(const Duration(seconds: 2));
    }
    throw const ApiException(
      503,
      'Analisis belum selesai. Ketuk Periksa hasil.',
    );
  });

  @override
  Widget build(BuildContext context) => Theme(
    data: FieldUI.theme(context),
    child: Builder(builder: _screen),
  );

  Widget _screen(BuildContext context) {
    final theme = Theme.of(context);
    final colors = theme.colorScheme;
    final photo = _photo;
    final found = _detections;
    final result = _conclusion;
    final feedback = _error.isNotEmpty ? _error : _status;
    final unconfirmed = _error.startsWith('Penerimaan foto belum');
    final advice = result?['rekomendasi'];
    final score = result?['persen'];
    final objectName = found != null && found.length == 1
        ? (found.first['nama'] ?? found.first['kelas'])
        : null;
    final indication = (result?['nama'] ?? objectName ?? '').toString().trim();
    final reviewRequired = result?['perlu_tinjauan'] == true;
    String percent(num value) =>
        '${value.toStringAsFixed(1).replaceAll('.', ',')}%';

    final canReview =
        widget.plot != null &&
        found != null &&
        found.isNotEmpty &&
        indication.isNotEmpty;
    return PopScope(
      canPop: !(_submitted && found == null),
      onPopInvokedWithResult: (didPop, _) async {
        if (didPop || !mounted || !_submitted || _detections != null) return;
        final leave = await showDialog<bool>(
          context: context,
          builder: (ctx) => AlertDialog(
            title: const Text('Tinggalkan analisis?'),
            content: const Text(
              'Untuk memeriksa hasil terakhir, pilih ulang foto yang sama dari galeri dalam kunjungan ini. Simpan foto terlebih dahulu jika diperlukan.',
            ),
            actions: [
              TextButton(
                onPressed: () => Navigator.pop(ctx, false),
                child: const Text('Tetap di sini'),
              ),
              FilledButton(
                onPressed: () => Navigator.pop(ctx, true),
                child: const Text('Keluar'),
              ),
            ],
          ),
        );
        if (context.mounted && leave == true && _detections == null)
          Navigator.pop(context);
      },
      child: Scaffold(
        backgroundColor: _inspectionPaper,
        appBar: AppBar(
          toolbarHeight: 48,
          backgroundColor: _inspectionPaper,
          foregroundColor: colors.onSurface,
          scrolledUnderElevation: 0,
        ),
        bottomNavigationBar: canReview || (photo != null && found == null)
            ? Material(
                color: _inspectionPaper,
                child: SafeArea(
                  top: false,
                  minimum: const EdgeInsets.fromLTRB(16, 8, 16, 12),
                  child: Center(
                    heightFactor: 1,
                    child: ConstrainedBox(
                      constraints: const BoxConstraints(maxWidth: 560),
                      child: SizedBox(
                        width: double.infinity,
                        child: FilledButton(
                          style: FilledButton.styleFrom(
                            minimumSize: const Size(0, 48),
                          ),
                          onPressed: _busy
                              ? null
                              : canReview
                              ? () => _review(indication)
                              : _analyze,
                          child: Text(
                            canReview
                                ? 'Konfirmasi ke Monev'
                                : _submitted
                                ? 'Periksa hasil'
                                : _error.isNotEmpty
                                ? 'Coba lagi'
                                : 'Analisis foto',
                          ),
                        ),
                      ),
                    ),
                  ),
                ),
              )
            : null,
        body: SafeArea(
          top: false,
          child: Center(
            child: ConstrainedBox(
              constraints: const BoxConstraints(maxWidth: 592),
              child: ListView(
                padding: const EdgeInsets.fromLTRB(16, 8, 16, 24),
                children: [
                  Semantics(
                    header: true,
                    child: Text(
                      'Analisis Kakao',
                      style: FieldUI.heading.copyWith(
                        fontSize: 24,
                        fontWeight: FontWeight.w700,
                      ),
                    ),
                  ),
                  if (widget.plot != null) ...[
                    const SizedBox(height: 4),
                    Text(widget.plot!, style: FieldUI.caption),
                  ],
                  const SizedBox(height: 16),
                  if (photo == null) ...[
                    const _FieldPlate(),
                    const SizedBox(height: 16),
                  ],
                  if (photo != null && found == null && feedback.isEmpty)
                    const Padding(
                      padding: EdgeInsets.only(bottom: 12),
                      child: Text(
                        'Foto siap dianalisis',
                        style: FieldUI.heading,
                      ),
                    ),
                  if (found != null) ...[
                    if (found.isEmpty) ...[
                      Text(
                        'Tidak ada buah terdeteksi',
                        style: theme.textTheme.titleLarge,
                      ),
                      const SizedBox(height: 4),
                      const Text('Coba ambil foto lebih dekat.'),
                    ] else
                      Padding(
                        padding: const EdgeInsets.only(bottom: 4),
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            Text(
                              'Indikasi utama',
                              style: theme.textTheme.bodySmall,
                            ),
                            const SizedBox(height: 4),
                            Text(
                              indication.isEmpty
                                  ? 'Hasil analisis'
                                  : indication,
                              style: FieldUI.heading.copyWith(
                                fontSize: 22,
                                color: _inspectionForest,
                                fontWeight: FontWeight.w600,
                              ),
                            ),
                            const SizedBox(height: 8),
                            Wrap(
                              spacing: 12,
                              runSpacing: 4,
                              children: [
                                if (score is num)
                                  Text(
                                    'Keyakinan model ${percent(score)}',
                                    style: FieldUI.figure,
                                  ),
                                Text('${found.length} objek terdeteksi'),
                              ],
                            ),
                            if (score is num) ...[
                              const SizedBox(height: 12),
                              LinearProgressIndicator(
                                value: score.toDouble() / 100,
                                minHeight: 6,
                                color: _inspectionForest,
                                backgroundColor: _inspectionLine,
                                semanticsLabel: 'Keyakinan model',
                                semanticsValue: score.toStringAsFixed(1),
                              ),
                              const SizedBox(height: 8),
                              const Text(
                                'Keyakinan model berbeda dari tingkat serangan.',
                                style: FieldUI.caption,
                              ),
                            ],
                            if (reviewRequired) ...[
                              const SizedBox(height: 12),
                              const Text(
                                'Perlu tinjauan',
                                style: TextStyle(
                                  color: Color(0xFF744714),
                                  fontWeight: FontWeight.w600,
                                ),
                              ),
                            ],
                          ],
                        ),
                      ),
                    const SizedBox(height: 12),
                  ],
                  if (photo != null && found == null) ...[
                    Text('Foto inspeksi', style: theme.textTheme.labelLarge),
                    const SizedBox(height: 8),
                  ],
                  if (feedback.isNotEmpty) ...[
                    Semantics(
                      liveRegion: true,
                      child: Container(
                        width: double.infinity,
                        decoration: BoxDecoration(
                          color: _error.isEmpty
                              ? const Color(0xFFE7EDE3)
                              : const Color(0xFFF5E6DF),
                          borderRadius: BorderRadius.circular(8),
                        ),
                        padding: const EdgeInsets.all(12),
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            Text(
                              feedback,
                              style: theme.textTheme.bodyMedium?.copyWith(
                                color: _error.isEmpty
                                    ? _inspectionForest
                                    : const Color(0xFF802D20),
                                fontWeight: FontWeight.w500,
                              ),
                            ),
                            if (unconfirmed) ...[
                              const SizedBox(height: 4),
                              const Text(
                                'Periksa hasil mengecek permintaan ini tanpa mengirim ulang.',
                              ),
                            ],
                            if (_busy &&
                                !MediaQuery.disableAnimationsOf(context)) ...[
                              const SizedBox(height: 8),
                              const LinearProgressIndicator(
                                minHeight: 2,
                                semanticsLabel: 'Sedang diproses',
                              ),
                            ],
                          ],
                        ),
                      ),
                    ),
                    const SizedBox(height: 12),
                  ],
                  if (photo != null)
                    LayoutBuilder(
                      builder: (context, constraints) {
                        final viewport = MediaQuery.sizeOf(context);
                        final limit =
                            (viewport.height * (found == null ? .56 : .46))
                                .clamp(224.0, 560.0)
                                .toDouble();
                        final size = applyBoxFit(
                          BoxFit.contain,
                          _size!,
                          Size(constraints.maxWidth - 16, limit),
                        ).destination;
                        return DecoratedBox(
                          decoration: BoxDecoration(
                            color: _inspectionForest,
                            borderRadius: BorderRadius.circular(16),
                          ),
                          child: Padding(
                            padding: const EdgeInsets.all(8),
                            child: Center(
                              // The painter shares the exact image rectangle.
                              child: SizedBox.fromSize(
                                size: size,
                                child: ClipRRect(
                                  borderRadius: BorderRadius.circular(8),
                                  child: Stack(
                                    fit: StackFit.expand,
                                    children: [
                                      Image.memory(
                                        photo,
                                        fit: BoxFit.fill,
                                        semanticLabel: 'Foto buah kakao',
                                      ),
                                      if (found != null)
                                        TweenAnimationBuilder<double>(
                                          duration:
                                              MediaQuery.disableAnimationsOf(
                                                context,
                                              )
                                              ? Duration.zero
                                              : const Duration(
                                                  milliseconds: 160,
                                                ),
                                          curve: Curves.easeOut,
                                          tween: Tween(begin: 0, end: 1),
                                          builder: (context, opacity, child) =>
                                              Opacity(
                                                opacity: opacity,
                                                child: child,
                                              ),
                                          child: CustomPaint(
                                            key: const Key('detectionOverlay'),
                                            painter: _Boxes(
                                              found,
                                              _selectedDetection,
                                            ),
                                          ),
                                        ),
                                      if (found != null && found.isNotEmpty)
                                        GestureDetector(
                                          behavior: HitTestBehavior.opaque,
                                          onTapUp: (tap) => setState(
                                            () => _selectedDetection = objectAt(
                                              found,
                                              size,
                                              tap.localPosition,
                                              _selectedDetection,
                                            ),
                                          ),
                                        ),
                                    ],
                                  ),
                                ),
                              ),
                            ),
                          ),
                        );
                      },
                    ),
                  if (photo != null)
                    TextButton.icon(
                      onPressed: () => Navigator.push<void>(
                        context,
                        MaterialPageRoute<void>(
                          builder: (_) => _PhotoView(
                            photo,
                            _size!,
                            found ?? const [],
                            _selectedDetection,
                          ),
                        ),
                      ),
                      icon: const Icon(Symbols.fullscreen_rounded, size: 20),
                      label: const Text('Perbesar foto'),
                    ),
                  if (found != null && found.isNotEmpty) ...[
                    const SizedBox(height: 16),
                    Text('Temuan deteksi', style: theme.textTheme.titleMedium),
                    const SizedBox(height: 8),
                    for (final (index, detection) in found.indexed)
                      ListTile(
                        key: ValueKey('detection-$index'),
                        contentPadding: const EdgeInsets.symmetric(
                          horizontal: 12,
                        ),
                        shape: RoundedRectangleBorder(
                          borderRadius: BorderRadius.circular(8),
                        ),
                        selected: _selectedDetection == index,
                        selectedTileColor: FieldUI.sage,
                        selectedColor: FieldUI.forest,
                        trailing: _selectedDetection == index
                            ? const Icon(
                                Icons.check,
                                size: 20,
                                semanticLabel: 'Objek dipilih',
                              )
                            : null,
                        onTap: () => setState(() {
                          _selectedDetection = _selectedDetection == index
                              ? null
                              : index;
                        }),
                        leading: _FindingNumber(index),
                        title: Text(
                          found.length == 1 &&
                                  detection['nama'] == result?['nama']
                              ? 'Sorot objek pada foto'
                              : '${detection['nama'] ?? detection['kelas'] ?? 'Objek'}',
                        ),
                        subtitle:
                            detection['kepercayaan'] is num &&
                                !(found.length == 1 &&
                                    score is num &&
                                    percent(
                                          (detection['kepercayaan'] as num) *
                                              100,
                                        ) ==
                                        percent(score))
                            ? Text(
                                'Keyakinan model ${percent((detection['kepercayaan'] as num) * 100)}',
                              )
                            : null,
                      ),
                  ],
                  if (advice is String && advice.trim().isNotEmpty) ...[
                    const SizedBox(height: 24),
                    Text(
                      'Saran tindakan dari ITSB',
                      style: theme.textTheme.titleMedium,
                    ),
                    const SizedBox(height: 4),
                    Text(advice),
                  ],
                  if (found != null) ...[
                    const SizedBox(height: 12),
                    Text(
                      _model == null
                          ? 'Model analisis ITSB'
                          : 'Model ITSB · $_model',
                      style: theme.textTheme.bodyMedium?.copyWith(
                        color: colors.onSurfaceVariant,
                      ),
                    ),
                  ],
                  const SizedBox(height: 24),
                  FieldActions(
                    children: [
                      if (photo == null)
                        FilledButton.icon(
                          onPressed: _busy
                              ? null
                              : () => _pickPhoto(ImageSource.camera),
                          icon: const Icon(
                            Symbols.photo_camera_rounded,
                            size: 20,
                          ),
                          label: const Text('Ambil foto'),
                        )
                      else
                        OutlinedButton.icon(
                          onPressed: _busy
                              ? null
                              : () => _pickPhoto(ImageSource.camera),
                          icon: const Icon(
                            Symbols.photo_camera_rounded,
                            size: 20,
                          ),
                          label: const Text('Ambil foto baru'),
                        ),
                      OutlinedButton.icon(
                        onPressed: _busy
                            ? null
                            : () => _pickPhoto(ImageSource.gallery),
                        icon: const Icon(
                          Symbols.photo_library_rounded,
                          size: 20,
                        ),
                        label: const Text('Pilih dari galeri'),
                      ),
                    ],
                  ),
                  if (photo == null) ...[
                    const SizedBox(height: 16),
                    const _Partners(),
                  ],
                ],
              ),
            ),
          ),
        ),
      ),
    );
  }
}

class _Partners extends StatelessWidget {
  const _Partners();

  @override
  Widget build(BuildContext context) {
    return Align(
      alignment: Alignment.centerLeft,
      child: FittedBox(
        fit: BoxFit.scaleDown,
        child: DecoratedBox(
          decoration: BoxDecoration(
            color: Colors.white,
            borderRadius: BorderRadius.circular(8),
          ),
          child: Padding(
            padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 6),
            child: Row(
              mainAxisSize: MainAxisSize.min,
              children: [
                Image.asset(
                  'assets/kakao/logo-berau-coal.png',
                  height: 36,
                  semanticLabel: 'Berau Coal',
                ),
                const SizedBox(width: 16),
                Image.asset(
                  'assets/kakao/logo-itsb.png',
                  width: 52,
                  semanticLabel: 'Institut Teknologi Sains Bandung (ITSB)',
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }
}

class _FieldPlate extends StatelessWidget {
  const _FieldPlate();

  @override
  Widget build(BuildContext context) {
    return ClipRRect(
      borderRadius: FieldUI.panel,
      child: LayoutBuilder(
        builder: (context, constraints) {
          final narrow =
              constraints.maxWidth < 340 ||
              MediaQuery.textScalerOf(context).scale(16) > 20;
          final photo = ClipRRect(
            borderRadius: FieldUI.inner,
            child: Image.asset(
              'assets/kakao/contoh-buah.jpg',
              width: narrow ? 96 : 128,
              height: narrow ? 128 : 172,
              semanticLabel: 'Contoh framing buah kakao',
              fit: BoxFit.contain,
            ),
          );
          final guide = Padding(
            padding: const EdgeInsets.all(16),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  'Contoh foto',
                  style: FieldUI.heading.copyWith(color: Colors.white),
                ),
                const SizedBox(height: 8),
                Text(
                  'Pastikan buah terlihat utuh, fokus, dan cukup terang.',
                  style: FieldUI.caption.copyWith(
                    color: const Color(0xFFE4EFE7),
                  ),
                ),
              ],
            ),
          );
          return ColoredBox(
            color: _inspectionForest,
            child: Padding(
              padding: const EdgeInsets.all(8),
              child: narrow
                  ? Column(children: [photo, guide])
                  : Row(
                      children: [
                        Expanded(child: guide),
                        photo,
                      ],
                    ),
            ),
          );
        },
      ),
    );
  }
}

class _FindingNumber extends StatelessWidget {
  const _FindingNumber(this.index);
  final int index;

  @override
  Widget build(BuildContext context) {
    return DecoratedBox(
      decoration: BoxDecoration(
        color: _inspectionMarker,
        borderRadius: BorderRadius.circular(4),
      ),
      child: Padding(
        padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 4),
        child: Text(
          _detectionNumber(index),
          style: const TextStyle(
            color: _inspectionForest,
            fontWeight: FontWeight.w600,
            fontFeatures: [ui.FontFeature.tabularFigures()],
          ),
        ),
      ),
    );
  }
}

String _detectionNumber(int index) => (index + 1).toString().padLeft(2, '0');

bool inspectionRouteUnavailable(ApiResponse response) {
  if (response.status == 405) return true;
  if (response.status == 404 && response.body is! Map) return true;
  if (response.status < 200 || response.status >= 300) return false;
  final body = response.body;
  return body is String &&
      RegExp(
        r'^\s*<(?:!doctype\s+html|html\b)',
        caseSensitive: false,
      ).hasMatch(body);
}

String _requestId() {
  final secure = Random.secure();
  final hex = List.generate(
    16,
    (_) => secure.nextInt(256).toRadixString(16).padLeft(2, '0'),
  ).join();
  return '${hex.substring(0, 8)}-${hex.substring(8, 12)}-${hex.substring(12, 16)}-'
      '${hex.substring(16, 20)}-${hex.substring(20)}';
}

String? photoIssue(Uint8List rgba, int width, int height) {
  if (width < 64 || height < 64) return 'Foto terlalu kecil. Ambil ulang.';
  final stride = max(1, (max(width, height) / 480).ceil());
  double luminance(int x, int y) {
    final i = 4 * (y * width + x);
    return .299 * rgba[i] + .587 * rgba[i + 1] + .114 * rgba[i + 2];
  }

  double sum = 0, lapSum = 0, lapSquares = 0;
  var n = 0;
  for (var y = stride; y < height - stride; y += stride) {
    for (var x = stride; x < width - stride; x += stride) {
      final current = luminance(x, y);
      final lap =
          4 * current -
          luminance(x - stride, y) -
          luminance(x + stride, y) -
          luminance(x, y - stride) -
          luminance(x, y + stride);
      sum += current;
      lapSum += lap;
      lapSquares += lap * lap;
      n++;
    }
  }
  if (sum / n < 45) return 'Foto terlalu gelap. Cari cahaya lalu ambil ulang.';
  if (sum / n > 215)
    return 'Foto terlalu terang. Kurangi silau lalu ambil ulang.';
  if (lapSquares / n - pow(lapSum / n, 2) < 40) {
    return 'Foto buram. Fokuskan kamera pada buah lalu ambil ulang.';
  }
  return null;
}

class _Boxes extends CustomPainter {
  const _Boxes(this.detections, this.selected);
  final List<Map<String, dynamic>> detections;
  final int? selected;

  @override
  void paint(Canvas canvas, Size size) {
    final frames = <(int, Rect)>[];
    for (final index in [
      for (var i = 0; i < detections.length; i++)
        if (i != selected) i,
      if (selected case final int active) active,
    ]) {
      final result = detections[index];
      final box = result['kotak'];
      if (result['seluruh_foto'] == true || box is! Map) continue;
      final values = [
        for (final key in ['x', 'y', 'w', 'h']) box[key],
      ];
      if (values.any((v) => v is! num || !v.isFinite)) continue;
      final coordinates = values.cast<num>();
      final x = coordinates[0];
      final y = coordinates[1];
      final w = coordinates[2];
      final h = coordinates[3];
      final rect = Rect.fromLTRB(
        x.clamp(0, 1).toDouble() * size.width,
        y.clamp(0, 1).toDouble() * size.height,
        (x + w).clamp(0, 1).toDouble() * size.width,
        (y + h).clamp(0, 1).toDouble() * size.height,
      );
      if (rect.isEmpty) continue;
      frames.add((index, rect));
      const marker = _inspectionMarker;
      final active = selected == index;
      final border = Paint()
        ..color = marker.withValues(alpha: selected == null || active ? 1 : .55)
        ..style = PaintingStyle.stroke
        ..strokeWidth = active ? 3 : 2;
      canvas.drawRect(
        rect,
        Paint()
          ..color = Colors.black54
          ..style = PaintingStyle.stroke
          ..strokeWidth = border.strokeWidth + 2,
      );
      canvas.drawRect(rect, border);
    }
    final labels = <Rect>[];
    frames.sort((a, b) => a.$1.compareTo(b.$1));
    for (final (index, rect) in frames) {
      final label = TextPainter(
        textDirection: TextDirection.ltr,
        text: TextSpan(
          text: selected == index
              ? '✓ ${_detectionNumber(index)}'
              : _detectionNumber(index),
          style: const TextStyle(
            fontSize: 12,
            color: _inspectionForest,
            fontWeight: FontWeight.w700,
          ),
        ),
      )..layout();
      final width = label.width + 8;
      final height = label.height + 4;
      Rect fit(double x, double y) => Rect.fromLTWH(
        x.clamp(0, max(0, size.width - width)).toDouble(),
        y.clamp(0, max(0, size.height - height)).toDouble(),
        width,
        height,
      );
      final candidates = [
        fit(rect.left, rect.top),
        fit(rect.right - width, rect.top),
        fit(rect.left, rect.top - height - 2),
        fit(rect.right + 2, rect.top),
        fit(rect.left, rect.bottom - height),
      ];
      final tag = candidates.firstWhere(
        (candidate) => !labels.any(candidate.inflate(1).overlaps),
        orElse: () => candidates.first,
      );
      labels.add(tag);
      canvas.drawRRect(
        RRect.fromRectAndRadius(tag, const Radius.circular(3)),
        Paint()..color = _inspectionMarker,
      );
      label.paint(canvas, tag.topLeft + const Offset(4, 2));
      label.dispose();
    }
  }

  @override
  bool shouldRepaint(_Boxes oldDelegate) =>
      oldDelegate.detections != detections || oldDelegate.selected != selected;
}

Rect? objectRect(Map<String, dynamic> detection, Size size) {
  final box = detection['kotak'];
  if (detection['seluruh_foto'] == true || box is! Map) return null;
  final values = [
    for (final key in ['x', 'y', 'w', 'h']) box[key],
  ];
  if (values.any((v) => v is! num || !v.isFinite)) return null;
  final a = values.cast<num>();
  if (a[0] < 0 ||
      a[1] < 0 ||
      a[2] <= 0 ||
      a[3] <= 0 ||
      a[0] + a[2] > 1.00001 ||
      a[1] + a[3] > 1.00001)
    return null;
  return Rect.fromLTWH(
    a[0] * size.width,
    a[1] * size.height,
    a[2] * size.width,
    a[3] * size.height,
  );
}

int? objectAt(
  List<Map<String, dynamic>> items,
  Size size,
  Offset point,
  int? current,
) {
  final hits = <int>[
    for (var i = 0; i < items.length; i++)
      if (objectRect(items[i], size)?.contains(point) ?? false) i,
  ];
  if (hits.isEmpty) return null;
  final pos = current == null ? -1 : hits.indexOf(current);
  return hits[(pos + 1) % hits.length];
}

bool validDetections(Object? input) {
  if (input is! List) return false;
  for (final row in input) {
    if (row is! Map<String, dynamic>) return false;
    final name = row['nama'] ?? row['kelas'];
    final score = row['kepercayaan'];
    if (name is! String || name.trim().isEmpty) return false;
    if (score != null &&
        (score is! num || !score.isFinite || score < 0 || score > 1))
      return false;
    if (row['seluruh_foto'] != true &&
        objectRect(row, const Size(1, 1)) == null)
      return false;
  }
  return true;
}

class _PhotoView extends StatefulWidget {
  const _PhotoView(this.bytes, this.size, this.items, this.index);
  final Uint8List bytes;
  final Size size;
  final List<Map<String, dynamic>> items;
  final int? index;
  @override
  State<_PhotoView> createState() => _PhotoViewState();
}

class _PhotoViewState extends State<_PhotoView> {
  final transform = TransformationController();
  bool overlay = true;
  late int? index = widget.index;
  @override
  void dispose() {
    transform.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final items = widget.items;
    final current = index;
    return Scaffold(
      backgroundColor: Colors.black,
      appBar: AppBar(
        backgroundColor: Colors.black,
        foregroundColor: Colors.white,
        title: const Text(
          'Foto inspeksi',
          style: TextStyle(fontFamily: 'Inter', fontSize: 18),
        ),
        actions: [
          if (items.isNotEmpty)
            IconButton(
              tooltip: overlay ? 'Sembunyikan penanda' : 'Tampilkan penanda',
              onPressed: () => setState(() => overlay = !overlay),
              icon: Icon(
                overlay
                    ? Symbols.visibility_rounded
                    : Symbols.visibility_off_rounded,
              ),
            ),
          IconButton(
            tooltip: 'Atur ulang zoom',
            icon: const Icon(Symbols.zoom_out_map_rounded),
            onPressed: () => transform.value = Matrix4.identity(),
          ),
        ],
      ),
      body: SafeArea(
        child: Column(
          children: [
            Expanded(
              child: LayoutBuilder(
                builder: (context, box) {
                  final size = applyBoxFit(
                    BoxFit.contain,
                    widget.size,
                    box.biggest,
                  ).destination;
                  return InteractiveViewer(
                    transformationController: transform,
                    maxScale: 6,
                    child: Center(
                      child: SizedBox.fromSize(
                        size: size,
                        child: GestureDetector(
                          onDoubleTapDown: (tap) {
                            final p =
                                box.biggest.center(Offset.zero) -
                                size.center(Offset.zero) +
                                tap.localPosition;
                            transform.value =
                                transform.value.getMaxScaleOnAxis() > 1.01
                                ? Matrix4.identity()
                                : (Matrix4.identity()
                                    ..translate(-p.dx, -p.dy)
                                    ..scale(2.0));
                          },
                          onDoubleTap: () {},
                          onTapUp: (e) {
                            if (overlay)
                              setState(
                                () => index = objectAt(
                                  items,
                                  size,
                                  e.localPosition,
                                  index,
                                ),
                              );
                          },
                          child: Stack(
                            fit: StackFit.expand,
                            children: [
                              Image.memory(
                                widget.bytes,
                                fit: BoxFit.fill,
                                semanticLabel: 'Foto buah kakao',
                              ),
                              if (overlay)
                                CustomPaint(painter: _Boxes(items, index)),
                            ],
                          ),
                        ),
                      ),
                    ),
                  );
                },
              ),
            ),
            Padding(
              padding: const EdgeInsets.all(16),
              child: Text(
                !overlay
                    ? 'Foto asli'
                    : current == null
                    ? 'Ketuk dua kali untuk memperbesar'
                    : '${_detectionNumber(current)}  ·  ${items[current]["nama"] ?? items[current]["kelas"]}',
                maxLines: 2,
                overflow: TextOverflow.ellipsis,
                style: FieldUI.caption.copyWith(color: Colors.white),
              ),
            ),
          ],
        ),
      ),
    );
  }
}
