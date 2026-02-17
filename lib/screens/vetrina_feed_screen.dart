import 'package:flutter/material.dart';
import 'package:flutter/foundation.dart';
import 'package:firebase_auth/firebase_auth.dart';

import 'dart:async';
import 'dart:convert';
import 'dart:io';

import '../data/contact_repository.dart';
import '../models/vetrina.dart';
import '../models/contact.dart';
import '../models/vetrina_message.dart';
import '../models/vetrina_post.dart';
import '../routes/app_routes.dart';
import '../services/external_link_service.dart';
import '../services/vetrina_repository.dart';
import '../services/vetrina_repository_base.dart';
import '../widgets/background_scaffold.dart';
import '../widgets/bottom_nav_strip.dart';
import '../widgets/priority_quick_actions_row.dart';
import '../widgets/vetrina_video_preview.dart';
import '../widgets/vetrina_video_teaser.dart';

class VetrinaFeedScreen extends StatefulWidget {
  const VetrinaFeedScreen({
    super.key,
    this.repository,
    this.showBottomNav = true,
  });

  final VetrinaRepositoryBase? repository;
  final bool showBottomNav;

  @override
  State<VetrinaFeedScreen> createState() => _VetrinaFeedScreenState();
}

class _VetrinaFeedScreenState extends State<VetrinaFeedScreen> {
  late final VetrinaRepositoryBase _repo;
  final ContactRepository _contactsRepo = ContactRepository();
  late Future<List<Vetrina>> _future;
  Offset _contextMenuPosition = Offset.zero;
  bool _selectionMode = false;
  final Set<String> _selectedIds = <String>{};
  final Map<String, TextEditingController> _quickControllers =
      <String, TextEditingController>{};
  final Set<String> _quickSendingIds = <String>{};
  final Map<String, Future<List<VetrinaMessage>>> _recentMessagesFutureCache =
      <String, Future<List<VetrinaMessage>>>{};

  @override
  void initState() {
    super.initState();
    _repo = widget.repository ?? VetrinaRepository.I;
    _future = _refresh();
  }

  Future<List<Vetrina>> _refresh() async {
    _recentMessagesFutureCache.clear();
    return _repo.fetchVetrine();
  }

  Future<List<VetrinaMessage>> _recentMessages(
    String vetrinaId, {
    int limit = 2,
  }) {
    return _recentMessagesFutureCache.putIfAbsent(vetrinaId, () async {
      if (_repo is VetrinaRepository) {
        return (_repo as VetrinaRepository).fetchRecentMessages(
          vetrinaId,
          limit: limit,
        );
      }
      try {
        final list = await _repo.watchMessages(vetrinaId).first;
        return list.take(limit).toList(growable: false);
      } catch (_) {
        return const <VetrinaMessage>[];
      }
    });
  }

  Future<void> _quickCameraAction() async {
    if (_requiresAuthGate && !_isSignedIn) {
      await _goToAuth();
      return;
    }
    await Navigator.pushNamed(context, AppRoutes.vetrinaCreate);
    if (!mounted) return;
    setState(() => _future = _refresh());
  }

  Future<void> _quickPhoneAction() async {
    final phone = await _askPhoneNumber();
    if (!mounted || phone == null || phone.trim().isEmpty) return;
    final ok = await ExternalLinkService.openUrl('tel:$phone');
    if (!mounted || ok) return;
    ScaffoldMessenger.of(context).showSnackBar(
      const SnackBar(content: Text('Could not open phone dialer.')),
    );
  }

