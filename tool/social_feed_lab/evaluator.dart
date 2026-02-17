import 'package:veil_clean/models/vetrina.dart';
import 'package:veil_clean/services/social_feed_recommendation_service.dart';

import 'in_memory_db.dart';
import 'metrics.dart';

class FeedEvalResult {
  FeedEvalResult({
    required this.usersEvaluated,
    required this.k,
    required this.precision,
    required this.recall,
    required this.f1,
    required this.ndcg,
  });

  final int usersEvaluated;
  final int k;
  final double precision;
  final double recall;
  final double f1;
  final double ndcg;

  Map<String, dynamic> toJson() => {
        'usersEvaluated': usersEvaluated,
        'k': k,
        'precision_at_k': precision,
        'recall_at_k': recall,
        'f1_at_k': f1,
        'ndcg_at_k': ndcg,
      };
}

class SocialFeedEvaluator {
  SocialFeedEvaluator({
    required SocialFeedRecommendationService recommender,
    required SocialFeedInMemoryDb db,
  })  : _recommender = recommender,
        _db = db;

  final SocialFeedRecommendationService _recommender;
  final SocialFeedInMemoryDb _db;

  FeedEvalResult evaluate({
    required List<String> users,
    required int k,
  }) {
    var pSum = 0.0;
    var rSum = 0.0;
    var f1Sum = 0.0;
    var ndcgSum = 0.0;
    var n = 0;

    for (final userId in users) {
      final relevant = _db.relevantFor(userId);
      if (relevant.isEmpty) continue;
      final profile = _buildProfile(userId);
      final ranked = _recommender.rank(
        items: _db.allItems(),
        userId: userId,
        vetrinaAffinity: profile.vetrinaAffinity,
        tagAffinity: profile.tagAffinity,
        contentTypeAffinity: profile.contentTypeAffinity,
        relatedVetrinaIds: profile.relatedVetrinaIds,
      );
      final rankedIds = ranked.map((e) => e.id).toList(growable: false);

      final p = precisionAtK(rankedIds: rankedIds, relevantIds: relevant, k: k);
      final r = recallAtK(rankedIds: rankedIds, relevantIds: relevant, k: k);
      final f1 = f1Score(precision: p, recall: r);
      final nDcg = ndcgAtK(rankedIds: rankedIds, relevantIds: relevant, k: k);

      pSum += p;
      rSum += r;
      f1Sum += f1;
      ndcgSum += nDcg;
      n += 1;
    }

    if (n == 0) {
      return FeedEvalResult(
        usersEvaluated: 0,
        k: k,
        precision: 0,
        recall: 0,
        f1: 0,
        ndcg: 0,
      );
    }

    return FeedEvalResult(
      usersEvaluated: n,
      k: k,
      precision: pSum / n,
      recall: rSum / n,
      f1: f1Sum / n,
      ndcg: ndcgSum / n,
    );
  }

  _UserProfile _buildProfile(String userId) {
    final interactions = _db.interactionsFor(userId);
    final allItems = _db.allItems();
    final byId = {for (final v in allItems) v.id: v};

    final vetrinaAffinity = <String, double>{};
    final tagAffinity = <String, double>{};
    final contentTypeAffinity = <String, double>{};
    final related = <String>{};

    for (final it in interactions) {
      final weight = _kindWeight(it.kind);
      vetrinaAffinity[it.vetrinaId] =
          (vetrinaAffinity[it.vetrinaId] ?? 0) + weight;

      final v = byId[it.vetrinaId];
      if (v == null) continue;
      for (final tag in v.tags) {
        final key = tag.trim().toLowerCase();
        if (key.isEmpty) continue;
        tagAffinity[key] = (tagAffinity[key] ?? 0) + weight;
      }
      for (final type in _detectTypes(v)) {
        contentTypeAffinity[type] = (contentTypeAffinity[type] ?? 0) + weight;
      }
      related.add(v.id);
    }

    return _UserProfile(
      vetrinaAffinity: vetrinaAffinity,
      tagAffinity: tagAffinity,
      contentTypeAffinity: contentTypeAffinity,
      relatedVetrinaIds: related,
    );
  }

  double _kindWeight(String kind) {
    switch (kind) {
      case 'share':
        return 3.0;
      case 'comment':
        return 2.2;
      case 'like':
        return 1.4;
      default:
        return 1.0;
    }
  }

  Set<String> _detectTypes(Vetrina vetrina) {
    final t = '${vetrina.title} ${vetrina.theme} ${vetrina.tags.join(' ')}'
        .toLowerCase();
    final out = <String>{};
    if (t.contains('photo') || t.contains('foto')) out.add('photo');
    if (t.contains('video') || t.contains('reel')) out.add('video');
    if (t.contains('doc') || t.contains('pdf')) out.add('document');
    if (t.contains('link') || t.contains('news') || t.contains('article')) {
      out.add('link');
    }
    if (out.isEmpty) out.add('text');
    return out;
  }
}

class _UserProfile {
  _UserProfile({
    required this.vetrinaAffinity,
    required this.tagAffinity,
    required this.contentTypeAffinity,
    required this.relatedVetrinaIds,
  });

  final Map<String, double> vetrinaAffinity;
  final Map<String, double> tagAffinity;
  final Map<String, double> contentTypeAffinity;
  final Set<String> relatedVetrinaIds;
}
