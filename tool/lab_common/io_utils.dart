import 'dart:convert';
import 'dart:io';

List<Map<String, dynamic>> loadRecordsFromPath(String path) {
  final file = File(path);
  if (!file.existsSync()) {
    throw StateError('Dataset file not found: $path');
  }
  final lower = path.toLowerCase();
  if (lower.endsWith('.jsonl')) return _loadJsonl(file);
  if (lower.endsWith('.json')) return _loadJsonArray(file);
  if (lower.endsWith('.csv')) return _loadCsv(file);
  throw StateError('Unsupported dataset format. Use .jsonl, .json, or .csv');
}

List<Map<String, dynamic>> _loadJsonl(File file) {
  final lines = file.readAsLinesSync();
  final out = <Map<String, dynamic>>[];
  for (final line in lines) {
    final trimmed = line.trim();
    if (trimmed.isEmpty || trimmed.startsWith('#')) continue;
    final decoded = jsonDecode(trimmed);
    if (decoded is Map) {
      out.add(Map<String, dynamic>.from(decoded));
    }
  }
  return out;
}

List<Map<String, dynamic>> _loadJsonArray(File file) {
  final raw = file.readAsStringSync();
  final decoded = jsonDecode(raw);
  if (decoded is! List) {
    throw StateError('JSON dataset must be an array of objects');
  }
  return decoded
      .whereType<Map>()
      .map((e) => Map<String, dynamic>.from(e))
      .toList(growable: false);
}

List<Map<String, dynamic>> _loadCsv(File file) {
  final lines = file.readAsLinesSync();
  if (lines.isEmpty) return const <Map<String, dynamic>>[];
  final headers = _splitCsv(lines.first);
  final out = <Map<String, dynamic>>[];
  for (var i = 1; i < lines.length; i++) {
    final row = lines[i].trimRight();
    if (row.trim().isEmpty) continue;
    final cells = _splitCsv(row);
    final m = <String, dynamic>{};
    for (var c = 0; c < headers.length; c++) {
      final key = headers[c].trim();
      if (key.isEmpty) continue;
      m[key] = c < cells.length ? cells[c] : '';
    }
    out.add(m);
  }
  return out;
}

List<String> _splitCsv(String line) {
  final out = <String>[];
  final b = StringBuffer();
  var inQuotes = false;
  for (var i = 0; i < line.length; i++) {
    final ch = line[i];
    if (ch == '"') {
      if (inQuotes && i + 1 < line.length && line[i + 1] == '"') {
        b.write('"');
        i += 1;
      } else {
        inQuotes = !inQuotes;
      }
      continue;
    }
    if (ch == ',' && !inQuotes) {
      out.add(b.toString());
      b.clear();
      continue;
    }
    b.write(ch);
  }
  out.add(b.toString());
  return out;
}

bool asBool(dynamic v, {bool fallback = false}) {
  if (v is bool) return v;
  if (v == null) return fallback;
  final s = v.toString().trim().toLowerCase();
  if (s == '1' || s == 'true' || s == 'yes' || s == 'y') return true;
  if (s == '0' || s == 'false' || s == 'no' || s == 'n') return false;
  return fallback;
}

int asInt(dynamic v, {int fallback = 0}) {
  if (v is int) return v;
  if (v is num) return v.toInt();
  return int.tryParse(v?.toString() ?? '') ?? fallback;
}

double asDouble(dynamic v, {double fallback = 0.0}) {
  if (v is double) return v;
  if (v is num) return v.toDouble();
  return double.tryParse(v?.toString() ?? '') ?? fallback;
}
