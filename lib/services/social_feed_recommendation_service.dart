import 'dart:math' as math;

import '../models/vetrina.dart';

class SocialFeedRecommendationService {
  const SocialFeedRecommendationService();

  List<Vetrina> rank({
    required List<Vetrina> items,
    required String? userId,
    required Map<String, double> vetrinaAffinity,
    required Map<String, double> tagAffinity,
    required Map<String, double> contentTypeAffinity,
    required Set<String> relatedVetrinaIds,
  }) {
    if (items.length < 2) return items;
    final scored = items
        .map((v) => (
              vetrina: v,
              score: _score(
                v,
                userId: userId,
                vetrinaAffinity: vetrinaAffinity,
                tagAffinity: tagAffinity,
                contentTypeAffinity: contentTypeAffinity,
                relatedVetrinaIds: relatedVetrinaIds,
              ),
            ))
        .toList(growable: false);

    scored.sort((a, b) {
      final cmp = b.score.compareTo(a.score);
      if (cmp != 0) return cmp;
      return b.vetrina.createdAt.compareTo(a.vetrina.createdAt);
    });
    return scored.map((e) => e.vetrina).toList(growable: false);
  }

  double _score(
    Vetrina v, {
    required String? userId,
    required Map<String, double> vetrinaAffinity,
    required Map<String, double> tagAffinity,
    required Map<String, double> contentTypeAffinity,
    required Set<String> relatedVetrinaIds,
  }) {
    final interactionScore = _normalizeAffinity(vetrinaAffinity[v.id] ?? 0);
    final tagScore = _tagScore(v, tagAffinity);
    final relationScore = _relationScore(v, userId, relatedVetrinaIds);
    final contentScore = _contentTypeScore(v, contentTypeAffinity);
    final qualityScore = _qualityScore(v);
    final freshnessScore = _freshnessScore(v.createdAt);
    final moderationScore = _moderationScore(v);

    final raw = (0.30 * interactionScore) +
        (0.22 * tagScore) +
        (0.18 * relationScore) +
        (0.14 * contentScore) +
        (0.10 * qualityScore) +
        (0.06 * freshnessScore);
    final moderationMultiplier = 0.55 + (0.50 * moderationScore);
    return raw * moderationMultiplier;
  }

  double _normalizeAffinity(double value) {
    if (value <= 0) return 0;
    final x = math.log(1 + value) / math.log(12);
    return x.clamp(0, 1).toDouble();
  }

  double _tagScore(Vetrina v, Map<String, double> tagAffinity) {
    if (tagAffinity.isEmpty) return 0.5;
    final tokens = <String>{
      ...v.tags.map(_norm),
      ..._tokenize(v.title),
      ..._tokenize(v.theme),
    };
    if (tokens.isEmpty) return 0.45;
    var sum = 0.0;
    for (final t in tokens) {
      sum += _normalizeAffinity(tagAffinity[t] ?? 0);
    }
    return (sum / tokens.length).clamp(0, 1).toDouble();
  }

  double _relationScore(
    Vetrina v,
    String? userId,
    Set<String> relatedVetrinaIds,
  ) {
    var score = 0.0;
    if (userId != null && userId.isNotEmpty && v.creatorId == userId) {
      score = 1.0;
    } else if (relatedVetrinaIds.contains(v.id)) {
      score = 0.75;
    }
    return score;
  }

  double _contentTypeScore(Vetrina v, Map<String, double> contentTypeAffinity) {
    if (contentTypeAffinity.isEmpty) return 0.5;
    final normPrefs = _normalizeMap(contentTypeAffinity);
    if (normPrefs.isEmpty) return 0.5;

    final text = '${v.title} ${v.theme} ${v.tags.join(' ')}'.toLowerCase();
    double matchFor(String type) {
      final keywords = _contentKeywords[type] ?? const <String>[];
      if (keywords.isEmpty) return 0.2;
      final hits = keywords.where((k) => text.contains(k)).length;
      if (hits == 0) return 0.2;
      return (hits / keywords.length).clamp(0.2, 1.0);
    }

    var weighted = 0.0;
    normPrefs.forEach((type, weight) {
      weighted += weight * matchFor(type);
    });
    return weighted.clamp(0, 1).toDouble();
  }

  double _qualityScore(Vetrina v) {
    final ranking = v.ranking;
    final raw = _asDouble(
          ranking['finalScore30d'] ??
              ranking['finalScoreTotal'] ??
              ranking['score'],
        ) ??
        0;
    if (raw <= 0) return 0.45;
    final normalized = raw > 1 ? (raw / 100.0) : raw;
    return normalized.clamp(0.0, 1.0);
  }

  double _freshnessScore(DateTime createdAt) {
    final ageDays = DateTime.now().difference(createdAt).inHours / 24.0;
    final score = math.exp(-(ageDays / 30.0));
    return score.clamp(0.0, 1.0);
  }

  double _moderationScore(Vetrina v) {
    var score = 0.0;
    if (v.status == 'active') score += 0.25;
    if (v.ruleOptions['no_spam'] == true) score += 0.20;
    if (v.ruleOptions['stay_on_topic'] == true) score += 0.20;
    if (v.ruleOptions['cite_sources_5w'] == true) score += 0.20;
    if (v.coreRules.contains('be_civil')) score += 0.15;
    return score.clamp(0.0, 1.0);
  }

  Map<String, double> _normalizeMap(Map<String, double> map) {
    final cleaned = <String, double>{};
    for (final e in map.entries) {
      if (e.value <= 0) continue;
      cleaned[e.key] = e.value;
    }
    final total = cleaned.values.fold<double>(0.0, (a, b) => a + b);
    if (total <= 0) return const <String, double>{};
    return cleaned.map((k, v) => MapEntry(k, (v / total).clamp(0.0, 1.0)));
  }

  static const Map<String, List<String>> _contentKeywords =
      <String, List<String>>{
    'photo': <String>[
      'photo',
      'image',
      'picture',
      'foto',
      'immagine',
      'camera',
      'scatto',
    ],
    'video': <String>[
      'video',
      'clip',
      'reel',
      'stream',
      'live',
    ],
    'document': <String>[
      'document',
      'doc',
      'pdf',
      'report',
      'paper',
      'whitepaper',
      'documento',
    ],
    'link': <String>[
      'link',
      'source',
      'news',
      'article',
      'fonte',
      'notizia',
    ],
    'text': <String>[
      'discussion',
      'text',
      'opinion',
      'comment',
      'discussione',
      'testo',
      'commento',
    ],
    'live': <String>[
      'live',
      'stream',
      'diretta',
      'evento',
      'event',
    ],
  };
}

double? _asDouble(dynamic value) {
  if (value is num) return value.toDouble();
  if (value == null) return null;
  return double.tryParse(value.toString());
}

String _norm(String input) => input.trim().toLowerCase();

Set<String> _tokenize(String input) {
  final matches = RegExp(r'[a-zA-Z0-9]{3,}').allMatches(input.toLowerCase());
  return matches
      .map((m) => m.group(0) ?? '')
      .where((s) => s.isNotEmpty)
      .toSet();
}
