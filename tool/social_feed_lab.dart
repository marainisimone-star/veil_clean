import 'dart:convert';
import 'dart:io';

import 'package:veil_clean/services/social_feed_recommendation_service.dart';

import 'social_feed_lab/evaluator.dart';
import 'social_feed_lab/in_memory_db.dart';
import 'social_feed_lab/synthetic_data.dart';

Future<void> main(List<String> args) async {
  const isProduct = bool.fromEnvironment('dart.vm.product');
  if (isProduct) {
    stderr.writeln(
      'Refusing to run social feed test lab in product mode.',
    );
    exitCode = 2;
    return;
  }

  final users = _readInt(args, '--users', fallback: 40);
  final items = _readInt(args, '--items', fallback: 260);
  final interactionsPerUser = _readInt(args, '--interactions', fallback: 24);
  final k = _readInt(args, '--k', fallback: 10);
  final seed = _readInt(args, '--seed', fallback: 42);
  final minPrecision = _readDouble(args, '--min-precision', fallback: 0.0);
  final minRecall = _readDouble(args, '--min-recall', fallback: 0.0);
  final minF1 = _readDouble(args, '--min-f1', fallback: 0.0);
  final minNdcg = _readDouble(args, '--min-ndcg', fallback: 0.75);
  final out = _readString(
    args,
    '--out',
    fallback: 'dev_artifacts/social_feed_lab/latest.json',
  );

  final generator = SocialFeedSyntheticGenerator(seed: seed);
  final dataset = generator.generate(
    usersCount: users,
    itemsCount: items,
    interactionsPerUser: interactionsPerUser,
  );

  final db = SocialFeedInMemoryDb()..seed(dataset);
  const recommender = SocialFeedRecommendationService();
  final evaluator = SocialFeedEvaluator(recommender: recommender, db: db);

  final result = evaluator.evaluate(users: dataset.users, k: k);
  final payload = <String, dynamic>{
    'mode': 'dev_test_only',
    'seed': seed,
    'users': users,
    'items': items,
    'interactions_per_user': interactionsPerUser,
    'thresholds': {
      'min_precision_at_k': minPrecision,
      'min_recall_at_k': minRecall,
      'min_f1_at_k': minF1,
      'min_ndcg_at_k': minNdcg,
    },
    ...result.toJson(),
    'generatedAt': DateTime.now().toIso8601String(),
  };

  final outFile = File(out);
  await outFile.parent.create(recursive: true);
  await outFile.writeAsString(
    const JsonEncoder.withIndent('  ').convert(payload),
  );

  stdout.writeln('Social feed lab completed.');
  stdout.writeln('Output: ${outFile.path}');
  stdout.writeln(
    'P@K=${result.precision.toStringAsFixed(4)} '
    'R@K=${result.recall.toStringAsFixed(4)} '
    'F1@K=${result.f1.toStringAsFixed(4)} '
    'NDCG@K=${result.ndcg.toStringAsFixed(4)}',
  );

  final go = result.precision >= minPrecision &&
      result.recall >= minRecall &&
      result.f1 >= minF1 &&
      result.ndcg >= minNdcg;
  if (go) {
    stdout.writeln(
      'GO: thresholds passed '
      '(minP=${minPrecision.toStringAsFixed(3)}, '
      'minR=${minRecall.toStringAsFixed(3)}, '
      'minF1=${minF1.toStringAsFixed(3)}, '
      'minNDCG=${minNdcg.toStringAsFixed(3)}).',
    );
    exitCode = 0;
  } else {
    stderr.writeln(
      'NO-GO: thresholds not met '
      '(minP=${minPrecision.toStringAsFixed(3)}, '
      'minR=${minRecall.toStringAsFixed(3)}, '
      'minF1=${minF1.toStringAsFixed(3)}, '
      'minNDCG=${minNdcg.toStringAsFixed(3)}).',
    );
    exitCode = 3;
  }
}

int _readInt(List<String> args, String name, {required int fallback}) {
  final value = _readString(args, name, fallback: '$fallback');
  return int.tryParse(value) ?? fallback;
}

double _readDouble(List<String> args, String name, {required double fallback}) {
  final value = _readString(args, name, fallback: '$fallback');
  return double.tryParse(value) ?? fallback;
}

String _readString(List<String> args, String name, {required String fallback}) {
  for (var i = 0; i < args.length; i++) {
    if (args[i] != name) continue;
    final next = i + 1;
    if (next < args.length) return args[next];
  }
  return fallback;
}
