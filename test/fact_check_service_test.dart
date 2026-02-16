import 'package:flutter_test/flutter_test.dart';
import 'package:veil_clean/models/fact_check_result.dart';
import 'package:veil_clean/services/fact_check_service.dart';

void main() {
  group('LocalHeuristicFactCheckService', () {
    const service = LocalHeuristicFactCheckService();

    test(
        '4W complete + source with unproven causal attribution => review required',
        () async {
      final result = await service.analyze(
        'He was killed in Moscow in 2024 according to https://reuters.com/world/news because of political repression.',
      );

      expect(result.who, FactCheckWStatus.confirmed);
      expect(result.what, FactCheckWStatus.confirmed);
      expect(result.when, FactCheckWStatus.confirmed);
      expect(result.where, FactCheckWStatus.confirmed);
      expect(result.sources, isNotEmpty);
      expect(result.overallConfidence, 1.0);
      expect(result.needsReview, isTrue);
      expect(result.causeClaim, isNotEmpty);
      expect(result.causeStatus, FactCheckCauseStatus.plausible);
      expect(result.whyHypotheses, isNotEmpty);
    });

    test('4W complete but no source => review required', () async {
      final result = await service.analyze(
        'He was killed in Moscow in 2024 because of political repression.',
      );

      expect(result.who, FactCheckWStatus.confirmed);
      expect(result.what, FactCheckWStatus.confirmed);
      expect(result.when, FactCheckWStatus.confirmed);
      expect(result.where, FactCheckWStatus.confirmed);
      expect(result.sources, isEmpty);
      expect(result.overallConfidence, 0.8);
      expect(result.needsReview, isTrue);
    });

    test('Missing essential Ws => review required with lower confidence',
        () async {
      final result = await service.analyze(
        'Killed 2024 according to https://bbc.com/news/12345.',
      );

      expect(result.who, FactCheckWStatus.missing);
      expect(result.what, FactCheckWStatus.confirmed);
      expect(result.when, FactCheckWStatus.confirmed);
      expect(result.where, FactCheckWStatus.missing);
      expect(result.sources, isNotEmpty);
      expect(result.overallConfidence, closeTo(0.6, 0.001));
      expect(result.needsReview, isTrue);
    });

    test('Non-factual text does not force review and keeps why hypothesis',
        () async {
      final result = await service.analyze(
        'Discussion helps clarity because motives matter.',
      );

      expect(result.needsReview, isFalse);
      expect(result.sources, isEmpty);
      expect(result.whyHypotheses, isNotEmpty);
    });

    test('No explicit why produces fallback why hypothesis', () async {
      final result = await service.analyze(
        'He announced the policy in Rome in 2024 according to https://example.com/report.',
      );

      expect(
        result.whyHypotheses.first,
        contains('Hypothesis pending'),
      );
    });
  });
}
