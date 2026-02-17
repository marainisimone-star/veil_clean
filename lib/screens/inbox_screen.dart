import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter/foundation.dart';
import 'package:image_picker/image_picker.dart';

import '../data/conversation_store.dart' as convs;
import '../data/contact_repository.dart';
import '../data/local_storage.dart';
import '../data/message_events.dart';
import '../data/message_repository.dart' as msgs;
import '../models/contact.dart';
import '../models/conversation.dart';
import '../routes/app_routes.dart';
import '../screens/hidden_panel.dart';
import '../security/biometric_auth_service.dart';
import '../security/unlock_profile.dart';
import '../services/external_link_service.dart';
import '../widgets/background_scaffold.dart';
import '../widgets/bottom_nav_strip.dart';
import '../widgets/mini_presence_dock.dart';
import '../widgets/priority_quick_actions_row.dart';

class InboxScreen extends StatefulWidget {
  const InboxScreen({super.key});

  @override
  State<InboxScreen> createState() => _InboxScreenState();
}

class _InboxScreenState extends State<InboxScreen> {
  final convs.ConversationStore _store = convs.ConversationStore();
  final ContactRepository _contactsRepo = ContactRepository();
  final msgs.MessageRepository _msgs = msgs.MessageRepository();
  final ImagePicker _imagePicker = ImagePicker();
  late Future<List<Conversation>> _future;
  Map<String, Contact> _contactsById = const {};
  int _hiddenUnreadCount = 0;
  StreamSubscription<MessageEvent>? _sub;
  Timer? _refreshDebounce;

  final _searchCtrl = TextEditingController();
  Timer? _searchDebounce;

  static const String _kHiddenView = 'veil_inbox_hidden_view_v1';
  bool _showHidden = false;
  bool _showArchived = false;
  bool _unreadOnly = false;
  UnlockProfile _unlockProfile = UnlockProfile.defaults();

  @override
  void initState() {
    super.initState();
    unawaited(BiometricAuthService.warmUp());
    _future = _store.getAllSorted();
    _loadViewMode();
    _loadUnlockProfile();
    _loadContacts();
    _loadHiddenUnreadCount();
    _subscribeMessages();
  }

  Future<void> _loadViewMode() async {
    final v = false;
    if (!mounted) return;
    setState(() => _showHidden = v);
  }

  Future<void> _loadUnlockProfile() async {
    final profile = await UnlockProfile.load();
    if (!mounted) return;
    setState(() => _unlockProfile = profile);
  }

  Future<void> _setViewMode(bool hidden) async {
    await LocalStorage.setString(_kHiddenView, '0');
    if (!mounted) return;
    setState(() {
      _showHidden = false;
      _showArchived = false;
    });
    await _reload();
  }

  void _toggleUnreadOnly() {
    setState(() => _unreadOnly = !_unreadOnly);
  }

  @override
  void dispose() {
    _searchDebounce?.cancel();
    _refreshDebounce?.cancel();
    _sub?.cancel();
    _searchCtrl.dispose();
    super.dispose();
  }

  void _onSearchChanged(String _) {
    _searchDebounce?.cancel();
    _searchDebounce = Timer(const Duration(milliseconds: 160), () {
      if (!mounted) return;
      setState(() {});
    });
  }

  Future<void> _reload() async {
    setState(() {
      _future = _store.getAllSorted();
    });
    await _loadContacts();
    await _loadHiddenUnreadCount();
  }

  Future<void> _loadContacts() async {
    try {
      final items = await _contactsRepo.getAll();
      if (!mounted) return;
      setState(() {
        _contactsById = {for (final c in items) c.id: c};
      });
    } catch (_) {
      if (!mounted) return;
      setState(() => _contactsById = const {});
    }
  }

  Future<void> _loadHiddenUnreadCount() async {
    try {
      final all = await _store.getAllSorted();
      if (!mounted) return;
      final count = all
          .where((c) => c.isHidden && c.unreadCount > 0)
          .fold<int>(0, (a, b) => a + b.unreadCount);
      setState(() => _hiddenUnreadCount = count);
    } catch (_) {
      if (!mounted) return;
      setState(() => _hiddenUnreadCount = 0);
    }
  }

  void _subscribeMessages() {
    _sub = _msgs.events.listen((event) {
      if (!mounted) return;
      if (event.type != MessageEventType.added) return;
      _refreshDebounce?.cancel();
      _refreshDebounce = Timer(const Duration(milliseconds: 120), () {
        if (!mounted) return;
        _reload();
      });
    });
  }

