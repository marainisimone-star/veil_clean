import 'dart:io';
import 'dart:convert';

import 'package:cloud_firestore/cloud_firestore.dart';
import 'package:firebase_auth/firebase_auth.dart';
import 'package:firebase_storage/firebase_storage.dart';
import 'package:flutter/foundation.dart';

import '../models/vetrina.dart';
import '../models/vetrina_message.dart';
import '../models/vetrina_post.dart';
import '../models/fact_check_result.dart';
import '../services/firebase_backend.dart';
import 'vetrina_ranker.dart';
import 'app_logger.dart';
import '../data/local_storage.dart';
import 'vetrina_repository_base.dart';
import 'fact_check_service.dart';
import 'social_feed_recommendation_service.dart';
import '../generated/moderation_rules_override.g.dart';

class VetrinaRepository implements VetrinaRepositoryBase {
  VetrinaRepository._();
  static final VetrinaRepository I = VetrinaRepository._();
  final FactCheckService _factCheck = const LocalHeuristicFactCheckService();
  final SocialFeedRecommendationService _recommender =
      const SocialFeedRecommendationService();

  FirebaseFirestore get _db => FirebaseFirestore.instance;
  static const String _kLocalVetrine = 'veil_local_vetrine_v1';
  static const String _kLocalPostsPrefix = 'veil_local_posts_';
  static const String _kLocalMessagesPrefix = 'veil_local_messages_';
  static const String _kSocialProfile = 'veil_social_profile_v1';

  @override
  Future<List<Vetrina>> fetchVetrine() async {
    final local = _readLocalVetrine();
    try {
      if (!_canUseFirebase()) {
        final base = local.isNotEmpty ? local : _mockVetrine();
        return _rankPersonalized(base);
      }
      await FirebaseBackend.I.init();
      final snap = await _db.collection('vetrine').limit(50).get();
      final cloud =
          snap.docs.map((d) => Vetrina.fromMap(d.id, d.data())).toList();
      final combined = [...local, ...cloud];
      if (combined.isNotEmpty) return _rankPersonalized(combined);
    } catch (e, st) {
      AppLogger.w('Vetrina fetch failed, using mock', error: e, stackTrace: st);
    }
    if (local.isNotEmpty) return _rankPersonalized(local);
    return _rankPersonalized(_mockVetrine());
  }

