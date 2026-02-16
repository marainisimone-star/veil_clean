import 'dart:io';
import 'package:url_launcher/url_launcher.dart';

class ExternalLinkService {
  ExternalLinkService._();

  static Future<bool> openUrl(String url) async {
    final raw = url.trim();
    if (raw.isEmpty) return false;
    try {
      final uri = Uri.tryParse(raw);
      if (uri != null) {
        final launched = await launchUrl(
          uri,
          mode: LaunchMode.externalApplication,
        );
        if (launched) return true;
      }
      if (Platform.isWindows) {
        await Process.start('cmd', ['/c', 'start', '', raw], runInShell: true);
        return true;
      }
      if (Platform.isMacOS) {
        await Process.start('open', [raw]);
        return true;
      }
      if (Platform.isLinux) {
        await Process.start('xdg-open', [raw]);
        return true;
      }
    } catch (_) {}
    return false;
  }

  static Future<bool> openFilePath(String path) async {
    final p = path.trim();
    if (p.isEmpty) return false;
    try {
      if (Platform.isWindows) {
        await Process.start('cmd', ['/c', 'start', '', p], runInShell: true);
        return true;
      }
      if (Platform.isMacOS) {
        await Process.start('open', [p]);
        return true;
      }
      if (Platform.isLinux) {
        await Process.start('xdg-open', [p]);
        return true;
      }
    } catch (_) {}
    return false;
  }

  static Future<bool> revealInFolder(String path) async {
    final p = path.trim();
    if (p.isEmpty) return false;
    try {
      if (Platform.isWindows) {
        await Process.start('explorer', ['/select,', p], runInShell: true);
        return true;
      }
      if (Platform.isMacOS) {
        await Process.start('open', ['-R', p]);
        return true;
      }
      if (Platform.isLinux) {
        final dir = File(p).parent.path;
        await Process.start('xdg-open', [dir]);
        return true;
      }
    } catch (_) {}
    return false;
  }
}
