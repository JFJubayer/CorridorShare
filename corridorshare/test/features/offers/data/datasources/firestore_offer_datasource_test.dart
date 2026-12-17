import 'package:corridorshare/core/errors/failure.dart';
import 'package:corridorshare/features/offers/data/datasources/firestore_offer_datasource.dart';
import 'package:corridorshare/features/offers/data/models/offer_dto.dart';
import 'package:flutter_test/flutter_test.dart';

import '../../../../support/transactional_fake_firestore.dart';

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
  late TransactionalFakeFirestore firestore;
  final DateTime now = DateTime(2026, 6, 15, 12);

  // One instance per device: they share nothing except the database.
  FirestoreOfferDataSource as(String uid) => FirestoreOfferDataSource(
        firestore: firestore,
        currentUserId: () => uid,
        clock: () => now,
      );

  Future<Map<String, dynamic>?> stored(String path) async =>
      (await firestore.doc(path).get()).data();

  /// Alice's parcel and Bob's trip, the two things an offer is about.
  Future<void> seedMarket({
    double weightKg = 2,
    String parcelStatus = 'open',
    double capacityKg = 5,
    double bookedKg = 0,
    String tripStatus = 'open',
  }) async {
    await firestore.doc('parcels/parcel-1').set(<String, dynamic>{
      'senderId': 'alice',
      'title': 'Documents',
      'weightKg': weightKg,
      'status': parcelStatus,
    });
    await firestore.doc('trips/trip-1').set(<String, dynamic>{
      'travellerId': 'bob',
      'capacityKg': capacityKg,
      'bookedKg': bookedKg,
      'status': tripStatus,
    });
  }

  /// An offer Bob has proposed, so that Alice's acceptance agrees the deal.
  Future<OfferDto> proposedByBob() => as('bob').createOffer(
        _draft().copyWith(status: 'pendingSender', lastCounterBy: 'bob'),
      );

  setUp(() => firestore = TransactionalFakeFirestore());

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
    await seedMarket();
    final created = await as('alice').createOffer(_draft());

    final again = await as('alice')
        .acceptOffer(created.id, acceptedByUserId: 'alice');
    expect(again.status, 'pendingTraveller');
    expect((await stored('parcels/parcel-1'))!['status'], 'open');
    expect(await stored('deliveries/${created.id}'), isNull);

    final agreed =
        await as('bob').acceptOffer(created.id, acceptedByUserId: 'bob');
    expect(agreed.status, 'accepted');
    expect((await as('alice').getOfferById(created.id)).status, 'accepted');
  });

  group('agreement', () {
    test('the traveller accepting last settles all four documents together',
        () async {
      await seedMarket();
      final created = await as('alice').createOffer(_draft());

      firestore.rule = (List<PendingWrite> writes) async {
        expect(
          writes.map((PendingWrite write) => write.reference.path),
          unorderedEquals(<String>[
            'offers/${created.id}',
            'parcels/parcel-1',
            'trips/trip-1',
            'deliveries/${created.id}',
          ]),
        );
      };
      final agreed = await as('bob').acceptOffer(created.id);

      expect(agreed.status, 'accepted');
      expect((await stored('offers/${created.id}'))!['status'], 'accepted');
      expect(await stored('parcels/parcel-1'), <String, dynamic>{
        'senderId': 'alice',
        'title': 'Documents',
        'weightKg': 2.0,
        'status': 'matched',
        'offerId': created.id,
        'tripId': 'trip-1',
      });
      expect(await stored('trips/trip-1'), <String, dynamic>{
        'travellerId': 'bob',
        'capacityKg': 5.0,
        'bookedKg': 2.0,
        'status': 'open',
        'lastBookedOfferId': created.id,
      });
      // The delivery starts untouched and holds no PIN.
      expect(await stored('deliveries/${created.id}'), <String, dynamic>{
        'id': created.id,
        'parcelId': 'parcel-1',
        'tripId': 'trip-1',
        'senderId': 'alice',
        'senderName': 'Alice',
        'travellerId': 'bob',
        'travellerName': 'Bob',
        'parcelTitle': 'Documents',
        'fromDistrict': 'Dhaka',
        'toDistrict': 'Sylhet',
        'agreedPrice': 300.0,
        'status': 'matched',
        'isDisputed': false,
        'pinAttempts': 0,
        'createdAt': now.toIso8601String(),
        'updatedAt': now.toIso8601String(),
      });
      expect(
        (await firestore
                .collection('deliveries/${created.id}/private')
                .get())
            .docs,
        isEmpty,
      );
    });

    test('the sender accepting last settles it too, and fills the trip',
        () async {
      await seedMarket(bookedKg: 3);
      final created = await proposedByBob();

      final agreed = await as('alice').acceptOffer(created.id);

      expect(agreed.status, 'accepted');
      expect((await stored('parcels/parcel-1'))!['status'], 'matched');
      final trip = (await stored('trips/trip-1'))!;
      expect(trip['bookedKg'], 5.0);
      expect(trip['status'], 'full');
      expect((await stored('deliveries/${created.id}'))!['senderId'], 'alice');
    });

    test('a parcel heavier than the room left is refused and nothing changes',
        () async {
      await seedMarket(bookedKg: 3.5);
      final created = await proposedByBob();

      await expectLater(
        as('alice').acceptOffer(created.id),
        throwsA(
          isA<ValidationFailure>().having(
            (ValidationFailure f) => f.message,
            'message',
            allOf(contains('2 kg'), contains('1.5 kg')),
          ),
        ),
      );

      expect((await stored('offers/${created.id}'))!['status'], 'pendingSender');
      expect((await stored('offers/${created.id}'))!['senderAccepted'], isFalse);
      expect((await stored('parcels/parcel-1'))!['status'], 'open');
      expect((await stored('trips/trip-1'))!['bookedKg'], 3.5);
      expect(await stored('deliveries/${created.id}'), isNull);
    });

    test('two parcels cannot both take the last of a trip', () async {
      await seedMarket(capacityKg: 3);
      await firestore.doc('parcels/parcel-2').set(<String, dynamic>{
        'senderId': 'alice',
        'weightKg': 2.0,
        'status': 'open',
      });
      final first = await as('alice').createOffer(_draft());
      final second =
          await as('alice').createOffer(_draft(parcelId: 'parcel-2'));

      await as('bob').acceptOffer(first.id);
      await expectLater(
        as('bob').acceptOffer(second.id),
        throwsA(isA<ValidationFailure>()),
      );

      expect((await stored('trips/trip-1'))!['bookedKg'], 2.0);
      expect((await stored('parcels/parcel-2'))!['status'], 'open');
      expect((await stored('offers/${second.id}'))!['status'], 'pendingTraveller');
    });

    test('a parcel or trip that is no longer open is refused, writing nothing',
        () async {
      final created = await as('alice').createOffer(_draft());
      Future<void> refused() async {
        await expectLater(
          as('bob').acceptOffer(created.id),
          throwsA(isA<ValidationFailure>()),
        );
        expect(
          (await stored('offers/${created.id}'))!['status'],
          'pendingTraveller',
        );
        expect(await stored('deliveries/${created.id}'), isNull);
      }

      // Neither exists.
      await refused();

      await seedMarket(parcelStatus: 'matched');
      await refused();
      expect((await stored('trips/trip-1'))!['bookedKg'], 0.0);

      await seedMarket(tripStatus: 'full');
      await refused();
      expect((await stored('parcels/parcel-1'))!['status'], 'open');

      await seedMarket(tripStatus: 'cancelled');
      await refused();

      await seedMarket();
      expect((await as('bob').acceptOffer(created.id)).status, 'accepted');
    });

    test('weights that are fractions fill a trip exactly', () async {
      await seedMarket(weightKg: 0.2, capacityKg: 0.3, bookedKg: 0.1);
      final created = await proposedByBob();

      await as('alice').acceptOffer(created.id);

      expect((await stored('trips/trip-1'))!['status'], 'full');
    });

    test('nobody can complete the agreement in the other person\'s name',
        () async {
      await seedMarket();
      final created = await as('alice').createOffer(_draft());

      await expectLater(
        as('alice').acceptOffer(created.id, acceptedByUserId: 'bob'),
        throwsA(isA<AuthFailure>()),
      );

      expect(
        (await stored('offers/${created.id}'))!['status'],
        'pendingTraveller',
      );
      expect((await stored('parcels/parcel-1'))!['status'], 'open');
    });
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
