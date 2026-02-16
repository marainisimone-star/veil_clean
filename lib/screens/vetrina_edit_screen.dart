import 'package:flutter/material.dart';
import 'package:file_selector/file_selector.dart';
import 'package:path_provider/path_provider.dart';
import 'dart:io';
import 'package:flutter/foundation.dart';

import '../models/vetrina.dart';
import '../models/vetrina_post.dart';
import '../screens/media_annotate_screen.dart';
import '../services/vetrina_repository.dart';
import '../widgets/background_scaffold.dart';
import '../widgets/bottom_nav_strip.dart';

class VetrinaEditScreen extends StatefulWidget {
  const VetrinaEditScreen({super.key, required this.vetrina});

  final Vetrina vetrina;

  @override
  State<VetrinaEditScreen> createState() => _VetrinaEditScreenState();
}

class _VetrinaEditScreenState extends State<VetrinaEditScreen> {
  late final TextEditingController _titleCtrl;
  late final TextEditingController _themeCtrl;
  late final TextEditingController _tagsCtrl;
  late final TextEditingController _coverCtrl;
  late final TextEditingController _guidelinesCtrl;

  late bool _optCiteSources;
  late bool _optStayOnTopic;
  late bool _optRespectExpertise;
  late bool _optNoSpam;

  late String _tone;
  bool _saving = false;
  bool _loadingPosts = true;
  String? _error;
  List<VetrinaPost> _posts = const [];

  @override
  void initState() {
    super.initState();
    final v = widget.vetrina;
    _titleCtrl = TextEditingController(text: v.title);
    _themeCtrl = TextEditingController(text: v.theme);
    _tagsCtrl = TextEditingController(text: v.tags.join(', '));
    _coverCtrl = TextEditingController(text: v.coverUrl ?? '');
    _guidelinesCtrl = TextEditingController(text: v.guidelines.join(', '));
    _tone = (v.coverTone ?? 'amber').toLowerCase();
    _optCiteSources = v.ruleOptions['cite_sources_5w'] ?? true;
    _optStayOnTopic = v.ruleOptions['stay_on_topic'] ?? true;
    _optRespectExpertise = v.ruleOptions['respect_expertise'] ?? false;
    _optNoSpam = v.ruleOptions['no_spam'] ?? true;
    _loadPosts();
  }

  @override
  void dispose() {
    _titleCtrl.dispose();
    _themeCtrl.dispose();
    _tagsCtrl.dispose();
    _coverCtrl.dispose();
    _guidelinesCtrl.dispose();
    super.dispose();
  }

  Future<void> _save() async {
    if (_saving) return;
    setState(() {
      _saving = true;
      _error = null;
    });

    final title = _titleCtrl.text.trim();
    if (title.isEmpty) {
      setState(() {
        _saving = false;
        _error = 'Sign is required.';
      });
      return;
    }
    final tags = _tagsCtrl.text
        .split(RegExp(r'[;,]'))
        .map((e) => e.trim())
        .where((e) => e.isNotEmpty)
        .toList(growable: false);
    final guidelines = _guidelinesCtrl.text
        .split(RegExp(r'[;,]'))
        .map((e) => e.trim())
        .where((e) => e.isNotEmpty)
        .toList(growable: false);

    final ok = await VetrinaRepository.I.updateVetrina(
      vetrinaId: widget.vetrina.id,
      title: title,
      tags: tags,
      theme:
          _themeCtrl.text.trim().isEmpty ? 'General' : _themeCtrl.text.trim(),
      coverTone: _tone,
      coverUrl: _coverCtrl.text.trim(),
      guidelines: guidelines,
      ruleOptions: {
        'cite_sources_5w': _optCiteSources,
        'stay_on_topic': _optStayOnTopic,
        'respect_expertise': _optRespectExpertise,
        'no_spam': _optNoSpam,
      },
    );
    if (!mounted) return;
    setState(() => _saving = false);
    if (!ok) {
      setState(() => _error = 'Save failed. Please try again.');
      return;
    }
    Navigator.pop(context, true);
  }

  Future<void> _loadPosts() async {
    setState(() => _loadingPosts = true);
    final posts = await VetrinaRepository.I
        .fetchPosts(vetrinaId: widget.vetrina.id, limit: 30);
    if (!mounted) return;
    setState(() {
      _posts = posts;
      _loadingPosts = false;
    });
  }

  Future<void> _movePost(int index, int delta) async {
    final target = index + delta;
    if (index < 0 || index >= _posts.length) return;
    if (target < 0 || target >= _posts.length) return;
    final next = [..._posts];
    final item = next.removeAt(index);
    next.insert(target, item);
    setState(() => _posts = next);
    final ok = await VetrinaRepository.I.reorderPosts(
      vetrinaId: widget.vetrina.id,
      orderedPostIds: next.map((p) => p.id).toList(growable: false),
    );
    if (!ok && mounted) {
      ScaffoldMessenger.maybeOf(context)?.showSnackBar(
        const SnackBar(content: Text('Could not reorder content.')),
      );
    }
  }

