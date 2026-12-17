import 'package:cloud_firestore/cloud_firestore.dart';
import 'package:corridorshare/core/errors/failure.dart';
import 'package:corridorshare/features/delivery/data/datasources/firestore_delivery_datasource.dart';
import 'package:corridorshare/features/delivery/data/models/delivery_dto.dart';
import 'package:fake_cloud_firestore/fake_cloud_firestore.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:mock_exceptions/mock_exceptions.dart';

final DateTime _createdAt = DateTime(2026, 6, 15, 10);

/// A delivery as it is built from an accepted offer between Alice (sender)
/// and Bob (traveller); its id is the offer id.
DeliveryDto _delivery({
  String id = 'offer-1',
  String parcelId = 'parcel-1',
  String sender = 'alice',
  String traveller = 'bob',
}) {
  return DeliveryDto(
    id: id,
    parcelId: parcelId,
    tripId: 'trip-1',
    senderId: sender,
    senderName: 'Sender',
    travellerId: traveller,
    travellerName: 'Traveller',
    parcelTitle: 'Documents',
    fromDistrict: 'Dhaka',
    toDistrict: 'Sylhet',
    agreedPrice: 450,
    status: 'matched',
    verificationPin: '4192',
    createdAt: _createdAt.toIso8601String(),
    updatedAt: _createdAt.toIso8601String(),
  );
}

