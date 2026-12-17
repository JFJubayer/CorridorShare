import 'package:corridorshare/core/utils/result.dart';
import 'package:corridorshare/features/delivery/data/datasources/in_memory_delivery_datasource.dart';
import 'package:corridorshare/features/delivery/data/repositories/delivery_repository_impl.dart';
import 'package:corridorshare/features/offers/data/datasources/firestore_offer_datasource.dart';
import 'package:corridorshare/features/offers/data/datasources/in_memory_offer_datasource.dart';
import 'package:corridorshare/features/offers/data/repositories/offer_repository_impl.dart';
import 'package:corridorshare/features/offers/domain/entities/offer.dart';
import 'package:corridorshare/features/offers/domain/entities/offer_status.dart';
import 'package:corridorshare/features/offers/domain/usecases/accept_offer.dart';
import 'package:corridorshare/features/offers/domain/usecases/counter_offer.dart';
import 'package:corridorshare/features/offers/domain/usecases/create_offer.dart';
import 'package:corridorshare/features/offers/domain/usecases/get_my_offers.dart';
import 'package:corridorshare/features/offers/domain/usecases/reject_offer.dart';
import 'package:corridorshare/features/parcels/data/datasources/in_memory_parcel_datasource.dart';
import 'package:corridorshare/features/parcels/data/repositories/parcel_repository_impl.dart';
import 'package:corridorshare/features/parcels/domain/entities/parcel_status.dart';
import 'package:corridorshare/features/trips/data/datasources/in_memory_trip_datasource.dart';
import 'package:corridorshare/features/trips/data/models/trip_dto.dart';
import 'package:corridorshare/features/trips/data/repositories/trip_repository_impl.dart';
import 'package:corridorshare/features/trips/domain/entities/trip_status.dart';
import 'package:corridorshare/features/wallet/data/datasources/in_memory_wallet_datasource.dart';
import 'package:corridorshare/features/wallet/data/repositories/wallet_repository_impl.dart';
import 'package:corridorshare/features/wallet/domain/usecases/wallet_usecases.dart';
import 'package:flutter_test/flutter_test.dart';

import '../../../../support/transactional_fake_firestore.dart';

