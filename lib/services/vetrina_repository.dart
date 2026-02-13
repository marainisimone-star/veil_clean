import 'dart:io';
import 'dart:convert';

import 'package:cloud_firestore/cloud_firestore.dart';
import 'package:firebase_auth/firebase_auth.dart';
import 'package:firebase_storage/firebase_storage.dart';
import 'package:flutter/foundation.dart';

import '../models/vetrina.dart';
import '../models/vetrina_message.dart';
import '../models/vetrina_post.dart';
import '../services/firebase_backend.dart';
import 'vetrina_ranker.dart';
import 'app_logger.dart';
import '../data/local_storage.dart';
import 'vetrina_repository_base.dart';

class VetrinaRepository implements VetrinaRepositoryBase {
  VetrinaRepository._();
  static final VetrinaRepository I = VetrinaRepository._();

  FirebaseFirestore get _db => FirebaseFirestore.instance;
  static const String _kLocalVetrine = 'veil_local_vetrine_v1';
  static const String _kLocalPostsPrefix = 'veil_local_posts_';
  static const String _kLocalMessagesPrefix = 'veil_local_messages_';

  @override
  Future<List<Vetrina>> fetchVetrine() async {
    final local = _readLocalVetrine();
    try {
      if (!_canUseFirebase()) {
        return local.isNotEmpty ? local : _mockVetrine();
      }
      await FirebaseBackend.I.init();
      final snap = await _db.collection('vetrine').limit(50).get();
      final cloud = snap.docs.map((d) => Vetrina.fromMap(d.id, d.data())).toList();
      final combined = [...local, ...cloud];
      if (combined.isNotEmpty) return combined;
    } catch (e, st) {
      AppLogger.w('Vetrina fetch failed, using mock', error: e, stackTrace: st);
    }
    if (local.isNotEmpty) return local;
    return _mockVetrine();
  }

  @override
  Future<Vetrina?> getById(String id) async {
    if (_isLocalId(id)) {
      final local = _readLocalVetrine().where((v) => v.id == id).toList(growable: false);
      return local.isEmpty ? null : local.first;
    }
    try {
      if (!_canUseFirebase()) {
        return null;
      }
      await FirebaseBackend.I.init();
      final doc = await _db.collection('vetrine').doc(id).get();
      if (!doc.exists) return null;
      return Vetrina.fromMap(doc.id, doc.data() ?? const {});
    } catch (e, st) {
      AppLogger.w('Vetrina get failed', error: e, stackTrace: st);
      return null;
    }
  }

  @override
  Stream<List<VetrinaMessage>> watchMessages(String vetrinaId) {
    if (!_canUseFirebase()) {
      return Stream.value(_readLocalMessages(vetrinaId));
    }
    try {
      return _db
          .collection('vetrine')
          .doc(vetrinaId)
          .collection('messages')
          .orderBy('createdAt', descending: true)
          .limit(30)
          .snapshots()
          .map((snap) => snap.docs.map((d) => VetrinaMessage.fromMap(d.id, d.data())).toList());
    } catch (_) {
      return Stream.value(const <VetrinaMessage>[]);
    }
  }

  Future<VetrinaMessage?> fetchLatestMessage(String vetrinaId) async {
    try {
      if (!_canUseFirebase()) {
        final local = _readLocalMessages(vetrinaId);
        return local.isEmpty ? null : local.first;
      }
      await FirebaseBackend.I.init();
      final snap = await _db
          .collection('vetrine')
          .doc(vetrinaId)
          .collection('messages')
          .orderBy('createdAt', descending: true)
          .limit(1)
          .get();
      if (snap.docs.isEmpty) return null;
      final doc = snap.docs.first;
      return VetrinaMessage.fromMap(doc.id, doc.data());
    } catch (_) {
      return null;
    }
  }

  @override
  Stream<List<VetrinaPost>> watchPosts(String vetrinaId) {
    if (_isLocalId(vetrinaId)) {
      return Stream.value(_sortPosts(_readLocalPosts(vetrinaId)));
    }
    try {
      if (!_canUseFirebase()) {
        return Stream.value(const <VetrinaPost>[]);
      }
      return _db
          .collection('vetrine')
          .doc(vetrinaId)
          .collection('posts')
          .orderBy('createdAt', descending: true)
          .limit(10)
          .snapshots()
          .map((snap) => _sortPosts(snap.docs.map((d) => VetrinaPost.fromMap(d.id, d.data())).toList()));
    } catch (_) {
      return Stream.value(const <VetrinaPost>[]);
    }
  }

  Future<VetrinaPost?> fetchLatestPost(String vetrinaId) async {
    try {
      if (_isLocalId(vetrinaId) || !_canUseFirebase()) {
        final posts = _sortPosts(_readLocalPosts(vetrinaId));
        return posts.isEmpty ? null : posts.first;
      }
      await FirebaseBackend.I.init();
      final snap = await _db
          .collection('vetrine')
          .doc(vetrinaId)
          .collection('posts')
          .orderBy('createdAt', descending: true)
          .limit(1)
          .get();
      if (snap.docs.isEmpty) return null;
      final sorted = _sortPosts(
        snap.docs.map((d) => VetrinaPost.fromMap(d.id, d.data())).toList(growable: false),
      );
      return sorted.isEmpty ? null : sorted.first;
    } catch (_) {
      return null;
    }
  }