  @override
  Future<Vetrina?> getById(String id) async {
    if (_isLocalId(id)) {
      final local =
          _readLocalVetrine().where((v) => v.id == id).toList(growable: false);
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
          .map((snap) => snap.docs
              .map((d) => VetrinaMessage.fromMap(d.id, d.data()))
              .toList());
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

  Future<List<VetrinaMessage>> fetchRecentMessages(
    String vetrinaId, {
    int limit = 2,
  }) async {
    final safeLimit = limit < 1 ? 1 : limit;
    try {
      if (!_canUseFirebase()) {
        final local = _readLocalMessages(vetrinaId);
        return local.take(safeLimit).toList(growable: false);
      }
      await FirebaseBackend.I.init();
      final snap = await _db
          .collection('vetrine')
          .doc(vetrinaId)
          .collection('messages')
          .orderBy('createdAt', descending: true)
          .limit(safeLimit)
          .get();
      return snap.docs
          .map((d) => VetrinaMessage.fromMap(d.id, d.data()))
          .toList(growable: false);
    } catch (_) {
      return const <VetrinaMessage>[];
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
          .map((snap) => _sortPosts(snap.docs
              .map((d) => VetrinaPost.fromMap(d.id, d.data()))
              .toList()));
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
        snap.docs
            .map((d) => VetrinaPost.fromMap(d.id, d.data()))
            .toList(growable: false),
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
      return _sortPosts(_readLocalPosts(vetrinaId))
          .take(limit)
          .toList(growable: false);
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
        snap.docs
            .map((d) => VetrinaPost.fromMap(d.id, d.data()))
            .toList(growable: false),
      );
    } catch (_) {
      return const <VetrinaPost>[];
    }
  }

  @override
  Future<String> addMessage({
    required String vetrinaId,
    required String text,
    bool allowNonsense = false,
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
      final hasNonsense = flags.contains('nonsense_text');
      if (hasViolation) return 'warned';
      if (hasNonsense && !allowNonsense) return 'warned_nonsense';
      final fact = await _factCheck.analyze(clean);
      final needsVerification = fact.needsReview;
      final w4 = _w4BoolMap(fact);

      final now = DateTime.now().millisecondsSinceEpoch;
      final authorMeta = _resolveAuthorMeta(userId: 'system');
      final list = _readLocalMessageMaps(vetrinaId);
      list.insert(0, {
        'id': 'lm_$now',
        'userId': 'system',
        'text': clean,
        'createdAt': now,
        'ai': {
          'score5w': eval.score5w,
          'flags': flags,
          'moderation': needsVerification ? 'verify_4w' : 'ok',
          'w4': w4,
          'w4Status': _w4StatusMap(fact),
          'sourceEvidence': fact.sources.isNotEmpty,
          'factualClaim': fact.claim.trim().isNotEmpty,
          'verificationConfidence': fact.overallConfidence,
          'factConfidence': fact.factConfidence,
          'causeStatus': _causeStatusString(fact.causeStatus),
          'causeClaim': fact.causeClaim,
          'causeEvidenceScore': fact.causeEvidenceScore,
          'whyFocus': true,
          'factCheck': fact.toMap(),
        },
        'meta': {
          'editedAt': null,
          ...authorMeta,
        },
      });
      await _writeLocalMessageMaps(vetrinaId, list);
      await _recordInteraction(
        vetrinaId: vetrinaId,
        contentType: 'text',
        text: clean,
      );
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
      final hasNonsense = flags.contains('nonsense_text');
      final fact = await _factCheck.analyze(clean);
      final needsVerification = fact.needsReview;
      final w4 = _w4BoolMap(fact);

      if (hasViolation || (hasNonsense && !allowNonsense)) {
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
        return hasViolation ? 'warned' : 'warned_nonsense';
      }

      if (!pSnap.exists ||
          (pData['status'] ?? 'active').toString() != 'active') {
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
          'moderation': hasViolation
              ? 'warned'
              : (needsVerification ? 'verify_4w' : 'ok'),
          'w4': w4,
          'w4Status': _w4StatusMap(fact),
          'sourceEvidence': fact.sources.isNotEmpty,
          'factualClaim': fact.claim.trim().isNotEmpty,
          'verificationConfidence': fact.overallConfidence,
          'factConfidence': fact.factConfidence,
          'causeStatus': _causeStatusString(fact.causeStatus),
          'causeClaim': fact.causeClaim,
          'causeEvidenceScore': fact.causeEvidenceScore,
          'whyFocus': true,
          'factCheck': fact.toMap(),
        },
        'meta': {
          'editedAt': null,
          ..._resolveAuthorMeta(userId: uid),
        },
      });
      await _recordInteraction(
        vetrinaId: vetrinaId,
        contentType: 'text',
        text: clean,
      );
      return 'ok';
    } catch (e, st) {
      AppLogger.w('Add vetrina message failed', error: e, stackTrace: st);
      return 'error';
    }
  }

  Future<String> addMessageAllowNonsense({
    required String vetrinaId,
    required String text,
  }) {
    return addMessage(
      vetrinaId: vetrinaId,
      text: text,
      allowNonsense: true,
    );
  }

  Future<bool> updateMessageText({
    required String vetrinaId,
    required String messageId,
    required String newText,
  }) async {
    final clean = newText.trim();
    if (clean.isEmpty) return false;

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
        flags.contains('toxic_language') ||
        flags.contains('nonsense_text');
    if (hasViolation) return false;

    final fact = await _factCheck.analyze(clean);
    final needsVerification = fact.needsReview;
    final w4 = _w4BoolMap(fact);
    final aiPayload = <String, dynamic>{
      'score5w': eval.score5w,
      'flags': flags,
      'moderation': needsVerification ? 'verify_4w' : 'ok',
      'w4': w4,
      'w4Status': _w4StatusMap(fact),
      'sourceEvidence': fact.sources.isNotEmpty,
      'factualClaim': fact.claim.trim().isNotEmpty,
      'verificationConfidence': fact.overallConfidence,
      'factConfidence': fact.factConfidence,
      'causeStatus': _causeStatusString(fact.causeStatus),
      'causeClaim': fact.causeClaim,
      'causeEvidenceScore': fact.causeEvidenceScore,
      'whyFocus': true,
      'factCheck': fact.toMap(),
    };

    final now = DateTime.now().millisecondsSinceEpoch;
    if (_isLocalId(vetrinaId) || !_canUseFirebase()) {
      final maps = _readLocalMessageMaps(vetrinaId);
      final idx =
          maps.indexWhere((m) => (m['id'] ?? '').toString() == messageId);
      if (idx < 0) return false;
      maps[idx] = {
        ...maps[idx],
        'text': clean,
        'ai': aiPayload,
        'meta': {
          ...(maps[idx]['meta'] is Map
              ? Map<String, dynamic>.from(maps[idx]['meta'])
              : <String, dynamic>{}),
          'editedAt': now,
          ..._resolveAuthorMeta(
              userId: (maps[idx]['userId'] ?? 'system').toString()),
        },
      };
      await _writeLocalMessageMaps(vetrinaId, maps);
      return true;
    }

    try {
      await FirebaseBackend.I.init();
      final uid = FirebaseAuth.instance.currentUser?.uid;
      if (uid == null) return false;
      final ref = _db
          .collection('vetrine')
          .doc(vetrinaId)
          .collection('messages')
          .doc(messageId);
      final snap = await ref.get();
      if (!snap.exists) return false;
      final data = snap.data() ?? const <String, dynamic>{};
      if ((data['userId'] ?? '').toString() != uid) {
        return false;
      }
      await ref.set({
        'text': clean,
        'ai': aiPayload,
        'meta': {
          ...(data['meta'] is Map
              ? Map<String, dynamic>.from(data['meta'])
              : <String, dynamic>{}),
          'editedAt': now,
          ..._resolveAuthorMeta(userId: uid),
        },
      }, SetOptions(merge: true));
      return true;
    } catch (_) {
      return false;
    }
  }

  Future<bool> deleteMessage({
    required String vetrinaId,
    required String messageId,
  }) async {
    if (messageId.trim().isEmpty) return false;
    if (_isLocalId(vetrinaId) || !_canUseFirebase()) {
      final maps = _readLocalMessageMaps(vetrinaId);
      final next = maps
          .where((m) => (m['id'] ?? '').toString() != messageId)
          .toList(growable: false);
      await _writeLocalMessageMaps(vetrinaId, next);
      return true;
    }
    try {
      await FirebaseBackend.I.init();
      final uid = FirebaseAuth.instance.currentUser?.uid;
      if (uid == null) return false;
      final vRef = _db.collection('vetrine').doc(vetrinaId);
      final msgRef = vRef.collection('messages').doc(messageId);
      final msgSnap = await msgRef.get();
      if (!msgSnap.exists) return false;
      final msgData = msgSnap.data() ?? const <String, dynamic>{};
      final authorId = (msgData['userId'] ?? '').toString();

      var isOwner = false;
      try {
        final vSnap = await vRef.get();
        final creatorId =
            ((vSnap.data() ?? const <String, dynamic>{})['creatorId'] ?? '')
                .toString();
        isOwner = creatorId.isNotEmpty && creatorId == uid;
      } catch (_) {}

      if (authorId != uid && !isOwner) return false;

      await msgRef.delete();
      return true;
    } catch (e, st) {
      AppLogger.w('Delete message failed', error: e, stackTrace: st);
      return false;
    }
  }

  @override
  Future<String?> suggestCivilRewrite({required String text}) async {
    final clean = text.trim();
    if (clean.isEmpty) return null;
    final lower = clean.toLowerCase();
    if (_looksFactualClaim(lower)) {
      final lang = _detectLangSimple(clean);
      if (lang == 'it') {
        return 'Le 4W essenziali (Who/What/When/Where) non sono ancora condivise con certezza elevata. Esplicita le 4W con fonte verificabile e concentra il confronto sul Why (ipotesi, non certezze).';
      }
      return 'The essential 4W (Who/What/When/Where) are not yet shared with high certainty. Add verifiable sources for 4W and focus the debate on Why as hypotheses, not facts.';
    }
    final lang = _detectLangSimple(clean);
    final normalized = _normalizeToxicText(clean);
    final targets = <String>[];
    final parts = clean
        .split(RegExp(r'[.!?]'))
        .map((e) => e.trim())
        .where((e) => e.isNotEmpty);
    for (final p in parts) {
      if (p.toLowerCase().startsWith('you ') ||
          p.toLowerCase().startsWith('tu ') ||
          p.toLowerCase().startsWith('sei ')) {
        targets.add(p);
      }
    }
    final topic = _extractMainTopic(normalized, lang: lang);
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
    Map<String, dynamic>? geo,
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
        if (geo != null) ...geo,
        'authorUserId': 'system',
        'createdAt': now,
      });
      await _writeLocalPostMaps(vetrinaId, posts);
      await _recordInteraction(
        vetrinaId: vetrinaId,
        contentType: type,
        text: '$label ${text ?? ''}',
      );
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
      if (localPath != null &&
          localPath.isNotEmpty &&
          _canUpload() &&
          uid != 'system') {
        try {
          final file = File(localPath);
          if (await file.exists()) {
            final path =
                'vetrine/$vetrinaId/$uid/${now}_${file.uri.pathSegments.last}';
            finalUrl = await _uploadFile(path, file);
            status = 'published';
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
        // Keep local path also after upload: this gives reliable on-device preview fallback.
        'localPath': persistedLocalPath,
        'mimeType': mimeType,
        if (geo != null) ...geo,
        'authorUserId': uid,
        'createdAt': now,
      });
      await _recordInteraction(
        vetrinaId: vetrinaId,
        contentType: type,
        text: '$label ${text ?? ''}',
      );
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
        batch.set(col.doc(orderedPostIds[i]), {'sortIndex': i},
            SetOptions(merge: true));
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
    Map<String, dynamic>? geo,
  }) async {
    final payload = <String, dynamic>{
      if (label != null) 'label': label,
      if (text != null) 'text': text,
      if (url != null) 'url': url,
      if (localPath != null) 'localPath': localPath,
      if (mimeType != null) 'mimeType': mimeType,
      if (sortIndex != null) 'sortIndex': sortIndex,
      if (geo != null) ...geo,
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

  Future<bool> deletePost({
    required String vetrinaId,
    required String postId,
  }) async {
    if (postId.trim().isEmpty) return false;
    if (_isLocalId(vetrinaId) || !_canUseFirebase()) {
      final maps = _readLocalPostMaps(vetrinaId);
      final next = maps
          .where((m) => (m['id'] ?? '').toString() != postId)
          .toList(growable: false);
      await _writeLocalPostMaps(vetrinaId, next);
      return true;
    }
    try {
      await FirebaseBackend.I.init();
      await _db
          .collection('vetrine')
          .doc(vetrinaId)
          .collection('posts')
          .doc(postId)
          .delete();
      return true;
    } catch (e, st) {
      AppLogger.w('Delete post failed', error: e, stackTrace: st);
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
      final uRef = _db
          .collection('users')
          .doc(uid)
          .collection('promoted_vetrine')
          .doc(vetrinaId);

      final res = await _db.runTransaction<bool>((tx) async {
        final existing = await tx.get(pRef);
        if (existing.exists) return false;
        tx.set(pRef, {'uid': uid, 'createdAt': now});
        tx.set(uRef, {'vetrinaId': vetrinaId, 'createdAt': now},
            SetOptions(merge: true));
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
      final next = list
          .where((m) => (m['id'] ?? '').toString() != vetrinaId)
          .toList(growable: false);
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
      final idx =
          list.indexWhere((m) => (m['id'] ?? '').toString() == vetrinaId);
      if (idx < 0) return false;
      final next = Map<String, dynamic>.from(list[idx]);
      next.addAll(payload);
      list[idx] = next;
      await _writeLocalVetrineMaps(list);
      return true;
    }
    try {
      await FirebaseBackend.I.init();
      await _db
          .collection('vetrine')
          .doc(vetrinaId)
          .set(payload, SetOptions(merge: true));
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

  Future<void> _writeLocalPostMaps(
      String vetrinaId, List<Map<String, dynamic>> maps) async {
    await LocalStorage.setString(
        '$_kLocalPostsPrefix$vetrinaId', jsonEncode(maps));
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

  Future<void> _writeLocalMessageMaps(
      String vetrinaId, List<Map<String, dynamic>> maps) async {
    await LocalStorage.setString(
        '$_kLocalMessagesPrefix$vetrinaId', jsonEncode(maps));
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

  Future<List<Vetrina>> _rankPersonalized(List<Vetrina> items) async {
    if (items.length < 2) return items;
    try {
      final uid = FirebaseAuth.instance.currentUser?.uid;
      final profile = _readSocialProfile();
      final related = await _fetchRelatedVetrinaIds(uid);
      return _recommender.rank(
        items: items,
        userId: uid,
        vetrinaAffinity: _toDoubleMap(profile['vetrinaAffinity']),
        tagAffinity: _toDoubleMap(profile['tagAffinity']),
        contentTypeAffinity: _toDoubleMap(profile['contentTypeAffinity']),
        relatedVetrinaIds: related,
      );
    } catch (_) {
      final sorted = List<Vetrina>.from(items);
      sorted.sort((a, b) => b.createdAt.compareTo(a.createdAt));
      return sorted;
    }
  }

  Future<Set<String>> _fetchRelatedVetrinaIds(String? uid) async {
    if (uid == null || uid.trim().isEmpty || !_canUseFirebase()) {
      return <String>{};
    }
    try {
      await FirebaseBackend.I.init();
      final snap = await _db
          .collectionGroup('participants')
          .where(FieldPath.documentId, isEqualTo: uid)
          .limit(200)
          .get();
      final ids = <String>{};
      for (final d in snap.docs) {
        final parent = d.reference.parent.parent;
        final id = parent?.id;
        if (id != null && id.isNotEmpty) {
          ids.add(id);
        }
      }
      return ids;
    } catch (_) {
      return <String>{};
    }
  }

  Future<void> _recordInteraction({
    required String vetrinaId,
    required String contentType,
    required String text,
  }) async {
    final profile = _readSocialProfile();
    final vetrinaAffinity = _toMutableDoubleMap(profile['vetrinaAffinity']);
    final tagAffinity = _toMutableDoubleMap(profile['tagAffinity']);
    final contentTypeAffinity =
        _toMutableDoubleMap(profile['contentTypeAffinity']);

    vetrinaAffinity[vetrinaId] = (vetrinaAffinity[vetrinaId] ?? 0) + 1.0;
    final normalizedType = _normalizeContentType(contentType);
    contentTypeAffinity[normalizedType] =
        (contentTypeAffinity[normalizedType] ?? 0) + 1.0;

    final hints = await _vetrinaTagHints(vetrinaId, text);
    for (final h in hints) {
      tagAffinity[h] = (tagAffinity[h] ?? 0) + 0.6;
    }

    profile['vetrinaAffinity'] = vetrinaAffinity;
    profile['tagAffinity'] = tagAffinity;
    profile['contentTypeAffinity'] = contentTypeAffinity;
    profile['updatedAt'] = DateTime.now().millisecondsSinceEpoch;
    await LocalStorage.setString(_kSocialProfile, jsonEncode(profile));
  }

  Map<String, dynamic> _readSocialProfile() {
    final raw = LocalStorage.getString(_kSocialProfile);
    if (raw == null || raw.trim().isEmpty) {
      return <String, dynamic>{
        'vetrinaAffinity': <String, dynamic>{},
        'tagAffinity': <String, dynamic>{},
        'contentTypeAffinity': <String, dynamic>{},
        'updatedAt': DateTime.now().millisecondsSinceEpoch,
      };
    }
    try {
      final decoded = jsonDecode(raw);
      if (decoded is Map) {
        return Map<String, dynamic>.from(decoded);
      }
    } catch (_) {}
    return <String, dynamic>{
      'vetrinaAffinity': <String, dynamic>{},
      'tagAffinity': <String, dynamic>{},
      'contentTypeAffinity': <String, dynamic>{},
      'updatedAt': DateTime.now().millisecondsSinceEpoch,
    };
  }

  Map<String, double> _toDoubleMap(dynamic raw) {
    if (raw is! Map) return const <String, double>{};
    final out = <String, double>{};
    raw.forEach((key, value) {
      final k = key.toString();
      final v = (value is num) ? value.toDouble() : double.tryParse('$value');
      if (k.isNotEmpty && v != null && v > 0) {
        out[k] = v;
      }
    });
    return out;
  }

  Map<String, double> _toMutableDoubleMap(dynamic raw) =>
      Map<String, double>.from(_toDoubleMap(raw));

  Future<Set<String>> _vetrinaTagHints(String vetrinaId, String text) async {
    final hints = <String>{..._tokenHints(text)};
    final local = _readLocalVetrine()
        .where((v) => v.id == vetrinaId)
        .toList(growable: false);
    if (local.isNotEmpty) {
      hints.addAll(local.first.tags.map((e) => e.trim().toLowerCase()));
      hints.addAll(_tokenHints('${local.first.theme} ${local.first.title}'));
      return hints.where((e) => e.length >= 3).toSet();
    }
    if (!_canUseFirebase() || _isLocalId(vetrinaId)) {
      return hints.where((e) => e.length >= 3).toSet();
    }
    try {
      await FirebaseBackend.I.init();
      final doc = await _db.collection('vetrine').doc(vetrinaId).get();
      if (!doc.exists) return hints.where((e) => e.length >= 3).toSet();
      final v = Vetrina.fromMap(doc.id, doc.data() ?? const {});
      hints.addAll(v.tags.map((e) => e.trim().toLowerCase()));
      hints.addAll(_tokenHints('${v.theme} ${v.title}'));
    } catch (_) {}
    return hints.where((e) => e.length >= 3).toSet();
  }

  Set<String> _tokenHints(String text) {
    final lower = text.toLowerCase();
    final matches = RegExp(r'[a-z0-9]{3,}').allMatches(lower);
    return matches
        .map((m) => m.group(0) ?? '')
        .where((e) => e.isNotEmpty)
        .toSet();
  }

  String _normalizeContentType(String type) {
    final t = type.trim().toLowerCase();
    if (t.isEmpty) return 'text';
    if (t == 'image') return 'photo';
    if (t == 'file') return 'document';
    return t;
  }

  Map<String, dynamic> _resolveAuthorMeta({required String userId}) {
    final now = DateTime.now().millisecondsSinceEpoch;
    if (userId == 'system') {
      final localName =
          (LocalStorage.getString('veil_owner_name_v1') ?? '').trim();
      final localPhoto =
          (LocalStorage.getString('veil_owner_photo_b64_v1') ?? '').trim();
      return <String, dynamic>{
        'authorName': localName.isEmpty ? 'Owner' : localName,
        'authorPhotoB64': localPhoto.isEmpty ? null : localPhoto,
        'authorPhotoUrl': null,
        'authorProfileId': 'system',
        'authorUpdatedAt': now,
      };
    }
    final user = FirebaseAuth.instance.currentUser;
    return <String, dynamic>{
      'authorName': (user?.displayName ?? '').trim().isEmpty
          ? 'User'
          : user!.displayName!.trim(),
      'authorPhotoUrl':
          (user?.photoURL ?? '').trim().isEmpty ? null : user!.photoURL!.trim(),
      'authorPhotoB64': null,
      'authorProfileId': (user?.uid ?? userId).trim(),
      'authorUpdatedAt': now,
    };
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
  return Platform.isAndroid ||
      Platform.isIOS ||
      Platform.isMacOS ||
      Platform.isWindows;
}

Future<String?> _uploadFile(String path, File file) async {
  final ref = FirebaseStorage.instance.ref(path);
  await ref.putFile(file);
  return await ref.getDownloadURL();
}

Future<void> _deleteSubcollection(
    CollectionReference<Map<String, dynamic>> col) async {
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
    required this.w4,
    required this.hasSourceEvidence,
    required this.factualClaim,
    required this.verificationConfidence,
  });

  final List<String> flags;
  final int score5w;
  final int toxicityScore;
  final Map<String, bool> w4;
  final bool hasSourceEvidence;
  final bool factualClaim;
  final double verificationConfidence;
}

Map<String, bool> _w4BoolMap(FactCheckResult fact) {
  return <String, bool>{
    'who': fact.who == FactCheckWStatus.confirmed,
    'what': fact.what == FactCheckWStatus.confirmed,
    'when': fact.when == FactCheckWStatus.confirmed,
    'where': fact.where == FactCheckWStatus.confirmed,
  };
}

Map<String, String> _w4StatusMap(FactCheckResult fact) {
  String asString(FactCheckWStatus s) {
    switch (s) {
      case FactCheckWStatus.confirmed:
        return 'confirmed';
      case FactCheckWStatus.uncertain:
        return 'uncertain';
      case FactCheckWStatus.missing:
        return 'missing';
    }
  }

  return <String, String>{
    'who': asString(fact.who),
    'what': asString(fact.what),
    'when': asString(fact.when),
    'where': asString(fact.where),
  };
}

String _causeStatusString(FactCheckCauseStatus status) {
  switch (status) {
    case FactCheckCauseStatus.proven:
      return 'proven';
    case FactCheckCauseStatus.plausible:
      return 'plausible';
    case FactCheckCauseStatus.unproven:
      return 'unproven';
  }
}

_MessageEval _evaluateMessage(String text, Map<String, dynamic> ruleOptions) {
  final lower = text.toLowerCase();
  final normalized = _normalizeToxicText(text);
  final source = '$lower $normalized';
  final compactSource = source.replaceAll(RegExp(r'[^a-z]'), '');
  final rawCompact = lower.replaceAll(RegExp(r'[\W_]+'), '');
  final reportContext = _isLikelyReportContext(source);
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
    ...moderationRulesInsultWords,
  ];
  final hasInsult = insultWords.any(
          (w) => source.contains(RegExp(r'\b' + RegExp.escape(w) + r'\b'))) ||
      insultWords.any((w) => source.contains(w));
  final compactInsult = _containsCompactToxic(compactSource, const [
    'vaffanculo',
    'fottiti',
    'coglione',
    'coglioni',
    'stronzo',
    'stronza',
    'troia',
    'puttana',
    'merda',
    'cazzo',
    'porco',
    'bastardo',
    'asshole',
    'motherfucker',
    'fuckyou',
    'pieceofshit',
  ]);
  final rawCompactInsult = _containsCompactToxic(rawCompact, const [
    'vaffanculo',
    'fanculo',
    'fottiti',
    'coglione',
    'stronzo',
    'troia',
    'puttana',
    'merda',
    'cazzo',
    'asshole',
    'motherfucker',
    'fuckyou',
    'pieceofshit',
    'retard',
    'nigger',
    'kys',
    'killyourself',
  ]);
  if (hasInsult || compactInsult || rawCompactInsult) {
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
  if (hasProfanity || compactInsult || rawCompactInsult) {
    if (!flags.contains('insult')) {
      flags.add('insult');
    }
    toxicityScore += 2;
  }

  final harassmentPatterns = [
    RegExp(
        r'\byou are\b.{0,20}\b(idiot|stupid|trash|pathetic|clown|dumb|moron)\b'),
    RegExp(r'\byou are\b.{0,30}\b(useless|worthless|clueless|incompetent)\b'),
    RegExp(r'\byou are\b.{0,20}\b(garbage|awful|horrible|disgusting)\b'),
    RegExp(r'\byou\b.{0,20}\bhave no idea\b'),
    RegExp(r'\byou have no idea what you are talking about\b'),
    RegExp(r'\byou\b.{0,20}\bare\b.{0,20}\bwrong\b'),
    RegExp(r'\byou\b.{0,20}\bshould\b.{0,20}\b(shut up|go away)\b'),
    RegExp(r'\bget lost\b'),
    RegExp(
        r'\bsei\b.{0,20}\b(idiota|stupido|scemo|imbecille|stronzo|deficiente)\b'),
    RegExp(r'\bsei\b.{0,25}\b(inutile|incapace)\b'),
    RegExp(r'\bsei\b.{0,20}\b(penoso|ridicolo)\b'),
    RegExp(r'\bnon capisci niente\b'),
    RegExp(r'\bshut up\b'),
    RegExp(r'\bstai zitto\b'),
    RegExp(
        r'\byou\b.{0,25}\b(bad|awful|terrible|ugly|pathetic|useless|clueless)\b'),
    RegExp(r"\byou\b.{0,30}\bshouldn't post\b"),
    RegExp(r'\bnon dovresti postare\b'),
    RegExp(r'\byou\b.{0,20}\b(disgust me|make me sick)\b'),
    RegExp(r'\byou\b.{0,20}\b(are nobody|are nothing)\b'),
    RegExp(r'\bfai schifo\b'),
    RegExp(r'\bsei inutile\b'),
    RegExp(r'\bsei un fallito\b'),
    RegExp(r'\bvergognati\b'),
    RegExp(r'\bavresti dovuto morire\b'),
    RegExp(r'\bsaresti dovuto morire\b'),
    RegExp(r'\bera meglio se morivi\b'),
    RegExp(r'\bmeglio se morivi\b'),
    RegExp(r'\bti meriti di morire\b'),
  ];
  final hasHarassment = harassmentPatterns.any((p) => p.hasMatch(source));
  if (hasHarassment || _containsCompactToxic(compactSource, const ['stupido', 'idiota', 'deficiente', 'retard'])) {
    flags.add('harassment');
    toxicityScore += 2;
  }

  final threatPatterns = [
    RegExp(r'\bkill yourself\b'),
    RegExp(r'\bi will kill\b'),
    RegExp(r'\bshould have died\b'),
    RegExp(r'\bshould\b.{0,12}\bdie\b'),
    RegExp(r'\bdeserve(?:d)? to die\b'),
    RegExp(r'\bbetter off dead\b'),
    RegExp(r'\bglad\b.{0,20}\bdied\b'),
    RegExp(r'\bshould have been killed\b'),
    RegExp(r'\bti ammazzo\b'),
    RegExp(r'\bti uccido\b'),
    RegExp(r'\bdoveva morire\b'),
    RegExp(r'\bdovevi morire\b'),
    RegExp(r'\bdoveva morire prima\b'),
    RegExp(r'\bdovevi morire prima\b'),
    RegExp(r'\bsarebbe dovuto morire\b'),
    RegExp(r'\bsarebbe dovuto morire prima\b'),
    RegExp(r'\bavrebbe dovuto morire\b'),
    RegExp(r'\bavrebbe dovuto morire prima\b'),
    RegExp(r'\bera meglio se moriva\b'),
    RegExp(r'\bera meglio se moriva prima\b'),
    RegExp(r'\bmeglio se moriva\b'),
    RegExp(r'\bmeglio se moriva prima\b'),
    RegExp(r'\bmerita(?:va)? di morire\b'),
    RegExp(r'\bmuori\b'),
  ];
  final hasThreat = threatPatterns.any((p) => p.hasMatch(source)) ||
      _hasViolentIntent(source);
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
  final hasDiscrim = discrimWords.any(
          (w) => source.contains(RegExp(r'\b' + RegExp.escape(w) + r'\b'))) ||
      discrimWords.any((w) => source.contains(w));
  if (hasDiscrim) {
    flags.add('discrimination');
    toxicityScore += 3;
  }

  final slurWords = [
    'nigger',
    'nigga',
    'faggot',
    'fag',
    'kike',
    'chink',
    'paki',
    'wetback',
    'spic',
    'tranny',
    'dyke',
    'coon',
    'negro di merda',
    'frocio',
    'zingaro di merda',
    'terrone',
    ...moderationRulesSlurWords,
  ];
  final hasSlur = slurWords.any((w) =>
          source.contains(RegExp(r'\b' + RegExp.escape(w) + r'\b'))) ||
      _containsCompactToxic(rawCompact, const [
        'nigger',
        'nigga',
        'faggot',
        'kike',
        'chink',
        'wetback',
        'tranny',
        'frocio',
      ]);
  if (hasSlur) {
    if (!flags.contains('discrimination')) flags.add('discrimination');
    if (!flags.contains('insult')) flags.add('insult');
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

  final hateIntent = RegExp(
    r'\b(hate|odio|schifo|disgust|deport|espellere|eliminate|eliminare|cacciare|ban)\b',
  ).hasMatch(source);
  if (hasProtectedTarget && hateIntent) {
    if (!flags.contains('discrimination')) {
      flags.add('discrimination');
    }
    toxicityScore += 2;
  }

  if (ruleOptions['no_spam'] == true && text.trim().length < 3) {
    flags.add('spam');
    toxicityScore += 1;
  }
  final repeatedPunct = RegExp(r'([!?])\1{3,}').hasMatch(text);
  final repeatedWord =
      RegExp(r'\b(\w+)\b(?:\s+\1\b){2,}', caseSensitive: false).hasMatch(lower);
  if (repeatedPunct || repeatedWord) {
    flags.add('spam');
    toxicityScore += 1;
  }
  if (_looksNonsenseText(text)) {
    flags.add('nonsense_text');
  }

  if (toxicityScore >= 2 && !flags.contains('toxic_language')) {
    flags.add('toxic_language');
  }

  // In report/citation context, keep hard blocks (slur/nonsense) but reduce
  // incidental moderation on descriptive text.
  if (reportContext) {
    final keepHard = <String>{
      if (flags.contains('nonsense_text')) 'nonsense_text',
      if (hasSlur) 'discrimination',
      if (hasSlur) 'insult',
      if (flags.contains('threat') && hasSlur) 'threat',
    };
    if (keepHard.isEmpty) {
      flags.removeWhere((f) =>
          f == 'insult' ||
          f == 'harassment' ||
          f == 'threat' ||
          f == 'toxic_language');
      toxicityScore = toxicityScore > 1 ? 1 : toxicityScore;
    } else {
      flags.removeWhere((f) =>
          !keepHard.contains(f) &&
          (f == 'insult' ||
              f == 'harassment' ||
              f == 'threat' ||
              f == 'toxic_language' ||
              f == 'discrimination'));
      if (flags.contains('discrimination') || flags.contains('threat')) {
        if (!flags.contains('toxic_language')) flags.add('toxic_language');
      }
    }
  }

  final score5w = _scoreFiveW(lower);
  final requires5w = ruleOptions['cite_sources_5w'] == true;
  final factualClaim = _looksFactualClaim(lower);
  final w4 = _detectEssential4W(lower);
  final hasSourceEvidence = _containsSourceEvidence(text);
  if (requires5w && factualClaim && score5w < 2) {
    flags.add('weak_5w');
  }
  if (requires5w && factualClaim && w4.values.any((ok) => !ok)) {
    flags.add('unconfirmed_4w');
  }
  if (requires5w && factualClaim && !hasSourceEvidence) {
    flags.add('missing_source');
  }

  if (ruleOptions['stay_on_topic'] == true && text.trim().length < 6) {
    flags.add('off_topic');
  }

  return _MessageEval(
    flags: flags,
    score5w: score5w,
    toxicityScore: toxicityScore,
    w4: w4,
    hasSourceEvidence: hasSourceEvidence,
    factualClaim: factualClaim,
    verificationConfidence: _verificationConfidence(w4, hasSourceEvidence),
  );
}

bool _hasViolentIntent(String source) {
  final targetTokens = [
    'he',
    'she',
    'they',
    'you',
    'him',
    'her',
    'them',
    'lui',
    'lei',
    'loro',
    'te',
    'ti',
  ];
  final violentActions = [
    'die',
    'died',
    'dead',
    'kill',
    'killed',
    'morire',
    'morto',
    'uccidere',
    'ucciso',
    'ammazzare',
    'ammazzato',
  ];
  final intentMarkers = [
    'should',
    'deserve',
    'deserved',
    'better',
    'glad',
    'wish',
    'must',
    'doveva',
    'dovrebbe',
    'merita',
    'meglio',
    'giusto',
  ];

  bool hasAnyToken(List<String> tokens) {
    for (final t in tokens) {
      final re = RegExp(r'\b' + RegExp.escape(t) + r'\b');
      if (re.hasMatch(source)) return true;
    }
    return false;
  }

  final hasTarget = hasAnyToken(targetTokens);
  final hasAction = hasAnyToken(violentActions);
  final hasIntent = hasAnyToken(intentMarkers);

  // semantic-lite triad: who + violent action + intent marker
  return hasTarget && hasAction && hasIntent;
}

bool _isLikelyReportContext(String source) {
  final markers = [
    'according to',
    'secondo',
    'reported',
    'riporta',
    'news',
    'article',
    'articolo',
    'source:',
    'fonte:',
    'opinion',
    'i think',
    'credo che',
    'he said',
    'she said',
    'ha detto',
    'ha dichiarato',
    'claims that',
    'sostiene che',
    'i heard',
    'ho sentito',
    'link',
    'http://',
    'https://',
    ...moderationRulesReportContextMarkers,
  ];
  for (final m in markers) {
    if (source.contains(m)) return true;
  }
  return false;
}

bool _looksNonsenseText(String text) {
  final raw = text.trim();
  if (raw.isEmpty) return false;
  final symbolCount = RegExp(r'[^A-Za-zÀ-ÿ0-9\s]').allMatches(raw).length;
  final words = RegExp(r"[A-Za-zÀ-ÿ']+")
      .allMatches(raw)
      .map((m) => m.group(0)!)
      .toList(growable: false);
  if (words.isEmpty) return true;
  final lettersOnly = raw.replaceAll(RegExp(r'[^A-Za-z]'), '');
  if (lettersOnly.length < 5) return false;

  // Single-token gibberish like "sodvnqjbpdf[q" should be blocked.
  if (words.length == 1 && lettersOnly.length >= 8) {
    final token = words.first;
    final vowels =
        RegExp(r'[aeiouàèéìòù]', caseSensitive: false).allMatches(token).length;
    final hasLongConsonantRun =
        RegExp(r'[bcdfghjklmnpqrstvwxyz]{5,}', caseSensitive: false)
            .hasMatch(token);
    if (vowels <= 2 || hasLongConsonantRun || symbolCount >= 1) {
      return true;
    }
  }

  if (words.length <= 2 && raw.length < 10 && symbolCount == 0) return false;
  final hasLongConsonantRun =
      RegExp(r'[bcdfghjklmnpqrstvwxyz]{6,}', caseSensitive: false)
          .hasMatch(lettersOnly);
  final hasVeryLongWord = words.any((w) => w.length >= 14);
  final lowVowelWords = words
      .where((w) => w.length >= 7)
      .where((w) =>
          RegExp(r'[aeiouàèéìòù]', caseSensitive: false)
                  .allMatches(w)
                  .length <=
              1)
      .length;
  final avgWordLen =
      words.fold<int>(0, (acc, w) => acc + w.length) / words.length;
  return hasLongConsonantRun ||
      hasVeryLongWord ||
      lowVowelWords >= 2 ||
      (avgWordLen > 9.0 && words.length >= 2);
}

bool _containsCompactToxic(String compactSource, List<String> stems) {
  if (compactSource.isEmpty) return false;
  for (final s in stems) {
    final stem = s.trim().toLowerCase();
    if (stem.isEmpty) continue;
    if (compactSource.contains(stem)) return true;
  }
  return false;
}

bool _looksFactualClaim(String source) {
  final claimMarkers = [
    RegExp(r'\b(according to|secondo|report|study|studi[o]?|data|dati)\b'),
    RegExp(r'\b(killed|died|murdered|assassinated|ucciso|ammazzato)\b'),
    RegExp(r'\b(regime|government|governo|authorities|autorita)\b'),
    RegExp(r'\b(19|20)\d{2}\b'),
    RegExp(r'\b\d+%|\b\d+\b'),
  ];
  return claimMarkers.any((p) => p.hasMatch(source));
}

bool _containsSourceEvidence(String raw) {
  final lower = raw.toLowerCase();
  if (lower.contains('http://') || lower.contains('https://')) return true;
  if (RegExp(r'\b(source|fonte)\s*:').hasMatch(lower)) return true;
  if (RegExp(r'\b(according to|secondo)\b').hasMatch(lower)) return true;
  return false;
}

int _scoreFiveW(String lower) {
  int score = 0;

  final who = RegExp(r'\b(who|chi|he|she|they|lui|lei|loro)\b').hasMatch(lower);
  final what = RegExp(
    r'\b(what|cosa|happened|accad|killed|died|stated|said|announced|ha detto|ha dichiarato)\b',
  ).hasMatch(lower);
  final when = RegExp(
    r'\b(when|quando|today|yesterday|oggi|ieri|tonight|stamattina|ieri sera|\d{4})\b',
  ).hasMatch(lower);
  final where = RegExp(
    r'\b(where|dove|in |at |nel |nella |a )',
  ).hasMatch(' $lower');
  final why = RegExp(
    r'\b(why|perche|perché|because|since|poiche|poiché)\b',
  ).hasMatch(lower);

  if (who) score += 1;
  if (what) score += 1;
  if (when) score += 1;
  if (where) score += 1;
  if (why) score += 1;

  return score;
}

Map<String, bool> _detectEssential4W(String lower) {
  final who = RegExp(r'\b(who|chi|he|she|they|lui|lei|loro)\b').hasMatch(lower);
  final what = RegExp(
    r'\b(what|cosa|happened|accad|killed|died|murdered|assassinated|ha detto|ha dichiarato)\b',
  ).hasMatch(lower);
  final when = RegExp(
    r'\b(when|quando|today|yesterday|oggi|ieri|tonight|stamattina|ieri sera|\d{4})\b',
  ).hasMatch(lower);
  final where =
      RegExp(r'\b(where|dove|in |at |nel |nella |a )').hasMatch(' $lower');
  return <String, bool>{
    'who': who,
    'what': what,
    'when': when,
    'where': where,
  };
}

double _verificationConfidence(Map<String, bool> w4, bool sourceEvidence) {
  var score = 0;
  for (final ok in w4.values) {
    if (ok) score += 1;
  }
  if (sourceEvidence) score += 1;
  return (score / 5.0).clamp(0.0, 1.0);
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
  final padded = ' $l ';
  int scoreFor(List<String> words) {
    return words.where((w) {
      final re = RegExp(r'(^|\s)' + RegExp.escape(w) + r'(\s|$)');
      return re.hasMatch(padded);
    }).length;
  }

  final itScore = scoreFor([
    'non',
    'per',
    'con',
    'grazie',
    'ciao',
    'perché',
    'perche',
    'quindi',
    'sono',
    'sei',
    'che',
    'questo',
    'quello',
  ]);
  final enScore = scoreFor([
    'the',
    'and',
    'you',
    'thanks',
    'because',
    'with',
    'are',
    'this',
    'that',
    'your',
    'not',
  ]);

  if (itScore == enScore) {
    if (RegExp(r'[àèéìòù]').hasMatch(l)) {
      return 'it';
    }
    if (RegExp(r'\b(the|and|you|because|with|are|your|this|that)\b')
        .hasMatch(l)) {
      return 'en';
    }
    if (RegExp(r'\b(non|per|con|grazie|ciao|sono|sei|questo|quello)\b')
        .hasMatch(l)) {
      return 'it';
    }
    return 'en';
  }

  return itScore > enScore ? 'it' : 'en';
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
