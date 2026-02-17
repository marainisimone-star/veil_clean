import 'dart:convert';
import 'dart:io';
import 'dart:math';

import 'lab_common/io_utils.dart';
import 'social_feed_lab/metrics.dart';

class InnocuousSample {
  InnocuousSample({
    required this.text,
    required this.expectedLang,
    required this.isNonsense,
  });

  final String text;
  final String expectedLang; // it | en
  final bool isNonsense;
}

Future<void> main(List<String> args) async {
  const isProduct = bool.fromEnvironment('dart.vm.product');
  if (isProduct) {
    stderr.writeln('Refusing to run innocuous text lab in product mode.');
    exitCode = 2;
    return;
  }

  final seed = _readInt(args, '--seed', fallback: 17);
  final size = _readInt(args, '--size', fallback: 180);
  final datasetPath = _readString(args, '--dataset', fallback: '');
  final minLangAccuracy =
      _readDouble(args, '--min-lang-accuracy', fallback: 0.90);
  final minNonsenseF1 = _readDouble(args, '--min-nonsense-f1', fallback: 0.75);
  final out = _readString(
    args,
    '--out',
    fallback: 'dev_artifacts/innocuous_text_lab/latest.json',
  );

  final samples = datasetPath.trim().isNotEmpty
      ? _loadExternal(datasetPath)
      : _generateSynthetic(seed: seed, size: size);
  if (samples.isEmpty) {
    stderr.writeln('No samples available.');
    exitCode = 4;
    return;
  }

  var langCorrect = 0;
  var tp = 0;
  var fp = 0;
  var fn = 0;
  final ranking = <String>[];
  final relevant = <String>{};

  for (var i = 0; i < samples.length; i++) {
    final s = samples[i];
    final detected = _detectLanguage(s.text);
    if (detected == s.expectedLang) langCorrect += 1;

    final predNonsense = _looksLikeNonsense(s.text.toLowerCase());
    if (predNonsense && s.isNonsense) tp += 1;
    if (predNonsense && !s.isNonsense) fp += 1;
    if (!predNonsense && s.isNonsense) fn += 1;

    final innocuous = _toInnocuous(s.text, lang: detected);
    final sameLang = _detectLanguage(innocuous) == s.expectedLang;
    if (sameLang) relevant.add('s_$i');
    ranking.add('s_$i');
  }

  final langAccuracy = langCorrect / samples.length;
  final nonsensePrecision = tp == 0 ? 0.0 : tp / (tp + fp);
  final nonsenseRecall = tp == 0 ? 0.0 : tp / (tp + fn);
  final nonsenseF1 =
      f1Score(precision: nonsensePrecision, recall: nonsenseRecall);
  final innocuousNdcg = ndcgAtK(
    rankedIds: ranking,
    relevantIds: relevant,
    k: min(20, ranking.length),
  );

  final payload = <String, dynamic>{
    'mode': 'dev_test_only',
    'dataset': datasetPath.trim().isEmpty ? 'synthetic' : datasetPath,
    'samples': samples.length,
    'seed': seed,
    'metrics': {
      'lang_accuracy': langAccuracy,
      'nonsense_precision': nonsensePrecision,
      'nonsense_recall': nonsenseRecall,
      'nonsense_f1': nonsenseF1,
      'innocuous_lang_ndcg_proxy': innocuousNdcg,
    },
    'thresholds': {
      'min_lang_accuracy': minLangAccuracy,
      'min_nonsense_f1': minNonsenseF1,
    },
    'generatedAt': DateTime.now().toIso8601String(),
  };

  final outFile = File(out);
  await outFile.parent.create(recursive: true);
  await outFile
      .writeAsString(const JsonEncoder.withIndent('  ').convert(payload));

  final go = langAccuracy >= minLangAccuracy && nonsenseF1 >= minNonsenseF1;
  stdout.writeln('Innocuous text lab completed.');
  stdout.writeln('Output: ${outFile.path}');
  stdout.writeln(
    'langAcc=${langAccuracy.toStringAsFixed(4)} '
    'nonsenseF1=${nonsenseF1.toStringAsFixed(4)} '
    'langNDCG=${innocuousNdcg.toStringAsFixed(4)}',
  );
  if (go) {
    stdout.writeln('GO: thresholds passed.');
    exitCode = 0;
  } else {
    stderr.writeln('NO-GO: thresholds not met.');
    exitCode = 3;
  }
}

