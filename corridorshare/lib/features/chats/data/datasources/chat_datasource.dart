import 'package:corridorshare/features/chats/data/models/chat_message_dto.dart';
import 'package:corridorshare/features/chats/domain/entities/chat_conversation.dart';

/// Storage contract for conversations and their messages.
///
/// A conversation id is either an offer id or a direct id built with
/// `ChatIds.direct`. The `offerId` naming on messages is kept for
/// compatibility with existing data.
abstract class ChatDataSource {
  /// Sends [message]. Throws a `Failure` when the message could not be
  /// stored, so callers can tell the user it was not delivered.
  Future<ChatMessageDto> sendMessage(ChatMessageDto message);

  /// Live messages of a conversation, oldest first.
  Stream<List<ChatMessageDto>> getMessagesStream(String offerId);

  Future<List<ChatConversation>> getConversations(String currentUserId);

  /// Live conversation list for [currentUserId], most recent first.
  Stream<List<ChatConversation>> watchConversations(String currentUserId);

  /// Resets the unread counter of [conversationId] for [userId].
  Future<void> markConversationRead(String conversationId, String userId);

  /// Hides the conversation and its history for the current user only.
  Future<void> deleteConversation(String offerId);

  Future<void> deleteMessage(String offerId, String messageId);
}
