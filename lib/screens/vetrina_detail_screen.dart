import 'dart:io';

import 'package:flutter/material.dart';
import 'package:video_player/video_player.dart';
import 'package:flutter/foundation.dart';
import 'package:firebase_auth/firebase_auth.dart';

import 'package:image_picker/image_picker.dart';

import '../models/vetrina.dart';
import '../models/vetrina_message.dart';
import '../models/vetrina_post.dart';
import '../routes/app_routes.dart';
import '../data/local_storage.dart';
import '../services/external_link_service.dart';
import '../services/vetrina_repository.dart';
import '../services/vetrina_repository_base.dart';
import '../widgets/background_scaffold.dart';
import '../widgets/bottom_nav_strip.dart';
import '../widgets/mini_presence_dock.dart';
import '../widgets/vetrina_video_preview.dart';
import '../widgets/vetrina_video_teaser.dart';

class VetrinaDetailScreen extends StatefulWidget {
  const VetrinaDetailScreen({
    super.key,
    required this.vetrinaId,
    this.initial,
    this.repository,
    this.showBottomNav = true,
    this.previewBeforePostOverride,
  });

  final String vetrinaId;
  final Vetrina? initial;
  final VetrinaRepositoryBase? repository;
  final bool showBottomNav;
  final bool? previewBeforePostOverride;

  @override
  State<VetrinaDetailScreen> createState() => _VetrinaDetailScreenState();
}

class _VetrinaDetailScreenState extends State<VetrinaDetailScreen> {
  static const String _kPreviewBeforePost =
      'veil_social_preview_before_post_v1';
  late final VetrinaRepositoryBase _repo;
  late Future<Vetrina?> _future;
  late Stream<List<VetrinaPost>> _postsStream;
  late Stream<List<VetrinaMessage>> _messagesStream;
  final _msgCtrl = TextEditingController();
  bool _sending = false;
  final Set<String> _locallyDeletedPostIds = <String>{};
  bool _previewBeforePost = true;
  bool _rulesExpanded = false;
  final ImagePicker _picker = ImagePicker();

  @override
  void initState() {
    super.initState();
    _repo = widget.repository ?? VetrinaRepository.I;
    _future = _repo.getById(widget.vetrinaId);
    _postsStream = _repo.watchPosts(widget.vetrinaId).asBroadcastStream();
    _messagesStream = _repo.watchMessages(widget.vetrinaId).asBroadcastStream();
    if (widget.previewBeforePostOverride == null) {
      _loadPreviewSetting();
    } else {
      _previewBeforePost = widget.previewBeforePostOverride!;
    }
  }

  @override
  void dispose() {
    _msgCtrl.dispose();
    super.dispose();
  }

  Future<void> _handlePromote() async {
    final ok = await _repo.promote(widget.vetrinaId);
    if (!mounted) return;
    final messenger = ScaffoldMessenger.maybeOf(context);
    if (ok) {
      messenger?.showSnackBar(
        const SnackBar(content: Text('Promoted to your network.')),
      );
      setState(() {
        _future = _repo.getById(widget.vetrinaId);
      });
    } else {
      messenger?.showSnackBar(
        const SnackBar(content: Text('Already promoted.')),
      );
    }
  }