  Future<List<VetrinaPost>> fetchPosts({
    required String vetrinaId,
    int limit = 30,
  }) async {
    if (_isLocalId(vetrinaId) || !_canUseFirebase()) {
      return _sortPosts(_readLocalPosts(vetrinaId)).take(limit).toList(growable: false);
    }
    try {
      await FirebaseBackend.I.init();
      final snap = await _db
          .collection('vetrine')
          .doc(vetrinaId)
          .collection('posts')
          .orderBy('createdAt', descending: true)
          .limit(limit)
          .get();
      return _sortPosts(
        snap.docs.map((d) => VetrinaPost.fromMap(d.id, d.data())).toList(growable: false),
      );
    } catch (_) {
      return const <VetrinaPost>[];
    }
  }

  @override
  Future<String> addMessage({
    required String vetrinaId,
    required String text,
  }) async {
    if (!_canUseFirebase()) {
      final clean = text.trim();
      if (clean.isEmpty) return 'empty';

      final eval = _evaluateMessage(
        clean,
        const {
          'cite_sources_5w': true,
          'stay_on_topic': true,
          'respect_expertise': false,
          'no_spam': true,
        },
      );
      final flags = eval.flags;
      final hasViolation = flags.contains('insult') ||
          flags.contains('discrimination') ||
          flags.contains('spam') ||
          flags.contains('harassment') ||
          flags.contains('threat') ||
          flags.contains('toxic_language');
      if (hasViolation) return 'warned';

      final now = DateTime.now().millisecondsSinceEpoch;
      final list = _readLocalMessageMaps(vetrinaId);
      list.insert(0, {
        'id': 'lm_$now',
        'userId': 'system',
        'text': clean,
        'createdAt': now,
        'ai': {
          'score5w': eval.score5w,
          'flags': flags,
          'moderation': 'ok',
        },
        'meta': {
          'editedAt': null,
        },
      });
      await _writeLocalMessageMaps(vetrinaId, list);
      return 'ok';
    }
    try {
      await FirebaseBackend.I.init();
      final uid = FirebaseAuth.instance.currentUser?.uid;
      if (uid == null) return 'auth';
      final clean = text.trim();
      if (clean.isEmpty) return 'empty';

      final vRef = _db.collection('vetrine').doc(vetrinaId);
      final pRef = vRef.collection('participants').doc(uid);
      final vSnap = await vRef.get();
      if (!vSnap.exists) return 'missing';

      final vData = vSnap.data() ?? const <String, dynamic>{};
      final ruleOptions = (vData['ruleOptions'] is Map)
          ? Map<String, dynamic>.from(vData['ruleOptions'])
          : const <String, dynamic>{};

      final pSnap = await pRef.get();
      final pData = pSnap.data() ?? const <String, dynamic>{};
      var warningsCount = (pData['warningsCount'] is int)
          ? pData['warningsCount'] as int
          : int.tryParse(pData['warningsCount']?.toString() ?? '') ?? 0;

      final eval = _evaluateMessage(clean, ruleOptions);
      final flags = eval.flags;
      final score5w = eval.score5w;
      final hasViolation = flags.contains('insult') ||
          flags.contains('discrimination') ||
          flags.contains('spam') ||
          flags.contains('harassment') ||
          flags.contains('threat') ||
          flags.contains('toxic_language');

      if (hasViolation) {
        warningsCount += 1;
        await pRef.set(
          {
            'status': 'warned',
            'warningsCount': warningsCount,
            'lastWarningAt': DateTime.now().millisecondsSinceEpoch,
            'lastRejectedText': clean,
          },
          SetOptions(merge: true),
        );
        // Educational moderation: reject non-compliant text without publishing it.
        return 'warned';
      }

      if (!pSnap.exists || (pData['status'] ?? 'active').toString() != 'active') {
        await pRef.set(
          {
            'status': 'active',
            'warningsCount': warningsCount,
            'joinedAt': DateTime.now().millisecondsSinceEpoch,
          },
          SetOptions(merge: true),
        );
      }

      await vRef.collection('messages').add({
        'userId': uid,
        'text': clean,
        'createdAt': DateTime.now().millisecondsSinceEpoch,
        'ai': {
          'score5w': score5w,
          'flags': flags,
          'moderation': hasViolation ? 'warned' : 'ok',
        },
        'meta': {
          'editedAt': null,
        },
      });
      return 'ok';
    } catch (e, st) {
      AppLogger.w('Add vetrina message failed', error: e, stackTrace: st);
      return 'error';
    }
  }

  @override
  Future<String?> suggestCivilRewrite({required String text}) async {
    final clean = text.trim();
    if (clean.isEmpty) return null;
    final lang = _detectLangSimple(clean);
    final lower = _normalizeToxicText(clean);
    final targets = <String>[];
    final parts = clean.split(RegExp(r'[.!?]')).map((e) => e.trim()).where((e) => e.isNotEmpty);
    for (final p in parts) {
      if (p.toLowerCase().startsWith('you ') || p.toLowerCase().startsWith('tu ') || p.toLowerCase().startsWith('sei ')) {
        targets.add(p);
      }
    }
    final topic = _extractMainTopic(lower, lang: lang);
    if (lang == 'it') {
      if (targets.isNotEmpty) {
        return 'Non sono d’accordo su $topic. Possiamo concentrarci sui fatti e sulle fonti?';
      }
      return 'Capisco il tuo punto su $topic, ma la vedo diversamente. Possiamo discutere in modo civile?';
    }
    if (targets.isNotEmpty) {
      return 'I disagree about $topic. Can we focus on facts and sources instead of personal remarks?';
    }
    return 'I see your point about $topic, but I disagree. Can we keep the discussion civil and evidence-based?';
  }