  Future<void> _replaceMedia(VetrinaPost post) async {
    final ext = switch (post.type) {
      'photo' => const ['jpg', 'jpeg', 'png', 'webp', 'gif'],
      'video' => const ['mp4', 'mov', 'm4v', 'webm', 'avi'],
      'document' => const ['pdf', 'doc', 'docx', 'txt', 'ppt', 'pptx'],
      _ => const <String>[],
    };
    final group = XTypeGroup(
      label: post.type,
      extensions: ext.isEmpty ? null : ext,
    );
    final file = await openFile(acceptedTypeGroups: [group]);
    if (file == null) return;
    final shouldAnnotate = post.type == 'photo' || post.type == 'document';
    final maybeAnnotated = shouldAnnotate
        ? await _maybeAnnotate(
            sourcePath: file.path,
            fileName: file.name,
            isDocument: post.type == 'document',
          )
        : file.path;
    final persisted = await _persistLocalFile(maybeAnnotated, file.name);
    final ok = await VetrinaRepository.I.updatePost(
      vetrinaId: widget.vetrina.id,
      postId: post.id,
      label: file.name,
      localPath: persisted ?? maybeAnnotated,
      mimeType: file.mimeType,
    );
    if (!mounted) return;
    if (!ok) {
      ScaffoldMessenger.maybeOf(context)?.showSnackBar(
        const SnackBar(content: Text('Could not replace media.')),
      );
      return;
    }
    await _loadPosts();
  }

  Future<void> _editTextOrLink(VetrinaPost post) async {
    final hint = post.type == 'text' ? 'Text content' : 'https://...';
    final initial = post.type == 'text' ? (post.text ?? '') : (post.url ?? '');
    final value = await _promptEdit(
      title: post.type == 'text' ? 'Edit text content' : 'Edit link URL',
      hint: hint,
      initial: initial,
    );
    if (value == null) return;
    final clean = value.trim();
    if (clean.isEmpty) return;
    final ok = await VetrinaRepository.I.updatePost(
      vetrinaId: widget.vetrina.id,
      postId: post.id,
      text: post.type == 'text' ? clean : null,
      url: post.type == 'link' ? clean : null,
      label: post.type == 'link' ? clean : post.label,
    );
    if (!mounted) return;
    if (!ok) {
      ScaffoldMessenger.maybeOf(context)?.showSnackBar(
        const SnackBar(content: Text('Could not update content.')),
      );
      return;
    }
    await _loadPosts();
  }

  Future<String?> _promptEdit({
    required String title,
    required String hint,
    required String initial,
  }) async {
    final ctrl = TextEditingController(text: initial);
    try {
      return await showDialog<String>(
        context: context,
        builder: (ctx) => AlertDialog(
          title: Text(title),
          content: TextField(
            controller: ctrl,
            maxLines: 3,
            decoration: InputDecoration(hintText: hint),
          ),
          actions: [
            TextButton(
              onPressed: () => Navigator.pop(ctx, null),
              child: const Text('Cancel'),
            ),
            TextButton(
              onPressed: () => Navigator.pop(ctx, ctrl.text),
              child: const Text('Save'),
            ),
          ],
        ),
      );
    } finally {
      ctrl.dispose();
    }
  }

  String _postTitleWithGeo(VetrinaPost post) {
    final title = post.label.isEmpty ? '(untitled)' : post.label;
    final geo = (post.geoLabel ?? '').trim();
    if (geo.isEmpty) return title;
    return '$title @ $geo';
  }

  Future<void> _editPostLocation(VetrinaPost post) async {
    final value = await _promptEdit(
      title: 'Set content location',
      hint: 'e.g. Kyiv, Rome, New York',
      initial: post.geoLabel ?? '',
    );
    if (value == null) return;
    final clean = value.trim();
    final geo = clean.isEmpty
        ? <String, dynamic>{
            'geoMode': null,
            'geoLabel': null,
            'geoLat': null,
            'geoLng': null,
            'geoAccuracyM': null,
            'geoSource': null,
            'geoCapturedAt': null,
          }
        : <String, dynamic>{
            'geoMode': 'topic',
            'geoLabel': clean,
            'geoSource': 'manual_input',
            'geoCapturedAt': DateTime.now().millisecondsSinceEpoch,
          };
    final ok = await VetrinaRepository.I.updatePost(
      vetrinaId: widget.vetrina.id,
      postId: post.id,
      geo: geo,
    );
    if (!mounted) return;
    if (!ok) {
      ScaffoldMessenger.maybeOf(context)?.showSnackBar(
        const SnackBar(content: Text('Could not update location.')),
      );
      return;
    }
    await _loadPosts();
  }

