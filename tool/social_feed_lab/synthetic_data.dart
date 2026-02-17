import 'dart:math';

import 'package:veil_clean/models/vetrina.dart';

class SyntheticInteraction {
  SyntheticInteraction({
    required this.userId,
    required this.vetrinaId,
    required this.kind,
  });

  final String userId;
  final String vetrinaId;
  final String kind; // view | like | comment | share
}

class SyntheticDataset {
  SyntheticDataset({
    required this.users,
    required this.items,
    required this.interactions,
    required this.relevantByUser,
  });

  final List<String> users;
  final List<Vetrina> items;
  final List<SyntheticInteraction> interactions;
  final Map<String, Set<String>> relevantByUser;
}

class SocialFeedSyntheticGenerator {
  SocialFeedSyntheticGenerator({required this.seed}) : _random = Random(seed);

  final int seed;
  final Random _random;

  static const _tags = <String>[
    'news',
    'politics',
    'tech',
    'science',
    'sports',
    'photo',
    'video',
    'economy',
    'health',
    'culture',
  ];
  static const _types = <String>['photo', 'video', 'document', 'link', 'text'];

  SyntheticDataset generate({
    int usersCount = 40,
    int itemsCount = 260,
    int interactionsPerUser = 24,
  }) {
    final users = List<String>.generate(usersCount, (i) => 'u_${i + 1}');
    final items = List<Vetrina>.generate(itemsCount, (i) {
      final t1 = _tags[_random.nextInt(_tags.length)];
      final t2 = _tags[_random.nextInt(_tags.length)];
      final content = _types[_random.nextInt(_types.length)];
      final id = 'v_${i + 1}';
      return Vetrina(
        id: id,
        title: '$content $t1 bulletin $i',
        theme: t2,
        tags: [t1, t2],
        creatorId: users[_random.nextInt(users.length)],
        createdAt:
            DateTime.now().subtract(Duration(days: _random.nextInt(120))),
        visibility: 'public',
        status: 'active',
        coreRules: const ['be_civil', 'no_insults'],
        ruleOptions: const {
          'cite_sources_5w': true,
          'stay_on_topic': true,
          'no_spam': true,
        },
        guidelines: const [],
        quizEnabled: false,
        quizLink: null,
        rulesCoreVersion: 'v1',
        rulesCustom: const {},
        accessPolicy: const {},
        parentVetrinaId: null,
        counters: const {},
        ranking: {
          'finalScore30d': 55 + _random.nextInt(45),
        },
        coverTone: null,
        coverUrl: null,
      );
    });

    final interactions = <SyntheticInteraction>[];
    final relevantByUser = <String, Set<String>>{};

    for (final user in users) {
      final favoriteTag = _tags[_random.nextInt(_tags.length)];
      final favoriteType = _types[_random.nextInt(_types.length)];

      final likelyRelevant = items
          .where((v) =>
              v.tags.contains(favoriteTag) ||
              v.title.toLowerCase().contains(favoriteType))
          .map((v) => v.id)
          .take(25)
          .toSet();
      relevantByUser[user] = likelyRelevant;

      final pool = items.where((v) => likelyRelevant.contains(v.id)).toList();
      for (var i = 0; i < interactionsPerUser; i++) {
        final source =
            pool.isNotEmpty && _random.nextDouble() < 0.72 ? pool : items;
        final v = source[_random.nextInt(source.length)];
        interactions.add(
          SyntheticInteraction(
            userId: user,
            vetrinaId: v.id,
            kind: _pickKind(),
          ),
        );
      }
    }

    return SyntheticDataset(
      users: users,
      items: items,
      interactions: interactions,
      relevantByUser: relevantByUser,
    );
  }

  String _pickKind() {
    final r = _random.nextDouble();
    if (r < 0.56) return 'view';
    if (r < 0.78) return 'like';
    if (r < 0.93) return 'comment';
    return 'share';
  }
}
