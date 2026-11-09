import 'package:coco/kebun_geo.dart';
import 'package:coco/polygon_editor.dart';

/// GPS palsu untuk widget test (GPS asli tidak tersedia di test host).
class NoGps implements LocationSource {
  const NoGps();
  @override
  Future<GpsFix> current() async => throw const LocationUnavailable('tes: tanpa GPS');
}

void useNoGps() => fieldLocation = const NoGps();
