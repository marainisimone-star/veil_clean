import 'dart:async';
import 'dart:convert';

import 'package:flutter/material.dart';
import 'package:file_selector/file_selector.dart';

import '../data/contact_repository.dart';
import '../data/conversation_store.dart' as convs;
import '../models/contact.dart';
import '../routes/app_routes.dart';
import '../security/owner_auth_flow.dart';
import '../security/owner_auth_service.dart';
import '../security/biometric_auth_service.dart';
import '../security/secure_gate.dart';
import '../security/device_contacts_service.dart';
import '../security/unlock_service.dart';
import '../widgets/background_scaffold.dart';
import '../widgets/bottom_nav_strip.dart';

class ContactsScreen extends StatefulWidget {
  const ContactsScreen({super.key});

  @override
  State<ContactsScreen> createState() => _ContactsScreenState();
}

class _ContactsScreenState extends State<ContactsScreen> {
  final ContactRepository _repo = ContactRepository();
  final convs.ConversationStore _convs = convs.ConversationStore();
  final DeviceContactsService _deviceContacts = DeviceContactsService();

  late Future<List<Contact>> _future;
  Map<String, int> _unreadByContact = const {};
  bool _unreadOnly = false;
  bool _importingDeviceContacts = false;
  bool _ownerAccessInProgress = false;
  bool _editDialogOpen = false;
  DateTime? _ownerAccessValidUntil;
  final _searchCtrl = TextEditingController();
  Timer? _searchDebounce;

  @override
  void initState() {
    super.initState();
    _future = _repo.getAll();
    _loadUnreadCounts();
    unawaited(BiometricAuthService.warmUp());
  }