  Future<void> addDraftPost({
    required String vetrinaId,
    required String type,
    required String label,
    String? text,
    String? url,
    String? localPath,
    String? mimeType,
  }) async {
    if (_isLocalId(vetrinaId) || !_canUseFirebase()) {
      final now = DateTime.now().millisecondsSinceEpoch;
      final posts = _readLocalPostMaps(vetrinaId);
      posts.insert(0, {
        'id': 'lp_$now',
        'type': type,
        'label': label,
        'status': 'published',
        'sortIndex': -now,
        'text': text,
        'url': url,
        'localPath': localPath,
        'mimeType': mimeType,
        'authorUserId': 'system',
        'createdAt': now,
      });
      await _writeLocalPostMaps(vetrinaId, posts);
      return;
    }
    try {
      await FirebaseBackend.I.init();
      final uid = FirebaseAuth.instance.currentUser?.uid ?? 'system';
      final now = DateTime.now().millisecondsSinceEpoch;
      var finalUrl = url;
      var status = 'pending_upload';
      String? persistedLocalPath = localPath;
      if (type == 'text' || type == 'link') {
        status = 'published';
      }
      if (localPath != null && localPath.isNotEmpty && _canUpload() && uid != 'system') {
        try {
          final file = File(localPath);
          if (await file.exists()) {
            final path = 'vetrine/$vetrinaId/$uid/${now}_${file.uri.pathSegments.last}';
            finalUrl = await _uploadFile(path, file);
            status = 'published';
            persistedLocalPath = null;
          }
        } catch (_) {}
      }
      await _db.collection('vetrine').doc(vetrinaId).collection('posts').add({
        'type': type,
        'label': label,
        'status': status,
        'sortIndex': -now,
        'text': text,
        'url': finalUrl,
        // Keep local path when upload fails so media is still previewable on-device.
        'localPath': persistedLocalPath,
        'mimeType': mimeType,
        'authorUserId': uid,
        'createdAt': now,
      });
    } catch (e, st) {
      AppLogger.w('Add draft post failed', error: e, stackTrace: st);
    }
  }

  Future<bool> reorderPosts({
    required String vetrinaId,
    required List<String> orderedPostIds,
  }) async {
    if (orderedPostIds.isEmpty) return true;
    if (_isLocalId(vetrinaId) || !_canUseFirebase()) {
      final maps = _readLocalPostMaps(vetrinaId);
      final byId = <String, Map<String, dynamic>>{
        for (final m in maps) (m['id'] ?? '').toString(): m,
      };
      for (var i = 0; i < orderedPostIds.length; i++) {
        final id = orderedPostIds[i];
        final m = byId[id];
        if (m == null) continue;
        m['sortIndex'] = i;
      }
      await _writeLocalPostMaps(vetrinaId, maps);
      return true;
    }
    try {
      await FirebaseBackend.I.init();
      final batch = _db.batch();
      final col = _db.collection('vetrine').doc(vetrinaId).collection('posts');
      for (var i = 0; i < orderedPostIds.length; i++) {
        batch.set(col.doc(orderedPostIds[i]), {'sortIndex': i}, SetOptions(merge: true));
      }
      await batch.commit();
      return true;
    } catch (e, st) {
      AppLogger.w('Reorder posts failed', error: e, stackTrace: st);
      return false;
    }
  }

  Future<bool> updatePost({
    required String vetrinaId,
    required String postId,
    String? label,
    String? text,
    String? url,
    String? localPath,
    String? mimeType,
    int? sortIndex,
  }) async {
    final payload = <String, dynamic>{
      if (label != null) 'label': label,
      if (text != null) 'text': text,
      if (url != null) 'url': url,
      if (localPath != null) 'localPath': localPath,
      if (mimeType != null) 'mimeType': mimeType,
      if (sortIndex != null) 'sortIndex': sortIndex,
      'updatedAt': DateTime.now().millisecondsSinceEpoch,
    };
    if (_isLocalId(vetrinaId) || !_canUseFirebase()) {
      final maps = _readLocalPostMaps(vetrinaId);
      final idx = maps.indexWhere((m) => (m['id'] ?? '').toString() == postId);
      if (idx < 0) return false;
      maps[idx] = {...maps[idx], ...payload};
      await _writeLocalPostMaps(vetrinaId, maps);
      return true;
    }
    try {
      await FirebaseBackend.I.init();
      await _db
          .collection('vetrine')
          .doc(vetrinaId)
          .collection('posts')
          .doc(postId)
          .set(payload, SetOptions(merge: true));
      return true;
    } catch (e, st) {
      AppLogger.w('Update post failed', error: e, stackTrace: st);
      return false;
    }
  }