  Future<void> _sendMessage() async {
    if (_requiresAuthGate && !_isSignedIn) {
      await _goToAuth();
      return;
    }
    if (_sending) return;
    var text = _msgCtrl.text.trim();
    if (text.isEmpty) return;
    if (_previewBeforePost) {
      final edited = await _previewPostDialog(initial: text);
      if (!mounted) return;
      if (edited == null) return;
      text = edited.trim();
      if (text.isEmpty) return;
    }
    FocusManager.instance.primaryFocus?.unfocus();
    setState(() => _sending = true);
    final result = await _repo
        .addMessage(
          vetrinaId: widget.vetrinaId,
          text: text,
        )
        .timeout(const Duration(seconds: 8), onTimeout: () => 'error');
    if (!mounted) return;
    setState(() => _sending = false);
    if (result == 'ok') {
      _msgCtrl.clear();
    }
    final messenger = ScaffoldMessenger.maybeOf(context);
    switch (result) {
      case 'warned':
        _msgCtrl.clear();
        final lang = _detectLangSimple(text);
        final blockedTitle = lang == 'it'
            ? 'Post bloccato dalla moderazione'
            : 'Post blocked by moderation';
        final blockedBody = lang == 'it'
            ? 'Il tuo post e\' stato bloccato. Puoi esprimere lo stesso concetto in modo rispettoso.'
            : 'Your post was blocked. You can express the same idea in a respectful way.';
        final suggestedLabel = lang == 'it'
            ? 'Suggerimento di riscrittura:'
            : 'Suggested rewrite:';
        final closeLabel = lang == 'it' ? 'Chiudi' : 'Close';
        final useLabel = lang == 'it' ? 'Usa suggerimento' : 'Use suggestion';
        final suggestion = await _repo
            .suggestCivilRewrite(text: text)
            .timeout(const Duration(seconds: 3), onTimeout: () => null);
        if (!mounted) return;
        if (suggestion != null && suggestion.trim().isNotEmpty) {
          final useSuggestion = await showDialog<bool>(
            context: context,
            builder: (ctx) => AlertDialog(
              title: Text(blockedTitle),
              content: Column(
                mainAxisSize: MainAxisSize.min,
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(blockedBody),
                  const SizedBox(height: 10),
                  Text(
                    suggestedLabel,
                    style: TextStyle(fontWeight: FontWeight.w600),
                  ),
                  const SizedBox(height: 6),
                  Text(suggestion),
                ],
              ),
              actions: [
                TextButton(
                  onPressed: () => Navigator.pop(ctx, false),
                  child: Text(closeLabel),
                ),
                TextButton(
                  onPressed: () => Navigator.pop(ctx, true),
                  child: Text(useLabel),
                ),
              ],
            ),
          );
          if (!mounted) return;
          if (useSuggestion == true) {
            _msgCtrl.text = suggestion;
            _msgCtrl.selection =
                TextSelection.collapsed(offset: suggestion.length);
          }
        } else {
          messenger?.showSnackBar(
            SnackBar(content: Text(blockedBody)),
          );
        }
        break;
      case 'warned_nonsense':
        final lang = _detectLangSimple(text);
        final title = lang == 'it' ? 'Testo non comprensibile' : 'Nonsense text';
        final body = lang == 'it'
            ? 'Questo testo sembra non-sense. Vuoi pubblicarlo comunque?'
            : 'This text looks like nonsense. Do you want to publish it anyway?';
        final rewriteLabel = lang == 'it' ? 'Riformula' : 'Rewrite';
        final publishLabel = lang == 'it' ? 'Pubblica comunque' : 'Publish anyway';
        final proceed = await showDialog<bool>(
          context: context,
          builder: (ctx) => AlertDialog(
            title: Text(title),
            content: Text(body),
            actions: [
              TextButton(
                onPressed: () => Navigator.pop(ctx, false),
                child: Text(rewriteLabel),
              ),
              TextButton(
                onPressed: () => Navigator.pop(ctx, true),
                child: Text(publishLabel),
              ),
            ],
          ),
        );
        if (!mounted) return;
        if (proceed == true && _repo is VetrinaRepository) {
          setState(() => _sending = true);
          final second = await (_repo as VetrinaRepository)
              .addMessageAllowNonsense(
                vetrinaId: widget.vetrinaId,
                text: text,
              )
              .timeout(const Duration(seconds: 8), onTimeout: () => 'error');
          if (!mounted) return;
          setState(() => _sending = false);
          if (second == 'ok') {
            _msgCtrl.clear();
          } else {
            messenger?.showSnackBar(
              const SnackBar(content: Text('Could not send message.')),
            );
          }
        }
        break;
      case 'restricted':
        messenger?.showSnackBar(
            const SnackBar(content: Text('You are temporarily restricted.')));
        break;
      case 'excluded':
        messenger?.showSnackBar(const SnackBar(
            content: Text('You are excluded from this showcase.')));
        break;
      case 'empty':
        messenger
            ?.showSnackBar(const SnackBar(content: Text('Message is empty.')));
        break;
      case 'auth':
        messenger?.showSnackBar(
            const SnackBar(content: Text('Please sign in first.')));
        _goToAuth();
        break;
      case 'error':
        messenger?.showSnackBar(
            const SnackBar(content: Text('Could not send message.')));
        break;
      default:
        break;
    }
  }

  Future<void> _loadPreviewSetting() async {
    final raw = LocalStorage.getString(_kPreviewBeforePost);
    if (!mounted) return;
    setState(() {
      _previewBeforePost = raw == null ? true : raw == '1';
    });
  }

  Future<void> _setPreviewBeforePost(bool value) async {
    await LocalStorage.setString(_kPreviewBeforePost, value ? '1' : '0');
    if (!mounted) return;
    setState(() => _previewBeforePost = value);
  }

  Future<String?> _previewPostDialog({required String initial}) async {
    var text = initial;
    return showDialog<String>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: const Text('Preview before posting'),
        content: TextFormField(
          initialValue: initial,
          autofocus: true,
          maxLines: 4,
          onChanged: (v) => text = v,
          decoration: const InputDecoration(
            labelText: 'Message to publish',
          ),
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(ctx, null),
            child: const Text('Cancel'),
          ),
          TextButton(
            onPressed: () => Navigator.pop(ctx, text),
            child: const Text('Post'),
          ),
        ],
      ),
    );
  }

  Future<void> _editShowcase(Vetrina v) async {
    final changed = await Navigator.pushNamed(
      context,
      AppRoutes.vetrinaEdit,
      arguments: v,
    );
    if (!mounted) return;
    if (changed == true) {
      setState(() {
        _future = _repo.getById(widget.vetrinaId);
      });
    }
  }

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    final fg = Colors.white;
    final muted = Colors.white70;
    final border = Colors.white.withAlpha((0.10 * 255).round());

    return BackgroundScaffold(
      style: VeilBackgroundStyle.thread,
      useGradient: false,
      useOverlay: false,
      backgroundColor: const Color(0xFF0F0F0F),
      appBar: AppBar(
        backgroundColor: const Color(0xFF0F0F0F),
        title: Text('Vetrina Showcase', style: TextStyle(color: fg)),
        foregroundColor: fg,
        elevation: 0,
        actions: [
          IconButton(
            tooltip: 'Edit',
            onPressed: () async {
              final current = await _repo.getById(widget.vetrinaId);
              if (!mounted || current == null) return;
              await _editShowcase(current);
            },
            icon: const Icon(Icons.edit_outlined),
          ),
          IconButton(
            tooltip: 'Promote',
            onPressed: _handlePromote,
            icon: const Icon(Icons.campaign_outlined),
          ),
        ],
      ),
      bottomNavigationBar: widget.showBottomNav
          ? const BottomNavStrip(
              current: BottomNavTab.social,
              dock: MiniPresenceDock(mode: PresenceMode.social, compact: true),
            )
          : null,
      child: Stack(
        children: [
          Container(
            color: const Color(0xFF0F0F0F),
            child: FutureBuilder<Vetrina?>(
              future: _future,
              builder: (context, snap) {
                final v = snap.data ?? widget.initial;
                if (snap.connectionState == ConnectionState.waiting &&
                    v == null) {
                  return const Center(child: CircularProgressIndicator());
                }
                if (v == null) {
                  return Center(
                    child: Text('Showcase not found.',
                        style: TextStyle(color: muted)),
                  );
                }

                return ListView(
                  padding: EdgeInsets.fromLTRB(
                    16,
                    16,
                    16,
                    16 + MediaQuery.of(context).padding.bottom + 80,
                  ),
                  children: [
                    _heroWithContent(v, scheme, fg, muted, border),
                    const SizedBox(height: 16),
                    Text(v.title,
                        style: TextStyle(
                            color: fg,
                            fontSize: 22,
                            fontWeight: FontWeight.w700)),
                    const SizedBox(height: 4),
                    Wrap(
                      spacing: 8,
                      runSpacing: 6,
                      children: v.tags.map((t) {
                        return Container(
                          padding: const EdgeInsets.symmetric(
                              horizontal: 8, vertical: 4),
                          decoration: BoxDecoration(
                            color: Colors.white.withAlpha((0.12 * 255).round()),
                            borderRadius: BorderRadius.circular(999),
                          ),
                          child: Text(t,
                              style: TextStyle(color: fg, fontSize: 11)),
                        );
                      }).toList(),
                    ),
                    const SizedBox(height: 12),
                    _discussionCard(v, fg, muted, scheme, border),
                    const SizedBox(height: 16),
                    _rulesCard(v, fg, muted, scheme, border),
                    const SizedBox(height: 16),
                    _actionBar(context, fg, scheme),
                    const SizedBox(height: 20),
                  ],
                );
              },
            ),
          ),
        ],
      ),
    );
  }

  Widget _card(Color border, {required Widget child}) {
    return Container(
      padding: const EdgeInsets.all(14),
      decoration: BoxDecoration(
        color: const Color(0xFF1B1B1B),
        borderRadius: BorderRadius.circular(14),
        border: Border.all(color: border),
      ),
      child: child,
    );
  }

  Widget _heroWithContent(
    Vetrina v,
    ColorScheme scheme,
    Color fg,
    Color muted,
    Color border,
  ) {
    return StreamBuilder<List<VetrinaPost>>(
      stream: _postsStream,
      builder: (context, snap) {
        final items = snap.data ?? const <VetrinaPost>[];
        final latest = items.isNotEmpty ? items.first : null;
        return Stack(
          clipBehavior: Clip.none,
          children: [
            _mediaFirstCover(v, latest, scheme),
            Positioned(
              left: 0,
              right: 0,
              bottom: -16,
              child: _showcaseContentCard(fg, muted, border),
            ),
          ],
        );
      },
    );
  }

  Widget _showcaseContentCard(Color fg, Color muted, Color border) {
    return _card(
      border,
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text('Showcase content',
              style: TextStyle(color: fg, fontWeight: FontWeight.w600)),
          const SizedBox(height: 8),
          StreamBuilder<List<VetrinaPost>>(
            stream: _postsStream,
            builder: (context, snap) {
              final items = snap.data ?? const <VetrinaPost>[];
              final visibleItems = items
                  .where((p) => !_locallyDeletedPostIds.contains(p.id))
                  .toList(growable: false);
              if (visibleItems.isEmpty) {
                return Text('No content yet.',
                    style: TextStyle(color: muted, fontSize: 11));
              }
              return Column(
                children: visibleItems.map((p) {
                  final label =
                      p.label.trim().isEmpty ? p.type : p.label.trim();
                  final localPath = _resolvePath(p.localPath ?? '');
                  final url = (p.url ?? '').trim();
                  final isPhoto = p.type == 'photo';
                  final isDocument = p.type == 'document';
                  final isText = p.type == 'text';
                  final isLink = p.type == 'link';
                  final isLive = p.type == 'live';
                  final hasLocalFile =
                      localPath.isNotEmpty && File(localPath).existsSync();
                  final canRenderRemoteImage = _isWebUrl(url) &&
                      _looksLikeImageSource(url, mimeType: p.mimeType);
                  final canRenderLocalImage = hasLocalFile &&
                      _looksLikeImageSource(localPath, mimeType: p.mimeType);
                  final imageWidget = (isPhoto || isDocument) &&
                          (canRenderRemoteImage || canRenderLocalImage)
                      ? Padding(
                          padding: const EdgeInsets.only(bottom: 8),
                          child: ClipRRect(
                            borderRadius: BorderRadius.circular(8),
                            child: ConstrainedBox(
                              constraints: const BoxConstraints(maxHeight: 520),
                              child: canRenderRemoteImage
                                  ? Image.network(
                                      url,
                                      fit: BoxFit.contain,
                                      alignment: Alignment.center,
                                      width: double.infinity,
                                    )
                                  : Image.file(
                                      File(localPath),
                                      fit: BoxFit.contain,
                                      alignment: Alignment.center,
                                      width: double.infinity,
                                    ),
                            ),
                          ),
                        )
                      : null;
                  return Container(
                    width: double.infinity,
                    margin: const EdgeInsets.only(bottom: 8),
                    padding: const EdgeInsets.all(10),
                    decoration: BoxDecoration(
                      color: Colors.white.withAlpha((0.04 * 255).round()),
                      borderRadius: BorderRadius.circular(10),
                      border: Border.all(
                          color: Colors.white.withAlpha((0.08 * 255).round())),
                    ),
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        if (_canDeletePost(p))
                          Align(
                            alignment: Alignment.topRight,
                            child: IconButton(
                              tooltip: 'Delete post',
                              onPressed: () => _confirmDeletePost(p),
                              icon: const Icon(Icons.delete_outline, size: 18),
                            ),
                          ),
                        if (imageWidget != null) imageWidget,
                        if (isText && (p.text?.isNotEmpty == true))
                          Text(
                            p.text!,
                            style: TextStyle(color: fg, fontSize: 12),
                          )
                        else if ((isLink || isLive) && url.isNotEmpty)
                          Column(
                            crossAxisAlignment: CrossAxisAlignment.start,
                            children: [
                              Text(
                                url,
                                style: TextStyle(color: fg, fontSize: 12),
                                softWrap: true,
                              ),
                              const SizedBox(height: 6),
                              TextButton(
                                onPressed: () =>
                                    ExternalLinkService.openUrl(url),
                                child: const Text('Open'),
                              ),
                            ],
                          )
                        else
                          Text(
                            '${p.type.toUpperCase()}: $label',
                            style: TextStyle(color: fg, fontSize: 12),
                            softWrap: true,
                          ),
                        if (_hasGeoData(p)) ...[
                          const SizedBox(height: 6),
                          _postGeoRow(p),
                        ],
                        if (isPhoto && _effectiveGeoCoords(p) != null) ...[
                          const SizedBox(height: 8),
                          _photoMiniMapThumb(p),
                        ],
                      ],
                    ),
                  );
                }).toList(),
              );
            },
          ),
        ],
      ),
    );
  }

  Widget _mediaFirstCover(Vetrina v, VetrinaPost? latest, ColorScheme scheme) {
    if (latest == null) {
      return _fallbackCover(v, scheme);
    }

    final type = latest.type.toLowerCase();
    final label = latest.label.trim().isEmpty
        ? latest.type.toUpperCase()
        : latest.label.trim();
    final localPath = _resolvePath(latest.localPath ?? '');
    final url = latest.url ?? '';
    final fileUrlPath = _resolveFileUrlPath(url);
    final hasLocalFile = localPath.isNotEmpty && File(localPath).existsSync();
    final hasFileUrl = fileUrlPath.isNotEmpty && File(fileUrlPath).existsSync();
    final hasUrl = url.trim().isNotEmpty;
    final effectiveLocalPath =
        hasLocalFile ? localPath : (hasFileUrl ? fileUrlPath : null);
    final hasRemoteImage = hasUrl &&
        !url.startsWith('file://') &&
        _looksLikeImageSource(url, mimeType: latest.mimeType);
    final hasLocalImage = effectiveLocalPath != null &&
        _looksLikeImageSource(effectiveLocalPath, mimeType: latest.mimeType);

    if ((type == 'photo' || type == 'document') &&
        (hasRemoteImage || hasLocalImage)) {
      return Stack(
        children: [
          ClipRRect(
            borderRadius: BorderRadius.circular(18),
            child: ConstrainedBox(
              constraints: const BoxConstraints(maxHeight: 560),
              child: hasRemoteImage
                  ? Image.network(
                      url,
                      fit: BoxFit.contain,
                      alignment: Alignment.center,
                      width: double.infinity,
                    )
                  : Image.file(
                      File(effectiveLocalPath ?? ''),
                      fit: BoxFit.contain,
                      alignment: Alignment.center,
                      width: double.infinity,
                    ),
            ),
          ),
          Positioned(
            left: 12,
            top: 12,
            child: _heroTypeTag(type == 'document' ? 'DOCUMENT' : 'PHOTO'),
          ),
        ],
      );
    }

    if (type == 'video' && (hasUrl || effectiveLocalPath != null)) {
      final canInlinePlayer = kIsWeb ||
          Platform.isAndroid ||
          Platform.isIOS ||
          Platform.isMacOS ||
          Platform.isWindows;
      final canInlineTeaser =
          !kIsWeb && (Platform.isAndroid || Platform.isIOS || Platform.isMacOS);
      return Stack(
        children: [
          canInlineTeaser
              ? VetrinaVideoTeaser(
                  url: hasUrl ? url : null,
                  localPath: effectiveLocalPath,
                  height: 230,
                  borderRadius: BorderRadius.circular(18),
                  onTap: () {
                    if (canInlinePlayer) {
                      _openVideoPlayer(
                          url: hasUrl ? url : null,
                          localPath: effectiveLocalPath);
                    } else {
                      _openVideoExternally(
                          url: hasUrl ? url : null,
                          localPath: effectiveLocalPath);
                    }
                  },
                )
              : VetrinaVideoPreview(
                  url: hasUrl ? url : null,
                  localPath: effectiveLocalPath,
                  height: 230,
                  borderRadius: BorderRadius.circular(18),
                  onTap: () {
                    if (canInlinePlayer) {
                      _openVideoPlayer(
                          url: hasUrl ? url : null,
                          localPath: effectiveLocalPath);
                    } else {
                      _openVideoExternally(
                          url: hasUrl ? url : null,
                          localPath: effectiveLocalPath);
                    }
                  },
                ),
          Positioned(left: 12, top: 12, child: _heroTypeTag('VIDEO')),
          Positioned(
            right: 12,
            bottom: 12,
            child: OutlinedButton.icon(
              onPressed: () => _openVideoExternally(
                url: hasUrl ? url : null,
                localPath: effectiveLocalPath,
              ),
              icon: const Icon(Icons.open_in_new, size: 16),
              label: const Text('Open video'),
              style: OutlinedButton.styleFrom(
                foregroundColor: Colors.white,
                side: BorderSide(
                    color: Colors.white.withAlpha((0.75 * 255).round())),
                shape: RoundedRectangleBorder(
                    borderRadius: BorderRadius.circular(10)),
                padding:
                    const EdgeInsets.symmetric(horizontal: 10, vertical: 8),
                backgroundColor: Colors.black.withAlpha((0.20 * 255).round()),
              ),
            ),
          ),
        ],
      );
    }

    final tone = (v.coverTone ?? 'amber').toLowerCase();
    final colors = _toneColors(tone);
    if (type == 'link' && hasUrl) {
      return Container(
        height: 230,
        width: double.infinity,
        decoration: BoxDecoration(
          borderRadius: BorderRadius.circular(18),
          color: const Color(0xFF1A1A1A),
        ),
        child: Padding(
          padding: const EdgeInsets.all(12),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              _heroTypeTag('LINK'),
              const SizedBox(height: 8),
              Expanded(
                child: ClipRRect(
                  borderRadius: BorderRadius.circular(10),
                  child: _compactLinkPreview(url),
                ),
              ),
              const SizedBox(height: 8),
              Align(
                alignment: Alignment.centerLeft,
                child: OutlinedButton.icon(
                  onPressed: () => ExternalLinkService.openUrl(url),
                  icon: const Icon(Icons.open_in_new, size: 16),
                  label: const Text('Open link'),
                  style: OutlinedButton.styleFrom(
                    foregroundColor: scheme.onPrimary,
                    side: BorderSide(
                        color:
                            scheme.onPrimary.withAlpha((0.75 * 255).round())),
                    shape: RoundedRectangleBorder(
                        borderRadius: BorderRadius.circular(10)),
                    padding: const EdgeInsets.symmetric(
                        horizontal: 12, vertical: 10),
                  ),
                ),
              ),
            ],
          ),
        ),
      );
    }

    final previewText = switch (type) {
      'text' =>
        (latest.text?.trim().isNotEmpty ?? false) ? latest.text!.trim() : label,
      'link' => hasUrl ? url : label,
      'video' => 'Video content: $label',
      'document' => 'Document: $label',
      'live' => hasUrl ? 'Live session: $url' : 'Live session: $label',
      _ => '${latest.type.toUpperCase()}: $label',
    };
    final typeTag = switch (type) {
      'link' => 'LINK',
      'text' => 'TEXT',
      'video' => 'VIDEO',
      'document' => 'DOC',
      'live' => 'LIVE',
      _ => type.toUpperCase(),
    };
    final ctaLabel = switch (type) {
      'link' => 'Open link',
      'live' => 'Open live',
      'video' => 'Open video',
      _ => null,
    };

    return Container(
      height: 230,
      width: double.infinity,
      decoration: BoxDecoration(
        borderRadius: BorderRadius.circular(18),
        gradient: LinearGradient(
          colors: [
            colors.first.withAlpha((0.92 * 255).round()),
            colors.last.withAlpha((0.72 * 255).round()),
          ],
          begin: Alignment.topLeft,
          end: Alignment.bottomRight,
        ),
      ),
      child: Padding(
        padding: const EdgeInsets.all(14),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Row(
              children: [
                _heroTypeTag(typeTag),
                if (type == 'video') ...[
                  const SizedBox(width: 8),
                  Icon(Icons.play_circle_outline,
                      color: scheme.onPrimary, size: 18),
                ],
              ],
            ),
            const Spacer(),
            Text(
              previewText,
              style: TextStyle(
                  color: scheme.onPrimary,
                  fontSize: 15,
                  fontWeight: FontWeight.w600),
              maxLines: 4,
              overflow: TextOverflow.ellipsis,
            ),
            if (hasUrl && ctaLabel != null) ...[
              const SizedBox(height: 10),
              Align(
                alignment: Alignment.centerLeft,
                child: OutlinedButton.icon(
                  onPressed: () => ExternalLinkService.openUrl(url),
                  icon: const Icon(Icons.open_in_new, size: 16),
                  label: Text(ctaLabel),
                  style: OutlinedButton.styleFrom(
                    foregroundColor: scheme.onPrimary,
                    side: BorderSide(
                        color:
                            scheme.onPrimary.withAlpha((0.75 * 255).round())),
                    shape: RoundedRectangleBorder(
                        borderRadius: BorderRadius.circular(10)),
                    padding: const EdgeInsets.symmetric(
                        horizontal: 12, vertical: 10),
                  ),
                ),
              ),
            ],
          ],
        ),
      ),
    );
  }

  Widget _fallbackCover(Vetrina v, ColorScheme scheme) {
    final url = v.coverUrl ?? '';
    if (url.trim().isNotEmpty) {
      return ClipRRect(
        borderRadius: BorderRadius.circular(18),
        child: SizedBox(
          height: 160,
          width: double.infinity,
          child: Stack(
            fit: StackFit.expand,
            children: [
              Image.network(
                url,
                fit: BoxFit.cover,
                alignment: Alignment.center,
              ),
              Container(
                decoration: BoxDecoration(
                  gradient: LinearGradient(
                    begin: Alignment.centerLeft,
                    end: Alignment.centerRight,
                    colors: [
                      Colors.black.withAlpha((0.25 * 255).round()),
                      Colors.black.withAlpha((0.15 * 255).round()),
                    ],
                  ),
                ),
              ),
              Positioned(
                left: 12,
                bottom: 10,
                child: Row(
                  children: [
                    Icon(Icons.storefront_outlined,
                        color: scheme.onPrimary, size: 18),
                    const SizedBox(width: 6),
                    Text('Showcase',
                        style:
                            TextStyle(color: scheme.onPrimary, fontSize: 12)),
                  ],
                ),
              ),
            ],
          ),
        ),
      );
    }
    return Container(
      height: 160,
      decoration: BoxDecoration(
        borderRadius: BorderRadius.circular(18),
        gradient: const LinearGradient(
          colors: [Color(0xFF4A3A28), Color(0xFF2B2017)],
          begin: Alignment.topLeft,
          end: Alignment.bottomRight,
        ),
      ),
      child: Padding(
        padding: const EdgeInsets.all(12),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          mainAxisAlignment: MainAxisAlignment.end,
          children: [
            _heroTypeTag('SHOWCASE'),
            const SizedBox(height: 8),
            Text(
              'Add media to highlight this showcase.',
              style: TextStyle(
                  color: scheme.onPrimary,
                  fontSize: 12,
                  fontWeight: FontWeight.w600),
            ),
          ],
        ),
      ),
    );
  }

  Widget _compactLinkPreview(String rawUrl) {
    final scheme = Theme.of(context).colorScheme;
    final uri = Uri.tryParse(rawUrl);
    final host = (uri?.host ?? '').trim();
    final site = host.isEmpty ? 'external link' : host;
    final faviconUrl = host.isEmpty
        ? ''
        : 'https://www.google.com/s2/favicons?domain=$host&sz=64';
    final full = rawUrl.trim();
    final screenshotUrls =
        full.startsWith('http://') || full.startsWith('https://')
            ? <String>[
                'https://s.wordpress.com/mshots/v1/${Uri.encodeComponent(full)}?w=1200',
                'https://image.thum.io/get/width/1200/noanimate/$full',
              ]
            : const <String>[];
    return Container(
      padding: const EdgeInsets.all(10),
      decoration: BoxDecoration(
        color: Colors.white.withAlpha((0.05 * 255).round()),
        borderRadius: BorderRadius.circular(10),
        border: Border.all(color: Colors.white.withAlpha((0.10 * 255).round())),
      ),
      child: LayoutBuilder(
        builder: (context, constraints) {
          return SingleChildScrollView(
            child: ConstrainedBox(
              constraints: BoxConstraints(minHeight: constraints.maxHeight),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Row(
                    children: [
                      ClipRRect(
                        borderRadius: BorderRadius.circular(6),
                        child: faviconUrl.isEmpty
                            ? Container(
                                width: 18,
                                height: 18,
                                color: Colors.white12,
                                child: Icon(Icons.link,
                                    size: 12, color: scheme.onPrimary),
                              )
                            : Image.network(
                                faviconUrl,
                                width: 18,
                                height: 18,
                                fit: BoxFit.cover,
                                errorBuilder: (_, __, ___) => Container(
                                  width: 18,
                                  height: 18,
                                  color: Colors.white12,
                                  child: Icon(Icons.link,
                                      size: 12, color: scheme.onPrimary),
                                ),
                              ),
                      ),
                      const SizedBox(width: 6),
                      Expanded(
                        child: Text(
                          site,
                          style: TextStyle(
                            color: scheme.onPrimary,
                            fontSize: 12,
                            fontWeight: FontWeight.w700,
                          ),
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                        ),
                      ),
                    ],
                  ),
                  const SizedBox(height: 8),
                  Text(
                    rawUrl,
                    style: TextStyle(
                      color: scheme.onPrimary.withAlpha((0.82 * 255).round()),
                      fontSize: 11,
                    ),
                    maxLines: 2,
                    overflow: TextOverflow.ellipsis,
                  ),
                  if (screenshotUrls.isNotEmpty) ...[
                    const SizedBox(height: 8),
                    ClipRRect(
                      borderRadius: BorderRadius.circular(8),
                      child: _linkPreviewImage(
                        screenshotUrls,
                        height: 68,
                      ),
                    ),
                  ],
                ],
              ),
            ),
          );
        },
      ),
    );
  }

  Widget _linkPreviewImage(
    List<String> urls, {
    required double height,
  }) {
    final scheme = Theme.of(context).colorScheme;
    Widget buildAt(int i) {
      if (i >= urls.length) {
        return Container(
          height: height,
          width: double.infinity,
          color: Colors.white10,
          alignment: Alignment.center,
          child: Text(
            'Preview unavailable',
            style: TextStyle(
              color: scheme.onPrimary.withAlpha((0.70 * 255).round()),
              fontSize: 11,
            ),
          ),
        );
      }
      return Image.network(
        urls[i],
        height: height,
        width: double.infinity,
        fit: BoxFit.cover,
        errorBuilder: (_, __, ___) => buildAt(i + 1),
      );
    }

    return buildAt(0);
  }

  Widget _heroTypeTag(String label) {
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 4),
      decoration: BoxDecoration(
        color: Colors.black.withAlpha((0.35 * 255).round()),
        borderRadius: BorderRadius.circular(999),
      ),
      child: Text(
        label,
        style: const TextStyle(
            color: Colors.white, fontSize: 11, fontWeight: FontWeight.w700),
      ),
    );
  }

  List<Color> _toneColors(String tone) {
    switch (tone) {
      case 'blue':
        return const [Color(0xFF6FA8FF), Color(0xFF2F6DD3)];
      case 'green':
        return const [Color(0xFF6CE3B4), Color(0xFF1E9E6B)];
      case 'red':
        return const [Color(0xFFFF8A8A), Color(0xFFE04B4B)];
      case 'purple':
        return const [Color(0xFFB98CFF), Color(0xFF6C41C4)];
      default:
        return const [Color(0xFFFFC46B), Color(0xFFD47B2D)];
    }
  }

  Widget _rulesCard(
      Vetrina v, Color fg, Color muted, ColorScheme scheme, Color border) {
    final guidelines = v.guidelines;
    final options = v.ruleOptions;
    final optList = <String>[];
    if (options['cite_sources_5w'] == true) {
      optList.add('Cite sources (5W baseline)');
    }
    if (options['stay_on_topic'] == true) {
      optList.add('Stay on topic');
    }
    if (options['respect_expertise'] == true) {
      optList.add('Respect expertise level');
    }
    if (options['no_spam'] == true) {
      optList.add('No spam or repetitive posts');
    }

    return _card(
      border,
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              Text('Rules',
                  style: TextStyle(
                      color: fg, fontWeight: FontWeight.w600, fontSize: 13)),
              const Spacer(),
              TextButton(
                onPressed: () =>
                    setState(() => _rulesExpanded = !_rulesExpanded),
                style: TextButton.styleFrom(
                  visualDensity: VisualDensity.compact,
                  padding:
                      const EdgeInsets.symmetric(horizontal: 8, vertical: 4),
                  minimumSize: const Size(0, 0),
                  tapTargetSize: MaterialTapTargetSize.shrinkWrap,
                ),
                child: Text(
                  _rulesExpanded ? 'Hide details' : 'Show details',
                  style: TextStyle(
                      color: muted, fontSize: 11, fontWeight: FontWeight.w600),
                ),
              ),
            ],
          ),
          const SizedBox(height: 6),
          Wrap(
            spacing: 6,
            runSpacing: 6,
            children: const [
              _RuleChip(label: 'No insults'),
              _RuleChip(label: 'No discrimination'),
              _RuleChip(label: 'Be civil'),
            ],
          ),
          if (_rulesExpanded) ...[
            if (optList.isNotEmpty) ...[
              const SizedBox(height: 8),
              Wrap(
                spacing: 6,
                runSpacing: 6,
                children: optList.map((o) => _RuleChip(label: o)).toList(),
              ),
            ],
            if (guidelines.isNotEmpty) ...[
              const SizedBox(height: 8),
              Text(
                'Guidelines: ${guidelines.join(' • ')}',
                style: TextStyle(color: muted, fontSize: 11),
                maxLines: 3,
                overflow: TextOverflow.ellipsis,
              ),
            ],
            if (v.quizEnabled) ...[
              const SizedBox(height: 6),
              Text('Quiz enabled',
                  style: TextStyle(color: muted, fontSize: 10.5)),
            ],
          ],
        ],
      ),
    );
  }

  Widget _wChip(String label, bool ok) {
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 3),
      decoration: BoxDecoration(
        color: ok
            ? Colors.green.withAlpha((0.18 * 255).round())
            : Colors.orange.withAlpha((0.22 * 255).round()),
        borderRadius: BorderRadius.circular(999),
        border: Border.all(
          color: ok
              ? Colors.green.withAlpha((0.5 * 255).round())
              : Colors.orange.withAlpha((0.55 * 255).round()),
        ),
      ),
      child: Text(
        '$label ${ok ? 'OK' : '?'}',
        style: const TextStyle(
          color: Colors.white,
          fontSize: 10,
          fontWeight: FontWeight.w700,
        ),
      ),
    );
  }

  Widget _statusChip(String text, Color color) {
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 3),
      decoration: BoxDecoration(
        color: color.withAlpha((0.24 * 255).round()),
        borderRadius: BorderRadius.circular(999),
      ),
      child: Text(
        text,
        style: const TextStyle(
          color: Colors.white,
          fontSize: 10,
          fontWeight: FontWeight.w700,
        ),
      ),
    );
  }

  String _causeLabel(String status) {
    switch (status) {
      case 'proven':
        return 'proven';
      case 'plausible':
        return 'plausible';
      case 'unproven':
      default:
        return 'unproven';
    }
  }

  Widget _postGeoRow(VetrinaPost post) {
    final label = _effectiveGeoLabel(post);
    if (label.isEmpty) return const SizedBox.shrink();
    final mode = (post.geoMode ?? '').trim();
    final source = mode == 'capture' ? 'captured' : 'topic';
    return InkWell(
      onTap: () => _openGeoInMap(post),
      borderRadius: BorderRadius.circular(999),
      child: Container(
        padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 4),
        decoration: BoxDecoration(
          color: Colors.white.withAlpha((0.08 * 255).round()),
          borderRadius: BorderRadius.circular(999),
          border:
              Border.all(color: Colors.white.withAlpha((0.14 * 255).round())),
        ),
        child: Row(
          mainAxisSize: MainAxisSize.min,
          children: [
            const Icon(Icons.location_on_outlined,
                size: 13, color: Colors.white70),
            const SizedBox(width: 4),
            Text(
              '$label ($source)',
              style: const TextStyle(
                color: Colors.white70,
                fontSize: 11,
                fontWeight: FontWeight.w600,
              ),
            ),
            const SizedBox(width: 6),
            const Icon(Icons.open_in_new, size: 12, color: Colors.white70),
          ],
        ),
      ),
    );
  }

  Future<void> _openGeoInMap(VetrinaPost post) async {
    final coords = _effectiveGeoCoords(post);
    final lat = coords?.$1;
    final lng = coords?.$2;
    final label = _effectiveGeoLabel(post);
    String url;
    if (lat != null && lng != null) {
      url = 'https://www.google.com/maps/search/?api=1&query=$lat,$lng';
    } else if (label.isNotEmpty) {
      final query = Uri.encodeQueryComponent(label);
      url = 'https://www.google.com/maps/search/?api=1&query=$query';
    } else {
      return;
    }
    final ok = await ExternalLinkService.openUrl(url);
    if (!ok && mounted) {
      ScaffoldMessenger.maybeOf(context)?.showSnackBar(
        const SnackBar(content: Text('Could not open map for this location.')),
      );
    }
  }

  Widget _photoMiniMapThumb(VetrinaPost post) {
    final coords = _effectiveGeoCoords(post);
    if (coords == null) return const SizedBox.shrink();
    final lat = coords.$1;
    final lng = coords.$2;
    final staticUrl =
        'https://staticmap.openstreetmap.de/staticmap.php?center=$lat,$lng&zoom=13&size=56x36&markers=$lat,$lng,red-pushpin';
    return InkWell(
      onTap: () => _showMapPreviewDialog(post, staticUrl),
      borderRadius: BorderRadius.circular(6),
      child: ClipRRect(
        borderRadius: BorderRadius.circular(6),
        child: Stack(
          alignment: Alignment.bottomRight,
          children: [
            Image.network(
              staticUrl,
              width: 56,
              height: 36,
              fit: BoxFit.cover,
              errorBuilder: (_, __, ___) => _geoFallbackThumb(),
            ),
            Container(
              margin: const EdgeInsets.all(6),
              padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 3),
              decoration: BoxDecoration(
                color: Colors.black.withAlpha((0.45 * 255).round()),
                borderRadius: BorderRadius.circular(999),
              ),
              child: const Text(
                'Map',
                style: TextStyle(
                  color: Colors.white,
                  fontSize: 9,
                  fontWeight: FontWeight.w600,
                ),
              ),
            ),
          ],
        ),
      ),
    );
  }

  Widget _geoFallbackThumb() {
    return Container(
      width: 56,
      height: 36,
      decoration: const BoxDecoration(
        gradient: LinearGradient(
          colors: [Color(0xFF21303A), Color(0xFF162027)],
          begin: Alignment.topLeft,
          end: Alignment.bottomRight,
        ),
      ),
      child: Stack(
        children: [
          Positioned(
            left: -8,
            top: 18,
            right: -10,
            child: Container(height: 2, color: Colors.white24),
          ),
          Positioned(
            left: -8,
            top: 42,
            right: -10,
            child: Container(height: 2, color: Colors.white24),
          ),
          Positioned(
            top: -6,
            bottom: -6,
            left: 42,
            child: Container(width: 2, color: Colors.white24),
          ),
          Positioned(
            top: -6,
            bottom: -6,
            left: 86,
            child: Container(width: 2, color: Colors.white24),
          ),
          const Center(
            child: Icon(Icons.location_on, color: Colors.redAccent, size: 22),
          ),
        ],
      ),
    );
  }

  Future<void> _showMapPreviewDialog(VetrinaPost post, String staticUrl) async {
    if (!mounted) return;
    await showDialog<void>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: const Text('Location preview'),
        content: ClipRRect(
          borderRadius: BorderRadius.circular(8),
          child: Image.network(
            staticUrl,
            width: 360,
            height: 220,
            fit: BoxFit.cover,
            errorBuilder: (_, __, ___) => const SizedBox(
              width: 360,
              height: 220,
              child: Center(child: Text('Map preview unavailable')),
            ),
          ),
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(ctx),
            child: const Text('Close'),
          ),
          TextButton(
            onPressed: () {
              Navigator.pop(ctx);
              _openGeoInMap(post);
            },
            child: const Text('Open map'),
          ),
        ],
      ),
    );
  }

  bool _canDeletePost(VetrinaPost post) {
    final author = (post.authorUserId ?? '').trim();
    if (author.isEmpty) return false;
    final uid = FirebaseAuth.instance.currentUser?.uid;
    if (uid == null) {
      return author == 'system';
    }
    return uid == author;
  }

  Future<void> _confirmDeletePost(VetrinaPost post) async {
    if (!_canDeletePost(post)) return;
    final confirm = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: const Text('Delete this post?'),
        content: const Text('This action cannot be undone.'),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(ctx, false),
            child: const Text('Cancel'),
          ),
          TextButton(
            onPressed: () => Navigator.pop(ctx, true),
            child: const Text('Delete'),
          ),
        ],
      ),
    );
    if (confirm != true || !mounted) return;
    final concrete = _repo;
    if (concrete is VetrinaRepository) {
      setState(() => _locallyDeletedPostIds.add(post.id));
      final ok = await concrete.deletePost(
        vetrinaId: widget.vetrinaId,
        postId: post.id,
      );
      if (!mounted) return;
      if (!ok) {
        setState(() => _locallyDeletedPostIds.remove(post.id));
        ScaffoldMessenger.maybeOf(context)?.showSnackBar(
          const SnackBar(content: Text('Could not delete this post.')),
        );
      }
    }
  }

  String _detectLangSimple(String text) {
    final l = text.toLowerCase();
    if (RegExp(r'\b(non|per|con|grazie|ciao|sono|sei|perche|perché)\b')
        .hasMatch(l)) {
      return 'it';
    }
    if (RegExp(r'\b(the|and|you|because|with|are|your|this|that)\b')
        .hasMatch(l)) {
      return 'en';
    }
    return 'en';
  }

  bool _hasGeoData(VetrinaPost post) {
    return _effectiveGeoLabel(post).isNotEmpty ||
        _effectiveGeoCoords(post) != null;
  }

  String _effectiveGeoLabel(VetrinaPost post) {
    final explicit = (post.geoLabel ?? '').trim();
    if (explicit.isNotEmpty && !explicit.toLowerCase().startsWith('gps ')) {
      return explicit;
    }
    final raw = '${post.label} ${post.text ?? ''} ${post.url ?? ''}';
    final match = RegExp(
      r'(-?\d{1,2}\.\d{2,})\s*[,;]\s*(-?\d{1,3}\.\d{2,})',
      caseSensitive: false,
    ).firstMatch(raw);
    if (match == null) return '';
    return 'Captured location';
  }

  (double, double)? _effectiveGeoCoords(VetrinaPost post) {
    if (post.geoLat != null && post.geoLng != null) {
      return (post.geoLat!, post.geoLng!);
    }
    final raw =
        '${post.geoLabel ?? ''} ${post.label} ${post.text ?? ''} ${post.url ?? ''}';
    final match = RegExp(
      r'(-?\d{1,2}\.\d{2,})\s*[,;]\s*(-?\d{1,3}\.\d{2,})',
      caseSensitive: false,
    ).firstMatch(raw);
    if (match == null) return null;
    final lat = double.tryParse(match.group(1) ?? '');
    final lng = double.tryParse(match.group(2) ?? '');
    if (lat == null || lng == null) return null;
    return (lat, lng);
  }

  Widget _discussionCard(
      Vetrina v, Color fg, Color muted, ColorScheme scheme, Color border) {
    final canPost = !_requiresAuthGate || _isSignedIn;
    return _card(
      border,
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text('Discussion',
              style: TextStyle(color: fg, fontWeight: FontWeight.w600)),
          const SizedBox(height: 8),
          StreamBuilder<List<VetrinaMessage>>(
            stream: _messagesStream,
            builder: (context, snap) {
              final items = snap.data ?? const <VetrinaMessage>[];
              if (items.isEmpty) {
                return Text('No messages yet.',
                    style: TextStyle(color: muted, fontSize: 11));
              }
              return ListView.separated(
                shrinkWrap: true,
                physics: const NeverScrollableScrollPhysics(),
                itemCount: items.length.clamp(0, 8),
                separatorBuilder: (_, __) => const SizedBox(height: 8),
                itemBuilder: (context, index) {
                  final m = items[index];
                  final flags = m.ai['flags'] is List
                      ? (m.ai['flags'] as List)
                          .map((e) => e.toString())
                          .toList()
                      : const <String>[];
                  final moderation = (m.ai['moderation'] ?? 'ok').toString();
                  final w4Raw = m.ai['w4'];
                  final w4 = (w4Raw is Map)
                      ? Map<String, dynamic>.from(w4Raw)
                      : const <String, dynamic>{};
                  final hasW4 = w4.isNotEmpty;
                  final hasVerificationData = hasW4 ||
                      m.ai.containsKey('factConfidence') ||
                      m.ai.containsKey('causeStatus');
                  final sourceEvidence = m.ai['sourceEvidence'] == true;
                  final confidence =
                      (m.ai['verificationConfidence'] as num?)?.toDouble() ?? 0;
                  final factConfidence =
                      (m.ai['factConfidence'] as num?)?.toDouble() ?? 0;
                  final causeStatus = (m.ai['causeStatus'] ?? '').toString();
                  final causeClaim = (m.ai['causeClaim'] ?? '').toString();
                  final canEdit = _canEditMessage(m);
                  final canDelete = _canDeleteMessage(m, v);
                  return Container(
                    padding: const EdgeInsets.all(10),
                    decoration: BoxDecoration(
                      color: Colors.white.withAlpha((0.04 * 255).round()),
                      borderRadius: BorderRadius.circular(10),
                      border: Border.all(
                          color: Colors.white.withAlpha((0.08 * 255).round())),
                    ),
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Row(
                          children: [
                            Expanded(
                              child: InkWell(
                                onTap: () => _openAuthorProfile(m),
                                borderRadius: BorderRadius.circular(999),
                                child: Row(
                                  mainAxisSize: MainAxisSize.min,
                                  children: [
                                    CircleAvatar(
                                      radius: 11,
                                      backgroundColor: Colors.white24,
                                      backgroundImage: _authorPhoto(m),
                                      child: _authorPhoto(m) == null
                                          ? Text(
                                              _authorInitial(m),
                                              style: const TextStyle(
                                                color: Colors.white,
                                                fontSize: 10,
                                                fontWeight: FontWeight.w700,
                                              ),
                                            )
                                          : null,
                                    ),
                                    const SizedBox(width: 6),
                                    Flexible(
                                      child: Text(
                                        _authorName(m),
                                        style:
                                            TextStyle(color: fg, fontSize: 11),
                                        overflow: TextOverflow.ellipsis,
                                      ),
                                    ),
                                    const SizedBox(width: 4),
                                    Icon(Icons.open_in_new,
                                        size: 12, color: muted),
                                  ],
                                ),
                              ),
                            ),
                            if (canEdit || canDelete)
                              Row(
                                mainAxisSize: MainAxisSize.min,
                                children: [
                                  if (canEdit)
                                    IconButton(
                                      tooltip: 'Edit',
                                      onPressed: () => _editMessage(m),
                                      icon: Icon(Icons.edit_outlined,
                                          size: 16, color: muted),
                                      visualDensity: VisualDensity.compact,
                                      constraints: const BoxConstraints(
                                        minWidth: 28,
                                        minHeight: 28,
                                      ),
                                    ),
                                  if (canDelete)
                                    IconButton(
                                      tooltip: 'Delete',
                                      onPressed: () => _confirmDeleteMessage(m),
                                      icon: Icon(Icons.delete_outline,
                                          size: 16, color: muted),
                                      visualDensity: VisualDensity.compact,
                                      constraints: const BoxConstraints(
                                        minWidth: 28,
                                        minHeight: 28,
                                      ),
                                    ),
                                ],
                              ),
                          ],
                        ),
                        Text(
                          moderation == 'warned'
                              ? '[Warned]'
                              : (moderation == 'verify_4w'
                                  ? '[4W not fully confirmed]'
                                  : 'Message'),
                          style: TextStyle(color: muted, fontSize: 10),
                        ),
                        const SizedBox(height: 4),
                        Text(m.text, style: TextStyle(color: fg, fontSize: 13)),
                        if (m.meta['editedAt'] != null) ...[
                          const SizedBox(height: 2),
                          Text(
                            'edited',
                            style: TextStyle(color: muted, fontSize: 10),
                          ),
                        ],
                        if (hasVerificationData) ...[
                          const SizedBox(height: 6),
                          if (hasW4) ...[
                            Wrap(
                              spacing: 6,
                              runSpacing: 6,
                              children: [
                                _wChip('Who', w4['who'] == true),
                                _wChip('What', w4['what'] == true),
                                _wChip('When', w4['when'] == true),
                                _wChip('Where', w4['where'] == true),
                                _wChip('Source', sourceEvidence),
                              ],
                            ),
                            const SizedBox(height: 4),
                          ],
                          Wrap(
                            spacing: 6,
                            runSpacing: 6,
                            children: [
                              _statusChip(
                                'Fact ${(factConfidence * 100).round()}%',
                                Colors.teal,
                              ),
                              if (causeStatus.isNotEmpty)
                                _statusChip(
                                  'Cause ${_causeLabel(causeStatus)}',
                                  causeStatus == 'proven'
                                      ? Colors.green
                                      : (causeStatus == 'plausible'
                                          ? Colors.amber
                                          : Colors.orange),
                                ),
                            ],
                          ),
                          if (moderation == 'verify_4w') ...[
                            const SizedBox(height: 4),
                            Text(
                              '4W are not yet shared with high certainty (${(confidence * 100).round()}%). Focus on Why as hypotheses.',
                              style: TextStyle(color: muted, fontSize: 10),
                            ),
                          ],
                          if (causeClaim.trim().isNotEmpty) ...[
                            const SizedBox(height: 4),
                            Text(
                              'Cause claim (to verify): ${causeClaim.trim()}',
                              style: TextStyle(color: muted, fontSize: 10),
                              maxLines: 2,
                              overflow: TextOverflow.ellipsis,
                            ),
                          ],
                        ],
                        if (flags.isNotEmpty) ...[
                          const SizedBox(height: 4),
                          Text('Flags: ${flags.join(', ')}',
                              style: TextStyle(color: muted, fontSize: 10)),
                        ],
                      ],
                    ),
                  );
                },
              );
            },
          ),
          const SizedBox(height: 10),
          Row(
            children: [
              Switch.adaptive(
                value: _previewBeforePost,
                onChanged: _setPreviewBeforePost,
              ),
              const SizedBox(width: 6),
              Text(
                'Preview before posting',
                style: TextStyle(
                    color: muted, fontSize: 12, fontWeight: FontWeight.w600),
              ),
            ],
          ),
          const SizedBox(height: 4),
          if (!canPost)
            Padding(
              padding: const EdgeInsets.only(bottom: 8),
              child: Row(
                children: [
                  Expanded(
                    child: Text(
                      'Sign in required to post or attach media.',
                      style: TextStyle(
                          color: Colors.orange.shade200,
                          fontSize: 12,
                          fontWeight: FontWeight.w600),
                    ),
                  ),
                  TextButton(
                    onPressed: _goToAuth,
                    child: const Text('Sign in'),
                  ),
                ],
              ),
            ),
          Row(
            children: [
              IconButton(
                tooltip: 'Attach',
                onPressed: canPost ? _showAttachSheet : null,
                icon: Icon(Icons.add_circle_outline, color: fg),
              ),
              Expanded(
                child: TextField(
                  controller: _msgCtrl,
                  style: TextStyle(color: fg),
                  decoration: InputDecoration(
                    hintText: 'Write a message...',
                    hintStyle: TextStyle(color: muted),
                    isDense: true,
                    filled: true,
                    fillColor: Colors.white.withAlpha((0.06 * 255).round()),
                    border: OutlineInputBorder(
                      borderRadius: BorderRadius.circular(10),
                      borderSide: BorderSide(
                          color: Colors.white.withAlpha((0.12 * 255).round())),
                    ),
                  ),
                ),
              ),
              const SizedBox(width: 8),
              ElevatedButton(
                onPressed: (canPost && !_sending) ? _sendMessage : null,
                child: Text(_sending ? '...' : 'Send'),
              ),
            ],
          ),
        ],
      ),
    );
  }

  bool get _requiresAuthGate => widget.repository == null;

  bool get _desktopWindowsNoGate =>
      !kIsWeb && defaultTargetPlatform == TargetPlatform.windows;

  bool get _isSignedIn {
    if (_desktopWindowsNoGate) return true;
    if (!_requiresAuthGate) return true;
    try {
      return FirebaseAuth.instance.currentUser != null;
    } catch (_) {
      return false;
    }
  }

  bool _canEditMessage(VetrinaMessage m) {
    if (!_requiresAuthGate) {
      return m.userId == 'system';
    }
    if (_desktopWindowsNoGate) return m.userId == 'system';
    final uid = FirebaseAuth.instance.currentUser?.uid;
    if (uid == null) return false;
    return uid == m.userId;
  }

  bool _canDeleteMessage(VetrinaMessage m, Vetrina v) {
    if (!_requiresAuthGate) {
      return m.userId == 'system';
    }
    if (_desktopWindowsNoGate) return m.userId == 'system';
    final uid = FirebaseAuth.instance.currentUser?.uid;
    if (uid == null) return false;
    if (uid == m.userId) return true;
    return uid == v.creatorId;
  }

  String _authorName(VetrinaMessage m) {
    final metaName = (m.meta['authorName'] ?? '').toString().trim();
    if (metaName.isNotEmpty) return metaName;
    if (_requiresAuthGate && !_desktopWindowsNoGate) {
      final uid = FirebaseAuth.instance.currentUser?.uid;
      if (uid != null && uid == m.userId) return 'You';
    }
    if (m.userId == 'system') return 'Owner';
    final raw = m.userId.trim();
    if (raw.length <= 10) return raw;
    return '${raw.substring(0, 5)}...${raw.substring(raw.length - 4)}';
  }

  String _authorInitial(VetrinaMessage m) {
    final name = _authorName(m).trim();
    if (name.isEmpty) return '?';
    return name[0].toUpperCase();
  }

  ImageProvider? _authorPhoto(VetrinaMessage m) {
    final url = (m.meta['authorPhotoUrl'] ?? '').toString().trim();
    if (url.isEmpty) return null;
    return NetworkImage(url);
  }

  Future<void> _openAuthorProfile(VetrinaMessage m) async {
    final route = MaterialPageRoute<void>(
      builder: (_) => _AuthorProfileScreen(
        name: _authorName(m),
        userId: m.userId,
        photoUrl: (m.meta['authorPhotoUrl'] ?? '').toString().trim(),
      ),
    );
    await Navigator.of(context).push(route);
  }

  Future<void> _editMessage(VetrinaMessage m) async {
    if (!_canEditMessage(m)) return;
    final edited = await _editMessageDialog(initial: m.text);
    if (!mounted || edited == null) return;
    final clean = edited.trim();
    if (clean.isEmpty || clean == m.text.trim()) return;
    if (_repo is! VetrinaRepository) {
      ScaffoldMessenger.maybeOf(context)?.showSnackBar(
        const SnackBar(
            content: Text('Edit not available in this environment.')),
      );
      return;
    }
    final ok = await (_repo as VetrinaRepository).updateMessageText(
      vetrinaId: widget.vetrinaId,
      messageId: m.id,
      newText: clean,
    );
    if (!mounted) return;
    ScaffoldMessenger.maybeOf(context)?.showSnackBar(
      SnackBar(
        content: Text(
          ok
              ? 'Comment updated.'
              : 'Could not update (check moderation/rules).',
        ),
      ),
    );
  }

  Future<void> _confirmDeleteMessage(VetrinaMessage m) async {
    if (_repo is! VetrinaRepository) return;
    final confirm = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: const Text('Delete this comment?'),
        content: const Text('This action cannot be undone.'),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(ctx, false),
            child: const Text('Cancel'),
          ),
          TextButton(
            onPressed: () => Navigator.pop(ctx, true),
            child: const Text('Delete'),
          ),
        ],
      ),
    );
    if (confirm != true || !mounted) return;
    final ok = await (_repo as VetrinaRepository).deleteMessage(
      vetrinaId: widget.vetrinaId,
      messageId: m.id,
    );
    if (!mounted) return;
    ScaffoldMessenger.maybeOf(context)?.showSnackBar(
      SnackBar(
        content: Text(ok ? 'Comment deleted.' : 'Could not delete comment.'),
      ),
    );
  }

  Future<String?> _editMessageDialog({required String initial}) async {
    var value = initial;
    return showDialog<String>(
      context: context,
      builder: (dctx) => AlertDialog(
        title: const Text('Edit comment'),
        content: TextFormField(
          initialValue: initial,
          maxLines: 4,
          autofocus: true,
          onChanged: (v) => value = v,
          decoration: const InputDecoration(
            hintText: 'Update your message',
          ),
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(dctx, null),
            child: const Text('Cancel'),
          ),
          TextButton(
            onPressed: () => Navigator.pop(dctx, value),
            child: const Text('Save'),
          ),
        ],
      ),
    );
  }

  Future<void> _goToAuth() async {
    if (!mounted) return;
    await Navigator.pushNamed(context, AppRoutes.auth);
    if (!mounted) return;
    setState(() {
      _future = _repo.getById(widget.vetrinaId);
    });
  }

  Future<void> _showAttachSheet() async {
    if (!mounted) return;
    final action = await showModalBottomSheet<_AttachAction>(
      context: context,
      showDragHandle: true,
      builder: (ctx) {
        return SafeArea(
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              ListTile(
                leading: const Icon(Icons.photo_outlined),
                title: const Text('Photo'),
                onTap: () => Navigator.pop(ctx, _AttachAction.photo),
              ),
              ListTile(
                leading: const Icon(Icons.videocam_outlined),
                title: const Text('Video'),
                onTap: () => Navigator.pop(ctx, _AttachAction.video),
              ),
              ListTile(
                leading: const Icon(Icons.insert_drive_file_outlined),
                title: const Text('Document'),
                onTap: () => Navigator.pop(ctx, _AttachAction.document),
              ),
              ListTile(
                leading: const Icon(Icons.videocam),
                title: const Text('Camera'),
                onTap: () => Navigator.pop(ctx, _AttachAction.live),
              ),
            ],
          ),
        );
      },
    );
    if (action == null) return;
    switch (action) {
      case _AttachAction.photo:
        await _pickMedia(ImageSource.gallery, isVideo: false);
        break;
      case _AttachAction.video:
        await _pickMedia(ImageSource.gallery, isVideo: true);
        break;
      case _AttachAction.document:
        _showInfo('Document upload will be enabled next.');
        break;
      case _AttachAction.live:
        await _pickMedia(ImageSource.camera, isVideo: false);
        break;
    }
  }

  Future<void> _pickMedia(ImageSource source, {required bool isVideo}) async {
    try {
      final repo = _repo;
      if (repo is! VetrinaRepository) {
        _showInfo('Media attach is not available in this mode.');
        return;
      }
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
      final label = file.name.trim().isEmpty
          ? (isVideo ? 'Video' : 'Photo')
          : file.name.trim();
      await repo.addDraftPost(
        vetrinaId: widget.vetrinaId,
        type: isVideo ? 'video' : 'photo',
        label: label,
        localPath: file.path,
        mimeType: isVideo ? 'video/mp4' : 'image/jpeg',
      );
      _showInfo(isVideo ? 'Video attached to showcase.' : 'Photo attached to showcase.');
    } catch (_) {
      _showInfo('Could not open picker.');
    }
  }

  void _showInfo(String text) {
    final messenger = ScaffoldMessenger.maybeOf(context);
    messenger?.showSnackBar(SnackBar(content: Text(text)));
  }

  void _openVideoPlayer({String? url, String? localPath}) {
    Navigator.of(context).push(
      MaterialPageRoute(
        builder: (_) =>
            _VetrinaVideoPlayerScreen(url: url, localPath: localPath),
      ),
    );
  }

  Future<void> _openVideoExternally({String? url, String? localPath}) async {
    final p = _resolvePath(localPath ?? '');
    if (p.isNotEmpty && File(p).existsSync()) {
      final ok = await ExternalLinkService.openFilePath(p);
      if (ok) return;
    }
    final u = (url ?? '').trim();
    if (u.startsWith('file://')) {
      try {
        final fromUrl = Uri.parse(u).toFilePath();
        if (fromUrl.isNotEmpty && File(fromUrl).existsSync()) {
          final ok = await ExternalLinkService.openFilePath(fromUrl);
          if (ok) return;
        }
      } catch (_) {}
    }
    if (u.isNotEmpty) {
      final ok = await ExternalLinkService.openUrl(u);
      if (ok) return;
    }
    if (!mounted) return;
    ScaffoldMessenger.maybeOf(context)?.showSnackBar(
      SnackBar(
        content: const Text('Could not open this video directly.'),
        action: p.isNotEmpty
            ? SnackBarAction(
                label: 'Show file',
                onPressed: () => ExternalLinkService.revealInFolder(p),
              )
            : null,
      ),
    );
  }

  String _resolvePath(String path) {
    final p = path.trim();
    if (p.isEmpty) return '';
    if (p.startsWith('file://')) {
      try {
        return Uri.parse(p).toFilePath();
      } catch (_) {
        return '';
      }
    }
    return p;
  }

  String _resolveFileUrlPath(String value) {
    final v = value.trim();
    if (!v.startsWith('file://')) return '';
    try {
      return Uri.parse(v).toFilePath();
    } catch (_) {
      return '';
    }
  }

  bool _isWebUrl(String value) {
    final v = value.trim().toLowerCase();
    return v.startsWith('http://') || v.startsWith('https://');
  }

  bool _looksLikeImageSource(String value, {String? mimeType}) {
    final mime = (mimeType ?? '').toLowerCase().trim();
    if (mime.startsWith('image/')) return true;
    final v = value.toLowerCase().trim();
    return v.endsWith('.png') ||
        v.endsWith('.jpg') ||
        v.endsWith('.jpeg') ||
        v.endsWith('.webp') ||
        v.endsWith('.gif') ||
        v.endsWith('.bmp') ||
        v.endsWith('.heic') ||
        v.endsWith('.heif');
  }

  Widget _actionBar(BuildContext context, Color fg, ColorScheme scheme) {
    final accessBtn = SizedBox(
      width: double.infinity,
      child: ElevatedButton(
        onPressed: () => _repo.requestAccess(widget.vetrinaId),
        style: ElevatedButton.styleFrom(
          backgroundColor: const Color(0xFF2F6DD3),
          foregroundColor: Colors.white,
          padding: const EdgeInsets.symmetric(vertical: 12),
          shape:
              RoundedRectangleBorder(borderRadius: BorderRadius.circular(12)),
        ),
        child: const Text('Join showcase'),
      ),
    );

    final shareBtn = SizedBox(
      width: double.infinity,
      child: OutlinedButton(
        onPressed: () {},
        style: OutlinedButton.styleFrom(
          padding: const EdgeInsets.symmetric(vertical: 12, horizontal: 14),
          shape:
              RoundedRectangleBorder(borderRadius: BorderRadius.circular(12)),
        ),
        child: Text('Share', style: TextStyle(color: fg)),
      ),
    );

    final promoteBtn = SizedBox(
      width: double.infinity,
      child: OutlinedButton.icon(
        onPressed: _handlePromote,
        icon: const Icon(Icons.campaign_outlined),
        label: const Text('Promote'),
        style: OutlinedButton.styleFrom(
          padding: const EdgeInsets.symmetric(vertical: 12, horizontal: 14),
          shape:
              RoundedRectangleBorder(borderRadius: BorderRadius.circular(12)),
        ),
      ),
    );

    return Column(
      children: [
        accessBtn,
        const SizedBox(height: 10),
        shareBtn,
        const SizedBox(height: 10),
        promoteBtn,
      ],
    );
  }
}