  ImageProvider? _contactAvatar(Contact? c) {
    if (c == null) return null;
    final raw = c.photoB64;
    if (raw == null || raw.trim().isEmpty) return null;
    try {
      final bytes = base64Decode(raw);
      if (bytes.isEmpty) return null;
      return MemoryImage(bytes);
    } catch (_) {
      return null;
    }
  }

  Future<void> _openThread(Conversation c) async {
    await Navigator.pushNamed(context, AppRoutes.thread, arguments: c);

    await _store.markRead(c.id);

    if (!mounted) return;
    await _reload();
  }

  void _newConversation() {
    Navigator.pushNamed(context, AppRoutes.newConversation);
  }

  Future<void> _openContacts() async {
    await Navigator.pushNamed(context, AppRoutes.contacts);
    if (!mounted) return;
    await _reload();
  }

  void _quickCameraAction() {
    unawaited(_quickPickMedia());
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

  void _quickScheduleAction() {
    unawaited(_openQuickScheduling());
  }

  Future<void> _quickPickMedia() async {
    final source = await showModalBottomSheet<ImageSource>(
      context: context,
      showDragHandle: true,
      builder: (ctx) => SafeArea(
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            ListTile(
              leading: const Icon(Icons.photo_library_outlined),
              title: const Text('Photos'),
              onTap: () => Navigator.pop(ctx, ImageSource.gallery),
            ),
            ListTile(
              leading: const Icon(Icons.photo_camera_outlined),
              title: const Text('Camera'),
              onTap: () => Navigator.pop(ctx, ImageSource.camera),
            ),
          ],
        ),
      ),
    );
    if (source == null) return;
    try {
      final xf = await _imagePicker.pickImage(source: source);
      if (xf == null) return;
      final opened = await ExternalLinkService.openFilePath(xf.path);
      if (!mounted || opened) return;
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(content: Text('Photo selected.')),
      );
    } catch (_) {
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(content: Text('Could not open media picker.')),
      );
    }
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

  void _openHiddenPanel() {
    HiddenPanel.show(
      context,
      inboxHiddenView: _showHidden,
      onToggleInboxView: () => _setViewMode(!_showHidden),
      unlockProfile: _unlockProfile,
      onSetUnlockProfile: (p) async {
        await p.save();
        if (!mounted) return;
        setState(() => _unlockProfile = p);
      },
    );
  }

  String _formatStamp(DateTime dt) {
    final now = DateTime.now();
    final today = DateTime(now.year, now.month, now.day);
    final day = DateTime(dt.year, dt.month, dt.day);
    final diffDays = today.difference(day).inDays;

    final hh = dt.hour.toString().padLeft(2, '0');
    final mm = dt.minute.toString().padLeft(2, '0');

    if (diffDays == 0) return '$hh:$mm';
    if (diffDays == 1) return 'Yesterday';
    if (diffDays < 7) return '${diffDays}d';
    return '${dt.month}/${dt.day}/${dt.year}';
  }

  Future<void> _confirmDelete(Conversation c) async {
    final ok = await showDialog<bool>(
      context: context,
      builder: (dctx) => AlertDialog(
        title: const Text('Delete conversation?'),
        content: Text('This will remove "${c.title}" from the inbox.'),
        actions: [
          TextButton(
              onPressed: () => Navigator.pop(dctx, false),
              child: const Text('Cancel')),
          TextButton(
              onPressed: () => Navigator.pop(dctx, true),
              child: const Text('Delete')),
        ],
      ),
    );

    if (ok != true) return;

    await _store.removeConversation(c.id);
    if (!mounted) return;
    await _reload();
  }

  Future<void> _showConversationMenu({
    required Conversation c,
    required Offset globalPosition,
  }) async {
    final overlay = Overlay.of(context).context.findRenderObject();
    if (overlay is! RenderBox) return;

    final items = <PopupMenuEntry<String>>[
      if (c.unreadCount == 0)
        const PopupMenuItem<String>(
          value: 'unread',
          child: Text('Mark as unread'),
        ),
      if (!c.isArchived)
        const PopupMenuItem<String>(
          value: 'archive',
          child: Text('Archive'),
        )
      else
        const PopupMenuItem<String>(
          value: 'unarchive',
          child: Text('Unarchive'),
        ),
      const PopupMenuItem<String>(
        value: 'delete',
        child: Text('Delete'),
      ),
    ];
    final chosen = await showMenu<String>(
      context: context,
      position: RelativeRect.fromRect(
        Rect.fromPoints(globalPosition, globalPosition),
        Offset.zero & overlay.size,
      ),
      items: items,
    );

    if (chosen == 'unread') {
      await _store.setUnreadCount(conversationId: c.id, unreadCount: 1);
      if (!mounted) return;
      await _reload();
      return;
    }
    if (chosen == 'archive') {
      await _store.setArchived(conversationId: c.id, archived: true);
      if (!mounted) return;
      await _reload();
      return;
    }
    if (chosen == 'unarchive') {
      await _store.setArchived(conversationId: c.id, archived: false);
      if (!mounted) return;
      await _reload();
      return;
    }
    if (chosen == 'delete') {
      await _confirmDelete(c);
    }
  }

  Future<void> _showConversationMenuSimple(Conversation c) async {
    final chosen = await showDialog<String>(
      context: context,
      builder: (dctx) => AlertDialog(
        title: const Text('Conversation'),
        content: Text('What do you want to do with "${c.title}"?'),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(dctx, null),
            child: const Text('Cancel'),
          ),
          if (c.unreadCount == 0)
            TextButton(
              onPressed: () => Navigator.pop(dctx, 'unread'),
              child: const Text('Mark as unread'),
            ),
          TextButton(
            onPressed: () => Navigator.pop(
              dctx,
              c.isArchived ? 'unarchive' : 'archive',
            ),
            child: Text(c.isArchived ? 'Unarchive' : 'Archive'),
          ),
          TextButton(
            onPressed: () => Navigator.pop(dctx, 'delete'),
            child: const Text('Delete'),
          ),
        ],
      ),
    );
    if (chosen == 'unread') {
      await _store.setUnreadCount(conversationId: c.id, unreadCount: 1);
      if (!mounted) return;
      await _reload();
      return;
    }
    if (chosen == 'archive') {
      await _store.setArchived(conversationId: c.id, archived: true);
      if (!mounted) return;
      await _reload();
      return;
    }
    if (chosen == 'unarchive') {
      await _store.setArchived(conversationId: c.id, archived: false);
      if (!mounted) return;
      await _reload();
      return;
    }
    if (chosen == 'delete') {
      await _confirmDelete(c);
    }
  }

  List<Conversation> _filter(List<Conversation> all) {
    final q = _searchCtrl.text.trim().toLowerCase();

    final scoped = all
        .where((c) => !c.isHidden)
        .where((c) => _showArchived ? c.isArchived : !c.isArchived)
        .where((c) => !_unreadOnly || c.unreadCount > 0)
        .toList(growable: false);

    if (q.isEmpty) return scoped;

    return scoped.where((c) {
      final title = c.title.toLowerCase();
      final last = c.lastMessage.toLowerCase();
      return title.contains(q) || last.contains(q);
    }).toList(growable: false);
  }

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    final fg = scheme.onSurface;
    final muted = scheme.onSurfaceVariant;
    final cardBg = scheme.surface;
    final border = scheme.outlineVariant.withAlpha((0.45 * 255).round());

    return PopScope(
      canPop: !_showArchived,
      onPopInvokedWithResult: (didPop, _) {
        if (didPop) return;
        if (_showArchived) {
          setState(() => _showArchived = false);
        }
      },
      child: BackgroundScaffold(
        style: VeilBackgroundStyle.inbox,
        appBar: AppBar(
          leading: _showArchived
              ? TextButton(
                  onPressed: () => setState(() => _showArchived = false),
                  child: Text('Back', style: TextStyle(color: fg)),
                )
              : null,
          title: GestureDetector(
            behavior: HitTestBehavior.opaque,
            onDoubleTap: _openHiddenPanel,
            child: Builder(
              builder: (ctx) {
                if (_showArchived) {
                  return Text(
                    'Archived',
                    style: TextStyle(color: fg, fontWeight: FontWeight.w600),
                  );
                }
                return SizedBox(
                  width: 96,
                  child: TextButton(
                    onPressed: () {},
                    style: TextButton.styleFrom(
                      padding: const EdgeInsets.symmetric(horizontal: 8),
                    ),
                    child: Stack(
                      clipBehavior: Clip.none,
                      children: [
                        Padding(
                          padding: const EdgeInsets.only(right: 8),
                          child: Center(
                            child: FittedBox(
                              fit: BoxFit.scaleDown,
                              child: Text(
                                _showHidden ? 'Hidden' : 'Inbox',
                                style: TextStyle(color: fg),
                                maxLines: 1,
                                softWrap: false,
                                overflow: TextOverflow.ellipsis,
                              ),
                            ),
                          ),
                        ),
                        if (!_showHidden && _hiddenUnreadCount > 0)
                          Positioned(
                            right: 0,
                            top: -2,
                            child: Container(
                              width: 8,
                              height: 8,
                              decoration: BoxDecoration(
                                color: scheme.primary,
                                shape: BoxShape.circle,
                              ),
                            ),
                          ),
                      ],
                    ),
                  ),
                );
              },
            ),
          ),
          actions: [
            IconButton(
              tooltip: 'Schedule',
              onPressed: _quickScheduleAction,
              icon: Icon(Icons.calendar_today_outlined, color: fg),
            ),
            if (_showHidden && !_showArchived)
              SizedBox(
                width: 72,
                child: TextButton(
                  onPressed: () => _setViewMode(false),
                  style: TextButton.styleFrom(
                    padding: const EdgeInsets.symmetric(horizontal: 8),
                  ),
                  child: FittedBox(
                    fit: BoxFit.scaleDown,
                    child: Text(
                      'Inbox',
                      style: TextStyle(color: fg),
                      maxLines: 1,
                      softWrap: false,
                      overflow: TextOverflow.ellipsis,
                    ),
                  ),
                ),
              ),
            if (!_showArchived)
              SizedBox(
                width: 84,
                child: TextButton(
                  onPressed: () => setState(() => _showArchived = true),
                  style: TextButton.styleFrom(
                    padding: const EdgeInsets.symmetric(horizontal: 8),
                  ),
                  child: FittedBox(
                    fit: BoxFit.scaleDown,
                    child: Text(
                      'Archived',
                      style: TextStyle(color: fg),
                      maxLines: 1,
                      softWrap: false,
                      overflow: TextOverflow.ellipsis,
                    ),
                  ),
                ),
              ),
            IconButton(
              tooltip: 'Refresh',
              onPressed: _reload,
              icon: Icon(Icons.refresh, color: fg),
            ),
            IconButton(
              tooltip:
                  _unreadOnly ? 'Show all conversations' : 'Show unread only',
              onPressed: _toggleUnreadOnly,
              icon: Icon(
                _unreadOnly
                    ? Icons.mark_email_unread
                    : Icons.mark_email_read_outlined,
                color: fg,
              ),
            ),
          ],
        ),
        bottomNavigationBar: const BottomNavStrip(
          current: BottomNavTab.chats,
          dock: MiniPresenceDock(mode: PresenceMode.messaging, compact: true),
        ),
        child: Stack(
          children: [
            FutureBuilder<List<Conversation>>(
              future: _future,
              builder: (context, snap) {
                final all = snap.data ?? const <Conversation>[];
                final items = _filter(all);
                final byContact = <String, Conversation>{};
                for (final c in all) {
                  final cid = c.contactId;
                  if (cid == null || cid.trim().isEmpty) continue;
                  byContact[cid] = c;
                }
                final favoriteContacts = _contactsById.values
                    .where((c) => c.favorite)
                    .where((c) =>
                        !_unreadOnly || (byContact[c.id]?.unreadCount ?? 0) > 0)
                    .toList(growable: false)
                  ..sort((a, b) => a.coverName
                      .toLowerCase()
                      .compareTo(b.coverName.toLowerCase()));

                if (snap.connectionState == ConnectionState.waiting &&
                    items.isEmpty) {
                  return const Center(child: CircularProgressIndicator());
                }

                return Column(
                  children: [
                    Padding(
                      padding: const EdgeInsets.fromLTRB(16, 8, 16, 2),
                      child: PriorityQuickActionsRow(
                        onCameraTap: _quickCameraAction,
                        onPhoneTap: _quickPhoneAction,
                        onContactsTap: _openContacts,
                        onScheduleTap: _quickScheduleAction,
                      ),
                    ),
                    if (!_showArchived && favoriteContacts.isNotEmpty)
                      Padding(
                        padding: const EdgeInsets.fromLTRB(16, 10, 16, 0),
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            Text(
                              'Favorites',
                              style: TextStyle(
                                color: muted,
                                fontSize: 12,
                                fontWeight: FontWeight.w600,
                                letterSpacing: 0.2,
                              ),
                            ),
                            const SizedBox(height: 8),
                            SizedBox(
                              height: 68,
                              child: ListView.separated(
                                scrollDirection: Axis.horizontal,
                                itemCount: favoriteContacts.length,
                                separatorBuilder: (_, __) =>
                                    const SizedBox(width: 12),
                                itemBuilder: (context, index) {
                                  final contact = favoriteContacts[index];
                                  final convo = byContact[contact.id];
                                  final unread = convo?.unreadCount ?? 0;
                                  final title = contact.coverName.trim().isEmpty
                                      ? (contact.firstName?.trim().isNotEmpty ==
                                              true
                                          ? contact.firstName!.trim()
                                          : 'Contact')
                                      : contact.coverName.trim();
                                  final avatar = _contactAvatar(contact);
                                  final fallback = (contact.coverEmoji !=
                                              null &&
                                          contact.coverEmoji!.trim().isNotEmpty)
                                      ? contact.coverEmoji!.trim()
                                      : (title.isEmpty
                                          ? '?'
                                          : title[0].toUpperCase());

                                  return InkWell(
                                    onTap: () async {
                                      final conv = convo ??
                                          await _store.getOrCreateForContact(
                                            contactId: contact.id,
                                            fallbackTitle: contact.coverName,
                                          );
                                      if (!mounted) return;
                                      await _openThread(conv);
                                    },
                                    borderRadius: BorderRadius.circular(14),
                                    child: Column(
                                      children: [
                                        Stack(
                                          clipBehavior: Clip.none,
                                          children: [
                                            CircleAvatar(
                                              radius: 22,
                                              backgroundColor: scheme.primary
                                                  .withAlpha(
                                                      (0.12 * 255).round()),
                                              backgroundImage: avatar,
                                              child: avatar == null
                                                  ? Text(
                                                      fallback,
                                                      style: TextStyle(
                                                          color: fg,
                                                          fontSize: 14),
                                                    )
                                                  : null,
                                            ),
                                            if (unread > 0)
                                              Positioned(
                                                right: -2,
                                                top: -2,
                                                child: Container(
                                                  padding: const EdgeInsets
                                                      .symmetric(
                                                      horizontal: 6,
                                                      vertical: 2),
                                                  decoration: BoxDecoration(
                                                    color: scheme.primary,
                                                    borderRadius:
                                                        BorderRadius.circular(
                                                            999),
                                                  ),
                                                  child: Text(
                                                    unread > 99
                                                        ? '99+'
                                                        : '$unread',
                                                    style: TextStyle(
                                                      color: scheme.onPrimary,
                                                      fontSize: 10,
                                                      fontWeight:
                                                          FontWeight.w700,
                                                    ),
                                                  ),
                                                ),
                                              ),
                                          ],
                                        ),
                                        const SizedBox(height: 6),
                                        SizedBox(
                                          width: 68,
                                          child: Text(
                                            title,
                                            maxLines: 1,
                                            overflow: TextOverflow.ellipsis,
                                            textAlign: TextAlign.center,
                                            style: TextStyle(
                                                color: fg, fontSize: 11),
                                          ),
                                        ),
                                      ],
                                    ),
                                  );
                                },
                              ),
                            ),
                          ],
                        ),
                      ),
                    Padding(
                      padding: const EdgeInsets.fromLTRB(16, 8, 16, 6),
                      child: Column(
                        children: [
                          Container(
                            padding: const EdgeInsets.symmetric(
                                horizontal: 12, vertical: 8),
                            decoration: BoxDecoration(
                              color: cardBg,
                              borderRadius: BorderRadius.circular(12),
                              border: Border.all(color: border),
                            ),
                            child: TextField(
                              controller: _searchCtrl,
                              onChanged: _onSearchChanged,
                              style: TextStyle(color: fg),
                              decoration: InputDecoration(
                                hintText: 'Search conversations…',
                                hintStyle: TextStyle(color: muted),
                                border: InputBorder.none,
                                prefixIcon: Icon(Icons.search, color: muted),
                              ),
                            ),
                          ),
                          const SizedBox(height: 8),
                          Row(
                            children: [
                              FilterChip(
                                label: const Text('Unread'),
                                selected: _unreadOnly,
                                onSelected: (_) => _toggleUnreadOnly(),
                              ),
                            ],
                          ),
                        ],
                      ),
                    ),
                    Expanded(
                      child: items.isEmpty
                          ? Center(
                              child: Text(
                                _showArchived
                                    ? 'No archived conversations.'
                                    : (_showHidden
                                        ? 'No hidden conversations.'
                                        : (_unreadOnly
                                            ? 'No unread conversations.'
                                            : 'No conversations yet.')),
                                style: TextStyle(color: muted),
                              ),
                            )
                          : RefreshIndicator(
                              onRefresh: _reload,
                              child: ListView.separated(
                                padding: const EdgeInsets.all(16),
                                itemCount: items.length,
                                separatorBuilder: (context, index) => Divider(
                                  height: 18,
                                  color: border,
                                ),
                                itemBuilder: (context, index) {
                                  final c = items[index];
                                  final contact = (c.contactId == null)
                                      ? null
                                      : _contactsById[c.contactId];
                                  final avatar = _contactAvatar(contact);

                                  return GestureDetector(
                                    behavior: HitTestBehavior.opaque,
                                    onSecondaryTapDown: (d) {
                                      _showConversationMenu(
                                          c: c,
                                          globalPosition: d.globalPosition);
                                    },
                                    onLongPressStart: (d) {
                                      _showConversationMenu(
                                          c: c,
                                          globalPosition: d.globalPosition);
                                    },
                                    onLongPress: () =>
                                        _showConversationMenuSimple(c),
                                    child: InkWell(
                                      onTap: () => _openThread(c),
                                      onLongPress: () =>
                                          _showConversationMenuSimple(c),
                                      borderRadius: BorderRadius.circular(14),
                                      child: Container(
                                        padding: const EdgeInsets.all(14),
                                        decoration: BoxDecoration(
                                          color: cardBg,
                                          borderRadius:
                                              BorderRadius.circular(14),
                                          border: Border.all(
                                            color: border,
                                          ),
                                        ),
                                        child: Row(
                                          children: [
                                            CircleAvatar(
                                              radius: 18,
                                              backgroundColor: scheme.primary
                                                  .withAlpha(
                                                      (0.12 * 255).round()),
                                              backgroundImage: avatar,
                                              child: avatar == null
                                                  ? Text(
                                                      c.title.isEmpty
                                                          ? '?'
                                                          : c.title[0]
                                                              .toUpperCase(),
                                                      style:
                                                          TextStyle(color: fg),
                                                    )
                                                  : null,
                                            ),
                                            const SizedBox(width: 12),
                                            Expanded(
                                              child: Column(
                                                crossAxisAlignment:
                                                    CrossAxisAlignment.start,
                                                children: [
                                                  Row(
                                                    children: [
                                                      Expanded(
                                                        child: Text(
                                                          c.title,
                                                          style: TextStyle(
                                                            color: fg,
                                                            fontSize: 15,
                                                            fontWeight:
                                                                FontWeight.w600,
                                                          ),
                                                        ),
                                                      ),
                                                      const SizedBox(width: 10),
                                                      Text(
                                                        _formatStamp(
                                                            c.lastUpdated),
                                                        style: TextStyle(
                                                            color: muted,
                                                            fontSize: 12),
                                                      ),
                                                    ],
                                                  ),
                                                  const SizedBox(height: 3),
                                                  Text(
                                                    c.lastMessage.isEmpty
                                                        ? ' '
                                                        : c.lastMessage,
                                                    maxLines: 1,
                                                    overflow:
                                                        TextOverflow.ellipsis,
                                                    style: TextStyle(
                                                        color: muted,
                                                        fontSize: 13),
                                                  ),
                                                ],
                                              ),
                                            ),
                                            const SizedBox(width: 10),
                                            if (c.unreadCount > 0)
                                              Container(
                                                padding:
                                                    const EdgeInsets.symmetric(
                                                        horizontal: 8,
                                                        vertical: 4),
                                                decoration: BoxDecoration(
                                                  color: scheme.primary
                                                      .withAlpha(
                                                          (0.12 * 255).round()),
                                                  borderRadius:
                                                      BorderRadius.circular(
                                                          999),
                                                ),
                                                child: Text(
                                                  '${c.unreadCount}',
                                                  style: TextStyle(
                                                      color: fg, fontSize: 12),
                                                ),
                                              ),
                                          ],
                                        ),
                                      ),
                                    ),
                                  );
                                },
                              ),
                            ),
                    ),
                  ],
                );
              },
            ),
            Positioned(
              right: 18,
              bottom: 18,
              child: FloatingActionButton(
                onPressed: _newConversation,
                child: const Icon(Icons.add),
              ),
            ),
          ],
        ),
      ),
    );
  }
}
