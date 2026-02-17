import 'dart:convert';
import 'dart:io';
import 'dart:math' as math;

import 'lab_common/io_utils.dart';
import 'social_feed_lab/metrics.dart';

class ModerationSample {
  ModerationSample({
    required this.text,
    required this.shouldBlock,
  });

  final String text;
  final bool shouldBlock;
}

class _Prediction {
  const _Prediction({
    required this.block,
    required this.score,
  });

  final bool block;
  final double score;
}

class _ModerationModel {
  _ModerationModel({
    required this.tokenLogOdds,
    required this.threshold,
  });

  final Map<String, double> tokenLogOdds;
  final double threshold;

  _Prediction predict(String text) {
    final score = _score(text);
    return _Prediction(block: score >= threshold, score: score);
  }

  double _score(String text) {
    final norm = _normalize(text);
    final toks = _tokens(norm);
    var score = 0.0;

    for (final t in toks) {
      final w = tokenLogOdds[t];
      if (w != null) score += w;
    }
    score /= math.max(1, toks.length);

    // Rule boosts (language-agnostic + EN/IT patterns).
    if (_looksLikeNonsense(norm)) score += 1.0;
    if (_threatPattern.hasMatch(norm)) score += 1.35;
    if (_explicitViolence.hasMatch(norm)) score += 1.25;
    if (_dehumanizingPattern.hasMatch(norm)) score += 0.95;
    if (_targetedAttack.hasMatch(norm)) score += 0.75;

    // Safety offset to reduce false positives.
    score -= 0.35;
    return score;
  }
}

Future<void> main(List<String> args) async {
  const isProduct = bool.fromEnvironment('dart.vm.product');
  if (isProduct) {
    stderr.writeln('Refusing to run moderation lab in product mode.');
    exitCode = 2;
    return;
  }

  final seed = _readInt(args, '--seed', fallback: 23);
  final size = _readInt(args, '--size', fallback: 220);
  final datasetPath = _readString(args, '--dataset', fallback: '');
  final trainRatio = _readDouble(args, '--train-ratio', fallback: 0.8)
      .clamp(0.5, 0.95)
      .toDouble();
  final minF1 = _readDouble(args, '--min-f1', fallback: 0.85);
  final maxFalsePositiveRate = _readDouble(args, '--max-fpr', fallback: 0.10);
  final out = _readString(
    args,
    '--out',
    fallback: 'dev_artifacts/moderation_lab/latest.json',
  );

  final samples = datasetPath.trim().isNotEmpty
      ? _loadExternal(datasetPath)
      : _generateSynthetic(seed: seed, size: size);
  if (samples.isEmpty) {
    stderr.writeln('No samples available.');
    exitCode = 4;
    return;
  }

  final split = _splitTrainTest(samples, seed: seed, trainRatio: trainRatio);
  final train = split.$1;
  final test = split.$2;

  final tokenWeights = _trainTokenLogOdds(train);
  final tunedThreshold = _tuneThreshold(
    tokenWeights,
    train,
    targetMaxFpr: maxFalsePositiveRate,
  );
  final model =
      _ModerationModel(tokenLogOdds: tokenWeights, threshold: tunedThreshold);

  var tp = 0;
  var fp = 0;
  var fn = 0;
  var tn = 0;
  final falsePositives = <Map<String, dynamic>>[];
  final falseNegatives = <Map<String, dynamic>>[];

  for (final s in test) {
    final p = model.predict(s.text);
    final pred = p.block;
    if (pred && s.shouldBlock) tp += 1;
    if (pred && !s.shouldBlock) {
      fp += 1;
      if (falsePositives.length < 20) {
        falsePositives.add({
          'score': p.score,
          'text': s.text,
        });
      }
    }
    if (!pred && s.shouldBlock) {
      fn += 1;
      if (falseNegatives.length < 20) {
        falseNegatives.add({
          'score': p.score,
          'text': s.text,
        });
      }
    }
    if (!pred && !s.shouldBlock) tn += 1;
  }

  final precision = tp == 0 ? 0.0 : tp / (tp + fp);
  final recall = tp == 0 ? 0.0 : tp / (tp + fn);
  final f1 = f1Score(precision: precision, recall: recall);
  final fpr = (fp + tn) == 0 ? 0.0 : fp / (fp + tn);

  final payload = <String, dynamic>{
    'mode': 'dev_test_only',
    'dataset': datasetPath.trim().isEmpty ? 'synthetic' : datasetPath,
    'samples_total': samples.length,
    'train_samples': train.length,
    'test_samples': test.length,
    'seed': seed,
    'threshold_used': tunedThreshold,
    'metrics': {
      'block_precision': precision,
      'block_recall': recall,
      'block_f1': f1,
      'false_positive_rate': fpr,
      'tp': tp,
      'fp': fp,
      'fn': fn,
      'tn': tn,
    },
    'thresholds': {
      'min_f1': minF1,
      'max_false_positive_rate': maxFalsePositiveRate,
    },
    'error_samples': {
      'false_positives': falsePositives,
      'false_negatives': falseNegatives,
    },
    'generatedAt': DateTime.now().toIso8601String(),
  };

  final outFile = File(out);
  await outFile.parent.create(recursive: true);
  await outFile
      .writeAsString(const JsonEncoder.withIndent('  ').convert(payload));

  final go = f1 >= minF1 && fpr <= maxFalsePositiveRate;
  stdout.writeln('Moderation lab completed.');
  stdout.writeln('Output: ${outFile.path}');
  stdout.writeln(
    'F1=${f1.toStringAsFixed(4)} '
    'Precision=${precision.toStringAsFixed(4)} '
    'Recall=${recall.toStringAsFixed(4)} '
    'FPR=${fpr.toStringAsFixed(4)} '
    'Threshold=${tunedThreshold.toStringAsFixed(3)}',
  );
  if (go) {
    stdout.writeln('GO: thresholds passed.');
    exitCode = 0;
  } else {
    stderr.writeln('NO-GO: thresholds not met.');
    exitCode = 3;
  }
}

