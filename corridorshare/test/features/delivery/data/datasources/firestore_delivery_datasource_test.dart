import 'dart:math';

import 'package:cloud_firestore/cloud_firestore.dart';
import 'package:corridorshare/core/errors/failure.dart';
import 'package:corridorshare/features/delivery/data/datasources/firestore_delivery_datasource.dart';
import 'package:corridorshare/features/delivery/data/models/delivery_dto.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:mock_exceptions/mock_exceptions.dart';

import '../../../../support/transactional_fake_firestore.dart';

final DateTime _createdAt = DateTime(2026, 6, 15, 10);

/// A delivery as it is built from an accepted offer between Alice (sender)
/// and Bob (traveller); its id is the offer id. The PIN is what a caller that
/// does not know better passes in; it must never be stored.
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

/// The part of firestore.rules that guards a hand-over, which the fake
/// database cannot run: a PIN can only be tried once the sender's PIN exists,
/// and a delivery in transit becomes delivered only if the PIN recorded on it
/// is the sender's. (rules-test/ runs the real rules.)
Future<void> _handoverRules(List<PendingWrite> writes) async {
  for (final PendingWrite write in writes) {
    if (!write.isUpdate || write.reference.parent.id != 'deliveries') {
      continue;
    }
    final Map<String, dynamic> stored =
        (await write.reference.get()).data()! as Map<String, dynamic>;
    final Object? pin =
        (await write.reference.collection('private').doc('handover').get())
            .data()?['pin'];
    final bool triesPin = write.data.containsKey('enteredPin');
    final bool delivers = stored['status'] == 'inTransit' &&
        write.data['status'] == 'delivered';
    if ((triesPin && pin == null) ||
        (delivers && stored['enteredPin'] != pin)) {
      throw permissionDenied();
    }
  }
}

