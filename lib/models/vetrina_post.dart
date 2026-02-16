class VetrinaPost {
  VetrinaPost({
    required this.id,
    required this.type,
    required this.label,
    required this.status,
    required this.createdAt,
    this.sortIndex,
    this.text,
    this.url,
    this.localPath,
    this.mimeType,
    this.authorUserId,
    this.geoMode,
    this.geoLabel,
    this.geoLat,
    this.geoLng,
    this.geoAccuracyM,
    this.geoSource,
    this.geoCapturedAt,
  });

  final String id;
  final String type; // photo | video | document | live | text | link
  final String label;
  final String status; // pending_upload | published
  final DateTime createdAt;
  final int? sortIndex;
  final String? text;
  final String? url;
  final String? localPath;
  final String? mimeType;
  final String? authorUserId;
  final String? geoMode; // capture | topic
  final String? geoLabel;
  final double? geoLat;
  final double? geoLng;
  final double? geoAccuracyM;
  final String? geoSource; // device_gps | manual_input | text_heuristic
  final DateTime? geoCapturedAt;

  factory VetrinaPost.fromMap(String id, Map<String, dynamic> map) {
    return VetrinaPost(
      id: id,
      type: (map['type'] ?? 'text').toString(),
      label: (map['label'] ?? '').toString(),
      status: (map['status'] ?? 'pending_upload').toString(),
      createdAt: _asDate(map['createdAt']),
      sortIndex: _asInt(map['sortIndex']),
      text: map['text']?.toString(),
      url: map['url']?.toString(),
      localPath: map['localPath']?.toString(),
      mimeType: map['mimeType']?.toString(),
      authorUserId: map['authorUserId']?.toString(),
      geoMode: map['geoMode']?.toString(),
      geoLabel: map['geoLabel']?.toString(),
      geoLat: _asDouble(map['geoLat']),
      geoLng: _asDouble(map['geoLng']),
      geoAccuracyM: _asDouble(map['geoAccuracyM']),
      geoSource: map['geoSource']?.toString(),
      geoCapturedAt: _asNullableDate(map['geoCapturedAt']),
    );
  }

  Map<String, dynamic> toMap() {
    return {
      'type': type,
      'label': label,
      'status': status,
      'createdAt': createdAt.millisecondsSinceEpoch,
      'sortIndex': sortIndex,
      'text': text,
      'url': url,
      'localPath': localPath,
      'mimeType': mimeType,
      'authorUserId': authorUserId,
      'geoMode': geoMode,
      'geoLabel': geoLabel,
      'geoLat': geoLat,
      'geoLng': geoLng,
      'geoAccuracyM': geoAccuracyM,
      'geoSource': geoSource,
      'geoCapturedAt': geoCapturedAt?.millisecondsSinceEpoch,
    };
  }

  static DateTime _asDate(dynamic v) {
    if (v == null) return DateTime.now();
    if (v is DateTime) return v;
    if (v is int) return DateTime.fromMillisecondsSinceEpoch(v);
    final parsed = int.tryParse(v.toString());
    if (parsed != null) return DateTime.fromMillisecondsSinceEpoch(parsed);
    return DateTime.now();
  }

  static int? _asInt(dynamic v) {
    if (v == null) return null;
    if (v is int) return v;
    return int.tryParse(v.toString());
  }

  static double? _asDouble(dynamic v) {
    if (v == null) return null;
    if (v is num) return v.toDouble();
    return double.tryParse(v.toString());
  }

  static DateTime? _asNullableDate(dynamic v) {
    if (v == null) return null;
    if (v is DateTime) return v;
    if (v is int) return DateTime.fromMillisecondsSinceEpoch(v);
    final parsed = int.tryParse(v.toString());
    if (parsed != null) return DateTime.fromMillisecondsSinceEpoch(parsed);
    return null;
  }
}