  Future<String?> _persistLocalFile(String sourcePath, String fileName) async {
    if (sourcePath.trim().isEmpty) return null;
    if (kIsWeb) return sourcePath;
    try {
      final src = File(sourcePath);
      if (!await src.exists()) return sourcePath;
      final base = await getApplicationDocumentsDirectory();
      final mediaDir =
          Directory('${base.path}${Platform.pathSeparator}vetrina_media');
      if (!await mediaDir.exists()) {
        await mediaDir.create(recursive: true);
      }
      final safeName = fileName.trim().isEmpty
          ? 'media_${DateTime.now().millisecondsSinceEpoch}'
          : fileName.replaceAll(RegExp(r'[^A-Za-z0-9._-]'), '_');
      final targetPath =
          '${mediaDir.path}${Platform.pathSeparator}${DateTime.now().millisecondsSinceEpoch}_$safeName';
      final copied = await src.copy(targetPath);
      return copied.path;
    } catch (_) {
      return sourcePath;
    }
  }

  Future<String> _maybeAnnotate({
    required String sourcePath,
    required String fileName,
    required bool isDocument,
  }) async {
    if (!mounted) return sourcePath;
    final doAnnotate = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: const Text('Annotate media'),
        content:
            const Text('Do you want to draw over this content before saving?'),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(ctx, false),
            child: const Text('Skip'),
          ),
          TextButton(
            onPressed: () => Navigator.pop(ctx, true),
            child: const Text('Annotate'),
          ),
        ],
      ),
    );
    if (doAnnotate != true || !mounted) return sourcePath;
    final out = await Navigator.push<String>(
      context,
      MaterialPageRoute(
        builder: (_) => MediaAnnotateScreen(
          sourcePath: sourcePath,
          fileName: fileName,
          isDocument: isDocument,
        ),
      ),
    );
    if (out == null || out.trim().isEmpty) return sourcePath;
    return out;
  }

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    final fg = scheme.onSurface;
    final muted = scheme.onSurfaceVariant;

    return BackgroundScaffold(
      style: VeilBackgroundStyle.inbox,
      appBar: AppBar(
        title: Text('Edit Showcase', style: TextStyle(color: fg)),
        foregroundColor: fg,
        actions: [
          TextButton(
            onPressed: _saving ? null : _save,
            child:
                Text(_saving ? 'Saving…' : 'Save', style: TextStyle(color: fg)),
          ),
        ],
      ),
      bottomNavigationBar: const BottomNavStrip(current: BottomNavTab.social),
      child: ListView(
        keyboardDismissBehavior: ScrollViewKeyboardDismissBehavior.onDrag,
        padding: EdgeInsets.fromLTRB(
          16,
          16,
          16,
          16 + MediaQuery.of(context).padding.bottom + 80,
        ),
        children: [
          TextField(
            controller: _titleCtrl,
            decoration: const InputDecoration(
              labelText: 'Sign (Showcase name)',
            ),
          ),
          const SizedBox(height: 10),
          TextField(
            controller: _themeCtrl,
            decoration: const InputDecoration(
              labelText: 'Theme',
              hintText: 'e.g. General, Culture, Science',
            ),
          ),
          const SizedBox(height: 10),
          TextField(
            controller: _tagsCtrl,
            decoration: const InputDecoration(
              labelText: 'Tags (keywords)',
              hintText: 'e.g. science, geopolitics, book',
            ),
          ),
          const SizedBox(height: 10),
          TextField(
            controller: _coverCtrl,
            decoration: const InputDecoration(
              labelText: 'Cover URL (optional)',
            ),
          ),
          const SizedBox(height: 10),
          DropdownButtonFormField<String>(
            initialValue: _tone,
            decoration: const InputDecoration(labelText: 'Cover tone'),
            items: const [
              DropdownMenuItem(value: 'amber', child: Text('Amber')),
              DropdownMenuItem(value: 'blue', child: Text('Blue')),
              DropdownMenuItem(value: 'green', child: Text('Green')),
              DropdownMenuItem(value: 'red', child: Text('Red')),
              DropdownMenuItem(value: 'purple', child: Text('Purple')),
            ],
            onChanged: (v) => setState(() => _tone = v ?? 'amber'),
          ),
          const SizedBox(height: 10),
          TextField(
            controller: _guidelinesCtrl,
            decoration: const InputDecoration(
              labelText: 'Guidelines (optional)',
              hintText: 'Comma separated',
            ),
          ),
          const SizedBox(height: 12),
          Container(
            padding: const EdgeInsets.all(12),
            decoration: BoxDecoration(
              borderRadius: BorderRadius.circular(12),
              border: Border.all(color: Colors.black12),
            ),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text('Content management',
                    style: TextStyle(color: fg, fontWeight: FontWeight.w600)),
                const SizedBox(height: 8),
                if (_loadingPosts)
                  const LinearProgressIndicator()
                else if (_posts.isEmpty)
                  Text('No content in this showcase yet.',
                      style: TextStyle(color: muted, fontSize: 12))
                else
                  Column(
                    children: [
                      for (var i = 0; i < _posts.length; i++)
                        Container(
                          margin: const EdgeInsets.only(bottom: 8),
                          padding: const EdgeInsets.all(10),
                          decoration: BoxDecoration(
                            borderRadius: BorderRadius.circular(10),
                            border: Border.all(color: Colors.black12),
                          ),
                          child: Row(
                            children: [
                              Container(
                                width: 58,
                                padding: const EdgeInsets.symmetric(
                                    horizontal: 8, vertical: 4),
                                decoration: BoxDecoration(
                                  color: Colors.black
                                      .withAlpha((0.06 * 255).round()),
                                  borderRadius: BorderRadius.circular(999),
                                ),
                                child: Text(
                                  _posts[i].type.toUpperCase(),
                                  textAlign: TextAlign.center,
                                  style: TextStyle(
                                      color: fg,
                                      fontSize: 10,
                                      fontWeight: FontWeight.w700),
                                ),
                              ),
                              const SizedBox(width: 8),
                              Expanded(
                                child: Text(
                                  _postTitleWithGeo(_posts[i]),
                                  maxLines: 2,
                                  overflow: TextOverflow.ellipsis,
                                  style: TextStyle(color: fg),
                                ),
                              ),
                              IconButton(
                                tooltip: 'Set location',
                                onPressed: () => _editPostLocation(_posts[i]),
                                icon: const Icon(Icons.location_on_outlined),
                              ),
                              IconButton(
                                tooltip: 'Move up',
                                onPressed:
                                    i == 0 ? null : () => _movePost(i, -1),
                                icon: const Icon(Icons.keyboard_arrow_up),
                              ),
                              IconButton(
                                tooltip: 'Move down',
                                onPressed: i == _posts.length - 1
                                    ? null
                                    : () => _movePost(i, 1),
                                icon: const Icon(Icons.keyboard_arrow_down),
                              ),
                              TextButton(
                                onPressed: () {
                                  final t = _posts[i].type;
                                  if (t == 'photo' ||
                                      t == 'video' ||
                                      t == 'document') {
                                    _replaceMedia(_posts[i]);
                                    return;
                                  }
                                  if (t == 'text' || t == 'link') {
                                    _editTextOrLink(_posts[i]);
                                    return;
                                  }
                                },
                                child: const Text('Replace'),
                              ),
                            ],
                          ),
                        ),
                    ],
                  ),
              ],
            ),
          ),
          const SizedBox(height: 12),
          Container(
            padding: const EdgeInsets.all(12),
            decoration: BoxDecoration(
              borderRadius: BorderRadius.circular(12),
              border: Border.all(color: Colors.black12),
            ),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text('Rule options',
                    style: TextStyle(color: fg, fontWeight: FontWeight.w600)),
                const SizedBox(height: 6),
                SwitchListTile.adaptive(
                  value: _optCiteSources,
                  onChanged: (v) => setState(() => _optCiteSources = v),
                  contentPadding: EdgeInsets.zero,
                  title: Text('Cite sources (5W baseline)',
                      style: TextStyle(color: fg, fontSize: 13)),
                ),
                SwitchListTile.adaptive(
                  value: _optStayOnTopic,
                  onChanged: (v) => setState(() => _optStayOnTopic = v),
                  contentPadding: EdgeInsets.zero,
                  title: Text('Stay on topic',
                      style: TextStyle(color: fg, fontSize: 13)),
                ),
                SwitchListTile.adaptive(
                  value: _optRespectExpertise,
                  onChanged: (v) => setState(() => _optRespectExpertise = v),
                  contentPadding: EdgeInsets.zero,
                  title: Text('Respect expertise level',
                      style: TextStyle(color: fg, fontSize: 13)),
                ),
                SwitchListTile.adaptive(
                  value: _optNoSpam,
                  onChanged: (v) => setState(() => _optNoSpam = v),
                  contentPadding: EdgeInsets.zero,
                  title: Text('No spam or repetitive posts',
                      style: TextStyle(color: fg, fontSize: 13)),
                ),
                Text(
                  'These options guide Veil moderation.',
                  style: TextStyle(color: muted, fontSize: 11),
                ),
              ],
            ),
          ),
          if (_error != null) ...[
            const SizedBox(height: 10),
            Text(_error!, style: TextStyle(color: scheme.error)),
          ],
        ],
      ),
    );
  }
}