void main() {
  late TransactionalFakeFirestore firestore;
  late DateTime now;

  // One instance per device: they share nothing except the database.
  FirestoreDeliveryDataSource as(String uid) => FirestoreDeliveryDataSource(
        firestore: firestore,
        currentUserId: () => uid,
        clock: () => now,
        // Seeded so that the PIN is the same on every run.
        random: Random(7),
      );

  Future<Map<String, dynamic>?> raw(String path) async =>
      (await firestore.doc(path).get()).data();

  /// A PIN that is certainly not [pin].
  String wrong(String pin) => pin == '0000' ? '1111' : '0000';

  /// Alice and Bob's delivery, picked up, with the parcel the agreement
  /// linked to it. Returns the PIN only Alice can see.
  Future<String> pickedUp() async {
    await firestore.doc('parcels/parcel-1').set(<String, dynamic>{
      'senderId': 'alice',
      'status': 'matched',
      'offerId': 'offer-1',
    });
    final DeliveryDto created = await as('alice').createDelivery(_delivery());
    await as('bob').confirmPickup(deliveryId: 'offer-1', photoUrl: 'p');
    return created.verificationPin;
  }

  setUp(() {
    firestore = TransactionalFakeFirestore()..rule = _handoverRules;
    now = DateTime(2026, 6, 15, 12);
  });

  test('a delivery keeps the offer id and is visible to both parties only',
      () async {
    final created = await as('alice').createDelivery(_delivery());

    // Bob sees the same delivery as Alice, minus the PIN.
    final forBob = _delivery().copyWith(verificationPin: '');
    expect(created.copyWith(verificationPin: ''), forBob);
    expect(await as('bob').getDeliveryById('offer-1'), forBob);
    expect(await as('bob').getDeliveriesForUser('bob'), <DeliveryDto>[forBob]);
    expect(await as('bob').getDeliveryByParcelId('parcel-1'), forBob);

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
    final String pin = seenByAlice.verificationPin;
    expect(seenByAlice.copyWith(verificationPin: ''), pickedUp);
    expect(seenByAlice.pickupPhotoUrl, 'https://example.test/pickup.jpg');
    expect(seenByAlice.pickupNotes, 'Sealed envelope');

    await expectLater(
      as('bob').verifyDelivery(deliveryId: 'offer-1', inputPin: wrong(pin)),
      throwsA(isA<ValidationFailure>()),
    );
    expect((await as('alice').getDeliveryById('offer-1')).status, 'inTransit');

    now = DateTime(2026, 6, 16, 9);
    final delivered = await as('bob').verifyDelivery(
      deliveryId: 'offer-1',
      inputPin: pin,
    );
    expect(delivered.status, 'delivered');
    expect(delivered.deliveredAt, now.toIso8601String());
    expect(
      await as('alice').getDeliveryById('offer-1'),
      delivered.copyWith(verificationPin: pin),
    );
  });

  test('steps cannot be skipped, repeated or undone', () async {
    final String pin =
        (await as('alice').createDelivery(_delivery())).verificationPin;

    // Not picked up yet.
    await expectLater(
      as('bob').verifyDelivery(deliveryId: 'offer-1', inputPin: pin),
      throwsA(isA<ValidationFailure>()),
    );
    expect((await raw('deliveries/offer-1'))!['pinAttempts'], 0);

    // Each step belongs to the traveller.
    await expectLater(
      as('alice').confirmPickup(deliveryId: 'offer-1', photoUrl: 'mine'),
      throwsA(isA<AuthFailure>()),
    );
    await as('bob').confirmPickup(deliveryId: 'offer-1', photoUrl: 'first');
    await expectLater(
      as('bob').confirmPickup(deliveryId: 'offer-1', photoUrl: 'second'),
      throwsA(isA<ValidationFailure>()),
    );
    await expectLater(
      as('alice').verifyDelivery(deliveryId: 'offer-1', inputPin: pin),
      throwsA(isA<AuthFailure>()),
    );

    await as('bob').verifyDelivery(deliveryId: 'offer-1', inputPin: pin);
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

  test('a dispute is recorded for both parties and closed by support only',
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

    // Only one dispute, and neither of the two can close it with a PIN.
    await expectLater(
      as('bob').reportDispute(
        deliveryId: 'offer-1',
        reason: 'Not true',
        reporterId: 'bob',
      ),
      throwsA(isA<ValidationFailure>()),
    );
    final String pin =
        (await as('alice').getDeliveryById('offer-1')).verificationPin;
    await expectLater(
      as('bob').verifyDelivery(deliveryId: 'offer-1', inputPin: pin),
      throwsA(isA<ValidationFailure>()),
    );
    expect((await raw('deliveries/offer-1'))!['disputedBy'], 'alice');

    // How an admin resolves a dispute today: no PIN is involved.
    final resolved = await as('admin').verifyDelivery(
      deliveryId: 'offer-1',
      inputPin: '',
    );
    expect(resolved.status, 'delivered');
  });

  group('hand-over PIN', () {
    test('is issued once, by the sender\'s device, outside the delivery',
        () async {
      // Bob agrees last, so his phone creates the delivery; he looks at it,
      // lists it and picks the parcel up before Alice has opened the app.
      final forBob = await as('bob').createDelivery(_delivery());
      await as('bob').getDeliveryById('offer-1');
      await as('bob').getDeliveriesForUser('bob');
      await as('bob').confirmPickup(deliveryId: 'offer-1', photoUrl: 'p');

      expect(forBob.verificationPin, isEmpty);
      expect(await raw('deliveries/offer-1/private/handover'), isNull);

      final String pin =
          (await as('alice').getDeliveryById('offer-1')).verificationPin;
      expect(pin, matches(r'^[0-9]{4}$'));
      expect(pin, isNot(_delivery().verificationPin));
      expect((await raw('deliveries/offer-1/private/handover'))!['pin'], pin);

      // Every later look, from any of Alice's devices, shows the same PIN.
      now = DateTime(2026, 6, 16);
      expect(
        (await as('alice').getDeliveriesForUser('alice')).single
            .verificationPin,
        pin,
      );
      expect(
        (await as('alice').getDeliveryByParcelId('parcel-1')).verificationPin,
        pin,
      );
      expect((await as('alice').createDelivery(_delivery())).verificationPin,
          pin);
      expect(
        (await raw('deliveries/offer-1/private/handover'))!['createdAt'],
        DateTime(2026, 6, 15, 12).toIso8601String(),
      );

      // Bob still sees none, and the delivery itself never held one.
      expect(
        (await as('bob').getDeliveryById('offer-1')).verificationPin,
        isEmpty,
      );
      final document = (await raw('deliveries/offer-1'))!;
      expect(document.containsKey('verificationPin'), isFalse);
      expect(document.values, isNot(contains(pin)));
      expect(document.values, isNot(contains(_delivery().verificationPin)));
    });

    test('the right PIN delivers the parcel together with the delivery',
        () async {
      final String pin = await pickedUp();
      expect((await raw('parcels/parcel-1'))!['status'], 'inTransit');

      final delivered =
          await as('bob').verifyDelivery(deliveryId: 'offer-1', inputPin: pin);

      expect(delivered.status, 'delivered');
      expect(delivered.verificationPin, isEmpty);
      final document = (await raw('deliveries/offer-1'))!;
      expect(document['status'], 'delivered');
      expect(document['pinAttempts'], 1);
      expect((await raw('parcels/parcel-1'))!['status'], 'delivered');
    });

    test('a wrong PIN is counted and reports the attempts that are left',
        () async {
      final String pin = await pickedUp();

      for (final String left in <String>['4 attempts', '3 attempts']) {
        await expectLater(
          as('bob').verifyDelivery(
            deliveryId: 'offer-1',
            inputPin: wrong(pin),
          ),
          throwsA(
            isA<ValidationFailure>().having(
              (ValidationFailure f) => f.message,
              'message',
              allOf(contains('Incorrect PIN'), contains('$left left')),
            ),
          ),
        );
      }

      final document = (await raw('deliveries/offer-1'))!;
      expect(document['pinAttempts'], 2);
      expect(document['enteredPin'], wrong(pin));
      expect(document['status'], 'inTransit');
      expect((await raw('parcels/parcel-1'))!['status'], 'inTransit');

      // Three attempts are left, and the right PIN still works.
      await as('bob').verifyDelivery(deliveryId: 'offer-1', inputPin: pin);
      expect((await raw('deliveries/offer-1'))!['status'], 'delivered');
    });

    test('five wrong PINs lock the delivery until a dispute is opened',
        () async {
      final String pin = await pickedUp();
      Matcher failsWith(String text) => throwsA(
            isA<ValidationFailure>().having(
              (ValidationFailure f) => f.message,
              'message',
              allOf(contains(text), contains('dispute')),
            ),
          );

      for (int attempt = 1; attempt <= 4; attempt++) {
        await expectLater(
          as('bob').verifyDelivery(
            deliveryId: 'offer-1',
            inputPin: wrong(pin),
          ),
          throwsA(isA<ValidationFailure>()),
        );
      }
      await expectLater(
        as('bob').verifyDelivery(deliveryId: 'offer-1', inputPin: wrong(pin)),
        failsWith('now locked'),
      );
      expect((await raw('deliveries/offer-1'))!['pinAttempts'], 5);

      // Not even the right PIN is tried any more.
      await expectLater(
        as('bob').verifyDelivery(deliveryId: 'offer-1', inputPin: pin),
        failsWith('locked'),
      );
      final document = (await raw('deliveries/offer-1'))!;
      expect(document['pinAttempts'], 5);
      expect(document['enteredPin'], wrong(pin));
      expect(document['status'], 'inTransit');

      await as('bob').reportDispute(
        deliveryId: 'offer-1',
        reason: 'Recipient lost the PIN',
        reporterId: 'bob',
      );
      expect((await raw('parcels/parcel-1'))!['status'], 'disputed');
    });

    test('nothing is tried or counted before the sender has a PIN', () async {
      await as('bob').createDelivery(_delivery());
      await as('bob').confirmPickup(deliveryId: 'offer-1', photoUrl: 'p');

      await expectLater(
        as('bob').verifyDelivery(deliveryId: 'offer-1', inputPin: '1234'),
        throwsA(
          isA<ValidationFailure>().having(
            (ValidationFailure f) => f.message,
            'message',
            contains('Ask the sender'),
          ),
        ),
      );
      await expectLater(
        as('bob').verifyDelivery(deliveryId: 'offer-1', inputPin: '12'),
        throwsA(isA<ValidationFailure>()),
      );
      final document = (await raw('deliveries/offer-1'))!;
      expect(document['pinAttempts'], 0);
      expect(document.containsKey('enteredPin'), isFalse);
    });

    test('a delivery stored before PINs were secret is read and completed',
        () async {
      // Old shape: the PIN inside the document, no attempt counter, and a
      // parcel that was never linked to the delivery.
      final Map<String, dynamic> old = _delivery().toJson()
        ..['status'] = 'inTransit';
      await firestore.doc('deliveries/offer-1').set(old);
      await firestore.doc('parcels/parcel-1').set(<String, dynamic>{
        'senderId': 'alice',
        'status': 'matched',
      });

      expect(
        (await as('bob').getDeliveryById('offer-1')).verificationPin,
        isEmpty,
      );
      final String pin =
          (await as('alice').getDeliveryById('offer-1')).verificationPin;
      expect(pin, isNot(old['verificationPin']));

      // The PIN Bob could read in the old document opens nothing.
      await expectLater(
        as('bob').verifyDelivery(
          deliveryId: 'offer-1',
          inputPin: old['verificationPin'] as String,
        ),
        throwsA(isA<ValidationFailure>()),
      );
      expect((await raw('deliveries/offer-1'))!['pinAttempts'], 1);

      await as('bob').verifyDelivery(deliveryId: 'offer-1', inputPin: pin);
      expect((await raw('deliveries/offer-1'))!['status'], 'delivered');
      // The rules would refuse Bob's write to a parcel that is not linked to
      // his delivery, so it is left as it was.
      expect((await raw('parcels/parcel-1'))!['status'], 'matched');
    });
  });

  test('the parcel changes status in the same commit as its delivery',
      () async {
    await pickedUp();
    expect((await raw('parcels/parcel-1'))!['status'], 'inTransit');

    // The rules refuse the commit: neither document may change.
    firestore.rule = (List<PendingWrite> writes) async {
      expect(
        writes.map((PendingWrite write) => write.reference.path),
        <String>['deliveries/offer-1', 'parcels/parcel-1'],
      );
      throw permissionDenied();
    };
    await expectLater(
      as('alice').reportDispute(
        deliveryId: 'offer-1',
        reason: 'Damaged',
        reporterId: 'alice',
      ),
      throwsA(isA<AuthFailure>()),
    );
    expect((await raw('deliveries/offer-1'))!['status'], 'inTransit');
    expect((await raw('parcels/parcel-1'))!['status'], 'inTransit');

    firestore.rule = _handoverRules;
    await as('alice').reportDispute(
      deliveryId: 'offer-1',
      reason: 'Damaged',
      reporterId: 'alice',
    );
    expect((await raw('deliveries/offer-1'))!['status'], 'disputed');
    expect((await raw('parcels/parcel-1'))!['status'], 'disputed');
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
    // Being refused the delivery is not the same as a wrong or missing PIN.
    await expectLater(
      as('bob').verifyDelivery(deliveryId: 'offer-1', inputPin: '1234'),
      throwsA(isA<AuthFailure>()),
    );
  });
}
