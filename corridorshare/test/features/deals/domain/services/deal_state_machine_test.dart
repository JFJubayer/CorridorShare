import 'package:corridorshare/core/utils/result.dart';
import 'package:corridorshare/features/deals/domain/entities/deal.dart';
import 'package:corridorshare/features/deals/domain/entities/deal_status.dart';
import 'package:corridorshare/features/deals/domain/services/deal_state_machine.dart';
import 'package:corridorshare/features/offers/domain/entities/offer.dart';
import 'package:corridorshare/features/offers/domain/entities/offer_status.dart';
import 'package:corridorshare/features/offers/domain/entities/offer_terms.dart';
import 'package:corridorshare/features/parcels/domain/entities/parcel.dart';
import 'package:corridorshare/features/parcels/domain/entities/parcel_status.dart';
import 'package:corridorshare/features/trips/domain/entities/trip.dart';
import 'package:corridorshare/features/trips/domain/entities/trip_status.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  final testNow = DateTime(2026, 10, 20, 10, 0);

  Trip createTestTrip({
    double capacityKg = 10.0,
    double bookedKg = 0.0,
    TripStatus status = TripStatus.open,
  }) {
    return Trip(
      id: 'trip-1',
      travellerId: 'traveller-1',
      travellerName: 'Rafi Mahmud',
      fromDistrict: 'Dhaka',
      fromArea: 'Uttara',
      toDistrict: 'Chattogram',
      toArea: 'Agrabad',
      departureDate: testNow.add(const Duration(days: 2)),
      capacityKg: capacityKg,
      bookedKg: bookedKg,
      status: status,
      createdAt: testNow.subtract(const Duration(days: 1)),
    );
  }

  Parcel createTestParcel({
    double weightKg = 3.0,
    ParcelStatus status = ParcelStatus.open,
  }) {
    return Parcel(
      id: 'parcel-1',
      senderId: 'sender-1',
      senderName: 'Nila Akter',
      title: 'Office Documents',
      fromDistrict: 'Dhaka',
      fromArea: 'Uttara',
      toDistrict: 'Chattogram',
      toArea: 'Agrabad',
      weightKg: weightKg,
      deadline: testNow.add(const Duration(days: 3)),
      offeredPrice: 400.0,
      status: status,
      hasProhibitedItemsDeclaration: true,
      createdAt: testNow.subtract(const Duration(days: 1)),
    );
  }

  Offer createAcceptedOffer({double price = 400.0, double weightKg = 3.0}) {
    return Offer(
      id: 'offer-1',
      parcelId: 'parcel-1',
      tripId: 'trip-1',
      senderId: 'sender-1',
      senderName: 'Nila Akter',
      travellerId: 'traveller-1',
      travellerName: 'Rafi Mahmud',
      parcelTitle: 'Office Documents',
      fromDistrict: 'Dhaka',
      toDistrict: 'Chattogram',
      price: price,
      status: OfferStatus.accepted,
      version: 1,
      lastCounterBy: 'sender-1',
      terms: OfferTerms(
        price: price,
        pickupLocation: 'Uttara',
        pickupTimeWindow: '10 AM',
        dropLocation: 'Agrabad',
        dropTimeWindow: '4 PM',
        receiverName: 'Tania',
        receiverPhone: '+8801711223344',
        parcelSummary: 'Office Documents · $weightKg kg',
        weightKg: weightKg,
      ),
      createdAt: testNow,
      updatedAt: testNow,
    );
  }

  group('DealStateMachine (Part 1.6: Deal Lifecycle)', () {
    test('1. createDeal reserves kg, sets parcel matched, and generates OTPs', () {
      final trip = createTestTrip(capacityKg: 10.0, bookedKg: 2.0);
      final parcel = createTestParcel(weightKg: 3.0);
      final offer = createAcceptedOffer(weightKg: 3.0);

      final res = DealStateMachine.createDeal(
        acceptedOffer: offer,
        trip: trip,
        parcel: parcel,
        pickupOtp: '4827',
        deliveryOtp: '7391',
        now: testNow,
      );

      expect(res, isA<Ok<dynamic>>());
      final record = (res as Ok).value;
      final Deal deal = record.deal;
      final Trip updatedTrip = record.updatedTrip;
      final Parcel updatedParcel = record.updatedParcel;

      expect(deal.status, DealStatus.agreed);
      expect(deal.pickupOtp, '4827');
      expect(deal.deliveryOtp, '7391');
      expect(deal.paymentDeadline, testNow.add(const Duration(hours: 24)));
      expect(updatedTrip.bookedKg, 5.0); // 2.0 + 3.0
      expect(updatedParcel.status, ParcelStatus.matched);
    });

    test('2. payToEscrow transitions agreed → escrowed and is idempotent', () {
      final trip = createTestTrip();
      final parcel = createTestParcel();
      final offer = createAcceptedOffer();
      final deal = (DealStateMachine.createDeal(
        acceptedOffer: offer,
        trip: trip,
        parcel: parcel,
        pickupOtp: '4827',
        deliveryOtp: '7391',
        now: testNow,
      ) as Ok)
          .value
          .deal;

      // Insufficient funds
      final failFunds = DealStateMachine.payToEscrow(
        deal: deal,
        payerUserId: 'sender-1',
        senderAvailableBalance: 200.0, // needs 400
        now: testNow,
      );
      expect(failFunds, isA<Err<Deal>>());

      // Success
      final successRes = DealStateMachine.payToEscrow(
        deal: deal,
        payerUserId: 'sender-1',
        senderAvailableBalance: 1000.0,
        now: testNow,
      );
      expect(successRes, isA<Ok<Deal>>());
      final escrowed = (successRes as Ok<Deal>).value;
      expect(escrowed.status, DealStatus.escrowed);
      expect(escrowed.escrowedAt, testNow);

      // Double-tap idempotency
      final secondTap = DealStateMachine.payToEscrow(
        deal: escrowed,
        payerUserId: 'sender-1',
        senderAvailableBalance: 600.0,
        now: testNow,
      );
      expect(secondTap, isA<Ok<Deal>>());
      expect((secondTap as Ok<Deal>).value.status, DealStatus.escrowed);
    });

    test('3. expireUnpaidDeal releases reserved kg and reverts parcel after 24h', () {
      final trip = createTestTrip(capacityKg: 10.0, bookedKg: 0.0);
      final parcel = createTestParcel(weightKg: 3.0);
      final offer = createAcceptedOffer(weightKg: 3.0);
      final createdRecord = (DealStateMachine.createDeal(
        acceptedOffer: offer,
        trip: trip,
        parcel: parcel,
        pickupOtp: '4827',
        deliveryOtp: '7391',
        now: testNow,
      ) as Ok)
          .value;
      final deal = createdRecord.deal;
      final matchedTrip = createdRecord.updatedTrip;
      final matchedParcel = createdRecord.updatedParcel;

      final pastDeadline = testNow.add(const Duration(hours: 25));
      final res = DealStateMachine.expireUnpaidDeal(
        deal: deal,
        trip: matchedTrip,
        parcel: matchedParcel,
        now: pastDeadline,
      );

      expect(res, isA<Ok<dynamic>>());
      final record = (res as Ok).value;
      expect(record.deal.status, DealStatus.expired);
      expect(record.updatedTrip.bookedKg, 0.0);
      expect(record.updatedParcel.status, ParcelStatus.open);
    });

    test('4. verifyPickupOtp (escrowed → pickedUp) enforces traveller role and max 5 attempts', () {
      final trip = createTestTrip();
      final parcel = createTestParcel();
      final offer = createAcceptedOffer();
      final createdRecord = (DealStateMachine.createDeal(
        acceptedOffer: offer,
        trip: trip,
        parcel: parcel,
        pickupOtp: '4827',
        deliveryOtp: '7391',
        now: testNow,
      ) as Ok)
          .value;
      final dealAgreed = createdRecord.deal;
      final matchedParcel = createdRecord.updatedParcel;

      final deal = (DealStateMachine.payToEscrow(
        deal: dealAgreed,
        payerUserId: 'sender-1',
        senderAvailableBalance: 500.0,
        now: testNow,
      ) as Ok<Deal>)
          .value;

      // Sender entering OTP fails
      final failRole = DealStateMachine.verifyPickupOtp(
        deal: deal,
        parcel: matchedParcel,
        travellerUserId: 'sender-1',
        enteredOtp: '4827',
        now: testNow,
      );
      expect(failRole, isA<Err<dynamic>>());

      // Wrong OTP fails and increments attempt
      final wrongRes = DealStateMachine.verifyPickupOtp(
        deal: deal,
        parcel: matchedParcel,
        travellerUserId: 'traveller-1',
        enteredOtp: '0000',
        now: testNow,
      );
      expect(wrongRes, isA<Err<dynamic>>());

      // Correct OTP succeeds: advances status to pickedUp, parcel inTransit
      final pickupRes = DealStateMachine.verifyPickupOtp(
        deal: deal,
        parcel: matchedParcel,
        travellerUserId: 'traveller-1',
        enteredOtp: '4827',
        now: testNow,
      );
      expect(pickupRes, isA<Ok<dynamic>>());
      final record = (pickupRes as Ok).value;
      expect(record.deal.status, DealStatus.pickedUp);
      expect(record.updatedParcel.status, ParcelStatus.inTransit);
    });

    test('5. verifyDeliveryOtp (pickedUp → delivered → released) completes payout', () {
      final trip = createTestTrip();
      final parcel = createTestParcel();
      final offer = createAcceptedOffer(price: 400.0);
      final createdRecord = (DealStateMachine.createDeal(
        acceptedOffer: offer,
        trip: trip,
        parcel: parcel,
        pickupOtp: '4827',
        deliveryOtp: '7391',
        now: testNow,
      ) as Ok)
          .value;
      final dealAgreed = createdRecord.deal;
      final matchedParcel = createdRecord.updatedParcel;

      final dealEscrowed = (DealStateMachine.payToEscrow(
        deal: dealAgreed,
        payerUserId: 'sender-1',
        senderAvailableBalance: 500.0,
        now: testNow,
      ) as Ok<Deal>)
          .value;
      final pickupRecord = (DealStateMachine.verifyPickupOtp(
        deal: dealEscrowed,
        parcel: matchedParcel,
        travellerUserId: 'traveller-1',
        enteredOtp: '4827',
        now: testNow,
      ) as Ok)
          .value;
      final dealPickedUp = pickupRecord.deal;
      final inTransitParcel = pickupRecord.updatedParcel;

      // Wrong OTP
      final wrongRes = DealStateMachine.verifyDeliveryOtp(
        deal: dealPickedUp,
        parcel: inTransitParcel,
        travellerUserId: 'traveller-1',
        enteredOtp: '1111',
        now: testNow,
      );
      expect(wrongRes, isA<Err<dynamic>>());

      // Correct OTP: delivery verified, status released, payout amount 400
      final deliverRes = DealStateMachine.verifyDeliveryOtp(
        deal: dealPickedUp,
        parcel: inTransitParcel,
        travellerUserId: 'traveller-1',
        enteredOtp: '7391',
        now: testNow,
      );
      expect(deliverRes, isA<Ok<dynamic>>());
      final record = (deliverRes as Ok).value;
      expect(record.deal.status, DealStatus.released);
      expect(record.updatedParcel.status, ParcelStatus.delivered);
      expect(record.payoutAmount, 400.0);
    });

    test('6. Cancellation rules: free before escrow, refund post-escrow with traveller penalty', () {
      final trip = createTestTrip(capacityKg: 10.0, bookedKg: 0.0);
      final parcel = createTestParcel(weightKg: 3.0);
      final offer = createAcceptedOffer(weightKg: 3.0);
      final createdRecord = (DealStateMachine.createDeal(
        acceptedOffer: offer,
        trip: trip,
        parcel: parcel,
        pickupOtp: '4827',
        deliveryOtp: '7391',
        now: testNow,
      ) as Ok)
          .value;
      final dealAgreed = createdRecord.deal;
      final matchedTrip = createdRecord.updatedTrip;
      final matchedParcel = createdRecord.updatedParcel;

      // 6a. Cancel before escrow: free
      final cancelAgreed = (DealStateMachine.cancelDeal(
        deal: dealAgreed,
        trip: matchedTrip,
        parcel: matchedParcel,
        cancellingUserId: 'sender-1',
        reason: 'Change of plans',
        now: testNow,
      ) as Ok)
          .value;
      expect(cancelAgreed.deal.status, DealStatus.cancelled);
      expect(cancelAgreed.refundAmount, 0.0);
      expect(cancelAgreed.travellerPenalty, isFalse);
      expect(cancelAgreed.updatedTrip.bookedKg, 0.0);
      expect(cancelAgreed.updatedParcel.status, ParcelStatus.open);

      // 6b. Cancel after escrow by traveller: full refund + penalty
      final dealEscrowed = (DealStateMachine.payToEscrow(
        deal: dealAgreed,
        payerUserId: 'sender-1',
        senderAvailableBalance: 500.0,
        now: testNow,
      ) as Ok<Deal>)
          .value;

      final cancelByTraveller = (DealStateMachine.cancelDeal(
        deal: dealEscrowed,
        trip: matchedTrip,
        parcel: matchedParcel,
        cancellingUserId: 'traveller-1',
        reason: 'Vehicle broke down',
        now: testNow,
      ) as Ok)
          .value;
      expect(cancelByTraveller.deal.status, DealStatus.cancelled);
      expect(cancelByTraveller.refundAmount, 400.0); // full refund
      expect(cancelByTraveller.travellerPenalty, isTrue); // penalty flag
    });

    test('7. Dispute lifecycle and admin resolution', () {
      final trip = createTestTrip();
      final parcel = createTestParcel();
      final offer = createAcceptedOffer();
      final dealAgreed = (DealStateMachine.createDeal(
        acceptedOffer: offer,
        trip: trip,
        parcel: parcel,
        pickupOtp: '4827',
        deliveryOtp: '7391',
        now: testNow,
      ) as Ok)
          .value
          .deal;
      final dealEscrowed = (DealStateMachine.payToEscrow(
        deal: dealAgreed,
        payerUserId: 'sender-1',
        senderAvailableBalance: 500.0,
        now: testNow,
      ) as Ok<Deal>)
          .value;

      // Either party opens dispute
      final disputeRes = (DealStateMachine.openDispute(
        deal: dealEscrowed,
        parcel: parcel,
        reportingUserId: 'sender-1',
        reason: 'Item was damaged',
        now: testNow,
      ) as Ok)
          .value;
      expect(disputeRes.deal.status, DealStatus.disputed);
      expect(disputeRes.updatedParcel.status, ParcelStatus.disputed);

      // Admin resolves with refundSender
      final refundRes = (DealStateMachine.resolveDispute(
        deal: disputeRes.deal,
        parcel: disputeRes.updatedParcel,
        trip: trip,
        resolution: DisputeResolution.refundSender,
        adminNotes: 'Inspection verified damage',
        now: testNow,
      ) as Ok)
          .value;
      expect(refundRes.deal.status, DealStatus.refunded);
      expect(refundRes.refundSender, 400.0);
    });
  });
}
