import 'package:corridorshare/core/errors/failure.dart';
import 'package:corridorshare/core/utils/result.dart';
import 'package:corridorshare/features/delivery/data/datasources/firestore_delivery_datasource.dart';
import 'package:corridorshare/features/delivery/data/datasources/in_memory_delivery_datasource.dart';
import 'package:corridorshare/features/delivery/data/repositories/delivery_repository_impl.dart';
import 'package:corridorshare/features/delivery/domain/entities/delivery.dart';
import 'package:corridorshare/features/delivery/domain/entities/delivery_status.dart';
import 'package:corridorshare/features/delivery/domain/usecases/confirm_pickup.dart';
import 'package:corridorshare/features/delivery/domain/usecases/get_delivery.dart';
import 'package:corridorshare/features/delivery/domain/usecases/report_dispute.dart';
import 'package:corridorshare/features/delivery/domain/usecases/verify_delivery.dart';
import 'package:corridorshare/features/parcels/data/datasources/in_memory_parcel_datasource.dart';
import 'package:corridorshare/features/parcels/data/repositories/parcel_repository_impl.dart';
import 'package:corridorshare/features/parcels/domain/entities/parcel_status.dart';
import 'package:corridorshare/features/wallet/data/datasources/in_memory_wallet_datasource.dart';
import 'package:corridorshare/features/wallet/data/repositories/wallet_repository_impl.dart';
import 'package:corridorshare/features/wallet/domain/usecases/wallet_usecases.dart';
import 'package:flutter_test/flutter_test.dart';

import '../../../../support/transactional_fake_firestore.dart';

