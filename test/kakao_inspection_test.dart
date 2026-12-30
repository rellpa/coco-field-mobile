import 'dart:io';
import 'dart:typed_data';
import 'dart:ui' as ui;

import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:image_picker/image_picker.dart';

import '../lib/inspeksi_ai/kakao_inspection.dart';
import '../lib/server.dart';
import '../lib/main.dart' show DraftStore;
import '../lib/theme.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  setUpAll(() async {
    final font = FontLoader('Roboto')
      ..addFont(rootBundle.load('assets/fonts/Roboto-Regular.ttf'))
      ..addFont(rootBundle.load('assets/fonts/Roboto-Medium.ttf'))
      ..addFont(rootBundle.load('assets/fonts/Roboto-Bold.ttf'));
    await font.load();
  });
  testWidgets('Buka ulang dan pilih foto yang sama hanya mengambil hasil', (
    tester,
  ) async {
    final transport = _InspectionTransport('jaringan');
    final store = _PendingStore();
    final png = await tester.runAsync(() => _testPhoto(dark: false));
    Future<void> open(String label) async {
      final picker = _TestPicker()
        ..file = XFile.fromData(png!, name: 'buah.png');
      await tester.pumpWidget(
        MaterialApp(
          home: KakaoInspectionPage(
            api: NocoApi(transport, token: 'fixture'),
            transport: transport,
            pending: PendingInspection(store, 1, 'quick'),
            picker: picker,
          ),
        ),
      );
      await tester.scrollUntilVisible(find.text('Pilih dari galeri'), 100);
      await tester.runAsync(() async {
        await tester.tap(find.text('Pilih dari galeri'));
        for (var i = 0; i < 100 && find.text(label).evaluate().isEmpty; i++) {
          await Future<void>.delayed(const Duration(milliseconds: 10));
          await tester.pump();
        }
      });
      await tester.pumpAndSettle();
      await tester.tap(find.text(label));
      await tester.pumpAndSettle();
    }

    await open('Analisis foto');
    expect(transport.uploads, 1);
    await tester.pumpWidget(const SizedBox.shrink());
    await open('Periksa hasil');
    expect(transport.uploads, 1);
    expect(transport.reads, 1);
    expect(transport.lastRead, transport.lastUpload);
  });

  const size = 64;
  test('validasi cahaya dan blur memakai ambang foto Buah', () {
    Uint8List flat(int value) =>
        Uint8List.fromList(List.filled(size * size * 4, value));
    expect(photoIssue(flat(0), size, size), contains('gelap'));
    expect(photoIssue(flat(255), size, size), contains('terang'));
    expect(photoIssue(flat(128), size, size), contains('buram'));
    final contrast = Uint8List.fromList(
      List.generate(
        size * size * 4,
        (offset) =>
            ((offset ~/ 4) % size + offset ~/ (4 * size)).isEven ? 40 : 210,
      ),
    );
    expect(photoIssue(contrast, size, size), isNull);
  });

  testWidgets('Analisis buah langsung membuka pilihan kamera dan galeri', (
    tester,
  ) async {
    final api = NocoApi(
      HttpApiTransport('https://example.invalid'),
      token: 'fixture',
    );
    await tester.pumpWidget(MaterialApp(home: KakaoInspectionPage(api: api)));
    expect(find.text('Ambil foto'), findsOneWidget);
    expect(find.text('Pilih dari galeri'), findsOneWidget);
    expect(find.text('Pilih kebun'), findsNothing);
    expect(find.text('Kolaborasi'), findsNothing);
    expect(find.bySemanticsLabel('Berau Coal'), findsOneWidget);
    expect(
      find.bySemanticsLabel('Institut Teknologi Sains Bandung (ITSB)'),
      findsOneWidget,
    );
  });

  for (final scenario in [
    'hasil',
    'potret',
    'kosong',
    'tertunda',
    'ditolak',
    'jaringan',
    'api',
    'konfirmasi',
    'persegi',
    'berdekatan',
  ]) {
    testWidgets('Layar sempit dan teks besar: $scenario', (tester) async {
      tester.view.devicePixelRatio = 1;
      tester.view.physicalSize = Size(scenario == 'persegi' ? 390 : 360, 740);
      tester.view.viewPadding = const FakeViewPadding(bottom: 24);
      tester.view.padding = const FakeViewPadding(bottom: 24);
      addTearDown(tester.view.reset);
      final transport = _InspectionTransport(scenario);
      final picker = _TestPicker();
      final capture = GlobalKey();
      final png = await tester.runAsync(
        () => _testPhoto(
          dark: scenario == 'ditolak',
          portrait: scenario == 'potret',
          square: scenario == 'persegi',
        ),
      );
      picker.file = XFile.fromData(
        png!,
        name: 'buah.png',
        mimeType: 'image/png',
      );
      await tester.pumpWidget(
        RepaintBoundary(
          key: capture,
          child: MaterialApp(
            theme: kakaoTheme(),
            debugShowCheckedModeBanner: false,
            builder: (context, child) => MediaQuery(
              data: MediaQuery.of(context).copyWith(
                textScaler: TextScaler.linear(1.4),
                disableAnimations: scenario == 'persegi',
              ),
              child: child!,
            ),
            home: KakaoInspectionPage(
              api: NocoApi(transport, token: 'fixture'),
              transport: transport,
              picker: picker,
            ),
          ),
        ),
      );
      await _capture(tester, capture, 'mulai', scenario == 'hasil');
      final source = scenario == 'hasil'
          ? ImageSource.camera
          : ImageSource.gallery;
      final pickLabel = source == ImageSource.camera
          ? 'Ambil foto'
          : 'Pilih dari galeri';
      await tester.scrollUntilVisible(find.text(pickLabel), 100);
      await Scrollable.ensureVisible(
        tester.element(find.text(pickLabel)),
        alignment: .5,
      );
      await tester.pump();
      await tester.runAsync(() async {
        await tester.tap(find.text(pickLabel));
        for (var attempt = 0; attempt < 100; attempt++) {
          await Future<void>.delayed(const Duration(milliseconds: 10));
          await tester.pump();
          if (find.text('Analisis foto').evaluate().isNotEmpty ||
              find.textContaining('Foto terlalu gelap').evaluate().isNotEmpty) {
            break;
          }
        }
      });
      await tester.pumpAndSettle();
      expect(picker.source, source);
      if (scenario == 'ditolak') {
        expect(find.textContaining('Foto terlalu gelap'), findsOneWidget);
        expect(find.text('Analisis foto'), findsNothing);
        await _capture(tester, capture, 'ditolak', true);
        expect(transport.uploads, 0);
        return;
      }
      final button = find.text('Analisis foto');
      expect(button, findsOneWidget);
      expect(tester.getBottomRight(button).dy, lessThan(716));
      await _capture(tester, capture, 'preview', scenario == 'hasil');
      await tester.tap(button);
      await tester.pump();
      if (scenario == 'jaringan' || scenario == 'api') {
        expect(
          find.text(
            scenario == 'jaringan'
                ? 'Koneksi terputus'
                : 'Foto ditolak layanan',
          ),
          findsOneWidget,
        );
        expect(
          find.text(scenario == 'jaringan' ? 'Periksa hasil' : 'Coba lagi'),
          findsOneWidget,
        );
        expect(find.byType(Image), findsOneWidget);
        await _capture(tester, capture, scenario, true);
        expect(transport.uploads, 1);
        return;
      }
      if (scenario == 'konfirmasi') {
        await tester.pumpAndSettle();
        expect(
          find.textContaining('Penerimaan foto belum terkonfirmasi'),
          findsOneWidget,
        );
        expect(find.textContaining('tanpa mengirim ulang'), findsOneWidget);
        await _capture(tester, capture, 'konfirmasi', true);
        await tester.tap(find.text('Periksa hasil'));
        await tester.pumpAndSettle();
        expect(transport.uploads, 1);
        expect(transport.reads, 1);
        return;
      }
      if (scenario == 'tertunda') {
        expect(find.text('Foto masuk antrean.'), findsOneWidget);
        await tester.pump(const Duration(seconds: 2));
        await tester.pumpAndSettle();
        expect(
          find.text('Model belum tersedia. Periksa lagi nanti.'),
          findsOneWidget,
        );
        expect(find.text('Periksa hasil'), findsOneWidget);
        expect(find.byType(Image), findsOneWidget);
        await tester.tap(find.text('Periksa hasil'));
        await tester.pumpAndSettle();
        expect(transport.uploads, 1);
        expect(transport.reads, 2);
        await _capture(tester, capture, 'tertunda', true);
        return;
      }
      await tester.pumpAndSettle();
      if (scenario == 'kosong') {
        expect(find.text('Tidak ada buah terdeteksi'), findsOneWidget);
        expect(find.byKey(const ValueKey('detection-0')), findsNothing);
        await _capture(tester, capture, 'kosong', true);
        return;
      }
      expect(find.text('Perlu tinjauan'), findsOneWidget);
      expect(find.text('Keyakinan model 94,4%'), findsOneWidget);
      final overlay = find.byKey(const Key('detectionOverlay'));
      final photo = find.byType(Image);
      expect(tester.getRect(overlay), tester.getRect(photo));
      if (scenario == 'potret') {
        expect(tester.getSize(photo).aspectRatio, closeTo(64 / 160, .001));
        expect(tester.getSize(photo).height, lessThanOrEqualTo(341));
      }
      if (scenario == 'persegi') {
        expect(tester.getSize(photo).aspectRatio, closeTo(1, .001));
        expect(find.byKey(const ValueKey('detection-1')), findsNothing);
        await _capture(tester, capture, 'hasil-satu-persegi', true);
        return;
      }
      await _capture(tester, capture, 'hasil-$scenario', true);
      final second = find.byKey(const ValueKey('detection-1'));
      final painter = tester.widget<CustomPaint>(overlay).painter!;
      await tester.scrollUntilVisible(second, 100);
      await Scrollable.ensureVisible(tester.element(second), alignment: .5);
      await tester.pump();
      await tester.tap(second);
      await tester.pump();
      expect(tester.widget<ListTile>(second).selected, isTrue);
      await _capture(tester, capture, 'pilihan-$scenario', true);
      await tester.tap(second);
      await tester.pump();
      expect(tester.widget<ListTile>(second).selected, isFalse);
      await tester.tap(second);
      await tester.pump();
      await tester.scrollUntilVisible(overlay, -100);
      expect(
        tester.widget<CustomPaint>(overlay).painter!.shouldRepaint(painter),
        isTrue,
      );
      expect(tester.takeException(), isNull);
    });
  }

  test('fallback situs dibedakan dari hasil dan gangguan sementara', () {
    expect(
      inspectionRouteUnavailable(const ApiResponse(200, '<!DOCTYPE html>')),
      isTrue,
    );
    expect(
      inspectionRouteUnavailable(const ApiResponse(405, 'Method not allowed')),
      isTrue,
    );
    expect(
      inspectionRouteUnavailable(const ApiResponse(404, 'Not found')),
      isTrue,
    );
    expect(
      inspectionRouteUnavailable(
        const ApiResponse(404, {'detail': 'Hasil kedaluwarsa'}),
      ),
      isFalse,
    );
    expect(
      inspectionRouteUnavailable(
        const ApiResponse(503, '<html>Timeout</html>'),
      ),
      isFalse,
    );
    expect(
      inspectionRouteUnavailable(const ApiResponse(202, {'status': 'antre'})),
      isFalse,
    );
  });

  test('HTTP hanya boleh untuk gateway USB loopback dalam build uji', () {
    expect(
      inspectionEndpointAllowed('http://127.0.0.1:18778', usbUat: true),
      isTrue,
    );
    expect(
      inspectionEndpointAllowed('http://127.0.0.1:18778', usbUat: false),
      isFalse,
    );
    expect(
      inspectionEndpointAllowed('http://127.0.0.1:8778', usbUat: true),
      isFalse,
    );
    expect(
      inspectionEndpointAllowed('http://192.168.1.10:18778', usbUat: true),
      isFalse,
    );
    expect(
      inspectionEndpointAllowed(
        'https://example.invalid/uat-kakao',
        usbUat: false,
      ),
      isTrue,
    );
  });
}