  Future<String?> _askPhoneNumber() async {
    final contacts = await _contactsRepo.getAll();
    if (!mounted) return null;
    final withPhone = contacts
        .where((c) => (c.phone ?? '').trim().isNotEmpty)
        .toList(growable: false);

    final mode = await showDialog<String>(
      context: context,
      builder: (dctx) => AlertDialog(
        title: const Text('Phone call'),
        content: const Text('Choose how to start the call.'),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(dctx, null),
            child: const Text('Cancel'),
          ),
          TextButton(
            onPressed: () => Navigator.pop(dctx, 'manual'),
            child: const Text('Dial number'),
          ),
          TextButton(
            onPressed:
                withPhone.isEmpty ? null : () => Navigator.pop(dctx, 'veil'),
            child: const Text('Veil contact'),
          ),
        ],
      ),
    );
    if (mode == null) return null;
    if (mode == 'veil') {
      return _pickPhoneFromVeilContacts(withPhone);
    }
    return _askPhoneNumberManual();
  }

  Future<String?> _askPhoneNumberManual() async {
    final ctrl = TextEditingController();
    final number = await showDialog<String>(
      context: context,
      builder: (dctx) => AlertDialog(
        title: const Text('Dial number'),
        content: TextField(
          controller: ctrl,
          keyboardType: TextInputType.phone,
          decoration: const InputDecoration(hintText: '+1 555 123 4567'),
          onSubmitted: (_) => Navigator.pop(dctx, ctrl.text.trim()),
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(dctx, null),
            child: const Text('Cancel'),
          ),
          TextButton(
            onPressed: () => Navigator.pop(dctx, ctrl.text.trim()),
            child: const Text('Call'),
          ),
        ],
      ),
    );
    ctrl.dispose();
    return number;
  }

  Future<String?> _pickPhoneFromVeilContacts(List<Contact> withPhone) async {
    return showDialog<String>(
      context: context,
      builder: (dctx) => AlertDialog(
        title: const Text('Select Veil contact'),
        content: SizedBox(
          width: 520,
          height: 360,
          child: ListView.builder(
            itemCount: withPhone.length,
            itemBuilder: (_, i) {
              final c = withPhone[i];
              final name = c.coverName.trim().isEmpty
                  ? ((c.realName ?? 'Contact').trim().isEmpty
                      ? 'Contact'
                      : c.realName!.trim())
                  : c.coverName.trim();
              final phone = (c.phone ?? '').trim();
              return ListTile(
                title: Text(name),
                subtitle: Text(phone),
                onTap: () => Navigator.pop(dctx, phone),
              );
            },
          ),
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(dctx, null),
            child: const Text('Cancel'),
          ),
        ],
      ),
    );
  }

  Future<void> _quickContactsAction() async {
    await Navigator.pushNamed(context, AppRoutes.contacts);
    if (!mounted) return;
    setState(() => _future = _refresh());
  }

  void _quickScheduleAction() {
    unawaited(_openQuickScheduling());
  }

  Future<void> _openQuickScheduling() async {
    final now = DateTime.now();
    final start = now.add(const Duration(minutes: 15));
    final end = start.add(const Duration(minutes: 30));
    final isDesktop = !kIsWeb &&
        (Platform.isWindows || Platform.isMacOS || Platform.isLinux);
    final ok = isDesktop
        ? await _openNativeCalendarInvite(
            title: 'Veil meeting',
            start: start,
            end: end,
            details: 'Scheduled from Veil quick action',
          )
        : await _openGoogleCalendarTemplate(
            title: 'Veil meeting',
            start: start,
            end: end,
            details: 'Scheduled from Veil quick action',
          );
    if (!mounted || ok) return;
    ScaffoldMessenger.of(context).showSnackBar(
      const SnackBar(content: Text('Could not open scheduling.')),
    );
  }

  Future<bool> _openGoogleCalendarTemplate({
    required String title,
    required DateTime start,
    required DateTime end,
    required String details,
  }) async {
    String two(int v) => v.toString().padLeft(2, '0');
    String isoUtc(DateTime dt) {
      final u = dt.toUtc();
      return '${u.year}${two(u.month)}${two(u.day)}T${two(u.hour)}${two(u.minute)}${two(u.second)}Z';
    }

    final url = 'https://calendar.google.com/calendar/render'
        '?action=TEMPLATE'
        '&text=${Uri.encodeQueryComponent(title)}'
        '&dates=${isoUtc(start)}/${isoUtc(end)}'
        '&details=${Uri.encodeQueryComponent(details)}';
    return ExternalLinkService.openUrl(url);
  }

  Future<bool> _openNativeCalendarInvite({
    required String title,
    required DateTime start,
    required DateTime end,
    required String details,
  }) async {
    try {
      final dir = await Directory.systemTemp.createTemp('veil_quick_schedule_');
      final file = File(
          '${dir.path}${Platform.pathSeparator}veil_meeting_${start.millisecondsSinceEpoch}.ics');
      final ics = _buildQuickIcs(
        title: title,
        start: start,
        end: end,
        details: details,
      );
      await file.writeAsBytes(utf8.encode(ics), flush: true);
      return ExternalLinkService.openFilePath(file.path);
    } catch (_) {
      return false;
    }
  }

  String _buildQuickIcs({
    required String title,
    required DateTime start,
    required DateTime end,
    required String details,
  }) {
    String two(int v) => v.toString().padLeft(2, '0');
    String dtUtc(DateTime dt) {
      final u = dt.toUtc();
      return '${u.year}${two(u.month)}${two(u.day)}T${two(u.hour)}${two(u.minute)}${two(u.second)}Z';
    }

    final safeTitle = title.replaceAll(RegExp(r'[\r\n]'), ' ').trim();
    final safeDetails = details.replaceAll(RegExp(r'[\r\n]'), ' ').trim();
    final uid = 'veil-${start.millisecondsSinceEpoch}@veil.app';
    return [
      'BEGIN:VCALENDAR',
      'VERSION:2.0',
      'PRODID:-//Veil//QuickSchedule//EN',
      'CALSCALE:GREGORIAN',
      'BEGIN:VEVENT',
      'UID:$uid',
      'DTSTAMP:${dtUtc(DateTime.now())}',
      'DTSTART:${dtUtc(start)}',
      'DTEND:${dtUtc(end)}',
      'SUMMARY:$safeTitle',
      'DESCRIPTION:$safeDetails',
      'END:VEVENT',
      'END:VCALENDAR',
      '',
    ].join('\r\n');
  }

  @override
  void dispose() {
    for (final c in _quickControllers.values) {
      c.dispose();
    }
    super.dispose();
  }

  String _limitWords(String text, {int maxWords = 24}) {
    final compact = text.trim().replaceAll(RegExp(r'\s+'), ' ');
    if (compact.isEmpty) return '';
    final words = compact.split(' ');
    if (words.length <= maxWords) return compact;
    return '${words.take(maxWords).join(' ')}...';
  }

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    final fg = Colors.white;
    final muted = Colors.white70;

    final canPost = !_requiresAuthGate || _isSignedIn;

    return BackgroundScaffold(
      style: VeilBackgroundStyle.inbox,
      useGradient: false,
      useOverlay: false,
      backgroundColor: const Color(0xFF0F0F0F),
      appBar: AppBar(
        backgroundColor: const Color(0xFF0F0F0F),
        title: Text('Vetrina Showcase', style: TextStyle(color: fg)),
        foregroundColor: fg,
        elevation: 0,
        actions: [
          if (_selectionMode)
            IconButton(
              tooltip: 'Select all',
              onPressed: () async {
                final items = await _future;
                if (!mounted) return;
                setState(() {
                  _selectedIds
                    ..clear()
                    ..addAll(items.map((e) => e.id));
                });
              },
              icon: const Icon(Icons.select_all),
            ),
          if (_selectionMode)
            IconButton(
              tooltip: 'Delete selected',
              onPressed: _selectedIds.isEmpty ? null : _deleteSelected,
              icon: const Icon(Icons.delete_outline),
            ),
          IconButton(
            tooltip: _selectionMode ? 'Cancel selection' : 'Select',
            onPressed: () {
              setState(() {
                _selectionMode = !_selectionMode;
                if (!_selectionMode) _selectedIds.clear();
              });
            },
            icon: Icon(_selectionMode ? Icons.close : Icons.checklist),
          ),
          TextButton(
            onPressed: () {
              if (!canPost) {
                _goToAuth();
                return;
              }
              Navigator.pushNamed(context, AppRoutes.vetrinaCreate).then((_) {
                setState(() {
                  _future = _refresh();
                });
              });
            },
            child: Text('Create', style: TextStyle(color: fg)),
          ),
        ],
      ),
      bottomNavigationBar: widget.showBottomNav
          ? const BottomNavStrip(current: BottomNavTab.social)
          : null,
      child: Stack(
        children: [
          Container(
            color: const Color(0xFF0F0F0F),
            child: FutureBuilder<List<Vetrina>>(
              future: _future,
              builder: (context, snap) {
                final items = snap.data ?? const <Vetrina>[];
                if (snap.connectionState == ConnectionState.waiting &&
                    items.isEmpty) {
                  return const Center(child: CircularProgressIndicator());
                }
                if (items.isEmpty) {
                  return Padding(
                    padding: const EdgeInsets.fromLTRB(16, 10, 16, 0),
                    child: Column(
                      children: [
                        if (!canPost) ...[
                          _authRequiredBanner(),
                          const SizedBox(height: 10),
                        ],
                        PriorityQuickActionsRow(
                          onCameraTap: _quickCameraAction,
                          onPhoneTap: _quickPhoneAction,
                          onContactsTap: _quickContactsAction,
                          onScheduleTap: _quickScheduleAction,
                        ),
                        const SizedBox(height: 16),
                        Expanded(
                          child: Center(
                            child: Text('No showcases yet.',
                                style: TextStyle(color: muted)),
                          ),
                        ),
                      ],
                    ),
                  );
                }

                return Column(
                  children: [
                    Padding(
                      padding: const EdgeInsets.fromLTRB(16, 10, 16, 0),
                      child: Column(
                        children: [
                          if (!canPost) ...[
                            _authRequiredBanner(),
                            const SizedBox(height: 10),
                          ],
                          PriorityQuickActionsRow(
                            onCameraTap: _quickCameraAction,
                            onPhoneTap: _quickPhoneAction,
                            onContactsTap: _quickContactsAction,
                            onScheduleTap: _quickScheduleAction,
                          ),
                        ],
                      ),
                    ),
                    const SizedBox(height: 10),
                    Expanded(
                      child: RefreshIndicator(
                        onRefresh: () async {
                          setState(() {
                            _future = _refresh();
                          });
                          await _future;
                        },
                        child: ListView.builder(
                          padding: EdgeInsets.fromLTRB(
                            16,
                            6,
                            16,
                            16 + MediaQuery.of(context).padding.bottom + 80,
                          ),
                          itemCount: items.length + 1,
                          itemBuilder: (context, index) {
                            if (index == 0) {
                              return Column(
                                crossAxisAlignment: CrossAxisAlignment.start,
                                children: [
                                  _sectionTitle(
                                      'Featured showcases', fg, muted),
                                  const SizedBox(height: 10),
                                ],
                              );
                            }
                            final v = items[index - 1];
                            return Padding(
                              padding:
                                  EdgeInsets.only(top: index == 1 ? 0 : 16),
                              child: _vetrinaCard(v, scheme),
                            );
                          },
                        ),
                      ),
                    ),
                  ],
                );
              },
            ),
          ),
        ],
      ),
    );
  }

  Widget _sectionTitle(String text, Color fg, Color muted) {
    return Row(
      children: [
        Text(text,
            style: TextStyle(
                color: fg, fontSize: 16, fontWeight: FontWeight.w700)),
        const SizedBox(width: 8),
        Text('• Trending', style: TextStyle(color: muted, fontSize: 12)),
      ],
    );
  }

  Widget _vetrinaCard(Vetrina v, ColorScheme scheme) {
    final canPost = !_requiresAuthGate || _isSignedIn;
    return GestureDetector(
      onTapDown: (details) => _contextMenuPosition = details.globalPosition,
      onSecondaryTapDown: (details) =>
          _contextMenuPosition = details.globalPosition,
      onSecondaryTap: () =>
          _selectionMode ? _toggleSelected(v.id) : _showContextMenu(v),
      onLongPress: () =>
          _selectionMode ? _toggleSelected(v.id) : _showContextMenu(v),
      child: Align(
        alignment: Alignment.center,
        child: ConstrainedBox(
          constraints: const BoxConstraints(maxWidth: 560),
          child: InkWell(
            onTap: () {
              if (_selectionMode) {
                _toggleSelected(v.id);
                return;
              }
              Navigator.pushNamed(
                context,
                AppRoutes.vetrinaDetail,
                arguments: v,
              ).then((_) {
                if (!mounted) return;
                setState(() {
                  _future = _refresh();
                });
              });
            },
            borderRadius: BorderRadius.circular(18),
            child: Container(
              decoration: BoxDecoration(
                color: Colors.transparent,
                borderRadius: BorderRadius.circular(18),
              ),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  if (_selectionMode)
                    Align(
                      alignment: Alignment.topRight,
                      child: Padding(
                        padding: const EdgeInsets.fromLTRB(8, 8, 8, 0),
                        child: Checkbox(
                          value: _selectedIds.contains(v.id),
                          onChanged: (_) => _toggleSelected(v.id),
                        ),
                      ),
                    ),
                  StreamBuilder<List<VetrinaPost>>(
                    stream: _repo.watchPosts(v.id),
                    builder: (context, snap) {
                      final posts = snap.data ?? const <VetrinaPost>[];
                      final latest = posts.isNotEmpty ? posts.first : null;
                      return Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          _mediaFirstHero(v, latest, scheme),
                          if (latest != null && _hasGeoData(latest))
                            Padding(
                              padding: const EdgeInsets.fromLTRB(12, 8, 12, 0),
                              child: _geoChip(latest),
                            ),
                          if (latest != null &&
                              _effectiveGeoCoords(latest) != null)
                            Padding(
                              padding: const EdgeInsets.fromLTRB(12, 8, 12, 0),
                              child: _geoMiniMap(latest),
                            ),
                        ],
                      );
                    },
                  ),
                  Padding(
                    padding: const EdgeInsets.all(14),
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Text(
                          v.title,
                          style: TextStyle(
                              color: Colors.white,
                              fontSize: 20,
                              fontWeight: FontWeight.w700),
                        ),
                        const SizedBox(height: 6),
                        Wrap(
                          spacing: 8,
                          runSpacing: 6,
                          children: v.tags.map((t) {
                            return Container(
                              padding: const EdgeInsets.symmetric(
                                  horizontal: 8, vertical: 4),
                              decoration: BoxDecoration(
                                color: Colors.white
                                    .withAlpha((0.12 * 255).round()),
                                borderRadius: BorderRadius.circular(999),
                              ),
                              child: Text(t,
                                  style: TextStyle(
                                      color: Colors.white, fontSize: 11)),
                            );
                          }).toList(),
                        ),
                        FutureBuilder<List<VetrinaMessage>>(
                          future: _recentMessages(v.id),
                          builder: (context, snap) {
                            final recent = snap.data ?? const <VetrinaMessage>[];
                            if (recent.isEmpty) {
                              return const SizedBox.shrink();
                            }
                            final latestMsg = recent.first;
                            final moderation =
                                (latestMsg.ai['moderation'] ?? 'ok').toString();
                            final w4Raw = latestMsg.ai['w4'];
                            final w4 = (w4Raw is Map)
                                ? Map<String, dynamic>.from(w4Raw)
                                : const <String, dynamic>{};
                            final source =
                                latestMsg.ai['sourceEvidence'] == true;
                            final hasW4 = w4.isNotEmpty;
                            final hasVerificationData = hasW4 ||
                                latestMsg.ai.containsKey('factConfidence') ||
                                latestMsg.ai.containsKey('causeStatus');
                            final causeStatus =
                                (latestMsg.ai['causeStatus'] ?? '').toString();
                            final causeClaim =
                                (latestMsg.ai['causeClaim'] ?? '').toString();
                            final factConfidence =
                                (latestMsg.ai['factConfidence'] as num?)
                                        ?.toDouble() ??
                                    0.0;
                            return Column(
                              crossAxisAlignment: CrossAxisAlignment.start,
                              children: [
                                const SizedBox(height: 10),
                                Text('Latest discussion',
                                    style: TextStyle(
                                        color: Colors.white70, fontSize: 12)),
                                const SizedBox(height: 4),
                                ...recent.map((msg) {
                                  final authorRaw =
                                      (msg.meta['authorName'] ?? '').toString();
                                  final author = authorRaw.trim().isEmpty
                                      ? 'User'
                                      : authorRaw.trim();
                                  final preview =
                                      _limitWords(msg.text, maxWords: 24);
                                  return Padding(
                                    padding: const EdgeInsets.only(bottom: 4),
                                    child: Text(
                                      '$author: $preview',
                                      style: const TextStyle(
                                          color: Colors.white, fontSize: 12),
                                      maxLines: 2,
                                      overflow: TextOverflow.ellipsis,
                                    ),
                                  );
                                }),
                                if (hasVerificationData) ...[
                                  const SizedBox(height: 6),
                                  if (hasW4) ...[
                                    Text(
                                      moderation == 'verify_4w'
                                          ? '4W check (needs review)'
                                          : '4W check',
                                      style: const TextStyle(
                                        color: Colors.white70,
                                        fontSize: 10,
                                        fontWeight: FontWeight.w600,
                                      ),
                                    ),
                                    const SizedBox(height: 4),
                                    Wrap(
                                      spacing: 6,
                                      runSpacing: 6,
                                      children: [
                                        _wChip('Who', w4['who'] == true),
                                        _wChip('What', w4['what'] == true),
                                        _wChip('When', w4['when'] == true),
                                        _wChip('Where', w4['where'] == true),
                                        _wChip('Source', source),
                                      ],
                                    ),
                                    const SizedBox(height: 6),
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
                                  if (causeClaim.trim().isNotEmpty) ...[
                                    const SizedBox(height: 4),
                                    Text(
                                      'Cause claim (to verify): ${causeClaim.trim()}',
                                      style: const TextStyle(
                                        color: Colors.white70,
                                        fontSize: 10,
                                      ),
                                      maxLines: 2,
                                      overflow: TextOverflow.ellipsis,
                                    ),
                                  ],
                                ],
                              ],
                            );
                          },
                        ),
                        if (!_selectionMode && canPost) ...[
                          const SizedBox(height: 10),
                          Row(
                            children: [
                              Expanded(
                                child: TextField(
                                  controller: _quickController(v.id),
                                  style: const TextStyle(color: Colors.white),
                                  decoration: InputDecoration(
                                    hintText:
                                        'Write here without opening showcase...',
                                    hintStyle:
                                        const TextStyle(color: Colors.white70),
                                    isDense: true,
                                    filled: true,
                                    fillColor: Colors.white
                                        .withAlpha((0.06 * 255).round()),
                                    border: OutlineInputBorder(
                                      borderRadius: BorderRadius.circular(10),
                                      borderSide: BorderSide(
                                        color: Colors.white
                                            .withAlpha((0.12 * 255).round()),
                                      ),
                                    ),
                                  ),
                                ),
                              ),
                              const SizedBox(width: 8),
                              ElevatedButton(
                                onPressed: _quickSendingIds.contains(v.id)
                                    ? null
                                    : () => _sendQuickMessage(v.id),
                                child: Text(_quickSendingIds.contains(v.id)
                                    ? '...'
                                    : 'Post'),
                              ),
                            ],
                          ),
                        ],
                        if (!_selectionMode && !canPost) ...[
                          const SizedBox(height: 10),
                          Row(
                            children: [
                              Expanded(
                                child: Text(
                                  'Sign in required to post in Social.',
                                  style: TextStyle(
                                    color: Colors.orange.shade200,
                                    fontSize: 12,
                                    fontWeight: FontWeight.w600,
                                  ),
                                ),
                              ),
                              TextButton(
                                onPressed: _goToAuth,
                                child: const Text('Sign in'),
                              ),
                            ],
                          ),
                        ],
                      ],
                    ),
                  ),
                ],
              ),
            ),
          ),
        ),
      ),
    );
  }

  Widget _mediaFirstHero(Vetrina v, VetrinaPost? latest, ColorScheme scheme) {
    if (latest == null) {
      return _fallbackHero(v, scheme);
    }

    final type = latest.type.toLowerCase();
    final label = latest.label.trim().isEmpty
        ? latest.type.toUpperCase()
        : latest.label.trim();
    final localPath = latest.localPath ?? '';
    final url = latest.url ?? '';
    final coverUrl = v.coverUrl?.trim() ?? '';
    final resolvedLocalPath = _resolvePath(localPath);
    final fileUrlPath = _resolveFileUrlPath(url);
    final hasLocalFile =
        resolvedLocalPath.isNotEmpty && File(resolvedLocalPath).existsSync();
    final hasFileUrl = fileUrlPath.isNotEmpty && File(fileUrlPath).existsSync();
    final networkImageUrl =
        _isWebUrl(url) ? url : (_isWebUrl(coverUrl) ? coverUrl : '');
    final canShowImageType = type == 'photo' || type == 'document';
    final networkCanRenderImage = networkImageUrl.isNotEmpty &&
        _looksLikeImageSource(networkImageUrl, mimeType: latest.mimeType);
    final localCandidate =
        hasLocalFile ? resolvedLocalPath : (hasFileUrl ? fileUrlPath : '');
    final localCanRenderImage = localCandidate.isNotEmpty &&
        _looksLikeImageSource(localCandidate, mimeType: latest.mimeType);
    final showImage =
        canShowImageType && (networkCanRenderImage || localCanRenderImage);

    if (showImage) {
      final imageWidget = networkCanRenderImage
          ? Image.network(
              networkImageUrl,
              fit: BoxFit.contain,
              alignment: Alignment.center,
              width: double.infinity,
            )
          : Image.file(
              File(localCandidate),
              fit: BoxFit.contain,
              alignment: Alignment.center,
              width: double.infinity,
            );
      return Stack(
        children: [
          ClipRRect(
            borderRadius: const BorderRadius.vertical(top: Radius.circular(18)),
            child: ConstrainedBox(
              constraints: const BoxConstraints(maxHeight: 520),
              child: imageWidget,
            ),
          ),
          Positioned(
            left: 10,
            top: 10,
            child: _heroTypeTag(type == 'document' ? 'DOCUMENT' : 'PHOTO'),
          ),
        ],
      );
    }

    if (type == 'video' && (url.isNotEmpty || hasLocalFile || hasFileUrl)) {
      final useTeaser =
          !kIsWeb && (Platform.isAndroid || Platform.isIOS || Platform.isMacOS);
      final effectiveLocalPath =
          hasLocalFile ? resolvedLocalPath : (hasFileUrl ? fileUrlPath : null);
      return Stack(
        children: [
          useTeaser
              ? VetrinaVideoTeaser(
                  url: url.isNotEmpty ? url : null,
                  localPath: effectiveLocalPath,
                  height: 220,
                  borderRadius:
                      const BorderRadius.vertical(top: Radius.circular(18)),
                )
              : VetrinaVideoPreview(
                  url: url.isNotEmpty ? url : null,
                  localPath: effectiveLocalPath,
                  height: 220,
                  borderRadius:
                      const BorderRadius.vertical(top: Radius.circular(18)),
                ),
          Positioned(
            left: 10,
            top: 10,
            child: _heroTypeTag('VIDEO'),
          ),
          Positioned(
            right: 10,
            bottom: 10,
            child: OutlinedButton.icon(
              onPressed: () => _openVideoExternally(
                url: url.isNotEmpty ? url : null,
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
    if (type == 'photo') {
      return _mediaMissingHero(
        tag: 'PHOTO',
        text: 'Photo file is not available on this device yet.',
      );
    }
    if (type == 'video') {
      return _mediaMissingHero(
        tag: 'VIDEO',
        text: 'Video file is not available on this device yet.',
      );
    }

    if (type == 'link' && (latest.url?.trim().isNotEmpty ?? false)) {
      return Container(
        height: 220,
        width: double.infinity,
        decoration: BoxDecoration(
          borderRadius: const BorderRadius.vertical(top: Radius.circular(18)),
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
                  child: _compactLinkPreview(latest.url!.trim()),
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
      'link' =>
        (latest.url?.trim().isNotEmpty ?? false) ? latest.url!.trim() : label,
      'video' => 'Video content: $label',
      'live' => 'Live session: $label',
      'document' => 'Document: $label',
      _ => '${latest.type.toUpperCase()}: $label',
    };

    final tone = (v.coverTone ?? 'amber').toLowerCase();
    final colors = _toneColors(tone);
    final hasUrl = url.trim().isNotEmpty;
    final ctaLabel = switch (type) {
      'link' => 'Open link',
      'live' => 'Open live',
      'video' => 'Open video',
      _ => null,
    };
    final previewLines = _estimatedLines(
      previewText,
      charsPerLine: 42,
      min: 3,
      max: 18,
    );
    final heroHeight = _adaptiveTextHeroHeight(
      lineCount: previewLines,
      withCta: hasUrl && ctaLabel != null,
    );
    return Container(
      height: heroHeight,
      width: double.infinity,
      decoration: BoxDecoration(
        borderRadius: const BorderRadius.vertical(top: Radius.circular(18)),
        gradient: LinearGradient(
          colors: [
            colors.first.withAlpha((0.90 * 255).round()),
            colors.last.withAlpha((0.70 * 255).round()),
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
            _heroTypeTag(type.toUpperCase()),
            const Spacer(),
            Text(
              previewText,
              style: const TextStyle(
                  color: Colors.white,
                  fontSize: 15,
                  fontWeight: FontWeight.w600),
              maxLines: previewLines,
              overflow: TextOverflow.fade,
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
                    foregroundColor: Colors.white,
                    side: BorderSide(
                        color: Colors.white.withAlpha((0.75 * 255).round())),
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

  Widget _fallbackHero(Vetrina v, ColorScheme scheme) {
    final tone = (v.coverTone ?? 'amber').toLowerCase();
    final colors = _toneColors(tone);
    return Container(
      height: 120,
      decoration: BoxDecoration(
        borderRadius: const BorderRadius.vertical(top: Radius.circular(18)),
        gradient: LinearGradient(
          colors: colors,
          begin: Alignment.topLeft,
          end: Alignment.bottomRight,
        ),
      ),
      child: Padding(
        padding: const EdgeInsets.all(14),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          mainAxisAlignment: MainAxisAlignment.end,
          children: [
            _heroTypeTag('SHOWCASE'),
            const SizedBox(height: 8),
            Text(
              'No media yet. Add photo, video or text to highlight your showcase.',
              style: TextStyle(
                  color: scheme.onPrimary,
                  fontWeight: FontWeight.w600,
                  fontSize: 12),
              maxLines: 2,
              overflow: TextOverflow.ellipsis,
            ),
          ],
        ),
      ),
    );
  }

  Widget _mediaMissingHero({required String tag, required String text}) {
    return Container(
      height: 220,
      width: double.infinity,
      decoration: const BoxDecoration(
        borderRadius: BorderRadius.vertical(top: Radius.circular(18)),
        gradient: LinearGradient(
          colors: [Color(0xFF262626), Color(0xFF101010)],
          begin: Alignment.topLeft,
          end: Alignment.bottomRight,
        ),
      ),
      child: Padding(
        padding: const EdgeInsets.all(14),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            _heroTypeTag(tag),
            const Spacer(),
            Text(
              text,
              style: const TextStyle(
                  color: Colors.white70,
                  fontSize: 13,
                  fontWeight: FontWeight.w600),
            ),
          ],
        ),
      ),
    );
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

  Widget _geoChip(VetrinaPost post) {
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
          color: Colors.white.withAlpha((0.12 * 255).round()),
          borderRadius: BorderRadius.circular(999),
          border:
              Border.all(color: Colors.white.withAlpha((0.16 * 255).round())),
        ),
        child: Row(
          mainAxisSize: MainAxisSize.min,
          children: [
            const Icon(Icons.location_on_outlined,
                size: 13, color: Colors.white),
            const SizedBox(width: 4),
            Flexible(
              child: Text(
                '$label ($source)',
                style: const TextStyle(
                  color: Colors.white,
                  fontSize: 11,
                  fontWeight: FontWeight.w600,
                ),
                overflow: TextOverflow.ellipsis,
              ),
            ),
            const SizedBox(width: 6),
            const Icon(Icons.open_in_new, size: 12, color: Colors.white),
          ],
        ),
      ),
    );
  }

  Widget _wChip(String label, bool ok) {
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 3),
      decoration: BoxDecoration(
        color: ok
            ? Colors.green.withAlpha((0.20 * 255).round())
            : Colors.orange.withAlpha((0.24 * 255).round()),
        borderRadius: BorderRadius.circular(999),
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

  Widget _geoMiniMap(VetrinaPost post) {
    final coords = _effectiveGeoCoords(post);
    if (coords == null) return const SizedBox.shrink();
    final lat = coords.$1;
    final lng = coords.$2;
    final staticUrl =
        'https://staticmap.openstreetmap.de/staticmap.php?center=$lat,$lng&zoom=13&size=56x36&markers=$lat,$lng,red-pushpin';
    return InkWell(
      onTap: () => _openGeoInMap(post),
      borderRadius: BorderRadius.circular(6),
      child: ClipRRect(
        borderRadius: BorderRadius.circular(6),
        child: Image.network(
          staticUrl,
          width: 56,
          height: 36,
          fit: BoxFit.cover,
          errorBuilder: (_, __, ___) => _geoFallbackThumb(),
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
            top: 38,
            right: -10,
            child: Container(height: 2, color: Colors.white24),
          ),
          Positioned(
            top: -6,
            bottom: -6,
            left: 36,
            child: Container(width: 2, color: Colors.white24),
          ),
          Positioned(
            top: -6,
            bottom: -6,
            left: 76,
            child: Container(width: 2, color: Colors.white24),
          ),
          const Center(
            child: Icon(Icons.location_on, color: Colors.redAccent, size: 20),
          ),
        ],
      ),
    );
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

  Future<void> _showContextMenu(Vetrina v) async {
    final overlay = Overlay.of(context).context.findRenderObject() as RenderBox;
    final position = _contextMenuPosition == Offset.zero
        ? overlay.localToGlobal(overlay.size.center(Offset.zero))
        : _contextMenuPosition;
    final selected = await showMenu<String>(
      context: context,
      position: RelativeRect.fromRect(
        Rect.fromLTWH(position.dx, position.dy, 1, 1),
        Offset.zero & overlay.size,
      ),
      items: const [
        PopupMenuItem<String>(
          value: 'edit',
          child: Text('Edit showcase'),
        ),
        PopupMenuItem<String>(
          value: 'delete',
          child: Text('Delete showcase'),
        ),
      ],
    );
    if (!mounted) return;
    if (selected == 'edit') {
      final changed = await Navigator.pushNamed(
        context,
        AppRoutes.vetrinaEdit,
        arguments: v,
      );
      if (!mounted) return;
      if (changed == true) {
        setState(() {
          _future = _refresh();
        });
      }
      return;
    }
    if (selected != 'delete') return;
    final confirmed = await showDialog<bool>(
      context: context,
      builder: (context) => AlertDialog(
        title: const Text('Delete showcase?'),
        content: const Text('This will remove the showcase and its content.'),
        actions: [
          TextButton(
              onPressed: () => Navigator.pop(context, false),
              child: const Text('Cancel')),
          TextButton(
              onPressed: () => Navigator.pop(context, true),
              child: const Text('Delete')),
        ],
      ),
    );
    if (!mounted) return;
    if (confirmed != true || !mounted) return;
    await _repo.deleteVetrina(v.id);
    if (!mounted) return;
    setState(() {
      _future = _refresh();
    });
  }

  void _toggleSelected(String id) {
    setState(() {
      if (_selectedIds.contains(id)) {
        _selectedIds.remove(id);
      } else {
        _selectedIds.add(id);
      }
    });
  }

  Future<void> _deleteSelected() async {
    if (_selectedIds.isEmpty) return;
    final confirmed = await showDialog<bool>(
      context: context,
      builder: (context) => AlertDialog(
        title: const Text('Delete selected showcases?'),
        content: Text(
            'This will remove ${_selectedIds.length} showcase(s) and related content.'),
        actions: [
          TextButton(
              onPressed: () => Navigator.pop(context, false),
              child: const Text('Cancel')),
          TextButton(
              onPressed: () => Navigator.pop(context, true),
              child: const Text('Delete')),
        ],
      ),
    );
    if (!mounted || confirmed != true) return;
    for (final id in _selectedIds.toList(growable: false)) {
      await _repo.deleteVetrina(id);
    }
    if (!mounted) return;
    setState(() {
      _selectionMode = false;
      _selectedIds.clear();
      _future = _refresh();
    });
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

  bool _isWebUrl(String value) {
    final v = value.trim().toLowerCase();
    return v.startsWith('http://') || v.startsWith('https://');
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

  Future<void> _openVideoExternally({String? url, String? localPath}) async {
    final p = (localPath ?? '').trim();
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
    ScaffoldMessenger.of(context).showSnackBar(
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

  Widget _compactLinkPreview(String rawUrl) {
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
                                child: const Icon(Icons.link,
                                    size: 12, color: Colors.white70),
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
                                  child: const Icon(Icons.link,
                                      size: 12, color: Colors.white70),
                                ),
                              ),
                      ),
                      const SizedBox(width: 6),
                      Expanded(
                        child: Text(
                          site,
                          style: const TextStyle(
                            color: Colors.white,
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
                    style: const TextStyle(color: Colors.white70, fontSize: 11),
                    maxLines: 2,
                    overflow: TextOverflow.ellipsis,
                  ),
                  if (screenshotUrls.isNotEmpty) ...[
                    const SizedBox(height: 8),
                    ClipRRect(
                      borderRadius: BorderRadius.circular(8),
                      child: _linkPreviewImage(
                        screenshotUrls,
                        height: 62,
                      ),
                    ),
                  ],
                  const SizedBox(height: 8),
                  Align(
                    alignment: Alignment.centerLeft,
                    child: OutlinedButton.icon(
                      onPressed: () => ExternalLinkService.openUrl(rawUrl),
                      icon: const Icon(Icons.open_in_new, size: 14),
                      label: const Text('Open'),
                      style: OutlinedButton.styleFrom(
                        foregroundColor: Colors.white,
                        side: BorderSide(
                            color: Colors.white.withAlpha((0.70 * 255).round())),
                        shape: RoundedRectangleBorder(
                            borderRadius: BorderRadius.circular(8)),
                        padding:
                            const EdgeInsets.symmetric(horizontal: 10, vertical: 8),
                      ),
                    ),
                  ),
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
    Widget buildAt(int i) {
      if (i >= urls.length) {
        return Container(
          height: height,
          width: double.infinity,
          color: Colors.white10,
          alignment: Alignment.center,
          child: const Text(
            'Preview unavailable',
            style: TextStyle(color: Colors.white60, fontSize: 11),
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

  int _estimatedLines(
    String text, {
    required int charsPerLine,
    required int min,
    required int max,
  }) {
    final normalized = text.trim();
    if (normalized.isEmpty) return min;
    final rough = (normalized.length / charsPerLine).ceil();
    return rough.clamp(min, max);
  }

  double _adaptiveTextHeroHeight({
    required int lineCount,
    required bool withCta,
  }) {
    final extraForLines = lineCount * 16.0;
    final cta = withCta ? 52.0 : 0.0;
    return (190.0 + extraForLines + cta).clamp(220.0, 520.0);
  }

  TextEditingController _quickController(String id) {
    return _quickControllers.putIfAbsent(id, TextEditingController.new);
  }

  Future<void> _sendQuickMessage(String vetrinaId) async {
    if (_requiresAuthGate && !_isSignedIn) {
      await _goToAuth();
      return;
    }
    final ctrl = _quickController(vetrinaId);
    final text = ctrl.text.trim();
    if (text.isEmpty) return;
    FocusManager.instance.primaryFocus?.unfocus();
    if (_quickSendingIds.contains(vetrinaId)) return;
    setState(() => _quickSendingIds.add(vetrinaId));
    final result = await _repo.addMessage(vetrinaId: vetrinaId, text: text);
    if (!mounted) return;
    setState(() => _quickSendingIds.remove(vetrinaId));
    final messenger = ScaffoldMessenger.maybeOf(context);
    switch (result) {
      case 'ok':
        ctrl.clear();
        _recentMessagesFutureCache.remove(vetrinaId);
        messenger?.showSnackBar(const SnackBar(content: Text('Posted.')));
        break;
      case 'warned':
        ctrl.clear();
        final lang = _detectLangSimple(text);
        final blocked = lang == 'it'
            ? 'Il tuo post e\' stato bloccato. Puoi esprimere lo stesso concetto in modo rispettoso.'
            : 'Your post was blocked. You can express the same idea in a respectful way.';
        messenger?.showSnackBar(
          SnackBar(content: Text(blocked)),
        );
        break;
      case 'restricted':
        messenger?.showSnackBar(
          const SnackBar(content: Text('You are temporarily restricted.')),
        );
        break;
      case 'excluded':
        messenger?.showSnackBar(
          const SnackBar(content: Text('You are excluded from this showcase.')),
        );
        break;
      case 'auth':
        messenger?.showSnackBar(
          const SnackBar(content: Text('Please sign in first.')),
        );
        _goToAuth();
        break;
      default:
        messenger?.showSnackBar(
          const SnackBar(content: Text('Could not post message.')),
        );
        break;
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

  Future<void> _goToAuth() async {
    if (!mounted) return;
    await Navigator.pushNamed(context, AppRoutes.auth);
    if (!mounted) return;
    setState(() {
      _future = _refresh();
    });
  }

  Widget _authRequiredBanner() {
    return Container(
      width: double.infinity,
      padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 10),
      decoration: BoxDecoration(
        color: Colors.orange.withAlpha((0.16 * 255).round()),
        borderRadius: BorderRadius.circular(10),
        border:
            Border.all(color: Colors.orange.withAlpha((0.45 * 255).round())),
      ),
      child: Row(
        children: [
          const Icon(Icons.lock_outline, color: Colors.white, size: 16),
          const SizedBox(width: 8),
          const Expanded(
            child: Text(
              'Sign in required for Social posting',
              style: TextStyle(
                color: Colors.white,
                fontSize: 12,
                fontWeight: FontWeight.w600,
              ),
            ),
          ),
          TextButton(
            onPressed: _goToAuth,
            child: const Text('Sign in'),
          ),
        ],
      ),
    );
  }
}
