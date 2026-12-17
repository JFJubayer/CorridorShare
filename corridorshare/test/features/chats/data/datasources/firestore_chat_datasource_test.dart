import 'package:cloud_firestore/cloud_firestore.dart';
import 'package:corridorshare/core/errors/failure.dart';
import 'package:corridorshare/features/chats/data/datasources/firestore_chat_datasource.dart';
import 'package:corridorshare/features/chats/data/models/chat_message_dto.dart';
import 'package:corridorshare/features/chats/domain/entities/chat_conversation.dart';
import 'package:corridorshare/features/chats/domain/entities/chat_ids.dart';
import 'package:corridorshare/features/offers/data/datasources/in_memory_offer_datasource.dart';
import 'package:corridorshare/features/offers/data/models/offer_dto.dart';
import 'package:fake_cloud_firestore/fake_cloud_firestore.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:mock_exceptions/mock_exceptions.dart';

OfferDto _offer({
  String id = 'offer-a',
  String sender = 'alice',
  String traveller = 'bob',
  String status = 'proposed',
}) {
  final now = DateTime.now().toIso8601String();
  return OfferDto(
    id: id,
    parcelId: 'parcel-1',
    tripId: 'trip-1',
    senderId: sender,
    senderName: 'Alice Sender',
    travellerId: traveller,
    travellerName: 'Bob Traveller',
    parcelTitle: 'Documents',
    fromDistrict: 'Dhaka',
    toDistrict: 'Sylhet',
    price: 300,
    status: status,
    lastCounterBy: sender,
    createdAt: now,
    updatedAt: now,
  );
}

ChatMessageDto _message(String conversationId, String from, String text) {
  return ChatMessageDto(
    id: '',
    offerId: conversationId,
    senderId: from,
    senderName: 'Name of $from',
    text: text,
    createdAt: DateTime.now().toIso8601String(),
  );
}

Future<void> _settle() =>
    Future<void>.delayed(const Duration(milliseconds: 30));

