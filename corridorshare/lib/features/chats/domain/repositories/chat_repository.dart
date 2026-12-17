import 'package:corridorshare/core/utils/result.dart';
import 'package:corridorshare/features/chats/domain/entities/chat_conversation.dart';
import 'package:corridorshare/features/chats/domain/entities/chat_message.dart';

abstract class ChatRepository {
  Future<Result<ChatMessage>> sendMessage({
    required String offerId,
    required String senderId,
    required String senderName,
    required String text,
  });

  Stream<List<ChatMessage>> getMessagesStream(String offerId);

  Future<Result<List<ChatConversation>>> getConversations(String currentUserId);

  /// Live conversation list for [currentUserId], most recent first.
  Stream<List<ChatConversation>> watchConversations(String currentUserId);

  /// Resets the unread counter of [conversationId] for [userId].
  Future<Result<void>> markConversationRead({
    required String conversationId,
    required String userId,
  });

  Future<Result<void>> deleteConversation(String offerId);

  Future<Result<void>> deleteMessage({
    required String offerId,
    required String messageId,
  });
}
