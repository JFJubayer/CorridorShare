import 'package:corridorshare/core/utils/result.dart';
import 'package:corridorshare/features/offers/domain/entities/offer.dart';
import 'package:corridorshare/features/offers/domain/entities/offer_status.dart';
import 'package:corridorshare/features/offers/domain/services/offer_negotiation_service.dart';
import 'package:corridorshare/features/parcels/domain/entities/parcel.dart';
import 'package:corridorshare/features/trips/domain/entities/trip.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  final testNow = DateTime(2026, 10, 20, 12, 0);

  Trip createTestTrip({
    String id = 'trip-1',
    String travellerId = 'traveller-1',
    String from = 'Dhaka',
    String to = 'Chattogram',
    double capacityKg = 10.0,
    double bookedKg = 0.0,
  }) {
    return Trip(
      id: id,
      travellerId: travellerId,
      travellerName: 'Rafi Mahmud',
      fromDistrict: from,
      fromArea: 'Uttara',
      toDistrict: to,
      toArea: 'Agrabad',
      departureDate: testNow.add(const Duration(days: 2)),
      capacityKg: capacityKg,
      bookedKg: bookedKg,
      createdAt: testNow.subtract(const Duration(days: 1)),
    );
  }

  Parcel createTestParcel({
    String id = 'parcel-1',
    String senderId = 'sender-1',
    String from = 'Dhaka',
    String to = 'Chattogram',
    double weightKg = 2.0,
  }) {
    return Parcel(
      id: id,
      senderId: senderId,
      senderName: 'Nila Akter',
      title: 'Legal Documents',
      fromDistrict: from,
      fromArea: 'Uttara',
      toDistrict: to,
      toArea: 'Agrabad',
      categoryTags: const <String>['documents'],
      weightKg: weightKg,
      deadline: testNow.add(const Duration(days: 3)),
      offeredPrice: 400.0,
      hasProhibitedItemsDeclaration: true,
      createdAt: testNow.subtract(const Duration(days: 1)),
    );
  }

  group('OfferNegotiationService (Part 1.4: Terms & Negotiation Flow)', () {
    test('1. Initial proposal creates v1 with status proposed and 48h expiration', () {
      final trip = createTestTrip();
      final parcel = createTestParcel();

      final res = OfferNegotiationService.createInitialProposal(
        trip: trip,
        parcel: parcel,
        proposerId: parcel.senderId,
        price: 350.0,
        pickupLocation: 'Uttara Sector 4',
        pickupTimeWindow: '10:00 AM - 12:00 PM',
        dropLocation: 'Agrabad Commercial Area',
        dropTimeWindow: '4:00 PM - 6:00 PM',
        receiverName: 'Tania Rahman',
        receiverPhone: '+8801711223344',
        now: testNow,
      );

      expect(res, isA<Ok<Offer>>());
      final offer = (res as Ok<Offer>).value;
      expect(offer.version, 1);
      expect(offer.status, OfferStatus.proposed);
      expect(offer.price, 350.0);
      expect(offer.lastProposedBy, parcel.senderId);
      expect(offer.terms, isNotNull);
      expect(offer.terms!.receiverName, 'Tania Rahman');
      expect(offer.terms!.receiverPhone, '+8801711223344');
      expect(offer.expiresAt, testNow.add(const Duration(hours: 48)));
    });

    test('Initial proposal fails if trip and parcel do not match', () {
      final trip = createTestTrip(to: 'Sylhet');
      final parcel = createTestParcel(to: 'Chattogram');

      final res = OfferNegotiationService.createInitialProposal(
        trip: trip,
        parcel: parcel,
        proposerId: parcel.senderId,
        price: 350.0,
        pickupLocation: 'Uttara',
        pickupTimeWindow: 'Morning',
        dropLocation: 'Agrabad',
        dropTimeWindow: 'Evening',
        receiverName: 'Tania',
        receiverPhone: '+8801711223344',
        now: testNow,
      );

      expect(res, isA<Err<Offer>>());
    });

    test('Initial proposal fails if price is non-positive or insane', () {
      final trip = createTestTrip();
      final parcel = createTestParcel();

      final resZero = OfferNegotiationService.createInitialProposal(
        trip: trip,
        parcel: parcel,
        proposerId: parcel.senderId,
        price: 0.0,
        pickupLocation: 'Uttara',
        pickupTimeWindow: 'Morning',
        dropLocation: 'Agrabad',
        dropTimeWindow: 'Evening',
        receiverName: 'Tania',
        receiverPhone: '+8801711223344',
        now: testNow,
      );
      expect(resZero, isA<Err<Offer>>());

      final resExcessive = OfferNegotiationService.createInitialProposal(
        trip: trip,
        parcel: parcel,
        proposerId: parcel.senderId,
        price: 999999.0,
        pickupLocation: 'Uttara',
        pickupTimeWindow: 'Morning',
        dropLocation: 'Agrabad',
        dropTimeWindow: 'Evening',
        receiverName: 'Tania',
        receiverPhone: '+8801711223344',
        now: testNow,
      );
      expect(resExcessive, isA<Err<Offer>>());
    });

    test('2. Counter-offer creates v2 and marks previous version superseded', () {
      final trip = createTestTrip();
      final parcel = createTestParcel();

      final initRes = OfferNegotiationService.createInitialProposal(
        trip: trip,
        parcel: parcel,
        proposerId: parcel.senderId,
        price: 350.0,
        pickupLocation: 'Uttara',
        pickupTimeWindow: 'Morning',
        dropLocation: 'Agrabad',
        dropTimeWindow: 'Evening',
        receiverName: 'Tania',
        receiverPhone: '+8801711223344',
        now: testNow,
      );
      final v1 = (initRes as Ok<Offer>).value;

      // Traveller counters with 450 BDT 2 hours later
      final counterTime = testNow.add(const Duration(hours: 2));
      final counterRes = OfferNegotiationService.counterOffer(
        currentOffer: v1,
        counterProposerId: trip.travellerId,
        newPrice: 450.0,
        now: counterTime,
      );

      expect(counterRes, isA<Ok<dynamic>>());
      final pair = (counterRes as Ok).value;
      final Offer superseded = pair.supersededOffer;
      final Offer v2 = pair.counterOffer;

      expect(superseded.status, OfferStatus.superseded);
      expect(v2.version, 2);
      expect(v2.status, OfferStatus.proposed);
      expect(v2.price, 450.0);
      expect(v2.lastProposedBy, trip.travellerId);
      expect(v2.expiresAt, counterTime.add(const Duration(hours: 48)));
    });

    test('Counter-offer rejected if attempted by the same proposer', () {
      final trip = createTestTrip();
      final parcel = createTestParcel();

      final initRes = OfferNegotiationService.createInitialProposal(
        trip: trip,
        parcel: parcel,
        proposerId: parcel.senderId,
        price: 350.0,
        pickupLocation: 'Uttara',
        pickupTimeWindow: 'Morning',
        dropLocation: 'Agrabad',
        dropTimeWindow: 'Evening',
        receiverName: 'Tania',
        receiverPhone: '+8801711223344',
        now: testNow,
      );
      final v1 = (initRes as Ok<Offer>).value;

      final counterRes = OfferNegotiationService.counterOffer(
        currentOffer: v1,
        counterProposerId: parcel.senderId, // Sender attempts to counter own v1
        newPrice: 380.0,
        now: testNow.add(const Duration(hours: 1)),
      );

      expect(counterRes, isA<Err<dynamic>>());
    });

    test('3. Acceptance rule: only non-proposing party can accept', () {
      final trip = createTestTrip();
      final parcel = createTestParcel();

      final initRes = OfferNegotiationService.createInitialProposal(
        trip: trip,
        parcel: parcel,
        proposerId: parcel.senderId,
        price: 350.0,
        pickupLocation: 'Uttara',
        pickupTimeWindow: 'Morning',
        dropLocation: 'Agrabad',
        dropTimeWindow: 'Evening',
        receiverName: 'Tania',
        receiverPhone: '+8801711223344',
        now: testNow,
      );
      final v1 = (initRes as Ok<Offer>).value;

      // Sender cannot accept own proposal
      final senderAcceptRes = OfferNegotiationService.acceptOffer(
        offer: v1,
        acceptingUserId: parcel.senderId,
        atVersion: 1,
        now: testNow,
      );
      expect(senderAcceptRes, isA<Err<Offer>>());

      // Traveller (counter-party) can accept
      final travellerAcceptRes = OfferNegotiationService.acceptOffer(
        offer: v1,
        acceptingUserId: trip.travellerId,
        atVersion: 1,
        now: testNow,
      );
      expect(travellerAcceptRes, isA<Ok<Offer>>());
      final accepted = (travellerAcceptRes as Ok<Offer>).value;
      expect(accepted.status, OfferStatus.accepted);
    });

    test('Acceptance rule: acceptance void if terms version changed', () {
      final trip = createTestTrip();
      final parcel = createTestParcel();

      final initRes = OfferNegotiationService.createInitialProposal(
        trip: trip,
        parcel: parcel,
        proposerId: parcel.senderId,
        price: 350.0,
        pickupLocation: 'Uttara',
        pickupTimeWindow: 'Morning',
        dropLocation: 'Agrabad',
        dropTimeWindow: 'Evening',
        receiverName: 'Tania',
        receiverPhone: '+8801711223344',
        now: testNow,
      );
      final v1 = (initRes as Ok<Offer>).value;

      // Counter creates v2
      final counterPair = (OfferNegotiationService.counterOffer(
        currentOffer: v1,
        counterProposerId: trip.travellerId,
        newPrice: 420.0,
        now: testNow.add(const Duration(hours: 1)),
      ) as Ok)
          .value;
      final Offer v2 = counterPair.counterOffer;

      // Sender attempts to accept v1 while v2 is now active
      final acceptStale = OfferNegotiationService.acceptOffer(
        offer: v2,
        acceptingUserId: parcel.senderId,
        atVersion: 1, // targeting outdated version 1
        now: testNow.add(const Duration(hours: 2)),
      );
      expect(acceptStale, isA<Err<Offer>>());

      // Sender accepting v2 succeeds
      final acceptCurrent = OfferNegotiationService.acceptOffer(
        offer: v2,
        acceptingUserId: parcel.senderId,
        atVersion: 2, // correct version
        now: testNow.add(const Duration(hours: 2)),
      );
      expect(acceptCurrent, isA<Ok<Offer>>());
    });

    test('Offer expires after 48 hours and cannot be accepted or countered', () {
      final trip = createTestTrip();
      final parcel = createTestParcel();

      final initRes = OfferNegotiationService.createInitialProposal(
        trip: trip,
        parcel: parcel,
        proposerId: parcel.senderId,
        price: 350.0,
        pickupLocation: 'Uttara',
        pickupTimeWindow: 'Morning',
        dropLocation: 'Agrabad',
        dropTimeWindow: 'Evening',
        receiverName: 'Tania',
        receiverPhone: '+8801711223344',
        now: testNow,
      );
      final v1 = (initRes as Ok<Offer>).value;

      final pastExpiration = testNow.add(const Duration(hours: 49));
      expect(v1.isExpired(now: pastExpiration), isTrue);

      final acceptRes = OfferNegotiationService.acceptOffer(
        offer: v1,
        acceptingUserId: trip.travellerId,
        atVersion: 1,
        now: pastExpiration,
      );
      expect(acceptRes, isA<Err<Offer>>());

      final expiredOffer = OfferNegotiationService.expireIfDue(v1, now: pastExpiration);
      expect(expiredOffer.status, OfferStatus.expired);
    });

    test('Rejection transitions offer to rejected', () {
      final trip = createTestTrip();
      final parcel = createTestParcel();

      final initRes = OfferNegotiationService.createInitialProposal(
        trip: trip,
        parcel: parcel,
        proposerId: parcel.senderId,
        price: 350.0,
        pickupLocation: 'Uttara',
        pickupTimeWindow: 'Morning',
        dropLocation: 'Agrabad',
        dropTimeWindow: 'Evening',
        receiverName: 'Tania',
        receiverPhone: '+8801711223344',
        now: testNow,
      );
      final v1 = (initRes as Ok<Offer>).value;

      final rejectRes = OfferNegotiationService.rejectOffer(
        offer: v1,
        rejectingUserId: trip.travellerId,
        now: testNow,
      );

      expect(rejectRes, isA<Ok<Offer>>());
      final rejected = (rejectRes as Ok<Offer>).value;
      expect(rejected.status, OfferStatus.rejected);
    });

    test('Post edit marks offer outdated; deal accept marks sibling closed', () {
      final trip = createTestTrip();
      final parcel = createTestParcel();

      final initRes = OfferNegotiationService.createInitialProposal(
        trip: trip,
        parcel: parcel,
        proposerId: parcel.senderId,
        price: 350.0,
        pickupLocation: 'Uttara',
        pickupTimeWindow: 'Morning',
        dropLocation: 'Agrabad',
        dropTimeWindow: 'Evening',
        receiverName: 'Tania',
        receiverPhone: '+8801711223344',
        now: testNow,
      );
      final v1 = (initRes as Ok<Offer>).value;

      final outdated = OfferNegotiationService.markOutdated(v1);
      expect(outdated.status, OfferStatus.outdated);

      final closed = OfferNegotiationService.markClosed(v1);
      expect(closed.status, OfferStatus.closed);
    });
  });
}
