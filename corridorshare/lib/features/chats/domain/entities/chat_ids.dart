/// Builds and parses conversation identifiers.
///
/// A conversation is either tied to an offer, in which case its id is the
/// offer id, or it is a direct one-to-one inquiry between two users.
class ChatIds {
  const ChatIds._();

  static const String directPrefix = 'direct_';

  /// Sender name used for automatic status messages such as "Deal agreed".
  static const String systemSenderName = 'System';

  /// Deterministic id for the direct conversation between two users.
  ///
  /// The same pair always maps to the same id regardless of who starts the
  /// conversation, and no third user shares it.
  static String direct(String userA, String userB) {
    final List<String> ids = <String>[userA, userB]..sort();
    return '$directPrefix${ids[0]}_${ids[1]}';
  }

  static bool isDirect(String conversationId) =>
      conversationId.startsWith(directPrefix);

  /// The other participant of a direct conversation, or `null` when
  /// [conversationId] is not a direct conversation that includes [userId].
  static String? directCounterpart(String conversationId, String userId) {
    if (!isDirect(conversationId) || userId.isEmpty) {
      return null;
    }
    final String pair = conversationId.substring(directPrefix.length);
    String other = '';
    if (pair.startsWith('${userId}_')) {
      other = pair.substring(userId.length + 1);
    } else if (pair.endsWith('_$userId')) {
      other = pair.substring(0, pair.length - userId.length - 1);
    }
    return other.isEmpty ? null : other;
  }
}