  @override
  void dispose() {
    _searchDebounce?.cancel();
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
      _future = _repo.getAll();
    });
    await _loadUnreadCounts();
  }

  void _toggleUnreadOnly() {
    setState(() => _unreadOnly = !_unreadOnly);
  }

  Future<void> _importAndSyncFromDevice() async {
    if (_importingDeviceContacts) return;
    setState(() => _importingDeviceContacts = true);
    try {
      final granted = await _deviceContacts.requestPermissionIfNeeded();
      if (!granted) {
        if (!mounted) return;
        ScaffoldMessenger.of(context).showSnackBar(
          const SnackBar(content: Text('Contacts permission denied.')),
        );
        return;
      }

      final device = await _deviceContacts.fetchContacts();
      if (!mounted) return;
      if (device.isEmpty) {
        ScaffoldMessenger.of(context).showSnackBar(
          const SnackBar(content: Text('No device contacts found.')),
        );
        return;
      }

      final appContacts = await _repo.getAll();
      final byPhone = <String, Contact>{};
      final byName = <String, Contact>{};
      for (final c in appContacts) {
        final p = DeviceContactsService.normalizePhone(c.phone ?? '');
        if (p.isNotEmpty) byPhone[p] = c;
        final n = c.coverName.trim().toLowerCase();
        if (n.isNotEmpty) byName[n] = c;
      }

      var created = 0;
      var updated = 0;
      var skipped = 0;

      for (final d in device) {
        final name = d.displayName.trim();
        final phone = d.phone.trim();
        final normalizedPhone = DeviceContactsService.normalizePhone(phone);
        if (name.isEmpty && normalizedPhone.isEmpty) {
          skipped += 1;
          continue;
        }

        Contact? existing;
        if (normalizedPhone.isNotEmpty) {
          existing = byPhone[normalizedPhone];
        }
        if (existing == null && name.isNotEmpty) {
          existing = byName[name.toLowerCase()];
        }

        if (existing == null) {
          final parts = name
              .split(RegExp(r'\s+'))
              .where((e) => e.isNotEmpty)
              .toList(growable: false);
          final first = parts.isNotEmpty ? parts.first : null;
          final last = parts.length > 1 ? parts.skip(1).join(' ') : null;
          final createdContact = Contact(
            id: _repo.newId(),
            coverName:
                name.isNotEmpty ? name : (phone.isNotEmpty ? phone : 'Contact'),
            coverEmoji: null,
            mode: ContactMode.plain,
            category: ContactCategory.private,
            coverStyleOverride: CoverStyleOverride.auto,
            favorite: false,
            firstName: first,
            lastName: last,
            phone: phone.isNotEmpty ? phone : null,
          );
          await _repo.upsert(createdContact);
          created += 1;
          if (normalizedPhone.isNotEmpty) {
            byPhone[normalizedPhone] = createdContact;
          }
          final createdName = createdContact.coverName.trim().toLowerCase();
          if (createdName.isNotEmpty) {
            byName[createdName] = createdContact;
          }
          continue;
        }

        var next = existing;
        var changed = false;

        if (next.coverName.trim().isEmpty && name.isNotEmpty) {
          next = next.copyWith(coverName: name);
          changed = true;
        }
        if ((next.phone ?? '').trim().isEmpty && phone.isNotEmpty) {
          next = next.copyWith(phone: phone);
          changed = true;
        }
        if ((next.firstName ?? '').trim().isEmpty && name.isNotEmpty) {
          final parts = name
              .split(RegExp(r'\s+'))
              .where((e) => e.isNotEmpty)
              .toList(growable: false);
          if (parts.isNotEmpty) {
            next = next.copyWith(
              firstName: parts.first,
              lastName:
                  parts.length > 1 ? parts.skip(1).join(' ') : next.lastName,
            );
            changed = true;
          }
        }

        if (changed) {
          await _repo.upsert(next);
          updated += 1;
          final p = DeviceContactsService.normalizePhone(next.phone ?? '');
          if (p.isNotEmpty) byPhone[p] = next;
          final n = next.coverName.trim().toLowerCase();
          if (n.isNotEmpty) byName[n] = next;
        } else {
          skipped += 1;
        }
      }

      await _reload();
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          content: Text(
              'Device contacts synced. New: $created · Updated: $updated · Skipped: $skipped'),
        ),
      );
    } finally {
      if (mounted) setState(() => _importingDeviceContacts = false);
    }
  }

  Future<void> _loadUnreadCounts() async {
    try {
      final convsList = await _convs.getAllSorted();
      if (!mounted) return;
      final map = <String, int>{};
      for (final c in convsList) {
        final cid = c.contactId;
        if (cid == null || cid.trim().isEmpty) continue;
        if (c.unreadCount <= 0) continue;
        map[cid] = c.unreadCount;
      }
      setState(() => _unreadByContact = map);
    } catch (_) {
      if (!mounted) return;
      setState(() => _unreadByContact = const {});
    }
  }

  Future<bool> _requireOwnerAccess() async {
    if (SecureGate.isPanicActive) {
      if (!mounted) return false;
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(content: Text('Unlock blocked (panic active).')),
      );
      return false;
    }

    if (_ownerAccessValidUntil != null &&
        DateTime.now().isBefore(_ownerAccessValidUntil!)) {
      return true;
    }

    final hasBio = await BiometricAuthService.canPromptDeviceAuth();
    if (!mounted) return false;
    if (hasBio) {
      final okBio = await OwnerAuthFlow.ensureOwnerSessionUnlocked(context);
      if (!mounted) return false;
      if (okBio) {
        _ownerAccessValidUntil =
            DateTime.now().add(const Duration(minutes: 2));
        return true;
      }
      // Fallback to PIN when biometrics are available but fail/cancel.
      return _unlockWithPinFallback();
    }

    return _unlockWithPinFallback();
  }

  Future<bool> _unlockWithPinFallback() async {
    final unlock = UnlockService();
    final ownerAuth = OwnerAuthService();
    final hasAppPin = await unlock.hasPassphrase();
    final hasOwnerPin =
        await ownerAuth.hasPin() || await ownerAuth.hasAlternativePin();
    if (!mounted) return false;
    if (!hasAppPin && !hasOwnerPin) {
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(
          content: Text('Biometric unlock failed and no PIN is configured.'),
        ),
      );
      return false;
    }

    final pin = await _askPin(context);
    if (!mounted) return false;
    if (pin == null || pin.trim().isEmpty) return false;

    final raw = pin.trim();
    final okPin =
        await unlock.verifyPassphrase(raw) || await ownerAuth.verifyAnyPin(raw);
    if (!mounted) return false;
    if (!okPin) {
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(content: Text('Wrong PIN (try app PIN or owner PIN).')),
      );
      return false;
    }

    SecureGate.unlockSession();
    _ownerAccessValidUntil = DateTime.now().add(const Duration(minutes: 2));
    return true;
  }

  Future<String?> _askPin(BuildContext context) async {
    var pinText = '';
    final res = await showDialog<String>(
      context: context,
      barrierDismissible: true,
      builder: (dctx) {
        return MediaQuery.removeViewInsets(
          context: dctx,
          removeBottom: true,
          child: AlertDialog(
            title: const Text(''),
            content: TextField(
              obscureText: true,
              keyboardType: TextInputType.number,
              decoration: const InputDecoration(hintText: 'PIN'),
              onChanged: (v) => pinText = v,
              onSubmitted: (_) => Navigator.pop(dctx, pinText),
            ),
            actions: [
              TextButton(
                onPressed: () => Navigator.pop(dctx, null),
                child: const Text('Cancel'),
              ),
              TextButton(
                onPressed: () => Navigator.pop(dctx, pinText),
                child: const Text('Unlock'),
              ),
            ],
          ),
        );
      },
    );
    return res;
  }

  Future<void> _openEditDialog(Contact c) async {
    if (_ownerAccessInProgress || _editDialogOpen) return;
    _ownerAccessInProgress = true;
    final okAuth = await _requireOwnerAccess();
    _ownerAccessInProgress = false;
    if (!mounted) return;
    if (!okAuth) {
      return;
    }
    _editDialogOpen = true;
    final changed = await showDialog<bool>(
      context: context,
      barrierDismissible: true,
      builder: (dctx) => _EditContactDialog(
        contact: c,
        onSave: (updated) async {
          await _repo.upsert(updated);
        },
        onDelete: () async {
          await _repo.delete(c.id);
        },
        onOpenChat: () async {
          final conv = await _convs.getOrCreateForContact(
            contactId: c.id,
            fallbackTitle: c.coverName,
          );
          if (!mounted) return;
          await Navigator.of(context).pushNamed(
            AppRoutes.thread,
            arguments: conv,
          );
        },
      ),
    );
    _editDialogOpen = false;

    if (changed == true) {
      await _reload();
    }
  }

  Future<void> _createNewContact() async {
    final okAuth = await _requireOwnerAccess();
    if (!mounted) return;
    if (!okAuth) {
      return;
    }
    final fresh = Contact(
      id: _repo.newId(),
      coverName: '',
      coverEmoji: null,
      mode: ContactMode.plain,
      category: ContactCategory.private,
      coverStyleOverride: CoverStyleOverride.auto,
      favorite: false,
      firstName: null,
      lastName: null,
      email: null,
      address: null,
      photoB64: null,
      realName: null,
      realEmoji: null,
      phone: null,
    );

    final changed = await showDialog<bool>(
      context: context,
      barrierDismissible: true,
      builder: (dctx) => _EditContactDialog(
        contact: fresh,
        isNew: true,
        onSave: (updated) async {
          await _repo.upsert(updated);
        },
        onDelete: () async {},
        onOpenChat: () async {},
      ),
    );

    if (changed == true) {
      await _reload();
    }
  }

  Future<void> _toggleFavorite(Contact c) async {
    final okAuth = await _requireOwnerAccess();
    if (!mounted || !okAuth) {
      return;
    }
    final next = c.copyWith(favorite: !c.favorite);
    await _repo.upsert(next);
    await _reload();
    if (!mounted) {
      return;
    }
    ScaffoldMessenger.of(context).showSnackBar(
      SnackBar(
        content: Text(
          next.favorite
              ? '"${next.coverName}" pinned to top of inbox.'
              : '"${next.coverName}" unpinned from top of inbox.',
        ),
      ),
    );
  }

  List<Contact> _filter(List<Contact> all) {
    final scoped = _unreadOnly
        ? all
            .where((c) => (_unreadByContact[c.id] ?? 0) > 0)
            .toList(growable: false)
        : all;
    final q = _searchCtrl.text.trim().toLowerCase();
    if (q.isEmpty) return scoped;

    return scoped.where((c) {
      final cover = c.coverName.toLowerCase();
      final phone = (c.phone ?? '').toLowerCase();
      final real = (c.realName ?? '').toLowerCase();
      final email = (c.email ?? '').toLowerCase();
      final first = (c.firstName ?? '').toLowerCase();
      final last = (c.lastName ?? '').toLowerCase();
      return cover.contains(q) ||
          phone.contains(q) ||
          real.contains(q) ||
          email.contains(q) ||
          first.contains(q) ||
          last.contains(q);
    }).toList(growable: false);
  }

  ImageProvider? _contactAvatar(Contact c) {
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

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    final fg = scheme.onSurface;
    final muted = scheme.onSurfaceVariant;
    final cardBg = scheme.surface;
    final border = scheme.outlineVariant.withAlpha((0.45 * 255).round());

    return BackgroundScaffold(
      style: VeilBackgroundStyle.inbox,
      bottomNavigationBar: const BottomNavStrip(current: BottomNavTab.contacts),
      appBar: AppBar(
        foregroundColor: fg,
        title: Text('Contacts', style: TextStyle(color: fg)),
        actions: [
          IconButton(
            tooltip: 'New',
            onPressed: _createNewContact,
            icon: Icon(Icons.person_add_alt_1, color: fg),
          ),
          IconButton(
            tooltip: 'Refresh',
            onPressed: _reload,
            icon: Icon(Icons.refresh, color: fg),
          ),
          IconButton(
            tooltip: 'Import & sync device contacts',
            onPressed:
                _importingDeviceContacts ? null : _importAndSyncFromDevice,
            icon: Icon(Icons.download_for_offline_outlined, color: fg),
          ),
          IconButton(
            tooltip: _unreadOnly
                ? 'Show all contacts'
                : 'Show contacts with active notifications',
            onPressed: _toggleUnreadOnly,
            icon: Icon(
              _unreadOnly
                  ? Icons.notifications_active
                  : Icons.notifications_none,
              color: fg,
            ),
          ),
        ],
      ),
      child: FutureBuilder<List<Contact>>(
        future: _future,
        builder: (context, snap) {
          final items = _filter(snap.data ?? const <Contact>[]);

          if (snap.connectionState == ConnectionState.waiting &&
              items.isEmpty) {
            return const Center(child: CircularProgressIndicator());
          }

          if (items.isEmpty) {
            return Center(
              child: Text(
                _unreadOnly
                    ? 'No contacts with active notifications.'
                    : 'No contacts yet.',
                style: TextStyle(color: muted),
              ),
            );
          }

          return RefreshIndicator(
            onRefresh: _reload,
            child: Column(
              children: [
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
                            hintText: 'Search contacts…',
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
                            label: const Text('Active notifications'),
                            selected: _unreadOnly,
                            onSelected: (_) => _toggleUnreadOnly(),
                          ),
                        ],
                      ),
                    ],
                  ),
                ),
                Expanded(
                  child: ListView.separated(
                    padding: const EdgeInsets.all(16),
                    itemCount: items.length,
                    separatorBuilder: (context, index) => Divider(
                      height: 18,
                      color: border,
                    ),
                    itemBuilder: (context, index) {
                      final c = items[index];
                      final unread = _unreadByContact[c.id] ?? 0;

                      final title = c.coverName.trim().isEmpty
                          ? '(no name)'
                          : c.coverName.trim();
                      final avatar = _contactAvatar(c);
                      final leadingText = (c.coverEmoji != null &&
                              c.coverEmoji!.trim().isNotEmpty)
                          ? c.coverEmoji!.trim()
                          : (title.isEmpty ? '?' : title[0].toUpperCase());

                      return InkWell(
                        onTap: () => _openEditDialog(c),
                        borderRadius: BorderRadius.circular(14),
                        child: Container(
                          padding: const EdgeInsets.all(14),
                          decoration: BoxDecoration(
                            color: cardBg,
                            borderRadius: BorderRadius.circular(14),
                            border: Border.all(
                              color: border,
                            ),
                          ),
                          child: Row(
                            children: [
                              CircleAvatar(
                                radius: 18,
                                backgroundColor: scheme.primary
                                    .withAlpha((0.12 * 255).round()),
                                backgroundImage: avatar,
                                child: avatar == null
                                    ? Text(
                                        leadingText,
                                        style: TextStyle(color: fg),
                                      )
                                    : null,
                              ),
                              const SizedBox(width: 12),
                              Expanded(
                                child: Column(
                                  crossAxisAlignment: CrossAxisAlignment.start,
                                  children: [
                                    Text(
                                      title,
                                      style: TextStyle(
                                        color: fg,
                                        fontSize: 15,
                                        fontWeight: FontWeight.w600,
                                      ),
                                    ),
                                    const SizedBox(height: 3),
                                    Text(
                                      c.phone ?? '',
                                      style:
                                          TextStyle(color: muted, fontSize: 13),
                                    ),
                                  ],
                                ),
                              ),
                              const SizedBox(width: 10),
                              Row(
                                mainAxisSize: MainAxisSize.min,
                                children: [
                                  if (unread > 0)
                                    Container(
                                      padding: const EdgeInsets.symmetric(
                                          horizontal: 8, vertical: 4),
                                      decoration: BoxDecoration(
                                        color: scheme.primary
                                            .withAlpha((0.12 * 255).round()),
                                        borderRadius:
                                            BorderRadius.circular(999),
                                      ),
                                      child: Text(
                                        '$unread',
                                        style:
                                            TextStyle(color: fg, fontSize: 12),
                                      ),
                                    ),
                                  IconButton(
                                    tooltip: c.favorite
                                        ? 'Remove from top of inbox'
                                        : 'Pin to top of inbox',
                                    onPressed: () => _toggleFavorite(c),
                                    icon: Icon(
                                      c.favorite
                                          ? Icons.star_rounded
                                          : Icons.star_border_rounded,
                                      color:
                                          c.favorite ? scheme.primary : muted,
                                      size: 20,
                                    ),
                                  ),
                                ],
                              ),
                            ],
                          ),
                        ),
                      );
                    },
                  ),
                ),
              ],
            ),
          );
        },
      ),
    );
  }
}