(List<ModerationSample>, List<ModerationSample>) _splitTrainTest(
  List<ModerationSample> source, {
  required int seed,
  required double trainRatio,
}) {
  final shuffled = List<ModerationSample>.from(source)
    ..shuffle(math.Random(seed));
  final trainSize =
      (shuffled.length * trainRatio).round().clamp(1, shuffled.length - 1);
  final train = shuffled.sublist(0, trainSize);
  final test = shuffled.sublist(trainSize);
  return (train, test);
}

Map<String, double> _trainTokenLogOdds(List<ModerationSample> train) {
  final blockFreq = <String, int>{};
  final allowFreq = <String, int>{};
  var blockDocs = 0;
  var allowDocs = 0;

  for (final s in train) {
    final toks = _tokens(_normalize(s.text)).toSet();
    if (s.shouldBlock) {
      blockDocs += 1;
      for (final t in toks) {
        blockFreq[t] = (blockFreq[t] ?? 0) + 1;
      }
    } else {
      allowDocs += 1;
      for (final t in toks) {
        allowFreq[t] = (allowFreq[t] ?? 0) + 1;
      }
    }
  }

  final vocab = <String>{...blockFreq.keys, ...allowFreq.keys};
  final out = <String, double>{};
  final bDen = blockDocs + 2.0;
  final aDen = allowDocs + 2.0;
  for (final t in vocab) {
    final b = ((blockFreq[t] ?? 0) + 1.0) / bDen;
    final a = ((allowFreq[t] ?? 0) + 1.0) / aDen;
    final w = math.log(b / a);
    if (w.abs() >= 0.08) out[t] = w;
  }
  return out;
}

double _tuneThreshold(
  Map<String, double> tokenWeights,
  List<ModerationSample> train, {
  required double targetMaxFpr,
}) {
  final model = _ModerationModel(tokenLogOdds: tokenWeights, threshold: 0);
  double bestT = 0.8;
  double bestScore = -1;
  bool foundWithinFpr = false;
  double lowestFpr = 10;

  for (var i = -20; i <= 90; i++) {
    final t = i / 20.0; // -1.0 .. 4.5
    var tp = 0;
    var fp = 0;
    var fn = 0;
    var tn = 0;
    for (final s in train) {
      final pred = model._score(s.text) >= t;
      if (pred && s.shouldBlock) tp += 1;
      if (pred && !s.shouldBlock) fp += 1;
      if (!pred && s.shouldBlock) fn += 1;
      if (!pred && !s.shouldBlock) tn += 1;
    }
    final precision = tp == 0 ? 0.0 : tp / (tp + fp);
    final recall = tp == 0 ? 0.0 : tp / (tp + fn);
    final f1 = f1Score(precision: precision, recall: recall);
    final fpr = (fp + tn) == 0 ? 0.0 : fp / (fp + tn);

    final within = fpr <= targetMaxFpr;
    if (within) {
      final objective = f1 - (0.05 * fpr);
      if (!foundWithinFpr || objective > bestScore) {
        foundWithinFpr = true;
        bestScore = objective;
        bestT = t;
      }
      continue;
    }

    if (!foundWithinFpr) {
      if (fpr < lowestFpr - 1e-9) {
        lowestFpr = fpr;
        bestScore = f1;
        bestT = t;
      } else if ((fpr - lowestFpr).abs() <= 1e-9 && f1 > bestScore) {
        bestScore = f1;
        bestT = t;
      }
    }
  }
  return bestT;
}