void main() {
  late InMemoryOfferDataSource offerDataSource;
  late OfferRepositoryImpl offerRepository;
  late InMemoryParcelDataSource parcelDataSource;
  late ParcelRepositoryImpl parcelRepository;
  late InMemoryTripDataSource tripDataSource;
  late TripRepositoryImpl tripRepository;
  late InMemoryDeliveryDataSource deliveryDataSource;
  late DeliveryRepositoryImpl deliveryRepository;
  late InMemoryWalletDataSource walletDataSource;
  late WalletRepositoryImpl walletRepository;
  late HoldEscrow holdEscrow;

  late CreateOffer createOffer;
  late CounterOffer counterOffer;
  late AcceptOffer acceptOffer;
  late RejectOffer rejectOffer;
  late GetMyOffers getMyOffers;

  setUp(() {
    offerDataSource = InMemoryOfferDataSource(seed: true);
    offerRepository = OfferRepositoryImpl(offerDataSource);
    parcelDataSource = InMemoryParcelDataSource(seed: true);
    parcelRepository = ParcelRepositoryImpl(parcelDataSource);

    final now = DateTime.now();
    tripDataSource = InMemoryTripDataSource(
      initialTrips: [
        TripDto(
          id: 'trip-1',
          travellerId: 'traveller-1',
          travellerName: 'Rafiqul Islam',
          fromDistrict: 'Dhaka',
          fromArea: 'Uttara',
          toDistrict: 'Chattogram',
          toArea: 'Agrabad',
          departureDate: now.add(const Duration(days: 2)).toIso8601String(),
          capacityKg: 1.0,
          bookedKg: 0.5,
          createdAt: now.toIso8601String(),
        ),
      ],
    );
    tripRepository = TripRepositoryImpl(tripDataSource);
    deliveryDataSource = InMemoryDeliveryDataSource();
    deliveryRepository = DeliveryRepositoryImpl(deliveryDataSource);
    walletDataSource = InMemoryWalletDataSource(
      initialBalances: {'sender-1': 1000.0},
    );
    walletRepository = WalletRepositoryImpl(walletDataSource);
    holdEscrow = HoldEscrow(walletRepository);

    createOffer = CreateOffer(offerRepository);
    counterOffer = CounterOffer(offerRepository);
    acceptOffer = AcceptOffer(
      offerRepository,
      parcelRepository,
      tripRepository: tripRepository,
      holdEscrow: holdEscrow,
      deliveryRepository: deliveryRepository,
    );
    rejectOffer = RejectOffer(offerRepository);
    getMyOffers = GetMyOffers(offerRepository);
  });

  Offer buildSampleOffer({
    double price = 500,
    String senderId = 'user-a',
    String travellerId = 'user-b',
    OfferStatus status = OfferStatus.pendingTraveller,
  }) {
    final now = DateTime.now();
    return Offer(
      id: 'offer-new',
      parcelId: 'parcel-1',
      tripId: 'trip-1',
      senderId: senderId,
      senderName: 'User A',
      travellerId: travellerId,
      travellerName: 'User B',
      parcelTitle: 'Documents',
      fromDistrict: 'Dhaka',
      toDistrict: 'Chattogram',
      price: price,
      status: status,
      lastCounterBy: senderId,
      createdAt: now,
      updatedAt: now,
    );
  }

  group('CreateOffer', () {
    test('fails if offer price is non-positive', () async {
      final offer = buildSampleOffer(price: 0);
      final res = await createOffer(offer);

      expect(res, isA<Err>());
    });

    test('fails if sender and traveller are identical', () async {
      final offer = buildSampleOffer(
        senderId: 'user-a',
        travellerId: 'user-a',
      );
      final res = await createOffer(offer);

      expect(res, isA<Err>());
    });

    test('creates offer with valid data', () async {
      final offer = buildSampleOffer(price: 550);
      final res = await createOffer(offer);

      expect(res, isA<Ok>());
      final created = res.getOrThrow();
      expect(created.price, 550);
      expect(created.status, OfferStatus.pendingTraveller);
    });
  });

  group('CounterOffer', () {
    test('fails if new price is non-positive', () async {
      final res = await counterOffer(
        offerId: 'offer-1',
        newPrice: -50,
        counterByUserId: 'traveller-1',
      );

      expect(res, isA<Err>());
    });

    test('updates price and toggles pending status to counterpart', () async {
      final res = await counterOffer(
        offerId: 'offer-1',
        newPrice: 600,
        counterByUserId: 'traveller-1', // Traveller countering
      );

      expect(res, isA<Ok>());
      final updated = res.getOrThrow();
      expect(updated.price, 600);
      expect(updated.status, OfferStatus.pendingSender);
      expect(updated.lastCounterBy, 'traveller-1');
    });
  });

  group('AcceptOffer', () {
    test('transitions offer to accepted and parcel to matched status when counterpart accepts', () async {
      // Initial state of parcel-1 is open
      final initialParcelRes = await parcelRepository.getParcelById('parcel-1');
      expect(initialParcelRes.getOrThrow().status, ParcelStatus.open);

      final acceptRes = await acceptOffer('offer-1', acceptedByUserId: 'traveller-1');
      expect(acceptRes, isA<Ok>());
      final acceptedOffer = acceptRes.getOrThrow();
      expect(acceptedOffer.status, OfferStatus.accepted);
      expect(acceptedOffer.senderAccepted, isTrue);
      expect(acceptedOffer.travellerAccepted, isTrue);

      // Verify parcel-1 transitioned to matched
      final updatedParcelRes = await parcelRepository.getParcelById('parcel-1');
      expect(updatedParcelRes.getOrThrow().status, ParcelStatus.matched);

      // Verify trip capacity is decremented & marked full when capacity reached
      final updatedTripRes = await tripRepository.getTripById('trip-1');
      final updatedTrip = updatedTripRes.getOrThrow();
      expect(updatedTrip.bookedKg, 1.0);
      expect(updatedTrip.status, TripStatus.full);

      // Verify escrow is held from sender
      final senderWallet = await walletRepository.getWallet('sender-1');
      expect(senderWallet.getOrThrow().escrowBalance, acceptedOffer.price);

      // Verify delivery is created
      final deliveryRes = await deliveryRepository.getDeliveryById('offer-1');
      expect(deliveryRes.isOk, isTrue);
      expect(deliveryRes.getOrThrow().parcelId, 'parcel-1');
    });

    test('requires two-way confirmation: item is NOT matched until BOTH sender and traveller accept', () async {
      // Create a fresh offer where neither or only creator has accepted
      final freshOffer = buildSampleOffer(
        price: 700,
        senderId: 'sender-1',
        travellerId: 'traveller-1',
        status: OfferStatus.pendingTraveller,
      );
      final createdRes = await createOffer(freshOffer);
      final created = createdRes.getOrThrow();
      expect(created.senderAccepted, isTrue);
      expect(created.travellerAccepted, isFalse);

      // Initially parcel is open
      final p1 = (await parcelRepository.getParcelById('parcel-1')).getOrThrow();
      expect(p1.status, ParcelStatus.open);

      // If only traveller has not accepted, parcel MUST NOT be matched yet
      // Counter-offer from traveller: now travellerAccepted = true, senderAccepted = false
      final counterRes = await counterOffer(
        offerId: created.id,
        newPrice: 750,
        counterByUserId: 'traveller-1',
      );
      final countered = counterRes.getOrThrow();
      expect(countered.travellerAccepted, isTrue);
      expect(countered.senderAccepted, isFalse);
      expect(countered.status, OfferStatus.pendingSender);

      // Parcel still NOT matched
      final p2 = (await parcelRepository.getParcelById('parcel-1')).getOrThrow();
      expect(p2.status, ParcelStatus.open);

      // Finally sender accepts -> both confirmed!
      final finalAccept = await acceptOffer(created.id, acceptedByUserId: 'sender-1');
      final completed = finalAccept.getOrThrow();
      expect(completed.status, OfferStatus.accepted);
      expect(completed.senderAccepted, isTrue);
      expect(completed.travellerAccepted, isTrue);

      // Now and only now is the parcel matched
      final p3 = (await parcelRepository.getParcelById('parcel-1')).getOrThrow();
      expect(p3.status, ParcelStatus.matched);
    });
  });

  group('AcceptOffer on a repository that settles the agreement atomically',
      () {
    test('leaves parcel, trip and delivery to the repository, keeps escrow',
        () async {
      final firestore = TransactionalFakeFirestore();
      await firestore.doc('parcels/parcel-1').set(<String, dynamic>{
        'senderId': 'sender-1',
        'weightKg': 0.5,
        'status': 'open',
      });
      await firestore.doc('trips/trip-1').set(<String, dynamic>{
        'travellerId': 'traveller-1',
        'capacityKg': 1.0,
        'bookedKg': 0.5,
        'status': 'open',
      });
      String uid = 'sender-1';
      final repository = OfferRepositoryImpl(
        FirestoreOfferDataSource(
          firestore: firestore,
          currentUserId: () => uid,
        ),
      );
      final accept = AcceptOffer(
        repository,
        parcelRepository,
        tripRepository: tripRepository,
        holdEscrow: holdEscrow,
        deliveryRepository: deliveryRepository,
      );
      final created = (await repository.createOffer(
        buildSampleOffer(senderId: 'sender-1', travellerId: 'traveller-1'),
      ))
          .getOrThrow();

      uid = 'traveller-1';
      final accepted = (await accept(created.id)).getOrThrow();

      expect(accepted.status, OfferStatus.accepted);
      // Settled once, by the repository...
      expect(
        (await firestore.doc('parcels/parcel-1').get()).data()!['status'],
        'matched',
      );
      expect(
        (await firestore.doc('trips/trip-1').get()).data()!['bookedKg'],
        1.0,
      );
      expect((await firestore.doc('deliveries/${created.id}').get()).exists,
          isTrue);
      // ...and not a second time through the other repositories.
      expect(
        (await parcelRepository.getParcelById('parcel-1')).getOrThrow().status,
        ParcelStatus.open,
      );
      expect(
        (await tripRepository.getTripById('trip-1')).getOrThrow().bookedKg,
        0.5,
      );
      expect((await deliveryRepository.getDeliveryById(created.id)).isOk,
          isFalse);
      // The wallet step is not part of the settlement.
      expect(
        (await walletRepository.getWallet('sender-1'))
            .getOrThrow()
            .escrowBalance,
        accepted.price,
      );
    });

    test('an agreement the repository refuses reaches nothing else', () async {
      final firestore = TransactionalFakeFirestore();
      String uid = 'sender-1';
      final repository = OfferRepositoryImpl(
        FirestoreOfferDataSource(
          firestore: firestore,
          currentUserId: () => uid,
        ),
      );
      final accept = AcceptOffer(
        repository,
        parcelRepository,
        tripRepository: tripRepository,
        holdEscrow: holdEscrow,
        deliveryRepository: deliveryRepository,
      );
      final created = (await repository.createOffer(
        buildSampleOffer(senderId: 'sender-1', travellerId: 'traveller-1'),
      ))
          .getOrThrow();

      // The parcel was withdrawn in the meantime.
      uid = 'traveller-1';
      final result = await accept(created.id);

      expect(result, isA<Err>());
      expect(
        (await walletRepository.getWallet('sender-1'))
            .getOrThrow()
            .escrowBalance,
        0.0,
      );
      expect(
        (await parcelRepository.getParcelById('parcel-1')).getOrThrow().status,
        ParcelStatus.open,
      );
    });
  });

  group('RejectOffer', () {
    test('transitions offer to rejected', () async {
      final res = await rejectOffer('offer-2');
      expect(res, isA<Ok>());
      expect(res.getOrThrow().status, OfferStatus.rejected);
    });
  });

  group('GetMyOffers', () {
    test('retrieves user offers correctly', () async {
      final res = await getMyOffers('traveller-1');
      expect(res, isA<Ok>());
      final list = res.getOrThrow();
      expect(list.length, greaterThanOrEqualTo(2));
    });
  });
}