class _EditContactDialog extends StatefulWidget {
  final Contact contact;
  final bool isNew;

  final Future<void> Function(Contact updated) onSave;
  final Future<void> Function() onDelete;
  final Future<void> Function() onOpenChat;

  const _EditContactDialog({
    required this.contact,
    required this.onSave,
    required this.onDelete,
    required this.onOpenChat,
    this.isNew = false,
  });

  @override
  State<_EditContactDialog> createState() => _EditContactDialogState();
}

class _EditContactDialogState extends State<_EditContactDialog> {
  late final TextEditingController _coverNameCtrl;
  late final TextEditingController _coverEmojiCtrl;
  late final TextEditingController _firstNameCtrl;
  late final TextEditingController _lastNameCtrl;
  late final TextEditingController _realNameCtrl;
  late final TextEditingController _realEmojiCtrl;
  late final TextEditingController _phoneCtrl;
  late final TextEditingController _emailCtrl;
  late final TextEditingController _addressCtrl;

  late ContactMode _mode;
  late ContactCategory _category;
  late CoverStyleOverride _coverStyleOverride;
  late bool _favorite;
  String? _photoB64;

  bool _saving = false;

  @override
  void initState() {
    super.initState();
    final c = widget.contact;

    _coverNameCtrl = TextEditingController(text: c.coverName);
    _coverEmojiCtrl = TextEditingController(text: c.coverEmoji ?? '');
    _firstNameCtrl = TextEditingController(text: c.firstName ?? '');
    _lastNameCtrl = TextEditingController(text: c.lastName ?? '');
    _realNameCtrl = TextEditingController(text: c.realName ?? '');
    _realEmojiCtrl = TextEditingController(text: c.realEmoji ?? '');
    _phoneCtrl = TextEditingController(text: c.phone ?? '');
    _emailCtrl = TextEditingController(text: c.email ?? '');
    _addressCtrl = TextEditingController(text: c.address ?? '');

    _mode = c.mode;
    _category = c.category;
    _coverStyleOverride = c.coverStyleOverride;
    _favorite = c.favorite;
    _photoB64 = c.photoB64;
  }