void main() {
  late FakeFirebaseFirestore firestore;
  late InMemoryOfferDataSource offers;

  FirestoreChatDataSource as(String uid) => FirestoreChatDataSource(
        firestore: firestore,
        offerDataSource: offers,
        currentUserId: () => uid,
      );

  Future<List<String>> texts(FirestoreChatDataSource ds, String id) async {
    final messages = await ds.getMessagesStream(id).first;
    return messages.map((m) => m.text).toList();
  }

  ChatConversation only(List<ChatConversation> list) {
    expect(list, hasLength(1));
    return list.single;
  }

  setUp(() {
    firestore = FakeFirebaseFirestore();
    offers = InMemoryOfferDataSource(initialOffers: <OfferDto>[_offer()]);
  });

  group('offer threads', () {
    test('first message creates the thread for both parties only', () async {
      await as('alice').sendMessage(_message('offer-a', 'alice', 'Hello Bob'));

      final doc = await firestore.doc('conversations/offer-a').get();
      expect(doc.data()!['participants'], <String>['alice', 'bob']);
      expect(doc.data()!['kind'], 'offer');

      final forBob = only(await as('bob').getConversations('bob'));
      expect(forBob.counterpartName, 'Alice Sender');
      expect(forBob.parcelTitle, 'Documents');
      expect(forBob.lastMessageText, 'Hello Bob');
      expect(forBob.unreadCount, 1);

      expect(only(await as('alice').getConversations('alice')).unreadCount, 0);
      expect(await as('carol').getConversations('carol'), isEmpty);
    });

    test('a user who is not in the offer cannot start or join its thread',
        () async {
      await expectLater(
        as('carol').sendMessage(_message('offer-a', 'carol', 'let me in')),
        throwsA(isA<AuthFailure>()),
      );

      await as('alice').sendMessage(_message('offer-a', 'alice', 'Hello Bob'));
      await expectLater(
        as('carol').sendMessage(_message('offer-a', 'carol', 'let me in')),
        throwsA(isA<AuthFailure>()),
      );
      expect(await texts(as('bob'), 'offer-a'), <String>['Hello Bob']);
    });

    test('offers without messages still appear, tagged by offer status',
        () async {
      offers = InMemoryOfferDataSource(
        initialOffers: <OfferDto>[
          _offer(),
          _offer(id: 'offer-b', status: 'accepted'),
          _offer(id: 'offer-c', status: 'rejected'),
        ],
      );
      final list = await as('alice').getConversations('alice');
      final tags = <String, String?>{
        for (final c in list) c.offerId: c.customTag,
      };
      expect(tags, <String, String?>{
        'offer-a': 'Pending',
        'offer-b': 'Agreed',
        'offer-c': 'Closed',
      });
    });
  });

  test('the list tag follows the offer as soon as a status message arrives',
      () async {
    final bob = as('bob');
    await as('alice').sendMessage(_message('offer-a', 'alice', 'Hello Bob'));
    expect(only(await bob.getConversations('bob')).customTag, 'Pending');

    await offers.acceptOffer('offer-a', acceptedByUserId: 'alice');
    await offers.acceptOffer('offer-a', acceptedByUserId: 'bob');
    await as('alice').sendMessage(
      ChatMessageDto(
        id: '',
        offerId: 'offer-a',
        senderId: 'alice',
        senderName: ChatIds.systemSenderName,
        text: 'Deal agreed!',
        createdAt: DateTime.now().toIso8601String(),
      ),
    );

    expect(only(await bob.getConversations('bob')).customTag, 'Agreed');
    // A status message must not replace a participant's display name.
    final doc = await firestore.doc('conversations/offer-a').get();
    expect(doc.data()!['participantNames']['alice'], 'Alice Sender');
  });

  group('direct threads', () {
    setUp(() {
      offers = InMemoryOfferDataSource(initialOffers: <OfferDto>[]);
    });

    test('two senders messaging the same traveller get separate threads',
        () async {
      final aliceThread = ChatIds.direct('alice', 'traveller');
      final carolThread = ChatIds.direct('carol', 'traveller');

      await as('alice')
          .sendMessage(_message(aliceThread, 'alice', 'from alice'));
      await as('carol')
          .sendMessage(_message(carolThread, 'carol', 'from carol'));

      expect(await texts(as('alice'), aliceThread), <String>['from alice']);
      expect(await texts(as('carol'), carolThread), <String>['from carol']);

      final forTraveller = await as('traveller').getConversations('traveller');
      expect(
        forTraveller.map((c) => c.counterpartId).toSet(),
        <String>{'alice', 'carol'},
      );
      expect(only(await as('alice').getConversations('alice')).counterpartId,
          'traveller');
    });

    test('counterpart name comes from their profile before they reply',
        () async {
      await firestore.doc('users/traveller').set(<String, dynamic>{
        'name': 'Rahim Ahmed',
        'verified': true,
      });
      final thread = ChatIds.direct('alice', 'traveller');
      await as('alice').sendMessage(_message(thread, 'alice', 'hi'));

      final conversation = only(await as('alice').getConversations('alice'));
      expect(conversation.counterpartName, 'Rahim Ahmed');
      expect(conversation.isVerified, isTrue);
      expect(conversation.customTag, 'Direct');
    });

    test('a thread cannot be started by someone outside the pair', () async {
      await expectLater(
        as('carol').sendMessage(
          _message(ChatIds.direct('alice', 'bob'), 'carol', 'hi'),
        ),
        throwsA(isA<ValidationFailure>()),
      );
    });
  });

  group('live updates', () {
    test('messages stream is empty for a new chat, then delivers in order',
        () async {
      final seen = <List<String>>[];
      final sub = as('bob').getMessagesStream('offer-a').listen(
            (messages) => seen.add(messages.map((m) => m.text).toList()),
          );
      await _settle();
      expect(seen.last, isEmpty);

      await as('alice').sendMessage(_message('offer-a', 'alice', 'one'));
      await _settle();
      await as('bob').sendMessage(_message('offer-a', 'bob', 'two'));
      await _settle();

      expect(seen.last, <String>['one', 'two']);
      await sub.cancel();
    });

    test('conversation list updates when a message arrives', () async {
      final previews = <List<String>>[];
      final sub = as('bob').watchConversations('bob').listen(
            (list) => previews.add(
              list.map((c) => '${c.lastMessageText}|${c.unreadCount}').toList(),
            ),
          );
      await _settle();

      await as('alice').sendMessage(_message('offer-a', 'alice', 'first'));
      await _settle();
      await as('alice').sendMessage(_message('offer-a', 'alice', 'second'));
      await _settle();

      expect(previews.last, <String>['second|2']);
      await sub.cancel();
    });
  });

  group('unread and clearing', () {
    test('markConversationRead resets only the reader counter', () async {
      await as('alice').sendMessage(_message('offer-a', 'alice', 'one'));
      await as('bob').sendMessage(_message('offer-a', 'bob', 'two'));

      await as('bob').markConversationRead('offer-a', 'bob');

      expect(only(await as('bob').getConversations('bob')).unreadCount, 0);
      expect(only(await as('alice').getConversations('alice')).unreadCount, 1);
    });

    test('markConversationRead is a no-op before the chat has started',
        () async {
      await as('bob').markConversationRead('offer-a', 'bob');
      expect((await firestore.doc('conversations/offer-a').get()).exists,
          isFalse);
    });

    test('deleting a chat hides it for that user only, until a new message',
        () async {
      await as('alice').sendMessage(_message('offer-a', 'alice', 'old'));
      await _settle();

      await as('bob').deleteConversation('offer-a');
      await _settle();

      expect(await as('bob').getConversations('bob'), isEmpty);
      expect(await texts(as('bob'), 'offer-a'), isEmpty);
      expect(await texts(as('alice'), 'offer-a'), <String>['old']);

      await as('alice').sendMessage(_message('offer-a', 'alice', 'new'));
      await _settle();

      expect(only(await as('bob').getConversations('bob')).lastMessageText,
          'new');
      expect(await texts(as('bob'), 'offer-a'), <String>['new']);
      expect(await texts(as('alice'), 'offer-a'), <String>['old', 'new']);
    });

    test('deleting the latest message replaces the list preview', () async {
      await as('alice').sendMessage(_message('offer-a', 'alice', 'keep'));
      final sent =
          await as('alice').sendMessage(_message('offer-a', 'alice', 'oops'));

      await as('alice').deleteMessage('offer-a', sent.id);

      expect(await texts(as('bob'), 'offer-a'), <String>['keep']);
      expect(only(await as('bob').getConversations('bob')).lastMessageText,
          'Message deleted');
    });
  });

  group('failures are reported', () {
    test('a rejected write surfaces as a Failure instead of succeeding',
        () async {
      whenCalling(Invocation.method(#get, null))
          .on(firestore.doc('conversations/offer-a'))
          .thenThrow(
            FirebaseException(plugin: 'firestore', code: 'permission-denied'),
          );

      await expectLater(
        as('alice').sendMessage(_message('offer-a', 'alice', 'hi')),
        throwsA(isA<AuthFailure>()),
      );
    });

    test('empty and oversized messages are rejected before any write',
        () async {
      await expectLater(
        as('alice').sendMessage(_message('offer-a', 'alice', '   ')),
        throwsA(isA<ValidationFailure>()),
      );
      await expectLater(
        as('alice').sendMessage(
          _message(
            'offer-a',
            'alice',
            'x' * (FirestoreChatDataSource.maxMessageLength + 1),
          ),
        ),
        throwsA(isA<ValidationFailure>()),
      );
      expect((await firestore.doc('conversations/offer-a').get()).exists,
          isFalse);
    });
  });
}
