import 'package:corridorshare/features/chats/domain/entities/chat_ids.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  test('direct id is the same whichever user starts the conversation', () {
    expect(ChatIds.direct('bob', 'alice'), ChatIds.direct('alice', 'bob'));
    expect(ChatIds.direct('bob', 'alice'), 'direct_alice_bob');
  });

  test('different pairs never share a direct id', () {
    expect(
      ChatIds.direct('alice', 'traveller'),
      isNot(ChatIds.direct('carol', 'traveller')),
    );
  });

  test('directCounterpart resolves the other user, including ids with underscores', () {
    final id = ChatIds.direct('user_a', 'user_b_2');
    expect(ChatIds.directCounterpart(id, 'user_a'), 'user_b_2');
    expect(ChatIds.directCounterpart(id, 'user_b_2'), 'user_a');
  });

  test('directCounterpart is null for outsiders and offer threads', () {
    expect(ChatIds.directCounterpart('direct_alice_bob', 'carol'), isNull);
    expect(ChatIds.directCounterpart('offer_123', 'alice'), isNull);
    expect(ChatIds.directCounterpart('direct_alice_bob', ''), isNull);
  });
}
