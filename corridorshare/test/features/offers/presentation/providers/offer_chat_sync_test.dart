import 'package:corridorshare/features/auth/domain/entities/auth_user.dart';
import 'package:corridorshare/features/auth/presentation/providers/auth_providers.dart';
import 'package:corridorshare/features/chats/data/datasources/in_memory_chat_datasource.dart';
import 'package:corridorshare/features/chats/presentation/providers/chat_providers.dart';
import 'package:corridorshare/features/offers/data/datasources/in_memory_offer_datasource.dart';
import 'package:corridorshare/features/offers/domain/entities/offer.dart';
import 'package:corridorshare/features/offers/domain/entities/offer_status.dart';
import 'package:corridorshare/features/offers/presentation/providers/offer_providers.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  test(
      'creating an offer posts an initial chat message visible to both sender and receiver',
      () async {
    final offerDs = InMemoryOfferDataSource(seed: false);
    final chatDs = InMemoryChatDataSource(offerDataSource: offerDs, seed: false);

    final now = DateTime.now();
    final offer = Offer(
      id: 'offer-sync-1',
      parcelId: 'parcel-1',
      tripId: 'trip-1',
      senderId: 'sender-user',
      senderName: 'Nila Akter',
      travellerId: 'traveller-user',
      travellerName: 'Tanvir Ahmed',
      parcelTitle: 'Documents',
      fromDistrict: 'Dhaka',
      toDistrict: 'Sylhet',
      price: 450,
      status: OfferStatus.pendingSender,
      lastCounterBy: 'traveller-user',
      createdAt: now,
      updatedAt: now,
    );

    // 1. Traveller creates the offer
    final travellerContainer = ProviderContainer(
      overrides: <Override>[
        offerDataSourceProvider.overrideWithValue(offerDs),
        chatDataSourceProvider.overrideWithValue(chatDs),
        currentUserProvider.overrideWithValue(
          const AuthUser(
            id: 'traveller-user',
            phone: '+8801700000001',
            name: 'Tanvir Ahmed',
            verified: true,
            ratingAvg: 4.8,
          ),
        ),
      ],
    );
    addTearDown(travellerContainer.dispose);

    final created = await travellerContainer
        .read(offerActionControllerProvider.notifier)
        .createOffer(offer);
    expect(created?.id, offer.id);

    // Traveller sees initial message in chatbox and conversations list
    final travellerMsgs = await travellerContainer
        .read(chatMessagesStreamProvider(offer.id).future);
    expect(travellerMsgs, hasLength(1));
    expect(travellerMsgs.first.senderId, 'traveller-user');
    expect(travellerMsgs.first.text, contains('৳450'));
    expect(travellerMsgs.first.text, contains('Documents'));

    final travellerConvs =
        await travellerContainer.read(conversationsProvider.future);
    expect(travellerConvs.any((c) => c.offerId == offer.id), isTrue);

    // 2. Receiver (sender-user) opens their chats & chatbox
    final senderContainer = ProviderContainer(
      overrides: <Override>[
        offerDataSourceProvider.overrideWithValue(offerDs),
        chatDataSourceProvider.overrideWithValue(chatDs),
        currentUserProvider.overrideWithValue(
          const AuthUser(
            id: 'sender-user',
            phone: '+8801800000002',
            name: 'Nila Akter',
            verified: true,
            ratingAvg: 4.9,
          ),
        ),
      ],
    );
    addTearDown(senderContainer.dispose);

    final senderMsgs =
        await senderContainer.read(chatMessagesStreamProvider(offer.id).future);
    expect(senderMsgs, hasLength(1));
    expect(senderMsgs.first.senderId, 'traveller-user');
    expect(senderMsgs.first.text, contains('৳450'));

    final senderConvs =
        await senderContainer.read(conversationsProvider.future);
    expect(senderConvs.any((c) => c.offerId == offer.id), isTrue);
    expect(
      senderConvs.firstWhere((c) => c.offerId == offer.id).lastMessageText,
      contains('৳450'),
    );
  });
}