  @override
  Future<bool> promote(String vetrinaId) async {
    try {
      if (!_canUseFirebase()) {
        final key = 'veil_promote_$vetrinaId';
        final existing = LocalStorage.getString(key);
        if (existing == '1') return false;
        await LocalStorage.setString(key, '1');
        return true;
      }
      await FirebaseBackend.I.init();
      final uid = FirebaseAuth.instance.currentUser?.uid;
      if (uid == null) return false;
      final now = DateTime.now().millisecondsSinceEpoch;
      final vRef = _db.collection('vetrine').doc(vetrinaId);
      final pRef = vRef.collection('promotes').doc(uid);
      final uRef = _db.collection('users').doc(uid).collection('promoted_vetrine').doc(vetrinaId);

      final res = await _db.runTransaction<bool>((tx) async {
        final existing = await tx.get(pRef);
        if (existing.exists) return false;
        tx.set(pRef, {'uid': uid, 'createdAt': now});
        tx.set(uRef, {'vetrinaId': vetrinaId, 'createdAt': now}, SetOptions(merge: true));
        tx.set(
          vRef,
          {
            'counters': {
              'promotesTotal': FieldValue.increment(1),
              'promotes30d': FieldValue.increment(1),
            }
          },
          SetOptions(merge: true),
        );
        return true;
      });
      return res;
    } catch (e, st) {
      AppLogger.w('Promote failed', error: e, stackTrace: st);
      return false;
    }
  }

  @override
  Future<bool> deleteVetrina(String vetrinaId) async {
    if (_isLocalId(vetrinaId) || !_canUseFirebase()) {
      final list = _readLocalVetrineMaps();
      final next = list.where((m) => (m['id'] ?? '').toString() != vetrinaId).toList(growable: false);
      await _writeLocalVetrineMaps(next);
      await LocalStorage.remove('$_kLocalPostsPrefix$vetrinaId');
      await LocalStorage.remove('$_kLocalMessagesPrefix$vetrinaId');
      return true;
    }
    try {
      await FirebaseBackend.I.init();
      final vRef = _db.collection('vetrine').doc(vetrinaId);
      await _deleteSubcollection(vRef.collection('posts'));
      await _deleteSubcollection(vRef.collection('messages'));
      await _deleteSubcollection(vRef.collection('participants'));
      await _deleteSubcollection(vRef.collection('promotes'));
      await vRef.delete();
      return true;
    } catch (e, st) {
      AppLogger.w('Delete vetrina failed', error: e, stackTrace: st);
      return false;
    }
  }

  @override
  Future<bool> updateVetrina({
    required String vetrinaId,
    required String title,
    required List<String> tags,
    required String theme,
    String? coverTone,
    String? coverUrl,
    List<String> guidelines = const [],
    Map<String, bool> ruleOptions = const {},
  }) async {
    final cleanTitle = title.trim();
    if (cleanTitle.isEmpty) return false;
    final cleanTheme = theme.trim().isEmpty ? 'General' : theme.trim();
    final cleanCoverUrl = (coverUrl ?? '').trim();
    final payload = <String, dynamic>{
      'title': cleanTitle,
      'theme': cleanTheme,
      'tags': tags,
      'coverTone': (coverTone ?? '').trim().isEmpty ? null : coverTone,
      'coverUrl': cleanCoverUrl.isEmpty ? null : cleanCoverUrl,
      'guidelines': guidelines,
      if (ruleOptions.isNotEmpty) 'ruleOptions': ruleOptions,
    };
    if (_isLocalId(vetrinaId) || !_canUseFirebase()) {
      final list = _readLocalVetrineMaps();
      final idx = list.indexWhere((m) => (m['id'] ?? '').toString() == vetrinaId);
      if (idx < 0) return false;
      final next = Map<String, dynamic>.from(list[idx]);
      next.addAll(payload);
      list[idx] = next;
      await _writeLocalVetrineMaps(list);
      return true;
    }
    try {
      await FirebaseBackend.I.init();
      await _db.collection('vetrine').doc(vetrinaId).set(payload, SetOptions(merge: true));
      return true;
    } catch (e, st) {
      AppLogger.w('Update vetrina failed', error: e, stackTrace: st);
      return false;
    }
  }

