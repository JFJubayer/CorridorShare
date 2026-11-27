import 'package:corridorshare/core/utils/result.dart';
import 'package:corridorshare/features/auth/domain/entities/auth_user.dart';
import 'package:corridorshare/features/core/domain/services/post_eligibility_service.dart';
import 'package:corridorshare/features/deals/domain/entities/deal.dart';
import 'package:corridorshare/features/deals/domain/entities/deal_status.dart';
import 'package:corridorshare/features/deals/domain/services/deal_state_machine.dart';
import 'package:corridorshare/features/matching/domain/services/match_engine.dart';
import 'package:corridorshare/features/offers/domain/entities/offer.dart';
import 'package:corridorshare/features/offers/domain/entities/offer_status.dart';
import 'package:corridorshare/features/offers/domain/entities/offer_terms.dart';
import 'package:corridorshare/features/offers/domain/services/offer_negotiation_service.dart';
import 'package:corridorshare/features/parcels/domain/entities/parcel.dart';
import 'package:corridorshare/features/parcels/domain/entities/parcel_status.dart';
import 'package:corridorshare/features/trips/domain/entities/trip.dart';
import 'package:corridorshare/features/trips/domain/entities/trip_status.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  group('CorridorShare End-to-End Integration Tests (Gate 4)', () {
    const sender = AuthUser(
      id: 'sender_e2e_1',
      name: 'Tanvir Ahmed',
      phone: '+8801700112233',
      verified: true,
      isPhoneVerified: true,
      isIdentityApproved: false,
      ratingAvg: 4.9,
    );

    const traveller = AuthUser(
      id: 'traveller_e2e_1',
      name: 'Salma Begum',
      phone: '+8801800998877',
      verified: true,
      isPhoneVerified: true,
      isIdentityApproved: true,
      ratingAvg: 5.0,
    );

    test('Full Happy Path: Post -> Match -> Negotiate -> Escrow -> OTPs -> Released', () {
      final now = DateTime.now();

      // Step 1: Sender Eligibility & Post Parcel (Rule 1.1)
      final senderEligibility = PostEligibilityService.canPostParcel(
        sender,
        isDeclaredNoProhibited: true,
      );
      expect(senderEligibility.isOk, isTrue);

      final parcel = Parcel(
        id: 'parcel_e2e_101',
        senderId: sender.id,
        senderName: sender.name,
        title: 'Dhaka to Chattogram Documents',
        fromDistrict: 'Dhaka',
        fromArea: 'Uttara',
        toDistrict: 'Chattogram',
        toArea: 'Agrabad',
        weightKg: 1.5,
        offeredPrice: 500,
        receiverName: 'Karim Ullah',
        receiverPhone: '+8801911223344',
        status: ParcelStatus.open,
        hasProhibitedItemsDeclaration: true,
        deadline: now.add(const Duration(days: 3)),
        createdAt: now,
      );

      // Step 2: Traveller Eligibility & Post Trip (Rule 1.1)
      final travellerEligibility = PostEligibilityService.canPostTrip(traveller);
      expect(travellerEligibility.isOk, isTrue);

      final trip = Trip(
        id: 'trip_e2e_201',
        travellerId: traveller.id,
        travellerName: traveller.name,
        fromDistrict: 'Dhaka',
        fromArea: 'Airport',
        toDistrict: 'Chattogram',
        toArea: 'GEC Circle',
        departureDate: now.add(const Duration(days: 1)),
        capacityKg: 8.0,
        bookedKg: 0.0,
        status: TripStatus.open,
        createdAt: now,
      );

      // Step 3: Match Engine Evaluation (Rule 1.3)
      final matchResult = MatchEngine.evaluate(trip: trip, parcel: parcel);
      expect(matchResult.isMatch, isTrue);
      expect(matchResult.failureReasons, isEmpty);

      // Step 4: Offer Negotiation (Rule 1.4)
      // Traveller proposes initial offer (version 1)
      final proposeResult = OfferNegotiationService.createInitialProposal(
        trip: trip,
        parcel: parcel,
        proposerId: traveller.id,
        price: 450,
        pickupLocation: 'Uttara Sector 3',
        pickupTimeWindow: '10:00 AM - 12:00 PM',
        dropLocation: 'Agrabad C/A',
        dropTimeWindow: '4:00 PM - 6:00 PM',
        receiverName: parcel.receiverName,
        receiverPhone: parcel.receiverPhone,
      );
      expect(proposeResult.isOk, isTrue);
      var offer = (proposeResult as Ok<Offer>).value;
      expect(offer.version, equals(1));
      expect(offer.status, equals(OfferStatus.proposed));
      expect(offer.lastProposedBy, equals(traveller.id));

      // Sender counter-proposes ৳500 (version 2)
      final counterResult = OfferNegotiationService.counterOffer(
        currentOffer: offer,
        counterProposerId: sender.id,
        newPrice: 500,
      );
      expect(counterResult.isOk, isTrue);
      final counterData = (counterResult as Ok<({Offer supersededOffer, Offer counterOffer})>).value;
      offer = counterData.counterOffer;
      expect(offer.version, equals(2));
      expect(offer.price, equals(500));
      expect(offer.lastProposedBy, equals(sender.id));

      // Traveller accepts counter-offer at version 2 (Rule 1.4)
      final acceptResult = OfferNegotiationService.acceptOffer(
        offer: offer,
        acceptingUserId: traveller.id,
        atVersion: 2,
      );
      expect(acceptResult.isOk, isTrue);
      offer = (acceptResult as Ok<Offer>).value;
      expect(offer.status, equals(OfferStatus.accepted));

      // Step 5: Deal Creation in 'agreed' status (Rule 1.4 & 1.6)
      final dealCreationResult = DealStateMachine.createDeal(
        acceptedOffer: offer,
        parcel: parcel,
        trip: trip,
        pickupOtp: '1234',
        deliveryOtp: '8765',
      );
      expect(dealCreationResult.isOk, isTrue);
      final dealCreation = (dealCreationResult as Ok<({Deal deal, Trip updatedTrip, Parcel updatedParcel})>).value;
      var deal = dealCreation.deal;
      final matchedTrip = dealCreation.updatedTrip;
      final matchedParcel = dealCreation.updatedParcel;

      expect(deal.status, equals(DealStatus.agreed));
      expect(matchedTrip.bookedKg, equals(1.5));
      expect(matchedParcel.status, equals(ParcelStatus.matched));

      // Step 6: Sender Pays to Escrow (agreed -> escrowed) (Rule 1.6)
      final escrowResult = DealStateMachine.payToEscrow(
        deal: deal,
        payerUserId: sender.id,
        senderAvailableBalance: 1000.0,
      );
      expect(escrowResult.isOk, isTrue);
      deal = (escrowResult as Ok<Deal>).value;
      expect(deal.status, equals(DealStatus.escrowed));
      expect(deal.escrowedAt, isNotNull);

      // Step 7: Pickup Handover (escrowed -> pickedUp) (Rule 1.6)
      // Traveller enters sender's pickup OTP
      final pickupResult = DealStateMachine.verifyPickupOtp(
        deal: deal,
        parcel: matchedParcel,
        travellerUserId: traveller.id,
        enteredOtp: '1234',
      );
      expect(pickupResult.isOk, isTrue);
      final pickupOutput = (pickupResult as Ok<({Deal deal, Parcel updatedParcel})>).value;
      deal = pickupOutput.deal;
      final pickedUpParcel = pickupOutput.updatedParcel;

      expect(deal.status, equals(DealStatus.pickedUp));
      expect(deal.pickedUpAt, isNotNull);

      // Step 8: Delivery Handover (pickedUp -> delivered -> released) (Rule 1.6)
      // Traveller enters receiver's delivery OTP
      final deliveryResult = DealStateMachine.verifyDeliveryOtp(
        deal: deal,
        parcel: pickedUpParcel,
        travellerUserId: traveller.id,
        enteredOtp: '8765',
      );
      expect(deliveryResult.isOk, isTrue);
      final deliveryOutput = (deliveryResult as Ok<({Deal deal, Parcel updatedParcel, double payoutAmount})>).value;
      deal = deliveryOutput.deal;
      final deliveredParcel = deliveryOutput.updatedParcel;

      expect(deal.status, equals(DealStatus.released));
      expect(deal.deliveredAt, isNotNull);
      expect(deal.releasedAt, isNotNull);
      expect(deliveryOutput.payoutAmount, equals(500.0));
      expect(deliveredParcel.status, equals(ParcelStatus.delivered));
    });

    test('Edge Case 1: Unpaid deal automatically expires after 24h payment deadline', () {
      final now = DateTime.now();
      const terms = OfferTerms(
        price: 600,
        pickupLocation: 'Uttara',
        pickupTimeWindow: 'Morning',
        dropLocation: 'Agrabad',
        dropTimeWindow: 'Evening',
        receiverName: 'Receiver',
        receiverPhone: '01700000000',
        parcelSummary: 'Sample Box',
        weightKg: 2.0,
      );

      final expiredDeal = Deal(
        id: 'deal_unpaid_expired',
        offerId: 'offer_1',
        parcelId: 'parcel_1',
        tripId: 'trip_1',
        senderId: sender.id,
        senderName: sender.name,
        travellerId: traveller.id,
        travellerName: traveller.name,
        parcelTitle: 'Sample Box',
        fromDistrict: 'Dhaka',
        toDistrict: 'Chattogram',
        agreedPrice: 600,
        agreedTerms: terms,
        pickupOtp: '1111',
        deliveryOtp: '2222',
        status: DealStatus.agreed,
        agreedAt: now.subtract(const Duration(hours: 25)),
        paymentDeadline: now.subtract(const Duration(hours: 1)),
      );

      final trip = Trip(
        id: 'trip_1',
        travellerId: traveller.id,
        travellerName: traveller.name,
        fromDistrict: 'Dhaka',
        fromArea: 'Airport',
        toDistrict: 'Chattogram',
        toArea: 'GEC',
        departureDate: now.add(const Duration(days: 1)),
        capacityKg: 10.0,
        bookedKg: 2.0,
        createdAt: now,
      );

      final parcel = Parcel(
        id: 'parcel_1',
        senderId: sender.id,
        senderName: sender.name,
        title: 'Sample Box',
        fromDistrict: 'Dhaka',
        fromArea: 'Uttara',
        toDistrict: 'Chattogram',
        toArea: 'Agrabad',
        weightKg: 2.0,
        offeredPrice: 600,
        status: ParcelStatus.matched,
        deadline: now.add(const Duration(days: 2)),
        createdAt: now,
      );

      final checkResult = DealStateMachine.expireUnpaidDeal(
        deal: expiredDeal,
        trip: trip,
        parcel: parcel,
        now: now,
      );
      expect(checkResult.isOk, isTrue);
      final expiredOutput = (checkResult as Ok<({Deal deal, Trip updatedTrip, Parcel updatedParcel})>).value;
      expect(expiredOutput.deal.status, equals(DealStatus.expired));
      expect(expiredOutput.updatedTrip.bookedKg, equals(0.0));
      expect(expiredOutput.updatedParcel.status, equals(ParcelStatus.open));
    });

    test('Edge Case 2: Brute-force lockout after 5 incorrect OTP attempts', () {
      final now = DateTime.now();
      const terms = OfferTerms(
        price: 400,
        pickupLocation: 'Banani',
        pickupTimeWindow: 'Morning',
        dropLocation: 'Nasirabad',
        dropTimeWindow: 'Evening',
        receiverName: 'Receiver',
        receiverPhone: '01700000000',
        parcelSummary: 'Electronics',
        weightKg: 1.0,
      );

      var deal = Deal(
        id: 'deal_lockout',
        offerId: 'offer_2',
        parcelId: 'parcel_2',
        tripId: 'trip_2',
        senderId: sender.id,
        senderName: sender.name,
        travellerId: traveller.id,
        travellerName: traveller.name,
        parcelTitle: 'Electronics',
        fromDistrict: 'Dhaka',
        toDistrict: 'Chattogram',
        agreedPrice: 400,
        agreedTerms: terms,
        pickupOtp: '9999',
        deliveryOtp: '8888',
        status: DealStatus.escrowed,
        agreedAt: now,
        paymentDeadline: now.add(const Duration(hours: 24)),
        escrowedAt: now,
      );

      final parcel = Parcel(
        id: 'parcel_2',
        senderId: sender.id,
        senderName: sender.name,
        title: 'Electronics',
        fromDistrict: 'Dhaka',
        fromArea: 'Banani',
        toDistrict: 'Chattogram',
        toArea: 'Nasirabad',
        weightKg: 1.0,
        offeredPrice: 400,
        deadline: now.add(const Duration(days: 2)),
        createdAt: now,
      );

      // Attempt 1 through 5 with wrong OTP
      for (int i = 1; i <= 5; i++) {
        final res = DealStateMachine.verifyPickupOtp(
          deal: deal,
          parcel: parcel,
          travellerUserId: traveller.id,
          enteredOtp: '0000',
        );
        expect(res.isErr, isTrue);
        deal = deal.copyWith(pickupAttempts: i);
      }

      // Attempt 6 must be locked out
      final res6 = DealStateMachine.verifyPickupOtp(
        deal: deal,
        parcel: parcel,
        travellerUserId: traveller.id,
        enteredOtp: '9999', // Correct code, but already locked out
      );
      expect(res6.isErr, isTrue);
      expect(res6.errorOrNull?.message, contains('Maximum pickup OTP attempts exceeded'));
      expect(deal.status, equals(DealStatus.escrowed));
    });

    test('Edge Case 3: Cancellation rules pre-escrow vs post-escrow vs post-pickup', () {
      final now = DateTime.now();
      const terms = OfferTerms(
        price: 500,
        pickupLocation: 'Uttara',
        pickupTimeWindow: 'Morning',
        dropLocation: 'Agrabad',
        dropTimeWindow: 'Evening',
        receiverName: 'Receiver',
        receiverPhone: '01700000000',
        parcelSummary: 'Gift Box',
        weightKg: 1.5,
      );

      final agreedDeal = Deal(
        id: 'deal_pre_escrow',
        offerId: 'offer_3',
        parcelId: 'parcel_3',
        tripId: 'trip_3',
        senderId: sender.id,
        senderName: sender.name,
        travellerId: traveller.id,
        travellerName: traveller.name,
        parcelTitle: 'Gift Box',
        fromDistrict: 'Dhaka',
        toDistrict: 'Chattogram',
        agreedPrice: 500,
        agreedTerms: terms,
        pickupOtp: '1234',
        deliveryOtp: '5678',
        status: DealStatus.agreed,
        agreedAt: now,
        paymentDeadline: now.add(const Duration(hours: 24)),
      );

      final trip = Trip(
        id: 'trip_3',
        travellerId: traveller.id,
        travellerName: traveller.name,
        fromDistrict: 'Dhaka',
        fromArea: 'Airport',
        toDistrict: 'Chattogram',
        toArea: 'Agrabad',
        departureDate: now.add(const Duration(days: 1)),
        capacityKg: 10.0,
        bookedKg: 1.5,
        createdAt: now,
      );

      final parcel = Parcel(
        id: 'parcel_3',
        senderId: sender.id,
        senderName: sender.name,
        title: 'Gift Box',
        fromDistrict: 'Dhaka',
        fromArea: 'Uttara',
        toDistrict: 'Chattogram',
        toArea: 'Agrabad',
        weightKg: 1.5,
        offeredPrice: 500,
        deadline: now.add(const Duration(days: 2)),
        createdAt: now,
      );

      // Pre-escrow cancellation (agreed status) -> free cancellation
      final cancelPreEscrow = DealStateMachine.cancelDeal(
        deal: agreedDeal,
        trip: trip,
        parcel: parcel,
        cancellingUserId: sender.id,
        reason: 'Change of plan',
      );
      expect(cancelPreEscrow.isOk, isTrue);
      final cancelledPre = (cancelPreEscrow as Ok<({Deal deal, Trip updatedTrip, Parcel updatedParcel, double refundAmount, bool travellerPenalty})>).value;
      expect(cancelledPre.deal.status, equals(DealStatus.cancelled));
      expect(cancelledPre.refundAmount, equals(0.0)); // No escrow had been paid
      expect(cancelledPre.travellerPenalty, isFalse);

      // Post-escrow pre-pickup cancellation (escrowed status) -> 100% refund
      final escrowedDeal = agreedDeal.copyWith(
        status: DealStatus.escrowed,
        escrowedAt: now,
      );
      final cancelPostEscrow = DealStateMachine.cancelDeal(
        deal: escrowedDeal,
        trip: trip,
        parcel: parcel,
        cancellingUserId: sender.id,
        reason: 'Sender requested cancellation',
      );
      expect(cancelPostEscrow.isOk, isTrue);
      final cancelledPost = (cancelPostEscrow as Ok<({Deal deal, Trip updatedTrip, Parcel updatedParcel, double refundAmount, bool travellerPenalty})>).value;
      expect(cancelledPost.deal.status, equals(DealStatus.cancelled));
      expect(cancelledPost.refundAmount, equals(500.0));
      expect(cancelledPost.travellerPenalty, isFalse);

      // Post-pickup cancellation (pickedUp status) is disallowed
      final pickedUpDeal = escrowedDeal.copyWith(
        status: DealStatus.pickedUp,
        pickedUpAt: now,
      );
      final cancelPostPickup = DealStateMachine.cancelDeal(
        deal: pickedUpDeal,
        trip: trip,
        parcel: parcel,
        cancellingUserId: sender.id,
        reason: 'Trying to cancel in transit',
      );
      expect(cancelPostPickup.isErr, isTrue);
      expect(cancelPostPickup.errorOrNull?.message, contains('Cannot cancel deal in status: pickedUp'));

      // Post-pickup dispute is allowed
      final disputeRes = DealStateMachine.openDispute(
        deal: pickedUpDeal,
        parcel: parcel,
        reportingUserId: sender.id,
        reason: 'Parcel damaged during transit',
      );
      expect(disputeRes.isOk, isTrue);
      final disputedDeal = (disputeRes as Ok<({Deal deal, Parcel updatedParcel})>).value.deal;
      expect(disputedDeal.status, equals(DealStatus.disputed));
      expect(disputedDeal.disputeReason, equals('Parcel damaged during transit'));
    });
  });
}
