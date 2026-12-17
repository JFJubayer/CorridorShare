import 'package:corridorshare/features/chats/domain/entities/chat_conversation.dart';
import 'package:corridorshare/features/chats/domain/repositories/chat_repository.dart';

class WatchConversations {
  const WatchConversations(this._repository);

  final ChatRepository _repository;

  Stream<List<ChatConversation>> call(String currentUserId) {
    return _repository.watchConversations(currentUserId);
  }
}
