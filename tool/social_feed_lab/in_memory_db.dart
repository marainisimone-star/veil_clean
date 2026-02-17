import 'package:veil_clean/models/vetrina.dart';

import 'synthetic_data.dart';

class SocialFeedInMemoryDb {
  final List<Vetrina> _items = [];
  final List<SyntheticInteraction> _interactions = [];
  final Map<String, Set<String>> _relevantByUser = {};

  void seed(SyntheticDataset data) {
    _items
      ..clear()
      ..addAll(data.items);
    _interactions
      ..clear()
      ..addAll(data.interactions);
    _relevantByUser
      ..clear()
      ..addAll(data.relevantByUser);
  }

  List<Vetrina> allItems() => List<Vetrina>.from(_items);

  List<SyntheticInteraction> interactionsFor(String userId) =>
      _interactions.where((e) => e.userId == userId).toList(growable: false);

  Set<String> relevantFor(String userId) =>
      Set<String>.from(_relevantByUser[userId] ?? const <String>{});
}