Future<Uint8List> _testPhoto({
  required bool dark,
  bool portrait = false,
  bool square = false,
}) async {
  final input = Platform.environment['COCO_UAT_PHOTO'];
  if (input != null && !dark && !portrait && !square)
    return File(input).readAsBytes();
  final recorder = ui.PictureRecorder();
  final canvas = Canvas(recorder);
  final paint = Paint();
  final width = portrait || square ? 64 : 96;
  final height = portrait ? 160 : 64;
  for (var y = 0; y < height; y += 2) {
    for (var x = 0; x < width; x += 2) {
      paint.color = dark
          ? Colors.black
          : ((x + y) % 4 == 0 ? Colors.grey : Colors.white);
      canvas.drawRect(Rect.fromLTWH(x.toDouble(), y.toDouble(), 2, 2), paint);
    }
  }
  final picture = recorder.endRecording();
  final image = await picture.toImage(width, height);
  final bytes = await image.toByteData(format: ui.ImageByteFormat.png);
  picture.dispose();
  image.dispose();
  return bytes!.buffer.asUint8List();
}

Future<void> _capture(
  WidgetTester tester,
  GlobalKey key,
  String state,
  bool capture,
) async {
  final output = Platform.environment['COCO_UAT_UI_SHOTS'];
  if (output == null || !capture) return;
  await tester.pumpAndSettle();
  await tester.runAsync(() async {
    for (final element in find.byType(Image).evaluate()) {
      await precacheImage((element.widget as Image).image, element);
    }
    await tester.pump();
    final boundary =
        key.currentContext!.findRenderObject()! as RenderRepaintBoundary;
    final image = await boundary.toImage(pixelRatio: 2);
    final bytes = await image.toByteData(format: ui.ImageByteFormat.png);
    await File('$output/$state.png').writeAsBytes(bytes!.buffer.asUint8List());
    image.dispose();
  });
}