enum _AttachAction { photo, video, document, live }

class _VetrinaVideoPlayerScreen extends StatefulWidget {
  const _VetrinaVideoPlayerScreen({this.url, this.localPath});

  final String? url;
  final String? localPath;

  @override
  State<_VetrinaVideoPlayerScreen> createState() =>
      _VetrinaVideoPlayerScreenState();
}

class _VetrinaVideoPlayerScreenState extends State<_VetrinaVideoPlayerScreen> {
  VideoPlayerController? _controller;
  bool _loading = true;
  bool _error = false;
  String? _resolvedUrl;
  String? _resolvedLocalPath;

  @override
  void initState() {
    super.initState();
    _init();
  }

  Future<void> _init() async {
    try {
      final url = widget.url?.trim() ?? '';
      final local = _resolvePath(widget.localPath ?? '');
      final fileUrlPath = _resolveFileUrlPath(url);
      final effectiveUrl = fileUrlPath.isNotEmpty ? '' : url;
      final effectiveLocal = local.isNotEmpty ? local : fileUrlPath;
      _resolvedUrl = effectiveUrl.isNotEmpty ? effectiveUrl : null;
      _resolvedLocalPath = effectiveLocal.isNotEmpty ? effectiveLocal : null;
      VideoPlayerController? controller;
      if (effectiveUrl.isNotEmpty) {
        controller = VideoPlayerController.networkUrl(Uri.parse(effectiveUrl));
      } else if (effectiveLocal.isNotEmpty) {
        final f = File(effectiveLocal);
        if (await f.exists()) {
          controller = VideoPlayerController.file(f);
        }
      }
      if (controller == null) {
        setState(() {
          _error = true;
          _loading = false;
        });
        return;
      }
      await controller.initialize();
      await controller.setLooping(true);
      setState(() {
        _controller = controller;
        _loading = false;
      });
      await controller.play();
    } catch (_) {
      setState(() {
        _error = true;
        _loading = false;
      });
    }
  }