  @override
  void dispose() {
    _coverNameCtrl.dispose();
    _coverEmojiCtrl.dispose();
    _firstNameCtrl.dispose();
    _lastNameCtrl.dispose();
    _realNameCtrl.dispose();
    _realEmojiCtrl.dispose();
    _phoneCtrl.dispose();
    _emailCtrl.dispose();
    _addressCtrl.dispose();
    super.dispose();
  }

  Contact _buildUpdated() {
    final first = _toNameCase(_firstNameCtrl.text);
    final last = _toNameCase(_lastNameCtrl.text);
    var cover = _coverNameCtrl.text.trim();
    if (cover.isEmpty && (first.isNotEmpty || last.isNotEmpty)) {
      cover = [first, last].where((s) => s.isNotEmpty).join(' ');
    }
    cover = _toNameCase(cover);

    return widget.contact.copyWith(
      coverName: cover,
      coverEmoji: _coverEmojiCtrl.text.trim().isEmpty
          ? null
          : _coverEmojiCtrl.text.trim(),
      firstName: first.isEmpty ? null : first,
      lastName: last.isEmpty ? null : last,
      mode: _mode,
      category: _category,
      coverStyleOverride: _coverStyleOverride,
      favorite: _favorite,
      realName: _realNameCtrl.text.trim().isEmpty
          ? null
          : _toNameCase(_realNameCtrl.text),
      realEmoji: _realEmojiCtrl.text.trim().isEmpty
          ? null
          : _realEmojiCtrl.text.trim(),
      phone: _phoneCtrl.text.trim().isEmpty ? null : _phoneCtrl.text.trim(),
      email: _emailCtrl.text.trim().isEmpty ? null : _emailCtrl.text.trim(),
      address:
          _addressCtrl.text.trim().isEmpty ? null : _addressCtrl.text.trim(),
      photoB64: _photoB64,
    );
  }