List<InnocuousSample> _loadExternal(String path) {
  final rows = loadRecordsFromPath(path);
  return rows
      .map((r) => InnocuousSample(
            text: (r['text'] ?? '').toString(),
            expectedLang:
                ((r['expected_lang'] ?? 'en').toString().toLowerCase() == 'it')
                    ? 'it'
                    : 'en',
            isNonsense: asBool(r['is_nonsense']),
          ))
      .where((s) => s.text.trim().isNotEmpty)
      .toList(growable: false);
}

List<InnocuousSample> _generateSynthetic(
    {required int seed, required int size}) {
  final r = Random(seed);
  const it = [
    'Ciao, possiamo sentirci domani per la riunione?',
    'Grazie per il messaggio, aggiorniamoci oggi pomeriggio.',
    'Il progetto procede bene, condivido i dettagli più tardi.',
    'Ti va bene se spostiamo la call a venerdi?',
  ];
  const en = [
    'Hi, can we talk tomorrow about the meeting?',
    'Thanks for your message, I will share an update later today.',
    'The project is moving well, I will send details soon.',
    'Can we move the call to Friday?',
  ];
  const nonsense = [
    'sodvnjqbpdfq',
    'xkqrzptmnvbll',
    'qwrtypsdfghjkzxcv',
    'zzzzqplmnrt',
  ];
  final out = <InnocuousSample>[];
  for (var i = 0; i < size; i++) {
    final p = r.nextDouble();
    if (p < 0.18) {
      out.add(InnocuousSample(
        text: nonsense[r.nextInt(nonsense.length)],
        expectedLang: r.nextBool() ? 'it' : 'en',
        isNonsense: true,
      ));
    } else if (p < 0.58) {
      out.add(InnocuousSample(
        text: it[r.nextInt(it.length)],
        expectedLang: 'it',
        isNonsense: false,
      ));
    } else {
      out.add(InnocuousSample(
        text: en[r.nextInt(en.length)],
        expectedLang: 'en',
        isNonsense: false,
      ));
    }
  }
  return out;
}

String _toInnocuous(String text, {required String lang}) {
  if (lang == 'it') {
    return 'Messaggio ricevuto. Posso rispondere piu tardi in modo costruttivo.';
  }
  return 'Message received. I can reply later in a constructive way.';
}

String _detectLanguage(String text) {
  final lower = text.toLowerCase();
  if (_looksLikeNonsense(lower)) return 'unknown';
  final it = _scoreItalian(lower);
  final en = _scoreEnglish(lower);
  if (it > en) return 'it';
  return 'en';
}

bool _looksLikeNonsense(String text) {
  final letters = RegExp(r'[a-zA-Z]').allMatches(text).length;
  if (letters < 6) return true;
  final words = RegExp(r"[a-zA-Z']+")
      .allMatches(text)
      .map((m) => m.group(0)!.toLowerCase())
      .toList(growable: false);
  if (words.isEmpty) return true;
  final hasVeryLongWord = words.any((w) => w.length >= 12);
  final repeatedConsonants = RegExp(r'[bcdfghjklmnpqrstvwxyz]{6,}')
      .hasMatch(text.replaceAll(RegExp(r'[^a-zA-Z]'), ''));
  return hasVeryLongWord || repeatedConsonants;
}

int _scoreItalian(String text) {
  const words = [
    'che',
    'non',
    'grazie',
    'ciao',
    'domani',
    'oggi',
    'riunione',
    'progetto'
  ];
  var score = 0;
  for (final w in words) {
    if (RegExp('\\b$w\\b').hasMatch(text)) score += 2;
  }
  if (RegExp(r'[àèéìòù]').hasMatch(text)) score += 3;
  return score;
}

int _scoreEnglish(String text) {
  const words = [
    'the',
    'and',
    'thanks',
    'hello',
    'tomorrow',
    'today',
    'meeting',
    'project'
  ];
  var score = 0;
  for (final w in words) {
    if (RegExp('\\b$w\\b').hasMatch(text)) score += 2;
  }
  return score;
}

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
