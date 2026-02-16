import 'package:flutter_test/flutter_test.dart';
import 'package:veil_clean/models/vetrina.dart';
import 'package:veil_clean/services/social_feed_recommendation_service.dart';

void main() {
  group('SocialFeedRecommendationService', () {
    const service = SocialFeedRecommendationService();

    test('boosts items with stronger interaction and relation signals', () {
      final now = DateTime.now();
      final a = _vetrina(
        id: 'a',
        title: 'Global News',
        tags: const ['news', 'analysis'],
        creatorId: 'u2',
        createdAt: now.subtract(const Duration(days: 2)),
      );
      final b = _vetrina(
        id: 'b',
        title: 'Photo Journal',
        tags: const ['photo', 'travel'],
        creatorId: 'u1',
        createdAt: now.subtract(const Duration(days: 5)),
      );

      final ranked = service.rank(
        items: [a, b],
        userId: 'u1',
        vetrinaAffinity: const {'a': 10, 'b': 1},
        tagAffinity: const {'news': 6, 'analysis': 4},
        contentTypeAffinity: const {'text': 4, 'link': 3},
        relatedVetrinaIds: const {'a'},
      );

      expect(ranked.first.id, 'a');
    });
  });
}

Vetrina _vetrina({
  required String id,
  required String title,
  required List<String> tags,
  required String creatorId,
  required DateTime createdAt,
}) {
  return Vetrina(
    id: id,
    title: title,
    theme: 'General',
    tags: tags,
    creatorId: creatorId,
    createdAt: createdAt,
    visibility: 'public',
    status: 'active',
    coreRules: const ['no_insults', 'no_discrimination', 'be_civil'],
    ruleOptions: const {
      'cite_sources_5w': true,
      'stay_on_topic': true,
      'no_spam': true,
    },
    guidelines: const [],
    quizEnabled: false,
    quizLink: null,
    rulesCoreVersion: 'v1',
    rulesCustom: const {},
    accessPolicy: const {},
    parentVetrinaId: null,
    counters: const {},
    ranking: const {'finalScore30d': 70.0},
    coverTone: null,
    coverUrl: null,
  );
}
