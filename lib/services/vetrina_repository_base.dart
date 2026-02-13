import '../models/vetrina.dart';
import '../models/vetrina_message.dart';
import '../models/vetrina_post.dart';

abstract class VetrinaRepositoryBase {
  Future<List<Vetrina>> fetchVetrine();
  Future<Vetrina?> getById(String id);
  Stream<List<VetrinaMessage>> watchMessages(String vetrinaId);
  Stream<List<VetrinaPost>> watchPosts(String vetrinaId);
  Future<String> addMessage({
    required String vetrinaId,
    required String text,
  });
  Future<String?> suggestCivilRewrite({required String text});
  Future<bool> promote(String vetrinaId);
  Future<bool> deleteVetrina(String vetrinaId);
  Future<bool> updateVetrina({
    required String vetrinaId,
    required String title,
    required List<String> tags,
    required String theme,
    String? coverTone,
    String? coverUrl,
    List<String> guidelines = const [],
    Map<String, bool> ruleOptions = const {},
  });
  Future<void> requestAccess(String vetrinaId);
}
