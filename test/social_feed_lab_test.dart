import 'package:flutter_test/flutter_test.dart';
import 'package:veil_clean/services/social_feed_recommendation_service.dart';

import '../tool/social_feed_lab/evaluator.dart';
import '../tool/social_feed_lab/in_memory_db.dart';
import '../tool/social_feed_lab/metrics.dart';
import '../tool/social_feed_lab/synthetic_data.dart';

void main() {
  group('Social feed lab metrics', () {
    test('computes precision/recall/f1/ndcg in [0,1]', () {
      final ranked = ['a', 'b', 'c', 'd', 'e'];
      final relevant = {'a', 'c', 'z'};
      final p = precisionAtK(rankedIds: ranked, relevantIds: relevant, k: 3);
      final r = recallAtK(rankedIds: ranked, relevantIds: relevant, k: 3);
      final f1 = f1Score(precision: p, recall: r);
      final ndcg = ndcgAtK(rankedIds: ranked, relevantIds: relevant, k: 3);
      expect(p, inInclusiveRange(0, 1));
      expect(r, inInclusiveRange(0, 1));
      expect(f1, inInclusiveRange(0, 1));
      expect(ndcg, inInclusiveRange(0, 1));
    });
  });

  group('Social feed evaluator', () {
    test('runs on synthetic dataset without production dependencies', () {
      final synthetic = SocialFeedSyntheticGenerator(seed: 7).generate(
        usersCount: 8,
        itemsCount: 30,
        interactionsPerUser: 10,
      );
      final db = SocialFeedInMemoryDb()..seed(synthetic);
      const recommender = SocialFeedRecommendationService();
      final eval = SocialFeedEvaluator(recommender: recommender, db: db);
      final result = eval.evaluate(users: synthetic.users, k: 5);

      expect(result.usersEvaluated, greaterThan(0));
      expect(result.precision, inInclusiveRange(0, 1));
      expect(result.recall, inInclusiveRange(0, 1));
      expect(result.f1, inInclusiveRange(0, 1));
      expect(result.ndcg, inInclusiveRange(0, 1));
    });
  });
}
