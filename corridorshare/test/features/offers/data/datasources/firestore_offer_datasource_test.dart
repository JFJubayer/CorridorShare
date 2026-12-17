import 'package:corridorshare/core/errors/failure.dart';
import 'package:corridorshare/features/offers/data/datasources/firestore_offer_datasource.dart';
import 'package:corridorshare/features/offers/data/models/offer_dto.dart';
import 'package:fake_cloud_firestore/fake_cloud_firestore.dart';
import 'package:flutter_test/flutter_test.dart';

OfferDto _draft({String parcelId = 'parcel-1'}) {
  final now = DateTime.now().toIso8601String();
  return OfferDto(
    id: 'offer_123',
    parcelId: parcelId,
    tripId: 'trip-1',
    senderId: 'alice',
    senderName: 'Alice',
    travellerId: 'bob',
    travellerName: 'Bob',
    parcelTitle: 'Documents',
    fromDistrict: 'Dhaka',
    toDistrict: 'Sylhet',
    price: 300,
    status: 'pendingTraveller',
    lastCounterBy: 'alice',
    createdAt: now,
    updatedAt: now,
  );
}

void main() {
  late FakeFirebaseFirestore firestore;

  // One instance per device: they share nothing except the database.
  FirestoreOfferDataSource as(String uid) =>
      FirestoreOfferDataSource(firestore: firestore, currentUserId: () => uid);

  setUp(() => firestore = FakeFirebaseFirestore());

  test('created offers get a server id and are visible to both parties only',
      () async {
    final created = await as('alice').createOffer(_draft());

    expect(created.id, isNot('offer_123'));
    expect(created.senderAccepted, isTrue);
    expect(created.travellerAccepted, isFalse);
    expect((await as('bob').getOffersForUser('bob')).single.id, created.id);
    expect(await as('carol').getOffersForUser('carol'), isEmpty);
  });

  test('a counter-offer made on one device is seen on the other', () async {
    final created = await as('alice').createOffer(_draft());

    await as('bob').counterOffer(
      offerId: created.id,
      newPrice: 450,
      counterByUserId: 'bob',
    );

    final seenByAlice = await as('alice').getOfferById(created.id);
    expect(seenByAlice.price, 450);
    expect(seenByAlice.status, 'pendingSender');
    expect(seenByAlice.senderAccepted, isFalse);
    expect(seenByAlice.travellerAccepted, isTrue);
  });

  test('the deal is agreed only once both sides have accepted', () async {
    final created = await as('alice').createOffer(_draft());

    final again = await as('alice')
        .acceptOffer(created.id, acceptedByUserId: 'alice');
    expect(again.status, 'pendingTraveller');

    final agreed =
        await as('bob').acceptOffer(created.id, acceptedByUserId: 'bob');
    expect(agreed.status, 'accepted');
    expect((await as('alice').getOfferById(created.id)).status, 'accepted');
  });

  test('outsiders cannot accept or counter', () async {
    final created = await as('alice').createOffer(_draft());

    await expectLater(
      as('carol').acceptOffer(created.id, acceptedByUserId: 'carol'),
      throwsA(isA<AuthFailure>()),
    );
    await expectLater(
      as('carol').counterOffer(
        offerId: created.id,
        newPrice: 1,
        counterByUserId: 'carol',
      ),
      throwsA(isA<AuthFailure>()),
    );
    expect((await as('bob').getOfferById(created.id)).price, 300);
  });

  test('a closed offer cannot be changed again', () async {
    final created = await as('alice').createOffer(_draft());
    await as('bob').rejectOffer(created.id);

    await expectLater(
      as('alice').counterOffer(
        offerId: created.id,
        newPrice: 500,
        counterByUserId: 'alice',
      ),
      throwsA(isA<ValidationFailure>()),
    );
    await expectLater(
      as('bob').acceptOffer(created.id, acceptedByUserId: 'bob'),
      throwsA(isA<ValidationFailure>()),
    );
  });

  test('offers for a parcel exclude rejected ones and other parcels',
      () async {
    final keep = await as('alice').createOffer(_draft());
    final rejected = await as('alice').createOffer(_draft());
    await as('alice').createOffer(_draft(parcelId: 'parcel-2'));
    await as('bob').rejectOffer(rejected.id);

    final offers = await as('alice').getOffersForParcel('parcel-1');
    expect(offers.map((o) => o.id), <String>[keep.id]);
  });

  test('a missing offer and self-dealing are reported', () async {
    await expectLater(
      as('alice').getOfferById('nope'),
      throwsA(isA<NotFoundFailure>()),
    );
    await expectLater(
      as('alice').createOffer(_draft().copyWith(travellerId: 'alice')),
      throwsA(isA<ValidationFailure>()),
    );
  });
}