  Future<String?> createVetrina({
    required String title,
    required String theme,
    required List<String> tags,
    String? coverUrl,
    String? coverTone,
    List<String> guidelines = const [],
    Map<String, bool> ruleOptions = const {},
  }) async {
    if (!_canUseFirebase()) {
      final now = DateTime.now();
      final id = 'local_${now.microsecondsSinceEpoch}';
      final map = <String, dynamic>{
        'id': id,
        'title': title.trim(),
        'theme': theme.trim(),
        'tags': tags,
        'creatorId': 'system',
        'createdAt': now.millisecondsSinceEpoch,
        'visibility': 'public',
        'status': 'active',
        'coreRules': ['no_insults', 'no_discrimination', 'be_civil'],
        'ruleOptions': ruleOptions.isEmpty
            ? {
                'cite_sources_5w': true,
                'stay_on_topic': true,
                'respect_expertise': false,
                'no_spam': true,
              }
            : ruleOptions,
        'guidelines': guidelines,
        'quizEnabled': false,
        'quizLink': null,
        'rulesCoreVersion': 'v1',
        'rulesCustom': {
          'requirements': guidelines,
          'materialsFree': [],
          'materialsPremium': [],
          'quizOptional': false,
          'notes': '',
        },
        'accessPolicy': {'entryMode': 'open'},
        'parentVetrinaId': null,
        'counters': {
          'visitors30d': 0,
          'observers30d': 0,
          'participants30d': 0,
          'visitorsTotal': 0,
          'observersTotal': 0,
          'participantsTotal': 0,
        },
        'ranking': {
          'finalScore30d': 0,
          'finalScoreTotal': 0,
          'qualityScore30d': 0,
          'massScore30d': 0,
          'conversionScore30d': 0,
          'explanation': 'New showcase: waiting for activity.',
          'badges': <String>[],
          'components': {
            'quality': 'Initial quality',
            'mass': 'Initial mass',
            'conversion': 'Initial conversion',
          },
          'formulaVersion': 'v1',
        },
        'coverTone': coverTone,
        'coverUrl': coverUrl,
      };
      final local = _readLocalVetrineMaps();
      local.insert(0, map);
      await _writeLocalVetrineMaps(local);
      return id;
    }
    try {
      await FirebaseBackend.I.init();
      final uid = FirebaseAuth.instance.currentUser?.uid ?? 'system';
      final now = DateTime.now().millisecondsSinceEpoch;
      final data = {
        'title': title.trim(),
        'theme': theme.trim(),
        'tags': tags,
        'creatorId': uid,
        'createdAt': now,
        'visibility': 'public',
        'status': 'active',
        'coreRules': ['no_insults', 'no_discrimination', 'be_civil'],
        'ruleOptions': ruleOptions.isEmpty
            ? {
                'cite_sources_5w': true,
                'stay_on_topic': true,
                'respect_expertise': false,
                'no_spam': true,
              }
            : ruleOptions,
        'guidelines': guidelines,
        'quizEnabled': false,
        'quizLink': null,
        'rulesCoreVersion': 'v1',
        'rulesCustom': {
          'requirements': guidelines,
          'materialsFree': [],
          'materialsPremium': [],
          'quizOptional': false,
          'notes': '',
        },
        'accessPolicy': {
          'entryMode': 'open',
        },
        'parentVetrinaId': null,
        'counters': {
          'visitors30d': 0,
          'observers30d': 0,
          'participants30d': 0,
          'visitorsTotal': 0,
          'observersTotal': 0,
          'participantsTotal': 0,
        },
        'ranking': {
          'finalScore30d': 0,
          'finalScoreTotal': 0,
          'qualityScore30d': 0,
          'massScore30d': 0,
          'conversionScore30d': 0,
          'explanation': 'New showcase: waiting for activity.',
          'badges': <String>[],
          'components': {
            'quality': 'Initial quality',
            'mass': 'Initial mass',
            'conversion': 'Initial conversion',
          },
          'formulaVersion': 'v1',
        },
        'coverTone': coverTone,
        'coverUrl': coverUrl,
      };
      final doc = await _db.collection('vetrine').add(data);
      return doc.id;
    } catch (e, st) {
      AppLogger.w('Create vetrina failed', error: e, stackTrace: st);
      return null;
    }
  }

  bool _canUseFirebase() {
    if (kIsWeb) return true;
    return Platform.isAndroid || Platform.isIOS || Platform.isMacOS;
  }

  bool _isLocalId(String id) => id.startsWith('local_');

  List<Map<String, dynamic>> _readLocalVetrineMaps() {
    final raw = LocalStorage.getString(_kLocalVetrine);
    if (raw == null || raw.trim().isEmpty) return <Map<String, dynamic>>[];
    try {
      final decoded = jsonDecode(raw);
      if (decoded is! List) return <Map<String, dynamic>>[];
      return decoded
          .whereType<Map>()
          .map((e) => Map<String, dynamic>.from(e))
          .toList(growable: true);
    } catch (_) {
      return <Map<String, dynamic>>[];
    }
  }

  Future<void> _writeLocalVetrineMaps(List<Map<String, dynamic>> maps) async {
    await LocalStorage.setString(_kLocalVetrine, jsonEncode(maps));
  }

  List<Vetrina> _readLocalVetrine() {
    return _readLocalVetrineMaps()
        .map((m) => Vetrina.fromMap((m['id'] ?? '').toString(), m))
        .where((v) => v.id.isNotEmpty)
        .toList(growable: false);
  }

  List<Map<String, dynamic>> _readLocalPostMaps(String vetrinaId) {
    final raw = LocalStorage.getString('$_kLocalPostsPrefix$vetrinaId');
    if (raw == null || raw.trim().isEmpty) return <Map<String, dynamic>>[];
    try {
      final decoded = jsonDecode(raw);
      if (decoded is! List) return <Map<String, dynamic>>[];
      return decoded
          .whereType<Map>()
          .map((e) => Map<String, dynamic>.from(e))
          .toList(growable: true);
    } catch (_) {
      return <Map<String, dynamic>>[];
    }
  }

  Future<void> _writeLocalPostMaps(String vetrinaId, List<Map<String, dynamic>> maps) async {
    await LocalStorage.setString('$_kLocalPostsPrefix$vetrinaId', jsonEncode(maps));
  }

  List<VetrinaPost> _readLocalPosts(String vetrinaId) {
    final maps = _readLocalPostMaps(vetrinaId);
    return maps
        .map((m) => VetrinaPost.fromMap((m['id'] ?? '').toString(), m))
        .where((p) => p.id.isNotEmpty)
        .toList(growable: false);
  }

