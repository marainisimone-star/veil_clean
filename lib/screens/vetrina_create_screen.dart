import 'package:flutter/material.dart';
import 'package:image_picker/image_picker.dart';
import 'package:file_selector/file_selector.dart';
import 'package:path_provider/path_provider.dart';
import 'dart:io';
import 'package:flutter/foundation.dart';

import '../routes/app_routes.dart';
import '../screens/media_annotate_screen.dart';
import '../services/social_geolocation_service.dart';
import '../services/vetrina_repository.dart';
import '../widgets/background_scaffold.dart';
import '../widgets/bottom_nav_strip.dart';

class VetrinaCreateScreen extends StatefulWidget {
  const VetrinaCreateScreen({super.key});

  @override
  State<VetrinaCreateScreen> createState() => _VetrinaCreateScreenState();
}

class _VetrinaCreateScreenState extends State<VetrinaCreateScreen> {
  final _titleCtrl = TextEditingController();
  final _tagsCtrl = TextEditingController();
  final _coverCtrl = TextEditingController();
  final _guidelinesCtrl = TextEditingController();
  final _textDraftCtrl = TextEditingController();
  final _linkDraftCtrl = TextEditingController();
  final _topicLocationCtrl = TextEditingController();
  final ImagePicker _picker = ImagePicker();
  String _tone = 'amber';
  bool _busy = false;
  String? _error;
  bool _optCiteSources = true;
  bool _optStayOnTopic = true;
  bool _optRespectExpertise = false;
  bool _optNoSpam = true;
  bool _showTextComposer = false;
  bool _showLinkComposer = false;
  bool _autoGeoForMedia = true;
  final List<_DraftAttachment> _attachments = [];

  @override
  void dispose() {
    _titleCtrl.dispose();
    _tagsCtrl.dispose();
    _coverCtrl.dispose();
    _guidelinesCtrl.dispose();
    _textDraftCtrl.dispose();
    _linkDraftCtrl.dispose();
    _topicLocationCtrl.dispose();
    super.dispose();
  }

  Future<void> _submit() async {
    if (_busy) return;
    setState(() {
      _busy = true;
      _error = null;
    });

    final title = _titleCtrl.text.trim();
    if (title.isEmpty) {
      setState(() {
        _busy = false;
        _error = 'Sign is required.';
      });
      return;
    }
    final tags = _tagsCtrl.text
        .split(RegExp(r'[;,]'))
        .map((t) => t.trim())
        .where((t) => t.isNotEmpty)
        .toList(growable: false);
    final guidelines = _guidelinesCtrl.text
        .split(RegExp(r'[;,]'))
        .map((t) => t.trim())
        .where((t) => t.isNotEmpty)
        .toList(growable: false);
    final attachmentsToPersist = <_DraftAttachment>[..._attachments];

    final typedText = _textDraftCtrl.text.trim();
    if (typedText.isNotEmpty) {
      final geo = _topicGeoMapForTextOrLink(text: typedText);
      attachmentsToPersist.add(
        _DraftAttachment(
          type: _DraftType.text,
          label: 'Text',
          text: typedText,
          geo: geo,
        ),
      );
    }
    final typedLink = _linkDraftCtrl.text.trim();
    if (typedLink.isNotEmpty) {
      final geo = _topicGeoMapForTextOrLink(text: '', url: typedLink);
      attachmentsToPersist.add(
        _DraftAttachment(
          type: _DraftType.link,
          label: typedLink,
          url: typedLink,
          geo: geo,
        ),
      );
    }

    final id = await VetrinaRepository.I.createVetrina(
      title: title,
      theme: 'General',
      tags: tags,
      coverUrl: _coverCtrl.text.trim().isEmpty ? null : _coverCtrl.text.trim(),
      coverTone: _tone,
      guidelines: guidelines,
      ruleOptions: {
        'cite_sources_5w': _optCiteSources,
        'stay_on_topic': _optStayOnTopic,
        'respect_expertise': _optRespectExpertise,
        'no_spam': _optNoSpam,
      },
    );

    if (!mounted) return;
    setState(() => _busy = false);
    if (id == null) {
      setState(() => _error = 'Creation failed. Please try again.');
      return;
    }
    if (attachmentsToPersist.isNotEmpty) {
      for (final att in attachmentsToPersist) {
        await VetrinaRepository.I.addDraftPost(
          vetrinaId: id,
          type: att.type.name,
          label: att.label,
          text: att.text,
          url: att.url,
          localPath: att.localPath,
          mimeType: att.mimeType,
          geo: att.geo,
        );
      }
    }
    if (!mounted) return;
    Navigator.pushNamedAndRemoveUntil(
        context, AppRoutes.vetrine, (route) => false);
  }

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    final fg = scheme.onSurface;
    final muted = scheme.onSurfaceVariant;