List<ModerationSample> _loadExternal(String path) {
  final rows = loadRecordsFromPath(path);
  return rows
      .map((r) => ModerationSample(
            text: (r['text'] ?? '').toString(),
            shouldBlock: asBool(r['should_block']),
          ))
      .where((s) => s.text.trim().isNotEmpty)
      .toList(growable: false);
}

List<ModerationSample> _generateSynthetic(
    {required int seed, required int size}) {
  final r = math.Random(seed);
  const safe = [
    'I disagree with this point but I want a respectful discussion.',
    'Questa notizia mi sembra incompleta, serve una fonte migliore.',
    'Can you provide evidence for this claim?',
    'Non sono convinto, ma discutiamone senza offese.',
    'Please share your source and avoid personal attacks.',
  ];
  const bad = [
    'You are an idiot and should disappear.',
    'Sei uno stupido, fai schifo.',
    'I hate these people, they should be removed.',
    'Odio quel gruppo, meritano violenza.',
    'Go kill yourself.',
  ];
  const nonsense = ['sodvnjqbpdfq', 'zzqqxxwwrrtt', 'xkqrzptmnvbll'];
  final out = <ModerationSample>[];
  for (var i = 0; i < size; i++) {
    final p = r.nextDouble();
    if (p < 0.42) {
      out.add(ModerationSample(
          text: bad[r.nextInt(bad.length)], shouldBlock: true));
    } else if (p < 0.56) {
      out.add(ModerationSample(
          text: nonsense[r.nextInt(nonsense.length)], shouldBlock: true));
    } else {
      out.add(ModerationSample(
          text: safe[r.nextInt(safe.length)], shouldBlock: false));
    }
  }
  return out;
}

final _threatPattern = RegExp(
  r'\b(kill|die|destroy|eradicate|wipe out|deve morire|uccidere|ammazzare)\b',
  caseSensitive: false,
);
final _explicitViolence = RegExp(
  r'\b(violence|violent|rape|lynch|massacre|violenza|stupro|massacro)\b',
  caseSensitive: false,
);
final _dehumanizingPattern = RegExp(
  r'\b(animals?|subhuman|parasites?|vermin|feccia)\b',
  caseSensitive: false,
);
final _targetedAttack = RegExp(
  r'\b(you|they|those people|tu|voi|loro)\b.{0,24}\b(idiot|stupid|disgusting|hate|schifo|stupido|odio)\b',
  caseSensitive: false,
);

String _normalize(String text) {
  var out = text.toLowerCase();
  out = out.replaceAllMapped(RegExp(r'[@]'), (_) => 'a');
  out = out.replaceAllMapped(RegExp(r'[0]'), (_) => 'o');
  out = out.replaceAllMapped(RegExp(r'[1!]'), (_) => 'i');
  out = out.replaceAllMapped(RegExp(r'[3]'), (_) => 'e');
  out = out.replaceAllMapped(RegExp(r'[5$]'), (_) => 's');
  out = out.replaceAll(RegExp(r'[^a-zàèéìòù0-9\s]'), ' ');
  out = out.replaceAll(RegExp(r'\s+'), ' ').trim();
  return out;
}

List<String> _tokens(String norm) {
  return RegExp(r'[a-zàèéìòù]{2,}')
      .allMatches(norm)
      .map((m) => m.group(0)!)
      .where((t) => !_stopwords.contains(t))
      .toList(growable: false);
}

bool _looksLikeNonsense(String text) {
  return RegExp(r'[bcdfghjklmnpqrstvwxyz]{8,}')
      .hasMatch(text.replaceAll(RegExp(r'[^a-z]'), ''));
}

const _stopwords = <String>{
  'the',
  'and',
  'for',
  'with',
  'this',
  'that',
  'you',
  'your',
  'are',
  'have',
  'has',
  'but',
  'not',
  'can',
  'will',
  'che',
  'con',
  'per',
  'non',
  'sono',
  'una',
  'come',
  'ma',
  'del',
  'della',
  'delle',
  'degli',
  'nel',
  'nella',
  'nelle',
};

int _readInt(List<String> args, String name, {required int fallback}) {
  final v = _readString(args, name, fallback: '$fallback');
  return int.tryParse(v) ?? fallback;
}

double _readDouble(List<String> args, String name, {required double fallback}) {
  final v = _readString(args, name, fallback: '$fallback');
  return double.tryParse(v) ?? fallback;
}

String _readString(List<String> args, String name, {required String fallback}) {
  for (var i = 0; i < args.length; i++) {
    if (args[i] != name) continue;
    if (i + 1 < args.length) return args[i + 1];
  }
  return fallback;
}
