/// The card pack lives in the app layer (its own sqlite file), so the assistant
/// cannot import it directly. This is the seam: the app registers an
/// implementation at startup and the assistant tools talk to it.
library;

abstract interface class CardPackBridge {
  /// One line per hit, already formatted for the model to read.
  String search(String query, {String type = 'all', int limit = 20});

  /// Full JSON of a single card or record, or null when it is gone.
  String? detail(String type, int id);

  /// create / update / delete. Returns a short message for the model.
  String write(Map<String, dynamic> input);

  /// Groups already in use, so the model can reuse one instead of inventing.
  List<String> groups();
}

abstract final class CardPackBridges {
  static CardPackBridge? current;

  static void register(CardPackBridge bridge) => current = bridge;
}