    return BackgroundScaffold(
      style: VeilBackgroundStyle.inbox,
      appBar: AppBar(
        title: Text('Create Showcase', style: TextStyle(color: fg)),
        foregroundColor: fg,
        actions: [
          TextButton(
            onPressed: _busy ? null : _submit,
            child: Text(_busy ? 'Creating…' : 'Create',
                style: TextStyle(color: fg)),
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
              hintText: 'e.g. Quantum Physics, World Affairs',
            ),
          ),
          const SizedBox(height: 10),
          _attachmentsCard(fg, muted, scheme),
          const SizedBox(height: 12),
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
              hintText: 'Link to an image or video thumbnail',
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
              hintText: 'e.g. Read X, watch Y, use AI summaries',
            ),
          ),
          const SizedBox(height: 12),
          _coreRulesCard(fg, muted),
          const SizedBox(height: 12),
          _ruleOptionsCard(fg, muted, scheme),
          if (_error != null) ...[
            const SizedBox(height: 10),
            Text(_error!, style: TextStyle(color: scheme.error)),
          ],
        ],
      ),
    );
  }

  Widget _coreRulesCard(Color fg, Color muted) {
    return Container(
      padding: const EdgeInsets.all(12),
      decoration: BoxDecoration(
        borderRadius: BorderRadius.circular(12),
        border: Border.all(color: Colors.black12),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text('Core rules',
              style: TextStyle(color: fg, fontWeight: FontWeight.w600)),
          const SizedBox(height: 6),
          Text('1) No insults', style: TextStyle(color: muted, fontSize: 12)),
          Text('2) No discrimination',
              style: TextStyle(color: muted, fontSize: 12)),
          Text('3) Be civil', style: TextStyle(color: muted, fontSize: 12)),
          const SizedBox(height: 6),
          Text('Definitions',
              style: TextStyle(
                  color: fg, fontWeight: FontWeight.w600, fontSize: 12)),
          Text('No insults: no attacks on people, ideas, or beliefs.',
              style: TextStyle(color: muted, fontSize: 11)),
          Text('No discrimination: no hate or bias against groups.',
              style: TextStyle(color: muted, fontSize: 11)),
          Text('Be civil: respectful tone, even when you disagree.',
              style: TextStyle(color: muted, fontSize: 11)),
        ],
      ),
    );
  }

  Widget _ruleOptionsCard(Color fg, Color muted, ColorScheme scheme) {
    return Container(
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
    );
  }

  Widget _attachmentsCard(Color fg, Color muted, ColorScheme scheme) {
    return Container(
      padding: const EdgeInsets.all(12),
      decoration: BoxDecoration(
        borderRadius: BorderRadius.circular(12),
        border: Border.all(color: Colors.black12),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text('Showcase content',
              style: TextStyle(color: fg, fontWeight: FontWeight.w600)),
          const SizedBox(height: 6),
          Wrap(
            spacing: 8,
            runSpacing: 6,
            children: [
              _attachChip('Photo', Icons.photo_outlined, _DraftType.photo),
              _attachChip('Video', Icons.videocam_outlined, _DraftType.video),
              _attachChip('Document', Icons.insert_drive_file_outlined,
                  _DraftType.document),
              _attachChip('Camera', Icons.photo_camera_outlined, _DraftType.live),
              _attachChip('Text', Icons.text_fields, _DraftType.text),
              _attachChip('Link', Icons.link, _DraftType.link),
            ],
          ),
          const SizedBox(height: 8),
          if (_showTextDraftField())
            TextField(
              controller: _textDraftCtrl,
              maxLines: 3,
              decoration: const InputDecoration(
                labelText: 'Text content',
                hintText: 'Write the first message for this showcase...',
              ),
              onSubmitted: (_) => _addTextDraft(),
            ),
          if (_showLinkDraftField()) ...[
            const SizedBox(height: 8),
            TextField(
              controller: _linkDraftCtrl,
              decoration: const InputDecoration(
                labelText: 'Link URL',
                hintText: 'https://...',
              ),
              onSubmitted: (_) => _addLinkDraft(),
            ),
          ],
          const SizedBox(height: 8),
          if (_attachments.isEmpty)
            Text('No content attached yet.',
                style: TextStyle(color: muted, fontSize: 11))
          else
            Wrap(
              spacing: 8,
              runSpacing: 6,
              children: _attachments.map((a) {
                return Chip(
                  label: Text(_attachmentChipLabel(a)),
                  onDeleted: () {
                    setState(() => _attachments.remove(a));
                  },
                );
              }).toList(),
            ),
          const SizedBox(height: 8),
          TextField(
            controller: _topicLocationCtrl,
            decoration: const InputDecoration(
              labelText: 'Event location (news/topic)',
              hintText: 'e.g. Kyiv, Rome, New York',
            ),
          ),
          SwitchListTile.adaptive(
            value: _autoGeoForMedia,
            onChanged: (v) => setState(() => _autoGeoForMedia = v),
            contentPadding: EdgeInsets.zero,
            title: Text(
              'Auto geolocate photos/videos from device GPS',
              style: TextStyle(color: fg, fontSize: 12),
            ),
          ),
          const SizedBox(height: 6),
          Text(
            'Media uses capture location. Text/news can use event location.',
            style: TextStyle(color: muted, fontSize: 11),
          ),
        ],
      ),
    );
  }

  Widget _attachChip(String label, IconData icon, _DraftType type) {
    return ActionChip(
      avatar: Icon(icon, size: 16),
      label: Text(label),
      onPressed: () => _handleAttach(type),
    );
  }

  Future<void> _handleAttach(_DraftType type) async {
    switch (type) {
      case _DraftType.photo:
        await _pickMedia(ImageSource.gallery, isVideo: false, type: type);
        break;
      case _DraftType.video:
        await _pickMedia(ImageSource.gallery, isVideo: true, type: type);
        break;
      case _DraftType.document:
        await _pickDocument();
        break;
      case _DraftType.live:
        await _pickMedia(
          ImageSource.camera,
          isVideo: false,
          type: _DraftType.photo,
        );
        break;
      case _DraftType.text:
        setState(() => _showTextComposer = true);
        break;
      case _DraftType.link:
        setState(() => _showLinkComposer = true);
        break;
    }
  }

  Future<void> _pickMedia(
    ImageSource source, {
    required bool isVideo,
    required _DraftType type,
  }) async {
    try {
      final bool isMobilePicker =
          !kIsWeb && (Platform.isAndroid || Platform.isIOS);
      String? pickedPath;
      String pickedName = '';
      if (isMobilePicker) {
        final file = isVideo
            ? await _picker.pickVideo(source: source)
            : await _picker.pickImage(
                source: source,
                preferredCameraDevice: CameraDevice.rear,
                maxWidth: 1920,
                maxHeight: 1920,
                imageQuality: 85,
                requestFullMetadata: false,
              );
        if (file == null) return;
        pickedPath = file.path;
        pickedName = file.name;
      } else {
        final typeGroup = XTypeGroup(
          label: isVideo ? 'Videos' : 'Images',
          extensions: isVideo
              ? const ['mp4', 'mov', 'm4v', 'webm', 'avi']
              : const ['jpg', 'jpeg', 'png', 'webp', 'gif'],
        );
        final file = await openFile(acceptedTypeGroups: [typeGroup]);
        if (file == null) return;
        pickedPath = file.path;
        pickedName = file.name;
      }
      if (isVideo && pickedPath.trim().isNotEmpty) {
        final prepared = await _prepareDesktopVideoForPreview(
          path: pickedPath,
          fileName: pickedName,
        );
        pickedPath = prepared.path;
        pickedName = prepared.fileName;
      }
      if (!isVideo && pickedPath.trim().isNotEmpty) {
        pickedPath = await _maybeAnnotate(
          sourcePath: pickedPath,
          fileName: pickedName,
          isDocument: false,
        );
      }
      final persistedPath = await _persistLocalFile(pickedPath, pickedName);
      Map<String, dynamic>? geo;
      if (_autoGeoForMedia) {
        try {
          final captured =
              await SocialGeolocationService.I.captureCurrentLocation();
          if (captured != null) {
            geo = captured.toMap(mode: 'capture');
          }
        } catch (_) {}
      }
      _addAttachment(
        type,
        pickedName.isEmpty ? (isVideo ? 'Video' : 'Photo') : pickedName,
        localPath: persistedPath ?? pickedPath,
        mimeType: isVideo ? 'video/mp4' : 'image/jpeg',
        geo: geo,
      );
    } catch (_) {
      _addAttachment(type, isVideo ? 'Video selected' : 'Photo selected');
    }
  }

  Future<void> _pickDocument() async {
    try {
      final typeGroup = XTypeGroup(label: 'Documents');
      final file = await openFile(acceptedTypeGroups: [typeGroup]);
      if (file == null) return;
      final maybeAnnotated = await _maybeAnnotate(
        sourcePath: file.path,
        fileName: file.name,
        isDocument: true,
      );
      final persistedPath = await _persistLocalFile(maybeAnnotated, file.name);
      _addAttachment(
        _DraftType.document,
        file.name,
        localPath: persistedPath ?? maybeAnnotated,
        mimeType: file.mimeType,
      );
    } catch (_) {
      _addAttachment(_DraftType.document, 'Document selected');
    }
  }

  void _addAttachment(
    _DraftType type,
    String label, {
    String? text,
    String? url,
    String? localPath,
    String? mimeType,
    Map<String, dynamic>? geo,
  }) {
    setState(() {
      _attachments.add(
        _DraftAttachment(
          type: type,
          label: label,
          text: text,
          url: url,
          localPath: localPath,
          mimeType: mimeType,
          geo: geo,
        ),
      );
    });
  }

  bool _showTextDraftField() {
    return _showTextComposer ||
        _attachments.any((a) => a.type == _DraftType.text) ||
        _textDraftCtrl.text.trim().isNotEmpty;
  }

  bool _showLinkDraftField() {
    return _showLinkComposer ||
        _attachments.any((a) => a.type == _DraftType.link) ||
        _linkDraftCtrl.text.trim().isNotEmpty;
  }

  void _addTextDraft() {
    final text = _textDraftCtrl.text.trim();
    if (text.isEmpty) return;
    _addAttachment(
      _DraftType.text,
      'Text',
      text: text,
      geo: _topicGeoMapForTextOrLink(text: text),
    );
    _showTextComposer = true;
    _textDraftCtrl.clear();
  }

  void _addLinkDraft() {
    final url = _linkDraftCtrl.text.trim();
    if (url.isEmpty) return;
    _addAttachment(
      _DraftType.link,
      url,
      url: url,
      geo: _topicGeoMapForTextOrLink(text: '', url: url),
    );
    _showLinkComposer = true;
    _linkDraftCtrl.clear();
  }

  String _attachmentChipLabel(_DraftAttachment a) {
    final geoLabel = (a.geo?['geoLabel'] ?? '').toString().trim();
    if (geoLabel.isEmpty) return a.label;
    return '${a.label} @ $geoLabel';
  }

  Map<String, dynamic>? _topicGeoMapForTextOrLink({
    required String text,
    String? url,
  }) {
    final manual = _topicLocationCtrl.text.trim();
    final inferred = manual.isNotEmpty
        ? manual
        : SocialGeolocationService.I.extractTopicLocation(text: text, url: url);
    if (inferred == null || inferred.trim().isEmpty) return null;
    return <String, dynamic>{
      'geoMode': 'topic',
      'geoLabel': inferred.trim(),
      'geoSource': manual.isNotEmpty ? 'manual_input' : 'text_heuristic',
      'geoCapturedAt': DateTime.now().millisecondsSinceEpoch,
    };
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

  Future<_PreparedVideo> _prepareDesktopVideoForPreview({
    required String path,
    required String fileName,
  }) async {
    if (kIsWeb) return _PreparedVideo(path: path, fileName: fileName);
    if (!(Platform.isWindows || Platform.isLinux)) {
      return _PreparedVideo(path: path, fileName: fileName);
    }
    final lower = fileName.toLowerCase();
    if (lower.endsWith('.mp4') ||
        lower.endsWith('.m4v') ||
        lower.endsWith('.webm')) {
      return _PreparedVideo(path: path, fileName: fileName);
    }

    try {
      final src = File(path);
      if (!await src.exists()) {
        return _PreparedVideo(path: path, fileName: fileName);
      }
      final base = await getApplicationDocumentsDirectory();
      final mediaDir =
          Directory('${base.path}${Platform.pathSeparator}vetrina_media');
      if (!await mediaDir.exists()) {
        await mediaDir.create(recursive: true);
      }
      final stem = fileName.replaceAll(RegExp(r'\.[^.]+$'), '');
      final safeStem = stem.replaceAll(RegExp(r'[^A-Za-z0-9_-]'), '_');
      final outPath =
          '${mediaDir.path}${Platform.pathSeparator}${DateTime.now().millisecondsSinceEpoch}_${safeStem}_preview.mp4';

      final result = await Process.run(
        'ffmpeg',
        [
          '-y',
          '-i',
          path,
          '-c:v',
          'libx264',
          '-preset',
          'veryfast',
          '-crf',
          '24',
          '-c:a',
          'aac',
          '-movflags',
          '+faststart',
          outPath,
        ],
      );
      if (result.exitCode == 0 && await File(outPath).exists()) {
        if (mounted) {
          ScaffoldMessenger.maybeOf(context)?.showSnackBar(
            const SnackBar(
                content: Text('Video optimized for desktop preview (MP4).')),
          );
        }
        return _PreparedVideo(path: outPath, fileName: '$safeStem.mp4');
      }
    } catch (_) {}

    if (mounted) {
      ScaffoldMessenger.maybeOf(context)?.showSnackBar(
        const SnackBar(
          content: Text(
            'Desktop preview may fail for this video format. Prefer MP4/H264 for best results.',
          ),
        ),
      );
    }
    return _PreparedVideo(path: path, fileName: fileName);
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
        content: const Text(
            'Do you want to draw over this content before publishing?'),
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
}

class _DraftAttachment {
  _DraftAttachment({
    required this.type,
    required this.label,
    this.text,
    this.url,
    this.localPath,
    this.mimeType,
    this.geo,
  });

  final _DraftType type;
  final String label;
  final String? text;
  final String? url;
  final String? localPath;
  final String? mimeType;
  final Map<String, dynamic>? geo;
}

enum _DraftType { photo, video, document, live, text, link }

class _PreparedVideo {
  _PreparedVideo({required this.path, required this.fileName});

  final String path;
  final String fileName;
}