void main() {
  late FakeFirebaseFirestore firestore;
  late DateTime now;

  // One instance per device: they share nothing except the database.
  FirestoreDeliveryDataSource as(String uid) => FirestoreDeliveryDataSource(
        firestore: firestore,
        currentUserId: () => uid,
        clock: () => now,
      );

  setUp(() {
    firestore = FakeFirebaseFirestore();
    now = DateTime(2026, 6, 15, 12);
  });

  test('a delivery keeps the offer id and is visible to both parties only',
      () async {
    final created = await as('alice').createDelivery(_delivery());

    expect(created, _delivery());
    expect(await as('bob').getDeliveryById('offer-1'), created);
    expect(await as('bob').getDeliveriesForUser('bob'), <DeliveryDto>[created]);
    expect(await as('bob').getDeliveryByParcelId('parcel-1'), created);

    expect(await as('carol').getDeliveriesForUser('carol'), isEmpty);
    await expectLater(
      as('carol').getDeliveryByParcelId('parcel-1'),
      throwsA(isA<NotFoundFailure>()),
    );
  });

  test('creating the same delivery again does not reset its progress',
      () async {
    await as('alice').createDelivery(_delivery());
    await as('bob').confirmPickup(
      deliveryId: 'offer-1',
      photoUrl: 'https://example.test/pickup.jpg',
    );

    final again = await as('bob').createDelivery(_delivery());

    expect(again.status, 'inTransit');
    expect((await as('alice').getDeliveryById('offer-1')).status, 'inTransit');
  });

  test('only the sender or traveller can create a delivery', () async {
    await expectLater(
      as('carol').createDelivery(_delivery()),
      throwsA(isA<AuthFailure>()),
    );
    await expectLater(
      as('').createDelivery(_delivery()),
      throwsA(isA<AuthFailure>()),
    );
    expect((await firestore.collection('deliveries').get()).docs, isEmpty);
  });

  test('deliveries for a user are merged and most recently changed first',
      () async {
    await as('alice').createDelivery(_delivery());
    await as('bob').createDelivery(
      _delivery(
        id: 'offer-2',
        parcelId: 'parcel-2',
        sender: 'bob',
        traveller: 'dave',
      ),
    );
    await as('dave').createDelivery(
      _delivery(
        id: 'offer-3',
        parcelId: 'parcel-3',
        sender: 'erin',
        traveller: 'dave',
      ),
    );
    await as('bob').confirmPickup(deliveryId: 'offer-1', photoUrl: 'p');

    final bobs = await as('bob').getDeliveriesForUser('bob');
    expect(bobs.map((d) => d.id), <String>['offer-1', 'offer-2']);

    final all = await as('admin').getAllDeliveries();
    expect(
      all.map((d) => d.id),
      unorderedEquals(<String>['offer-1', 'offer-2', 'offer-3']),
    );
  });

  test('pickup then PIN handover completes the delivery for both parties',
      () async {
    await as('alice').createDelivery(_delivery());

    final pickedUp = await as('bob').confirmPickup(
      deliveryId: 'offer-1',
      photoUrl: 'https://example.test/pickup.jpg',
      notes: 'Sealed envelope',
    );
    expect(pickedUp.status, 'inTransit');
    expect(pickedUp.pickedUpAt, now.toIso8601String());

    final seenByAlice = await as('alice').getDeliveryById('offer-1');
    expect(seenByAlice, pickedUp);
    expect(seenByAlice.pickupPhotoUrl, 'https://example.test/pickup.jpg');
    expect(seenByAlice.pickupNotes, 'Sealed envelope');

    await expectLater(
      as('bob').verifyDelivery(deliveryId: 'offer-1', inputPin: '0000'),
      throwsA(isA<ValidationFailure>()),
    );
    expect((await as('alice').getDeliveryById('offer-1')).status, 'inTransit');

    now = DateTime(2026, 6, 16, 9);
    final delivered = await as('bob').verifyDelivery(
      deliveryId: 'offer-1',
      inputPin: '4192',
    );
    expect(delivered.status, 'delivered');
    expect(delivered.deliveredAt, now.toIso8601String());
    expect(await as('alice').getDeliveryById('offer-1'), delivered);
  });

  test('steps cannot be skipped, repeated or undone', () async {
    await as('alice').createDelivery(_delivery());

    // Not picked up yet.
    await expectLater(
      as('bob').verifyDelivery(deliveryId: 'offer-1', inputPin: '4192'),
      throwsA(isA<ValidationFailure>()),
    );

    await as('bob').confirmPickup(deliveryId: 'offer-1', photoUrl: 'first');
    await expectLater(
      as('bob').confirmPickup(deliveryId: 'offer-1', photoUrl: 'second'),
      throwsA(isA<ValidationFailure>()),
    );

    await as('bob').verifyDelivery(deliveryId: 'offer-1', inputPin: '4192');
    await expectLater(
      as('alice').reportDispute(
        deliveryId: 'offer-1',
        reason: 'Too late',
        reporterId: 'alice',
      ),
      throwsA(isA<ValidationFailure>()),
    );

    final stored = await as('alice').getDeliveryById('offer-1');
    expect(stored.status, 'delivered');
    expect(stored.pickupPhotoUrl, 'first');
    expect(stored.isDisputed, isFalse);
  });

  test('a dispute is recorded for both parties and can be closed by PIN',
      () async {
    await as('alice').createDelivery(_delivery());
    await as('bob').confirmPickup(deliveryId: 'offer-1', photoUrl: 'p');

    await as('alice').reportDispute(
      deliveryId: 'offer-1',
      reason: 'Damaged: box was open',
      reporterId: 'alice',
    );

    final seenByBob = await as('bob').getDeliveryById('offer-1');
    expect(seenByBob.status, 'disputed');
    expect(seenByBob.isDisputed, isTrue);
    expect(seenByBob.disputeReason, 'Damaged: box was open');
    expect(seenByBob.disputedBy, 'alice');
    expect(seenByBob.disputedAt, now.toIso8601String());

    // How an admin resolves a dispute today.
    final resolved = await as('admin').verifyDelivery(
      deliveryId: 'offer-1',
      inputPin: '4192',
    );
    expect(resolved.status, 'delivered');
  });

  test('a missing delivery is reported and is not created by an update',
      () async {
    await expectLater(
      as('alice').getDeliveryById('nope'),
      throwsA(isA<NotFoundFailure>()),
    );
    await expectLater(
      as('bob').confirmPickup(deliveryId: 'nope', photoUrl: 'p'),
      throwsA(isA<NotFoundFailure>()),
    );
    await expectLater(
      as('alice').reportDispute(
        deliveryId: 'nope',
        reason: 'Lost',
        reporterId: 'alice',
      ),
      throwsA(isA<NotFoundFailure>()),
    );
    expect((await firestore.collection('deliveries').get()).docs, isEmpty);
  });

  test('server errors are reported instead of looking like success',
      () async {
    whenCalling(Invocation.method(#set, null))
        .on(firestore.doc('deliveries/offer-denied'))
        .thenThrow(
          FirebaseException(plugin: 'firestore', code: 'permission-denied'),
        );
    await expectLater(
      as('alice').createDelivery(_delivery(id: 'offer-denied')),
      throwsA(isA<AuthFailure>()),
    );

    await as('alice').createDelivery(_delivery());
    whenCalling(Invocation.method(#get, null))
        .on(firestore.doc('deliveries/offer-1'))
        .thenThrow(
          FirebaseException(plugin: 'firestore', code: 'permission-denied'),
        );
    // What anyone but an admin gets from the security rules.
    await expectLater(
      as('alice').getAllDeliveries(),
      throwsA(isA<AuthFailure>()),
    );
    await expectLater(
      as('alice').getDeliveriesForUser('alice'),
      throwsA(isA<AuthFailure>()),
    );
    await expectLater(
      as('bob').confirmPickup(deliveryId: 'offer-1', photoUrl: 'p'),
      throwsA(isA<AuthFailure>()),
    );
  });
}
