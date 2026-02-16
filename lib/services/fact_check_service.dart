import '../models/fact_check_result.dart';

abstract class FactCheckService {
  Future<FactCheckResult> analyze(String text);
}

class LocalHeuristicFactCheckService implements FactCheckService {
  const LocalHeuristicFactCheckService();

  @override
  Future<FactCheckResult> analyze(String text) async {
    final clean = text.trim();
    if (clean.isEmpty) {
      return const FactCheckResult(
        claim: '',
        who: FactCheckWStatus.missing,
        what: FactCheckWStatus.missing,
        when: FactCheckWStatus.missing,
        where: FactCheckWStatus.missing,
        whyHypotheses: <String>[],
        sources: <FactCheckSource>[],
        overallConfidence: 0,
        needsReview: false,
        factConfidence: 0,
        causeStatus: FactCheckCauseStatus.unproven,
        causeClaim: '',
        causeEvidenceScore: 0,
      );
    }

    final lower = clean.toLowerCase();
    final claim = _extractClaim(clean);
    final factual = _looksFactualClaim(lower);

    final who = _wStatus(_hasWho(lower));
    final what = _wStatus(_hasWhat(lower));
    final when = _wStatus(_hasWhen(lower));
    final where = _wStatus(_hasWhere(lower));

    final sources = _extractSources(clean);
    final whyHypotheses = _extractWhyHypotheses(clean);
    final causeClaim = _extractCauseClaim(clean);

    final confirmedCount = [who, what, when, where]
        .where((s) => s == FactCheckWStatus.confirmed)
        .length;
    final factConfidence =
        ((confirmedCount + (sources.isNotEmpty ? 1 : 0)) / 5.0).clamp(0.0, 1.0);
    final causeEvidenceScore = _causeEvidenceScore(
      text: clean,
      sources: sources,
      factConfidence: factConfidence,
    );
    final causeStatus = _resolveCauseStatus(
      causeClaim: causeClaim,
      evidenceScore: causeEvidenceScore,
    );
    final confidence = factConfidence;
    final hasUnprovenCauseClaim = causeClaim.trim().isNotEmpty &&
        causeStatus != FactCheckCauseStatus.proven;
    final needsReview = factual &&
        (confirmedCount < 4 ||
            sources.isEmpty ||
            confidence < 0.8 ||
            hasUnprovenCauseClaim);

    return FactCheckResult(
      claim: claim,
      who: who,
      what: what,
      when: when,
      where: where,
      whyHypotheses: whyHypotheses,
      sources: sources,
      overallConfidence: confidence,
      needsReview: needsReview,
      factConfidence: factConfidence,
      causeStatus: causeStatus,
      causeClaim: causeClaim,
      causeEvidenceScore: causeEvidenceScore,
    );
  }

  FactCheckWStatus _wStatus(bool present) =>
      present ? FactCheckWStatus.confirmed : FactCheckWStatus.missing;

  String _extractClaim(String text) {
    final sentence = text
        .split(RegExp(r'[.!?\n]'))
        .map((s) => s.trim())
        .firstWhere((s) => s.isNotEmpty, orElse: () => text.trim());
    return sentence.length > 220 ? '${sentence.substring(0, 220)}…' : sentence;
  }

  bool _looksFactualClaim(String lower) {
    final markers = <RegExp>[
      RegExp(r'\b(according to|secondo|report|study|data|dati)\b'),
      RegExp(r'\b(killed|died|murdered|assassinated|ucciso|ammazzato)\b'),
      RegExp(r'\b(19|20)\d{2}\b'),
      RegExp(r'\b\d+%|\b\d+\b'),
      RegExp(r'\b(government|regime|governo|authorities|autorita)\b'),
    ];
    return markers.any((m) => m.hasMatch(lower));
  }

  bool _hasWho(String lower) {
    return RegExp(r'\b(who|chi|he|she|they|lui|lei|loro)\b').hasMatch(lower);
  }

  bool _hasWhat(String lower) {
    return RegExp(
      r'\b(what|cosa|happened|accad|killed|died|stated|said|announced|ha detto|ha dichiarato)\b',
    ).hasMatch(lower);
  }