void main() {
  late InMemoryDeliveryDataSource deliveryDataSource;
  late DeliveryRepositoryImpl deliveryRepository;
  late InMemoryParcelDataSource parcelDataSource;
  late ParcelRepositoryImpl parcelRepository;
  late InMemoryWalletDataSource walletDataSource;
  late WalletRepositoryImpl walletRepository;
  late ReleaseEscrow releaseEscrow;

  late ConfirmPickup confirmPickup;
  late VerifyDelivery verifyDelivery;
  late ReportDispute reportDispute;
  late GetDelivery getDelivery;

  setUp(() {
    deliveryDataSource = InMemoryDeliveryDataSource(seed: true);
    deliveryRepository = DeliveryRepositoryImpl(deliveryDataSource);
    parcelDataSource = InMemoryParcelDataSource(seed: true);
    parcelRepository = ParcelRepositoryImpl(parcelDataSource);

    walletDataSource = InMemoryWalletDataSource(
      initialEscrows: {'sender-1': 500.0},
      initialBalances: {'traveller-1': 0.0},
    );
    walletRepository = WalletRepositoryImpl(walletDataSource);
    releaseEscrow = ReleaseEscrow(walletRepository);

    confirmPickup = ConfirmPickup(deliveryRepository, parcelRepository);
    verifyDelivery = VerifyDelivery(
      deliveryRepository,
      parcelRepository,
      releaseEscrow: releaseEscrow,
    );
    reportDispute = ReportDispute(deliveryRepository, parcelRepository);
    getDelivery = GetDelivery(deliveryRepository);
  });

  group('ConfirmPickup', () {
    test('fails when photo proof is empty or whitespace only', () async {
      final res = await confirmPickup(
        deliveryId: 'delivery-1',
        photoUrl: '   ',
      );

      expect(res, isA<Err>());
    });

    test('updates delivery and underlying parcel to inTransit with photo and notes', () async {
      final res = await confirmPickup(
        deliveryId: 'delivery-1',
        photoUrl: 'https://example.com/proof.jpg',
        notes: 'Handed over at Farmgate, package intact.',
      );

      expect(res, isA<Ok>());
      final delivery = res.getOrThrow();
      expect(delivery.status, DeliveryStatus.inTransit);
      expect(delivery.pickupPhotoUrl, 'https://example.com/proof.jpg');
      expect(delivery.pickupNotes, 'Handed over at Farmgate, package intact.');
      expect(delivery.pickedUpAt, isNotNull);

      // Verify underlying parcel status transitioned to inTransit
      final parcelRes = await parcelRepository.getParcelById('parcel-1');
      expect(parcelRes.getOrThrow().status, ParcelStatus.inTransit);
    });
  });

  group('VerifyDelivery', () {
    test('fails when input PIN is not 4 digits', () async {
      final res = await verifyDelivery(
        deliveryId: 'delivery-2',
        inputPin: '12',
      );

      expect(res, isA<Err>());
    });

    test('fails when input PIN does not match delivery verification PIN', () async {
      // delivery-2 verificationPin is '4192'
      final res = await verifyDelivery(
        deliveryId: 'delivery-2',
        inputPin: '9999',
      );

      expect(res, isA<Err>());
    });

    test('succeeds when PIN matches and transitions parcel to delivered', () async {
      // delivery-2 verificationPin is '4192'
      final res = await verifyDelivery(
        deliveryId: 'delivery-2',
        inputPin: '4192',
      );

      expect(res, isA<Ok>());
      final delivery = res.getOrThrow();
      expect(delivery.status, DeliveryStatus.delivered);
      expect(delivery.deliveredAt, isNotNull);

      // Verify underlying parcel status transitioned to delivered
      final parcelRes = await parcelRepository.getParcelById('parcel-3');
      expect(parcelRes.getOrThrow().status, ParcelStatus.delivered);

      // Verify escrow funds released from sender to traveller
      final senderWallet = await walletRepository.getWallet('sender-1');
      expect(senderWallet.getOrThrow().escrowBalance, 0.0);
      final travellerWallet = await walletRepository.getWallet('traveller-1');
      expect(travellerWallet.getOrThrow().balance, 500.0);
    });
  });

  group('ReportDispute', () {
    test('fails when dispute reason is blank', () async {
      final res = await reportDispute(
        deliveryId: 'delivery-1',
        reason: '   ',
        reporterId: 'traveller-1',
      );

      expect(res, isA<Err>());
    });

    test('marks delivery as disputed and transitions parcel to disputed', () async {
      final res = await reportDispute(
        deliveryId: 'delivery-1',
        reason: 'Sender was unreachable at agreed meetup point.',
        reporterId: 'traveller-1',
      );

      expect(res, isA<Ok>());
      final delivery = res.getOrThrow();
      expect(delivery.status, DeliveryStatus.disputed);
      expect(delivery.isDisputed, isTrue);
      expect(delivery.disputeReason, 'Sender was unreachable at agreed meetup point.');

      // Verify underlying parcel status transitioned to disputed
      final parcelRes = await parcelRepository.getParcelById('parcel-1');
      expect(parcelRes.getOrThrow().status, ParcelStatus.disputed);
    });
  });

  group('on a repository that checks the PIN and moves the parcel itself', () {
    late TransactionalFakeFirestore firestore;
    late String uid;
    late String pin;

    setUp(() async {
      firestore = TransactionalFakeFirestore();
      // The security rules' answer to a hand-over with the wrong PIN.
      firestore.rule = (List<PendingWrite> writes) async {
        final PendingWrite write = writes.first;
        if (write.data['status'] == 'delivered') {
          final Map<String, dynamic> delivery =
              (await write.reference.get()).data()! as Map<String, dynamic>;
          if (delivery['enteredPin'] != pin) {
            throw permissionDenied();
          }
        }
      };
      deliveryRepository = DeliveryRepositoryImpl(
        FirestoreDeliveryDataSource(
          firestore: firestore,
          currentUserId: () => uid,
        ),
      );
      confirmPickup = ConfirmPickup(deliveryRepository, parcelRepository);
      verifyDelivery = VerifyDelivery(
        deliveryRepository,
        parcelRepository,
        releaseEscrow: releaseEscrow,
      );
      reportDispute = ReportDispute(deliveryRepository, parcelRepository);

      await firestore.doc('parcels/parcel-1').set(<String, dynamic>{
        'senderId': 'sender-1',
        'status': 'matched',
        'offerId': 'offer-1',
      });
      uid = 'sender-1';
      final created = (await deliveryRepository.createDelivery(
        Delivery(
          id: 'offer-1',
          parcelId: 'parcel-1',
          tripId: 'trip-1',
          senderId: 'sender-1',
          senderName: 'Tanvir Ahmed',
          travellerId: 'traveller-1',
          travellerName: 'Rafiqul Islam',
          parcelTitle: 'Documents',
          fromDistrict: 'Dhaka',
          toDistrict: 'Chattogram',
          agreedPrice: 500,
          verificationPin: '',
          createdAt: DateTime(2026, 6, 15),
          updatedAt: DateTime(2026, 6, 15),
        ),
      ))
          .getOrThrow();
      pin = created.verificationPin;
      uid = 'traveller-1';
    });

    Future<String> parcelStatus() async =>
        (await firestore.doc('parcels/parcel-1').get()).get('status') as String;

    test('the traveller, who cannot see the PIN, completes the hand-over',
        () async {
      final pickedUp = await confirmPickup(
        deliveryId: 'offer-1',
        photoUrl: 'https://example.com/proof.jpg',
      );
      expect(pickedUp.getOrThrow().verificationPin, isEmpty);
      expect(await parcelStatus(), 'inTransit');

      final wrong = await verifyDelivery(
        deliveryId: 'offer-1',
        inputPin: pin == '0000' ? '1111' : '0000',
      );
      expect(wrong.errorOrNull?.message, contains('4 attempts left'));
      expect(
        (await walletRepository.getWallet('traveller-1')).getOrThrow().balance,
        0.0,
      );

      final delivered = await verifyDelivery(
        deliveryId: 'offer-1',
        inputPin: pin,
      );
      expect(delivered.getOrThrow().status, DeliveryStatus.delivered);
      expect(await parcelStatus(), 'delivered');
      expect(
        (await walletRepository.getWallet('traveller-1')).getOrThrow().balance,
        500.0,
      );

      // The parcel was moved by the delivery repository, in its own
      // transaction, and not a second time through the parcel repository.
      expect(
        (await parcelRepository.getParcelById('parcel-1')).getOrThrow().status,
        ParcelStatus.open,
      );
    });

    test('a dispute moves the parcel with the delivery, once', () async {
      final res = await reportDispute(
        deliveryId: 'offer-1',
        reason: 'Sender did not show up',
        reporterId: 'traveller-1',
      );

      expect(res.getOrThrow().status, DeliveryStatus.disputed);
      expect(await parcelStatus(), 'disputed');
      expect(
        (await parcelRepository.getParcelById('parcel-1')).getOrThrow().status,
        ParcelStatus.open,
      );
      expect(
        (await verifyDelivery(deliveryId: 'offer-1', inputPin: pin))
            .errorOrNull,
        isA<ValidationFailure>(),
      );
    });
  });

  group('GetDelivery', () {
    test('fetches delivery by ID and for user', () async {
      final byId = await getDelivery.byId('delivery-1');
      expect(byId, isA<Ok>());
      expect(byId.getOrThrow().id, 'delivery-1');

      final forUser = await getDelivery.forUser('traveller-1');
      expect(forUser, isA<Ok>());
      expect(forUser.getOrThrow().length, greaterThanOrEqualTo(2));
    });
  });
}
