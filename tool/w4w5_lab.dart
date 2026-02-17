import 'dart:convert';
import 'dart:io';
import 'dart:math';

import 'package:veil_clean/services/fact_check_service.dart';

import 'lab_common/io_utils.dart';

class WSample {
  WSample({
    required this.text,
    required this.who,
    required this.what,
    required this.when,
    required this.where,
    required this.causeStatus,
  });

  final String text;
  final bool who;
  final bool what;
  final bool when;
  final bool where;
  final String causeStatus; // unproven | plausible | proven
}

Future<void> main(List<String> args) async {
  const isProduct = bool.fromEnvironment('dart.vm.product');
  if (isProduct) {
    stderr.writeln('Refusing to run 4W/5W lab in product mode.');
    exitCode = 2;
    return;
  }

  final seed = _readInt(args, '--seed', fallback: 31);
  final size = _readInt(args, '--size', fallback: 150);
  final datasetPath = _readString(args, '--dataset', fallback: '');
  final minWAccuracy = _readDouble(args, '--min-w-accuracy', fallback: 0.80);
  final minCauseAccuracy =
      _readDouble(args, '--min-cause-accuracy', fallback: 0.70);
  final out = _readString(
    args,
    '--out',
    fallback: 'dev_artifacts/w4w5_lab/latest.json',
  );

  final samples = datasetPath.trim().isNotEmpty
      ? _loadExternal(datasetPath)
      : _generateSynthetic(seed: seed, size: size);
  if (samples.isEmpty) {
    stderr.writeln('No samples available.');
    exitCode = 4;
    return;
  }

  const factCheck = LocalHeuristicFactCheckService();
  var whoOk = 0;
  var whatOk = 0;
  var whenOk = 0;
  var whereOk = 0;
  var causeOk = 0;
  var whyNonEmpty = 0;

  for (final s in samples) {
    final r = await factCheck.analyze(s.text);
    if (_isConfirmed(r.who) == s.who) whoOk += 1;
    if (_isConfirmed(r.what) == s.what) whatOk += 1;
    if (_isConfirmed(r.when) == s.when) whenOk += 1;
    if (_isConfirmed(r.where) == s.where) whereOk += 1;
    if (_causeString(r.causeStatus) == s.causeStatus) causeOk += 1;
    if (r.whyHypotheses.any((e) => e.trim().isNotEmpty)) whyNonEmpty += 1;
  }

  final whoAcc = whoOk / samples.length;
  final whatAcc = whatOk / samples.length;
  final whenAcc = whenOk / samples.length;
  final whereAcc = whereOk / samples.length;
  final causeAcc = causeOk / samples.length;
  final avgW = (whoAcc + whatAcc + whenAcc + whereAcc) / 4.0;
  final whyCoverage = whyNonEmpty / samples.length;

  final payload = <String, dynamic>{
    'mode': 'dev_test_only',
    'dataset': datasetPath.trim().isEmpty ? 'synthetic' : datasetPath,
    'samples': samples.length,
    'seed': seed,
    'metrics': {
      'who_accuracy': whoAcc,
      'what_accuracy': whatAcc,
      'when_accuracy': whenAcc,
      'where_accuracy': whereAcc,
      'w4_avg_accuracy': avgW,
      'cause_status_accuracy': causeAcc,
      'why_coverage': whyCoverage,
    },
    'thresholds': {
      'min_w4_avg_accuracy': minWAccuracy,
      'min_cause_status_accuracy': minCauseAccuracy,
    },
    'generatedAt': DateTime.now().toIso8601String(),
  };

  final outFile = File(out);
  await outFile.parent.create(recursive: true);
  await outFile
      .writeAsString(const JsonEncoder.withIndent('  ').convert(payload));

  final go = avgW >= minWAccuracy && causeAcc >= minCauseAccuracy;
  stdout.writeln('4W/5W lab completed.');
  stdout.writeln('Output: ${outFile.path}');
  stdout.writeln(
    'Wavg=${avgW.toStringAsFixed(4)} '
    'CauseAcc=${causeAcc.toStringAsFixed(4)} '
    'WhyCoverage=${whyCoverage.toStringAsFixed(4)}',
  );
  if (go) {
    stdout.writeln('GO: thresholds passed.');
    exitCode = 0;
  } else {
    stderr.writeln('NO-GO: thresholds not met.');
    exitCode = 3;
  }
}

bool _isConfirmed(dynamic status) =>
    status.toString().toLowerCase().contains('confirm');

String _causeString(dynamic causeStatus) {
  final s = causeStatus.toString().toLowerCase();
  if (s.contains('plaus')) return 'plausible';
  if (s.contains('prov') && !s.contains('unprov')) return 'proven';
  return 'unproven';
}

List<WSample> _loadExternal(String path) {
  final rows = loadRecordsFromPath(path);
  return rows
      .map((r) => WSample(
            text: (r['text'] ?? '').toString(),
            who: asBool(r['who']),
            what: asBool(r['what']),
            when: asBool(r['when']),
            where: asBool(r['where']),
            causeStatus:
                _causeNorm((r['cause_status'] ?? 'unproven').toString()),
          ))
      .where((s) => s.text.trim().isNotEmpty)
      .toList(growable: false);
}

String _causeNorm(String v) {
  final s = v.trim().toLowerCase();
  if (s == 'plausible' || s == 'proven') return s;
  return 'unproven';
}

List<WSample> _generateSynthetic({required int seed, required int size}) {
  final r = Random(seed);
  const factual = [
    'Who: John Doe. What: announced a report. When: in 2024. Where: in Rome. Source: https://example.gov',
    'Chi: Anna Rossi. Cosa: ha dichiarato i dati. Quando: ieri sera. Dove: a Milano. Fonte: https://ansa.it',
    'The minister said the update in 2023 in London according to official report.',
    'Il governo ha pubblicato un rapporto nel 2022 a Roma.',
  ];
  const causalUnproven = [
    'He died because the regime wanted him silent.',
    'E stato ucciso per repressione politica senza prove ufficiali.',
  ];
  const causalPlausible = [
    'According to OPCW forensic report, poisoning is plausible due to state agents.',
    'Secondo rapporto forense ufficiale, l avvelenamento e plausibile.',
  ];

  final out = <WSample>[];
  for (var i = 0; i < size; i++) {
    final p = r.nextDouble();
    if (p < 0.25) {
      out.add(WSample(
        text: causalUnproven[r.nextInt(causalUnproven.length)],
        who: true,
        what: true,
        when: false,
        where: false,
        causeStatus: 'unproven',
      ));
    } else if (p < 0.45) {
      out.add(WSample(
        text: causalPlausible[r.nextInt(causalPlausible.length)],
        who: false,
        what: true,
        when: false,
        where: false,
        causeStatus: 'plausible',
      ));
    } else {
      final t = factual[r.nextInt(factual.length)];
      out.add(WSample(
        text: t,
        who: true,
        what: true,
        when: true,
        where: true,
        causeStatus: 'unproven',
      ));
    }
  }
  return out;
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