  String _toNameCase(String raw) {
    final clean = raw.trim();
    if (clean.isEmpty) return '';
    return clean
        .split(RegExp(r'\s+'))
        .where((part) => part.isNotEmpty)
        .map((part) {
      final lower = part.toLowerCase();
      if (lower.length == 1) return lower.toUpperCase();
      return '${lower[0].toUpperCase()}${lower.substring(1)}';
    }).join(' ');
  }

  Future<void> _save() async {
    if (_saving) return;
    setState(() => _saving = true);

    try {
      final updated = _buildUpdated();

      if (updated.coverName.trim().isEmpty) {
        if (mounted) {
          ScaffoldMessenger.of(context).showSnackBar(
            const SnackBar(content: Text('Cover name is required.')),
          );
        }
        return;
      }

      await widget.onSave(updated);

      if (!mounted) return;
      Navigator.pop(context, true);
    } finally {
      if (mounted) setState(() => _saving = false);
    }
  }

  Future<void> _pickPhoto() async {
    final xf = await openFile(
      acceptedTypeGroups: const [
        XTypeGroup(
          label: 'Images',
          extensions: ['jpg', 'jpeg', 'png', 'webp', 'heic'],
        ),
      ],
    );
    if (xf == null) return;
    final bytes = await xf.readAsBytes();
    if (bytes.isEmpty) return;
    setState(() => _photoB64 = base64Encode(bytes));
  }

