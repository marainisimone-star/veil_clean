import 'package:geolocator/geolocator.dart';

class SocialGeoCaptureResult {
  const SocialGeoCaptureResult({
    required this.lat,
    required this.lng,
    required this.accuracyM,
    required this.capturedAt,
    this.label,
    this.source = 'device_gps',
  });

  final double lat;
  final double lng;
  final double accuracyM;
  final DateTime capturedAt;
  final String? label;
  final String source;

  Map<String, dynamic> toMap({required String mode}) {
    return <String, dynamic>{
      'geoMode': mode,
      'geoLabel': label,
      'geoLat': lat,
      'geoLng': lng,
      'geoAccuracyM': accuracyM,
      'geoSource': source,
      'geoCapturedAt': capturedAt.millisecondsSinceEpoch,
    };
  }
}

class SocialGeolocationService {
  SocialGeolocationService._();
  static final SocialGeolocationService I = SocialGeolocationService._();

  SocialGeoCaptureResult? _cached;

  Future<SocialGeoCaptureResult?> captureCurrentLocation({
    Duration maxCacheAge = const Duration(minutes: 2),
  }) async {
    final now = DateTime.now();
    final cached = _cached;
    if (cached != null && now.difference(cached.capturedAt) <= maxCacheAge) {
      return cached;
    }

    final enabled = await Geolocator.isLocationServiceEnabled();
    if (!enabled) return null;

    var permission = await Geolocator.checkPermission();
    if (permission == LocationPermission.denied) {
      permission = await Geolocator.requestPermission();
    }
    if (permission == LocationPermission.denied ||
        permission == LocationPermission.deniedForever) {
      return null;
    }

    final pos = await Geolocator.getCurrentPosition(
      locationSettings: const LocationSettings(
        accuracy: LocationAccuracy.best,
      ),
    );

    final result = SocialGeoCaptureResult(
      lat: pos.latitude,
      lng: pos.longitude,
      accuracyM: pos.accuracy,
      capturedAt: DateTime.now(),
      label:
          'GPS ${pos.latitude.toStringAsFixed(5)}, ${pos.longitude.toStringAsFixed(5)}',
    );
    _cached = result;
    return result;
  }

  String? extractTopicLocation({required String text, String? url}) {
    final combined = '${text.trim()} ${(url ?? '').trim()}'.trim();
    if (combined.isEmpty) return null;

    final coord = RegExp(
      r'(-?\d{1,2}\.\d{2,})\s*[,;]\s*(-?\d{1,3}\.\d{2,})',
      caseSensitive: false,
    ).firstMatch(combined);
    if (coord != null) {
      final lat = coord.group(1);
      final lng = coord.group(2);
      if (lat != null && lng != null) {
        return 'Coords $lat, $lng';
      }
    }

    final normalized = combined.replaceAll('\n', ' ');
    final patterns = <RegExp>[
      RegExp(
        r'\b(?:in|at|near|inside)\s+([A-Z][A-Za-z.\-]+(?:\s+[A-Z][A-Za-z.\-]+){0,3})',
      ),
      RegExp(
        r'\b(?:a|ad|in|nel|nella|nei|sul|sulla|vicino a)\s+([A-Z][A-Za-z.\-]+(?:\s+[A-Z][A-Za-z.\-]+){0,3})',
      ),
    ];
    for (final re in patterns) {
      final m = re.firstMatch(normalized);
      final place = m?.group(1)?.trim();
      if (place != null && place.length >= 3) {
        return place;
      }
    }
    return null;
  }
}