  List<VetrinaPost> _sortPosts(List<VetrinaPost> posts) {
    final sorted = [...posts];
    sorted.sort((a, b) {
      final ai = a.sortIndex;
      final bi = b.sortIndex;
      if (ai != null && bi != null && ai != bi) {
        return ai.compareTo(bi);
      }
      if (ai != null && bi == null) return -1;
      if (ai == null && bi != null) return 1;
      return b.createdAt.compareTo(a.createdAt);
    });
    return sorted;
  }

  List<Map<String, dynamic>> _readLocalMessageMaps(String vetrinaId) {
    final raw = LocalStorage.getString('$_kLocalMessagesPrefix$vetrinaId');
    if (raw == null || raw.trim().isEmpty) return <Map<String, dynamic>>[];
    try {
      final decoded = jsonDecode(raw);
      if (decoded is! List) return <Map<String, dynamic>>[];
      return decoded
          .whereType<Map>()
          .map((e) => Map<String, dynamic>.from(e))
          .toList(growable: true);
    } catch (_) {
      return <Map<String, dynamic>>[];
    }
  }

  Future<void> _writeLocalMessageMaps(String vetrinaId, List<Map<String, dynamic>> maps) async {
    await LocalStorage.setString('$_kLocalMessagesPrefix$vetrinaId', jsonEncode(maps));
  }

  List<VetrinaMessage> _readLocalMessages(String vetrinaId) {
    final maps = _readLocalMessageMaps(vetrinaId);
    return maps
        .map((m) => VetrinaMessage.fromMap((m['id'] ?? '').toString(), m))
        .where((msg) => msg.id.isNotEmpty)
        .toList(growable: false);
  }

  @override
  Future<void> requestAccess(String vetrinaId) async {
    if (!_canUseFirebase()) return;
    try {
      await FirebaseBackend.I.init();
      final uid = FirebaseAuth.instance.currentUser?.uid;
      if (uid == null) return;
      await _db
          .collection('vetrine')
          .doc(vetrinaId)
          .collection('participants')
          .doc(uid)
          .set({
        'status': 'active',
        'warningsCount': 0,
        'joinedAt': DateTime.now().millisecondsSinceEpoch,
      }, SetOptions(merge: true));
    } catch (e, st) {
      AppLogger.w('Vetrina request access failed', error: e, stackTrace: st);
    }
  }

  List<Vetrina> _mockVetrine() {
    final now = DateTime.now();
    return List<Vetrina>.generate(5, (i) {
      final visitors = 150 + i * 42;
      final observers = 60 + i * 21;
      final participants = 12 + i * 6;
      final tones = ['amber', 'blue', 'green', 'red', 'purple'];
      final conversionRate = participants / (observers + 1);
      final breakdown = VetrinaRanker.breakdown30d(
        visitors: visitors,
        observers: observers,
        participants: participants,
        conversionRate: conversionRate,
      );
      return Vetrina(
        id: 'mock_$i',
        title: 'Showcase ${i + 1}',
        theme: i.isEven ? 'Culture' : 'Science',
        tags: i.isEven ? ['libri', 'saggi'] : ['ricerca', 'tecnologia'],
        creatorId: 'system',
        createdAt: now.subtract(Duration(days: i * 2)),
        visibility: 'public',
        status: 'active',
        coreRules: const ['no_insults', 'no_discrimination', 'be_civil'],
        ruleOptions: const {
          'cite_sources_5w': true,
          'stay_on_topic': true,
          'respect_expertise': false,
          'no_spam': true,
        },
        guidelines: const ['Read the brief before joining'],
        quizEnabled: false,
        quizLink: null,
        rulesCoreVersion: 'v1',
        rulesCustom: const {
          'requirements': ['Civility and respect'],
          'materialsFree': [],
          'materialsPremium': [],
          'quizOptional': true,
        },
        accessPolicy: const {
          'entryMode': 'open',
        },
        parentVetrinaId: null,
        counters: {
          'visitors30d': visitors,
          'observers30d': observers,
          'participants30d': participants,
          'promotes30d': (i + 1) * 3,
          'visitorsTotal': visitors + 200,
          'observersTotal': observers + 80,
          'participantsTotal': participants + 20,
          'promotesTotal': (i + 1) * 9,
        },
        ranking: {
          ...breakdown,
          'finalScoreTotal': (breakdown['finalScore30d'] as double) + 0.5,
        },
        coverTone: tones[i % tones.length],
        coverUrl: null,
      );
    });
  }
}

bool _canUpload() {
  if (kIsWeb) return true;
  return Platform.isAndroid || Platform.isIOS || Platform.isMacOS || Platform.isWindows;
}

Future<String?> _uploadFile(String path, File file) async {
  final ref = FirebaseStorage.instance.ref(path);
  await ref.putFile(file);
  return await ref.getDownloadURL();
}

Future<void> _deleteSubcollection(CollectionReference<Map<String, dynamic>> col) async {
  final snap = await col.get();
  if (snap.docs.isEmpty) return;
  final batch = FirebaseFirestore.instance.batch();
  for (final doc in snap.docs) {
    batch.delete(doc.reference);
  }
  await batch.commit();
}

