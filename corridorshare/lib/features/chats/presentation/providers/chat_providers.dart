import 'package:corridorshare/core/di/injection.dart';
import 'package:corridorshare/features/auth/presentation/providers/auth_providers.dart';
import 'package:corridorshare/features/chats/domain/entities/chat_conversation.dart';
import 'package:corridorshare/features/chats/domain/entities/chat_message.dart';
import 'package:corridorshare/features/chats/domain/usecases/get_conversations.dart';
import 'package:corridorshare/features/chats/domain/usecases/get_messages_stream.dart';
import 'package:corridorshare/features/chats/domain/usecases/send_message.dart';
import 'package:corridorshare/features/chats/domain/usecases/watch_conversations.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

export 'package:corridorshare/core/di/injection.dart'
    show chatDataSourceProvider, chatRepositoryProvider;

final sendMessageUseCaseProvider = Provider<SendMessage>((ref) {
  return SendMessage(ref.watch(chatRepositoryProvider));
});

final getMessagesStreamUseCaseProvider = Provider<GetMessagesStream>((ref) {
  return GetMessagesStream(ref.watch(chatRepositoryProvider));
});

final getConversationsUseCaseProvider = Provider<GetConversations>((ref) {
  return GetConversations(ref.watch(chatRepositoryProvider));
});

final watchConversationsUseCaseProvider = Provider<WatchConversations>((ref) {
  return WatchConversations(ref.watch(chatRepositoryProvider));
});

/// Live stream of messages for a given offerId.
final chatMessagesStreamProvider =
    StreamProvider.family<List<ChatMessage>, String>((ref, offerId) {
  final useCase = ref.watch(getMessagesStreamUseCaseProvider);
  return useCase(offerId);
});

/// Live list of conversations for the current user.
final conversationsProvider = StreamProvider<List<ChatConversation>>((ref) {
  final userId = ref.watch(
    currentUserProvider.select((user) => user?.id),
  );
  if (userId == null || userId.isEmpty) {
    return Stream<List<ChatConversation>>.value(const <ChatConversation>[]);
  }
  return ref.watch(watchConversationsUseCaseProvider)(userId);
});

/// Message sender state notifier.
class ChatSendState {
  const ChatSendState({
    this.isSending = false,
    this.errorMessage,
  });

  final bool isSending;
  final String? errorMessage;
}

class ChatSendController extends StateNotifier<ChatSendState> {
  ChatSendController(this._sendMessage, this._ref)
      : super(const ChatSendState());

  final SendMessage _sendMessage;
  final Ref _ref;

  Future<bool> send({
    required String offerId,
    required String text,
  }) async {
    state = const ChatSendState(isSending: true);
    final currentUser = _ref.read(currentUserProvider);
    final senderId = currentUser?.id ?? '';
    final senderName = currentUser != null && currentUser.name.isNotEmpty
        ? currentUser.name
        : (currentUser != null && currentUser.email.isNotEmpty
            ? currentUser.email.split('@').first
            : 'User');

    final result = await _sendMessage(
      offerId: offerId,
      senderId: senderId,
      senderName: senderName,
      text: text,
    );

    return result.fold(
      (sent) {
        if (mounted) {
          state = const ChatSendState(isSending: false);
        }
        _ref.invalidate(conversationsProvider);
        return true;
      },
      (failure) {
        if (mounted) {
          state = ChatSendState(
            isSending: false,
            errorMessage: failure.message,
          );
        }
        return false;
      },
    );
  }

  /// Clears the unread badge of [offerId] for the signed-in user.
  Future<void> markRead(String offerId) async {
    final userId = _ref.read(currentUserProvider)?.id;
    if (userId == null || userId.isEmpty) return;

    final conversations = _ref.read(conversationsProvider).asData?.value;
    if (conversations != null) {
      final unread = conversations
          .where((c) => c.offerId == offerId)
          .fold<int>(0, (sum, c) => sum + c.unreadCount);
      if (unread == 0) return;
    }
    await _ref.read(chatRepositoryProvider).markConversationRead(
          conversationId: offerId,
          userId: userId,
        );
  }

  Future<bool> deleteConversation(String offerId) async {
    final result = await _ref.read(chatRepositoryProvider).deleteConversation(offerId);
    return result.fold(
      (_) {
        _ref.invalidate(conversationsProvider);
        _ref.invalidate(chatMessagesStreamProvider(offerId));
        return true;
      },
      (failure) {
        if (mounted) {
          state = ChatSendState(
            isSending: false,
            errorMessage: failure.message,
          );
        }
        return false;
      },
    );
  }

  Future<bool> deleteMessage({
    required String offerId,
    required String messageId,
  }) async {
    final result = await _ref.read(chatRepositoryProvider).deleteMessage(
          offerId: offerId,
          messageId: messageId,
        );
    return result.fold(
      (_) {
        _ref.invalidate(conversationsProvider);
        return true;
      },
      (failure) {
        if (mounted) {
          state = ChatSendState(
            isSending: false,
            errorMessage: failure.message,
          );
        }
        return false;
      },
    );
  }
}

final chatSendControllerProvider =
    StateNotifierProvider.autoDispose<ChatSendController, ChatSendState>((ref) {
  return ChatSendController(ref.watch(sendMessageUseCaseProvider), ref);
});