  void _clearPhoto() {
    setState(() => _photoB64 = null);
  }

  ImageProvider? _photoProvider() {
    final raw = _photoB64;
    if (raw == null || raw.trim().isEmpty) return null;
    try {
      final bytes = base64Decode(raw);
      if (bytes.isEmpty) return null;
      return MemoryImage(bytes);
    } catch (_) {
      return null;
    }
  }

  Future<void> _delete() async {
    final ok = await showDialog<bool>(
      context: context,
      builder: (dctx) => AlertDialog(
        title: const Text('Delete contact?'),
        content: const Text(
            'This will remove the contact. Conversations are not deleted automatically.'),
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

    await widget.onDelete();
    if (!mounted) return;
    Navigator.pop(context, true);
  }

  String _modeLabelForForm(ContactMode m) =>
      (m == ContactMode.dualHidden) ? 'Active' : 'Not active';
  String _catLabel(ContactCategory c) =>
      (c == ContactCategory.business) ? 'Business' : 'Private';
  String _coverStyleLabel(CoverStyleOverride c) {
    switch (c) {
      case CoverStyleOverride.business:
        return 'Business';
      case CoverStyleOverride.private:
        return 'Private';
      case CoverStyleOverride.auto:
        return 'Automatic';
    }
  }

  @override
  Widget build(BuildContext context) {
    final isHidden = _mode == ContactMode.dualHidden;

    return AlertDialog(
      title: Text(widget.isNew ? 'New contact' : 'Edit contact'),
      content: ConstrainedBox(
        constraints: const BoxConstraints(maxWidth: 520),
        child: SingleChildScrollView(
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              TextField(
                controller: _firstNameCtrl,
                enabled: !_saving,
                decoration: const InputDecoration(
                  labelText: 'First name',
                ),
              ),
              const SizedBox(height: 10),
              TextField(
                controller: _lastNameCtrl,
                enabled: !_saving,
                decoration: const InputDecoration(
                  labelText: 'Last name',
                ),
              ),
              TextField(
                controller: _coverNameCtrl,
                enabled: !_saving,
                decoration: const InputDecoration(
                  labelText: 'Cover name',
                ),
              ),
              const SizedBox(height: 10),
              TextField(
                controller: _coverEmojiCtrl,
                enabled: !_saving,
                decoration: const InputDecoration(
                  labelText: 'Avatar emoji (optional)',
                ),
              ),
              const SizedBox(height: 12),
              DropdownButtonFormField<ContactMode>(
                key: ValueKey('mode_${_mode.name}'),
                initialValue: _mode,
                items: ContactMode.values
                    .map(
                      (m) => DropdownMenuItem(
                        value: m,
                        child: Text(_modeLabelForForm(m)),
                      ),
                    )
                    .toList(growable: false),
                onChanged: _saving
                    ? null
                    : (v) => setState(() {
                          _mode = v ?? ContactMode.plain;
                        }),
                decoration:
                    const InputDecoration(labelText: 'AI generated text'),
              ),
              const SizedBox(height: 10),
              DropdownButtonFormField<ContactCategory>(
                key: ValueKey('cat_${_category.name}'),
                initialValue: _category,
                items: ContactCategory.values
                    .map(
                      (c) => DropdownMenuItem(
                        value: c,
                        child: Text(_catLabel(c)),
                      ),
                    )
                    .toList(growable: false),
                onChanged: _saving
                    ? null
                    : (v) => setState(() {
                          _category = v ?? ContactCategory.private;
                        }),
                decoration: const InputDecoration(labelText: 'Category'),
              ),
              const SizedBox(height: 10),
              DropdownButtonFormField<CoverStyleOverride>(
                key: ValueKey('cover_${_coverStyleOverride.name}'),
                initialValue: _coverStyleOverride,
                items: CoverStyleOverride.values
                    .map(
                      (c) => DropdownMenuItem(
                        value: c,
                        child: Text(_coverStyleLabel(c)),
                      ),
                    )
                    .toList(growable: false),
                onChanged: _saving
                    ? null
                    : (v) => setState(() {
                          _coverStyleOverride = v ?? CoverStyleOverride.auto;
                        }),
                decoration: const InputDecoration(
                    labelText: 'Cover style (decoy tone)'),
              ),
              const SizedBox(height: 10),
              SwitchListTile(
                value: _favorite,
                onChanged:
                    _saving ? null : (v) => setState(() => _favorite = v),
                title: const Text('Favorite contact'),
                subtitle: const Text('Show at top of inbox.'),
                contentPadding: EdgeInsets.zero,
              ),
              const SizedBox(height: 12),
              Row(
                children: [
                  CircleAvatar(
                    radius: 22,
                    backgroundColor: Theme.of(context)
                        .colorScheme
                        .primary
                        .withAlpha((0.12 * 255).round()),
                    backgroundImage: _photoProvider(),
                    child: _photoProvider() == null
                        ? const Icon(Icons.person_outline)
                        : null,
                  ),
                  const SizedBox(width: 12),
                  Expanded(
                    child: Text(
                      _photoB64 == null
                          ? 'No profile photo'
                          : 'Profile photo set',
                    ),
                  ),
                  TextButton(
                    onPressed: _saving ? null : _pickPhoto,
                    child: const Text('Choose'),
                  ),
                  if (_photoB64 != null)
                    TextButton(
                      onPressed: _saving ? null : _clearPhoto,
                      child: const Text('Remove'),
                    ),
                ],
              ),
              const SizedBox(height: 12),
              TextField(
                controller: _phoneCtrl,
                enabled: !_saving,
                decoration: const InputDecoration(
                  labelText: 'Phone',
                ),
              ),
              const SizedBox(height: 10),
              TextField(
                controller: _emailCtrl,
                enabled: !_saving,
                decoration: const InputDecoration(
                  labelText: 'Email',
                ),
              ),
              const SizedBox(height: 10),
              TextField(
                controller: _addressCtrl,
                enabled: !_saving,
                decoration: const InputDecoration(
                  labelText: 'Address',
                ),
              ),
              const SizedBox(height: 14),
              if (isHidden) ...[
                const Divider(),
                const SizedBox(height: 6),
                const Align(
                  alignment: Alignment.centerLeft,
                  child: Text(
                    'Hidden identity (optional)',
                    style: TextStyle(fontWeight: FontWeight.w600),
                  ),
                ),
                const SizedBox(height: 10),
                TextField(
                  controller: _realNameCtrl,
                  enabled: !_saving,
                  decoration: const InputDecoration(
                    labelText: 'Real name',
                  ),
                ),
                const SizedBox(height: 10),
                TextField(
                  controller: _realEmojiCtrl,
                  enabled: !_saving,
                  decoration: const InputDecoration(
                    labelText: 'Real emoji',
                  ),
                ),
              ],
            ],
          ),
        ),
      ),
      actions: [
        TextButton(
          onPressed: _saving ? null : () => Navigator.pop(context, false),
          child: const Text('Close'),
        ),
        if (!widget.isNew)
          TextButton(
            onPressed: _saving ? null : _delete,
            child: const Text('Delete'),
          ),
        TextButton(
          onPressed: _saving
              ? null
              : () async {
                  if (widget.isNew) {
                    await _save();
                    return;
                  }
                  await widget.onOpenChat();
                },
          child: const Text('Open chat'),
        ),
        ElevatedButton(
          onPressed: _saving ? null : _save,
          child: Text(_saving ? 'Saving…' : 'Save'),
        ),
      ],
    );
  }
}
