enum FactCheckWStatus {
  confirmed,
  uncertain,
  missing,
}

enum FactCheckCauseStatus {
  proven,
  plausible,
  unproven,
}

class FactCheckSource {
  const FactCheckSource({
    required this.url,
    required this.title,
    required this.trustScore,
  });

  final String url;
  final String title;
  final double trustScore;

  Map<String, dynamic> toMap() => <String, dynamic>{
        'url': url,
        'title': title,
        'trustScore': trustScore,
      };

  factory FactCheckSource.fromMap(Map<String, dynamic> map) {
    return FactCheckSource(
      url: (map['url'] ?? '').toString(),
      title: (map['title'] ?? '').toString(),
      trustScore: (map['trustScore'] as num?)?.toDouble() ?? 0,
    );
  }
}

class FactCheckResult {
  const FactCheckResult({
    required this.claim,
    required this.who,
    required this.what,
    required this.when,
    required this.where,
    required this.whyHypotheses,
    required this.sources,
    required this.overallConfidence,
    required this.needsReview,
    required this.factConfidence,
    required this.causeStatus,
    required this.causeClaim,
    required this.causeEvidenceScore,
  });

  final String claim;
  final FactCheckWStatus who;
  final FactCheckWStatus what;
  final FactCheckWStatus when;
  final FactCheckWStatus where;
  final List<String> whyHypotheses;
  final List<FactCheckSource> sources;
  final double overallConfidence;
  final bool needsReview;
  final double factConfidence;
  final FactCheckCauseStatus causeStatus;
  final String causeClaim;
  final double causeEvidenceScore;

  Map<String, dynamic> toMap() => <String, dynamic>{
        'claim': claim,
        'who': _statusToString(who),
        'what': _statusToString(what),
        'when': _statusToString(when),
        'where': _statusToString(where),
        'whyHypotheses': whyHypotheses,
        'sources': sources.map((s) => s.toMap()).toList(growable: false),
        'overallConfidence': overallConfidence,
        'needsReview': needsReview,
        'factConfidence': factConfidence,
        'causeStatus': _causeStatusToString(causeStatus),
        'causeClaim': causeClaim,
        'causeEvidenceScore': causeEvidenceScore,
      };

  factory FactCheckResult.fromMap(Map<String, dynamic> map) {
    final sourceMaps = (map['sources'] is List)
        ? (map['sources'] as List)
            .whereType<Map>()
            .map((m) => FactCheckSource.fromMap(
                m.map((k, v) => MapEntry(k.toString(), v))))
            .toList(growable: false)
        : const <FactCheckSource>[];
    final why = (map['whyHypotheses'] is List)
        ? (map['whyHypotheses'] as List)
            .map((e) => e.toString())
            .where((s) => s.trim().isNotEmpty)
            .toList(growable: false)
        : const <String>[];
    return FactCheckResult(
      claim: (map['claim'] ?? '').toString(),
      who: _statusFromString((map['who'] ?? '').toString()),
      what: _statusFromString((map['what'] ?? '').toString()),
      when: _statusFromString((map['when'] ?? '').toString()),
      where: _statusFromString((map['where'] ?? '').toString()),
      whyHypotheses: why,
      sources: sourceMaps,
      overallConfidence: (map['overallConfidence'] as num?)?.toDouble() ?? 0,
      needsReview: map['needsReview'] == true,
      factConfidence: (map['factConfidence'] as num?)?.toDouble() ??
          ((map['overallConfidence'] as num?)?.toDouble() ?? 0),
      causeStatus: _causeStatusFromString((map['causeStatus'] ?? '').toString()),
      causeClaim: (map['causeClaim'] ?? '').toString(),
      causeEvidenceScore: (map['causeEvidenceScore'] as num?)?.toDouble() ?? 0,
    );
  }
}

String _statusToString(FactCheckWStatus status) {
  switch (status) {
    case FactCheckWStatus.confirmed:
      return 'confirmed';
    case FactCheckWStatus.uncertain:
      return 'uncertain';
    case FactCheckWStatus.missing:
      return 'missing';
  }
}

FactCheckWStatus _statusFromString(String value) {
  switch (value) {
    case 'confirmed':
      return FactCheckWStatus.confirmed;
    case 'uncertain':
      return FactCheckWStatus.uncertain;
    case 'missing':
    default:
      return FactCheckWStatus.missing;
  }
}

String _causeStatusToString(FactCheckCauseStatus status) {
  switch (status) {
    case FactCheckCauseStatus.proven:
      return 'proven';
    case FactCheckCauseStatus.plausible:
      return 'plausible';
    case FactCheckCauseStatus.unproven:
      return 'unproven';
  }
}

FactCheckCauseStatus _causeStatusFromString(String value) {
  switch (value) {
    case 'proven':
      return FactCheckCauseStatus.proven;
    case 'plausible':
      return FactCheckCauseStatus.plausible;
    case 'unproven':
    default:
      return FactCheckCauseStatus.unproven;
  }
}