  String _resolvePath(String path) {
    final p = path.trim();
    if (p.isEmpty) return '';
    if (p.startsWith('file://')) {
      try {
        return Uri.parse(p).toFilePath();
      } catch (_) {
        return '';
      }
    }
    return p;
  }

  String _resolveFileUrlPath(String value) {
    final v = value.trim();
    if (!v.startsWith('file://')) return '';
    try {
      return Uri.parse(v).toFilePath();
    } catch (_) {
      return '';
    }
  }

  Future<void> _openExternally() async {
    final local = _resolvedLocalPath;
    final url = _resolvedUrl;
    if (local != null && local.isNotEmpty) {
      final ok = await ExternalLinkService.openFilePath(local);
      if (ok) return;
      await ExternalLinkService.revealInFolder(local);
      return;
    }
    if (url != null && url.isNotEmpty) {
      await ExternalLinkService.openUrl(url);
    }
  }

  @override
  void dispose() {
    _controller?.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final c = _controller;
    return Scaffold(
      backgroundColor: Colors.black,
      appBar: AppBar(
        backgroundColor: Colors.black,
        foregroundColor: Colors.white,
        title: const Text('Video'),
      ),
      body: Center(
        child: _loading
            ? const CircularProgressIndicator()
            : _error || c == null
                ? Column(
                    mainAxisAlignment: MainAxisAlignment.center,
                    children: [
                      const Text('Could not load video.',
                          style: TextStyle(color: Colors.white70)),
                      const SizedBox(height: 12),
                      OutlinedButton.icon(
                        onPressed: _openExternally,
                        icon: const Icon(Icons.open_in_new),
                        label: const Text('Open with system player'),
                      ),
                    ],
                  )
                : AspectRatio(
                    aspectRatio:
                        c.value.aspectRatio <= 0 ? 16 / 9 : c.value.aspectRatio,
                    child: VideoPlayer(c),
                  ),
      ),
      floatingActionButton: (c == null || _loading || _error)
          ? null
          : FloatingActionButton(
              onPressed: () {
                if (c.value.isPlaying) {
                  c.pause();
                } else {
                  c.play();
                }
                setState(() {});
              },
              child: Icon(c.value.isPlaying ? Icons.pause : Icons.play_arrow),
            ),
    );
  }
}

