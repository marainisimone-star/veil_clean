import 'dart:math' as math;

double precisionAtK({
  required List<String> rankedIds,
  required Set<String> relevantIds,
  required int k,
}) {
  if (k <= 0 || rankedIds.isEmpty || relevantIds.isEmpty) return 0.0;
  final limit = k < rankedIds.length ? k : rankedIds.length;
  var hits = 0;
  for (var i = 0; i < limit; i++) {
    if (relevantIds.contains(rankedIds[i])) hits += 1;
  }
  return hits / limit;
}

double recallAtK({
  required List<String> rankedIds,
  required Set<String> relevantIds,
  required int k,
}) {
  if (k <= 0 || rankedIds.isEmpty || relevantIds.isEmpty) return 0.0;
  final limit = k < rankedIds.length ? k : rankedIds.length;
  var hits = 0;
  for (var i = 0; i < limit; i++) {
    if (relevantIds.contains(rankedIds[i])) hits += 1;
  }
  return hits / relevantIds.length;
}

double f1Score({
  required double precision,
  required double recall,
}) {
  if (precision <= 0 || recall <= 0) return 0.0;
  return 2 * precision * recall / (precision + recall);
}

double ndcgAtK({
  required List<String> rankedIds,
  required Set<String> relevantIds,
  required int k,
}) {
  if (k <= 0 || rankedIds.isEmpty || relevantIds.isEmpty) return 0.0;
  final limit = k < rankedIds.length ? k : rankedIds.length;
  double dcg = 0.0;
  for (var i = 0; i < limit; i++) {
    if (relevantIds.contains(rankedIds[i])) {
      final rank = i + 1;
      dcg += 1.0 / _log2(rank + 1.0);
    }
  }
  double idcg = 0.0;
  final idealHits = relevantIds.length < limit ? relevantIds.length : limit;
  for (var i = 0; i < idealHits; i++) {
    final rank = i + 1;
    idcg += 1.0 / _log2(rank + 1.0);
  }
  if (idcg <= 0) return 0.0;
  return dcg / idcg;
}

double _log2(double x) => x <= 0 ? 0 : math.log(x) / math.ln2;