  bool _hasWhen(String lower) {
    return RegExp(
      r'\b(when|quando|today|yesterday|oggi|ieri|tonight|stamattina|ieri sera|\d{4})\b',
    ).hasMatch(lower);
  }

  bool _hasWhere(String lower) {
    return RegExp(r'\b(where|dove|in |at |nel |nella |a )').hasMatch(' $lower');
  }

  List<FactCheckSource> _extractSources(String text) {
    final out = <FactCheckSource>[];
    final urlRegex = RegExp(r'(https?:\/\/[^\s]+)', caseSensitive: false);
    final matches = urlRegex.allMatches(text).toList(growable: false);
    for (final m in matches) {
      final url = (m.group(1) ?? '').trim();
      if (url.isEmpty) continue;
      out.add(
        FactCheckSource(
          url: url,
          title: 'Provided source',
          trustScore: _trustScoreForUrl(url),
        ),
      );
    }
    return out;
  }

  double _trustScoreForUrl(String url) {
    final lower = url.toLowerCase();
    if (lower.contains('.gov') ||
        lower.contains('reuters') ||
        lower.contains('apnews') ||
        lower.contains('bbc')) {
      return 0.9;
    }
    return 0.6;
  }

  List<String> _extractWhyHypotheses(String text) {
    final parts = text
        .split(RegExp(r'[.!?]'))
        .map((p) => p.trim())
        .where((p) => p.isNotEmpty);
    final whyParts = parts.where((p) {
      final l = p.toLowerCase();
      return l.contains('why') ||
          l.contains('because') ||
          l.contains('perché') ||
          l.contains('perche') ||
          l.contains('poiché') ||
          l.contains('poiche');
    }).toList(growable: false);
    if (whyParts.isNotEmpty) return whyParts;
    return const <String>[
      'Hypothesis pending: discuss Why until 4W are better confirmed.'
    ];
  }

  String _extractCauseClaim(String text) {
    final parts = text
        .split(RegExp(r'[.!?]'))
        .map((p) => p.trim())
        .where((p) => p.isNotEmpty)
        .toList(growable: false);
    final causeParts = parts.where((p) {
      final l = p.toLowerCase();
      return l.contains('because') ||
          l.contains('why') ||
          l.contains('perché') ||
          l.contains('perche') ||
          l.contains('poiché') ||
          l.contains('poiche') ||
          l.contains('due to');
    }).toList(growable: false);
    if (causeParts.isEmpty) return '';
    return causeParts.first;
  }

  double _causeEvidenceScore({
    required String text,
    required List<FactCheckSource> sources,
    required double factConfidence,
  }) {
    final lower = text.toLowerCase();
    if (!_containsAttributionClaim(lower)) return 0;

    var score = 0.0;
    if (sources.isNotEmpty) {
      final trustAvg =
          sources.map((s) => s.trustScore).fold<double>(0, (a, b) => a + b) /
              sources.length;
      score += trustAvg * 0.55;
    }
    if (factConfidence >= 0.8) score += 0.20;
    if (_containsAttributionEvidenceMarkers(lower)) score += 0.25;
    return score.clamp(0.0, 1.0);
  }

  FactCheckCauseStatus _resolveCauseStatus({
    required String causeClaim,
    required double evidenceScore,
  }) {
    if (causeClaim.trim().isEmpty) return FactCheckCauseStatus.unproven;
    if (evidenceScore >= 0.85) return FactCheckCauseStatus.proven;
    if (evidenceScore >= 0.40) return FactCheckCauseStatus.plausible;
    return FactCheckCauseStatus.unproven;
  }

  bool _containsAttributionClaim(String lower) {
    return RegExp(
      r'\b(regime|government|governo|state|authorities|authority|russia|moscow|services|intelligence)\b',
    ).hasMatch(lower);
  }

  bool _containsAttributionEvidenceMarkers(String lower) {
    return RegExp(
      r'\b(certified|confirmed by|official report|opcw|forensic|court|sentenza|certificato|confermato da|rapporto ufficiale|perizia)\b',
    ).hasMatch(lower);
  }
}