class _MessageEval {
  _MessageEval({
    required this.flags,
    required this.score5w,
    required this.toxicityScore,
  });

  final List<String> flags;
  final int score5w;
  final int toxicityScore;
}

_MessageEval _evaluateMessage(String text, Map<String, dynamic> ruleOptions) {
  final lower = text.toLowerCase();
  final normalized = _normalizeToxicText(text);
  final source = '$lower $normalized';
  final flags = <String>[];
  var toxicityScore = 0;

  final insultWords = [
    'idiot',
    'stupid',
    'dumb',
    'moron',
    'trash',
    'cretino',
    'idiota',
    'stupido',
    'imbecille',
    'scemo',
    'loser',
    'pathetic',
    'clown',
    'bastard',
    'asshole',
    'piece of shit',
    'fuck you',
    'vaffanculo',
    'stronzo',
    'troia',
    'coglione',
    'merda',
    'fottiti',
    'deficiente',
    'shit',
    'shitty',
    'shity',
    'crap',
    'garbage',
    'sucks',
    'suck',
    'fag',
    'retard',
    'slut',
    'whore',
    'bimbo',
    'mongoloide',
  ];
  final hasInsult = insultWords.any((w) => source.contains(RegExp(r'\b' + RegExp.escape(w) + r'\b'))) ||
      insultWords.any((w) => source.contains(w));
  if (hasInsult) {
    flags.add('insult');
    toxicityScore += 2;
  }

  final profanityPatterns = [
    RegExp(r'\bsh+i+t+y?\b'),
    RegExp(r'\bf+u+c*k+(?:ing|er|ed)?\b'),
    RegExp(r'\bb+i+t+c+h+\b'),
    RegExp(r'\bb+a+s+t+a+r+d+\b'),
    RegExp(r'\ba+s+s+h*o+l+e+\b'),
    RegExp(r'\bf[\W_]*u[\W_]*c[\W_]*k(?:[\W_]*(ing|er|ed))?\b'),
    RegExp(r'\bs[\W_]*h[\W_]*i[\W_]*t\b'),
    RegExp(r'\bb[\W_]*i[\W_]*t[\W_]*c[\W_]*h\b'),
    RegExp(r'\bc+a+z+z+o+\b'),
    RegExp(r'\bm+e+r+d+a+\b'),
    RegExp(r'\bstronz[oa]\b'),
    RegExp(r'\bcoglion[ea]\b'),
  ];
  final hasProfanity = profanityPatterns.any((p) => p.hasMatch(source));
  if (hasProfanity) {
    if (!flags.contains('insult')) {
      flags.add('insult');
    }
    toxicityScore += 2;
  }

  final harassmentPatterns = [
    RegExp(r'\byou are\b.{0,20}\b(idiot|stupid|trash|pathetic|clown|dumb|moron)\b'),
    RegExp(r'\byou are\b.{0,30}\b(useless|worthless|clueless|incompetent)\b'),
    RegExp(r'\byou are\b.{0,20}\b(garbage|awful|horrible|disgusting)\b'),
    RegExp(r'\byou\b.{0,20}\bhave no idea\b'),
    RegExp(r'\byou have no idea what you are talking about\b'),
    RegExp(r'\byou\b.{0,20}\bare\b.{0,20}\bwrong\b'),
    RegExp(r'\byou\b.{0,20}\bshould\b.{0,20}\b(shut up|go away)\b'),
    RegExp(r'\bget lost\b'),
    RegExp(r'\bsei\b.{0,20}\b(idiota|stupido|scemo|imbecille|stronzo|deficiente)\b'),
    RegExp(r'\bsei\b.{0,25}\b(inutile|incapace)\b'),
    RegExp(r'\bsei\b.{0,20}\b(penoso|ridicolo)\b'),
    RegExp(r'\bnon capisci niente\b'),
    RegExp(r'\bshut up\b'),
    RegExp(r'\bstai zitto\b'),
    RegExp(r'\byou\b.{0,25}\b(bad|awful|terrible|ugly|pathetic|useless|clueless)\b'),
    RegExp(r"\byou\b.{0,30}\bshouldn't post\b"),
    RegExp(r'\bnon dovresti postare\b'),
    RegExp(r'\byou\b.{0,20}\b(disgust me|make me sick)\b'),
    RegExp(r'\byou\b.{0,20}\b(are nobody|are nothing)\b'),
    RegExp(r'\bfai schifo\b'),
    RegExp(r'\bsei inutile\b'),
    RegExp(r'\bsei un fallito\b'),
    RegExp(r'\bvergognati\b'),
  ];
  final hasHarassment = harassmentPatterns.any((p) => p.hasMatch(source));
  if (hasHarassment) {
    flags.add('harassment');
    toxicityScore += 2;
  }

  final threatPatterns = [
    RegExp(r'\bkill yourself\b'),
    RegExp(r'\bi will kill\b'),
    RegExp(r'\bti ammazzo\b'),
    RegExp(r'\bti uccido\b'),
    RegExp(r'\bmuori\b'),
  ];
  final hasThreat = threatPatterns.any((p) => p.hasMatch(source));
  if (hasThreat) {
    flags.add('threat');
    toxicityScore += 3;
  }

  final discrimWords = [
    'racist',
    'racism',
    'sexist',
    'homophobic',
    'xenophobic',
    'nazi',
    'white supremacy',
    'supremacist',
    'hate all',
    'odio tutti',
    'discriminat',
    'go back to your country',
    'deport',
    'supremacy',
  ];
  final hasDiscrim = discrimWords.any((w) => source.contains(RegExp(r'\b' + RegExp.escape(w) + r'\b'))) ||
      discrimWords.any((w) => source.contains(w));
  if (hasDiscrim) {
    flags.add('discrimination');
    toxicityScore += 3;
  }

  final protectedGroupWords = [
    'italian',
    'italians',
    'immigrant',
    'immigrants',
    'woman',
    'women',
    'man',
    'men',
    'gay',
    'lesbian',
    'trans',
    'black',
    'white',
    'muslim',
    'christian',
    'jew',
    'ebreo',
    'italiano',
    'italiani',
    'donna',
    'donne',
    'uomo',
    'uomini',
    'straniero',
    'stranieri',
    'disabled',
    'disabile',
    'disabili',
  ];
  final negativeGroupWords = [
    'dirty',
    'inferior',
    'subhuman',
    'animals',
    'parasite',
    'invaders',
    'criminals',
    'schifo',
    'inferiori',
    'feccia',
    'parassiti',
    'animali',
  ];
  final hasProtectedTarget = protectedGroupWords.any(
    (w) => source.contains(RegExp(r'\b' + RegExp.escape(w) + r'\b')),
  );
  final hasNegativeGroupQualifier = negativeGroupWords.any(
    (w) => source.contains(RegExp(r'\b' + RegExp.escape(w) + r'\b')),
  );
  if (hasProtectedTarget && hasProfanity) {
    if (!flags.contains('discrimination')) {
      flags.add('discrimination');
    }
    toxicityScore += 2;
  }
  if (hasProtectedTarget && hasNegativeGroupQualifier) {
    if (!flags.contains('discrimination')) {
      flags.add('discrimination');
    }
    toxicityScore += 3;
  }

  if (ruleOptions['no_spam'] == true && text.trim().length < 3) {
    flags.add('spam');
    toxicityScore += 1;
  }
  final repeatedPunct = RegExp(r'([!?])\1{3,}').hasMatch(text);
  final repeatedWord = RegExp(r'\b(\w+)\b(?:\s+\1\b){2,}', caseSensitive: false).hasMatch(lower);
  if (repeatedPunct || repeatedWord) {
    flags.add('spam');
    toxicityScore += 1;
  }

  if (toxicityScore >= 2 && !flags.contains('toxic_language')) {
    flags.add('toxic_language');
  }

  int score5w = 0;
  final who = ['who', 'chi'];
  final what = ['what', 'cosa'];
  final when = ['when', 'quando'];
  final where = ['where', 'dove'];
  final why = ['why', 'perché', 'perche'];
  if (who.any((w) => lower.contains(w))) score5w += 1;
  if (what.any((w) => lower.contains(w))) score5w += 1;
  if (when.any((w) => lower.contains(w))) score5w += 1;
  if (where.any((w) => lower.contains(w))) score5w += 1;
  if (why.any((w) => lower.contains(w))) score5w += 1;

  if (ruleOptions['cite_sources_5w'] == true && score5w < 2) {
    flags.add('missing_5w');
  }

  if (ruleOptions['stay_on_topic'] == true && text.trim().length < 6) {
    flags.add('off_topic');
  }

  return _MessageEval(
    flags: flags,
    score5w: score5w,
    toxicityScore: toxicityScore,
  );
}