class _TestPicker extends ImagePicker {
  late XFile file;
  ImageSource? source;
  @override
  Future<XFile?> pickImage({
    required ImageSource source,
    double? maxWidth,
    double? maxHeight,
    int? imageQuality,
    CameraDevice preferredCameraDevice = CameraDevice.rear,
    bool requestFullMetadata = true,
  }) async {
    this.source = source;
    return file;
  }
}

class _InspectionTransport implements ApiTransport {
  _InspectionTransport(this.scenario);
  final String scenario;
  int uploads = 0, reads = 0;
  String? lastUpload, lastRead;

  @override
  Future<ApiResponse> upload(
    String path, {
    required String filename,
    required String mime,
    required List<int> bytes,
    String? token,
  }) async {
    lastUpload = path;
    uploads++;
    if (scenario == 'jaringan') throw const ApiOffline('Koneksi terputus');
    if (scenario == 'api')
      return const ApiResponse(422, {'detail': 'Foto ditolak layanan'});
    if (scenario == 'tertunda')
      return const ApiResponse(202, {'status': 'antre'});
    if (scenario == 'konfirmasi')
      return const ApiResponse(503, {
        'detail': 'Penerimaan foto belum terkonfirmasi.',
      });
    return ApiResponse(200, {
      'id': path.split('/').last,
      'status': 'selesai',
      'kesimpulan': {
        'nama': 'Indikasi busuk buah',
        'persen': 94.4,
        'perlu_tinjauan': true,
      },
      'deteksi': [
        if (scenario != 'kosong')
          for (var i = 0; i < (scenario == 'persegi' ? 1 : 2); i++)
            {
              'nama': 'Buah ${i + 1}',
              'kepercayaan': i == 0 ? .924 : .819,
              'kotak': {
                'x': .15 + (scenario == 'berdekatan' ? .01 : .38) * i,
                'y': .23,
                'w': .32,
                'h': .49,
              },
            },
      ],
    });
  }

  @override
  Future<ApiResponse> send(
    String method,
    String path, {
    Map<String, String> query = const {},
    Object? body,
    String? token,
    Map<String, String> headers = const {},
  }) async {
    lastRead = path;
    reads++;
    if (scenario == 'konfirmasi') {
      return const ApiResponse(409, {
        'detail': 'Penerimaan foto belum terkonfirmasi.',
      });
    }
    return const ApiResponse(200, {'status': 'menunggu_model'});
  }
}

class _PendingStore implements DraftStore {
  final values = <String, String>{};
  @override
  Future<String?> read(String owner) async => values[owner];
  @override
  Future<void> write(String owner, String value) async {
    values[owner] = value;
  }
}