class _RuleChip extends StatelessWidget {
  const _RuleChip({required this.label});

  final String label;

  @override
  Widget build(BuildContext context) {
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 4),
      decoration: BoxDecoration(
        color: Colors.white.withAlpha((0.08 * 255).round()),
        borderRadius: BorderRadius.circular(999),
        border: Border.all(color: Colors.white.withAlpha((0.12 * 255).round())),
      ),
      child: Text(
        label,
        style: const TextStyle(
            color: Colors.white70, fontSize: 10.5, fontWeight: FontWeight.w600),
      ),
    );
  }
}

class _AuthorProfileScreen extends StatelessWidget {
  const _AuthorProfileScreen({
    required this.name,
    required this.userId,
    required this.photoUrl,
  });

  final String name;
  final String userId;
  final String photoUrl;

  @override
  Widget build(BuildContext context) {
    final hasPhoto = photoUrl.trim().isNotEmpty;
    final display = name.trim().isEmpty ? 'User' : name.trim();
    return Scaffold(
      appBar: AppBar(
        title: const Text('Author profile'),
      ),
      body: Padding(
        padding: const EdgeInsets.all(16),
        child: Row(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            CircleAvatar(
              radius: 28,
              backgroundColor: Colors.white24,
              backgroundImage: hasPhoto ? NetworkImage(photoUrl) : null,
              child: hasPhoto
                  ? null
                  : Text(
                      display[0].toUpperCase(),
                      style: const TextStyle(
                        color: Colors.white,
                        fontSize: 18,
                        fontWeight: FontWeight.w700,
                      ),
                    ),
            ),
            const SizedBox(width: 12),
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(
                    display,
                    style: const TextStyle(
                      fontSize: 18,
                      fontWeight: FontWeight.w700,
                    ),
                  ),
                  const SizedBox(height: 6),
                  Text(
                    'User ID: $userId',
                    style: const TextStyle(
                      color: Colors.white70,
                      fontSize: 12,
                    ),
                  ),
                ],
              ),
            ),
          ],
        ),
      ),
    );
  }
}