String _normalizeToxicText(String input) {
  var s = input.toLowerCase();
  s = s
      .replaceAll('@', 'a')
      .replaceAll('4', 'a')
      .replaceAll('3', 'e')
      .replaceAll('1', 'i')
      .replaceAll('!', 'i')
      .replaceAll('0', 'o')
      .replaceAll('5', 's')
      .replaceAll(r'$', 's')
      .replaceAll('7', 't');
  s = s.replaceAll(RegExp(r'[^a-z\s]'), ' ');
  s = s.replaceAll(RegExp(r'(.)\1{2,}'), r'$1$1');
  s = s.replaceAll(RegExp(r'\s+'), ' ').trim();
  return s;
}

String _detectLangSimple(String text) {
  final l = text.toLowerCase();
  final itScore = [
    ' non ',
    ' per ',
    ' con ',
    ' grazie ',
    ' ciao ',
    ' perché ',
    ' perche ',
    ' quindi ',
  ].where((w) => l.contains(w)).length;
  final enScore = [
    ' the ',
    ' and ',
    ' you ',
    ' thanks ',
    ' because ',
    ' with ',
  ].where((w) => l.contains(w)).length;
  return itScore >= enScore ? 'it' : 'en';
}

String _extractMainTopic(String normalized, {required String lang}) {
  final words = normalized
      .split(RegExp(r'\s+'))
      .map((w) => w.trim())
      .where((w) => w.length >= 4)
      .where((w) => !{
            'that',
            'this',
            'your',
            'have',
            'what',
            'with',
            'sono',
            'questa',
            'quello',
            'perche',
            'perché',
            'fucking',
            'shitty',
            'useless',
          }.contains(w))
      .toList(growable: false);
  if (words.isEmpty) return lang == 'it' ? 'questo tema' : 'this topic';
  return words.take(2).join(' ');
}
