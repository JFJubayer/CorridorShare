import 'package:corridorshare/core/errors/failure.dart';
import 'package:corridorshare/core/utils/result.dart';
import 'package:corridorshare/features/deals/domain/entities/deal.dart';
import 'package:corridorshare/features/deals/domain/entities/deal_status.dart';
import 'package:corridorshare/features/offers/domain/entities/offer.dart';
import 'package:corridorshare/features/offers/domain/entities/offer_status.dart';
import 'package:corridorshare/features/offers/domain/entities/offer_terms.dart';
import 'package:corridorshare/features/parcels/domain/entities/parcel.dart';
import 'package:corridorshare/features/parcels/domain/entities/parcel_status.dart';
import 'package:corridorshare/features/trips/domain/entities/trip.dart';
import 'package:corridorshare/features/trips/domain/entities/trip_status.dart';

enum DisputeResolution {
  refundSender,
  payoutTraveller,
}

/// Authoritative Deal State Machine enforcing Part 1.4 & 1.6 rules.
class DealStateMachine {
  const DealStateMachine._();

  static const Duration escrowPaymentWindow = Duration(hours: 24);

  /// Atomic creation of a Deal upon offer acceptance (Part 1.4 Rule 4).
  ///
  /// Reserves traveller's kg, sets parcel to matched, and locks accepted terms.
  static Result<({Deal deal, Trip updatedTrip, Parcel updatedParcel})>
      createDeal({
    required Offer acceptedOffer,
    required Trip trip,
    required Parcel parcel,
    required String pickupOtp,
    required String deliveryOtp,
    DateTime? now,
  }) {
    final currentTime = now ?? DateTime.now();

    if (acceptedOffer.status != OfferStatus.accepted) {
      return const Err(
        ValidationFailure('Cannot create deal from an unaccepted offer.'),
      );
    }

    if (trip.status != TripStatus.open) {
      return Err(
        ValidationFailure('Trip is not open for booking (status: ${trip.status.name}).'),
      );
    }

    if (parcel.status != ParcelStatus.open) {
      return Err(
        ValidationFailure('Parcel is already matched or closed (status: ${parcel.status.name}).'),
      );
    }

    final parcelWeight = parcel.weightKg;
    final remainingCapacity = trip.capacityKg - trip.bookedKg;
    if (remainingCapacity < (parcelWeight - 0.001)) {
      return const Err(
        ValidationFailure('Insufficient trip capacity remaining for this parcel.'),
      );
    }

    final terms = acceptedOffer.terms ??
        OfferTerms(
          price: acceptedOffer.price,
          pickupLocation: parcel.fromArea.isNotEmpty ? parcel.fromArea : parcel.fromDistrict,
          pickupTimeWindow: 'Flexible',
          dropLocation: parcel.toArea.isNotEmpty ? parcel.toArea : parcel.toDistrict,
          dropTimeWindow: 'Flexible',
          receiverName: 'Receiver',
          receiverPhone: '',
          parcelSummary: parcel.title,
          weightKg: parcel.weightKg,
        );

    final deal = Deal(
      id: 'deal_${currentTime.millisecondsSinceEpoch}',
      offerId: acceptedOffer.id,
      parcelId: parcel.id,
      tripId: trip.id,
      senderId: parcel.senderId,
      senderName: parcel.senderName,
      travellerId: trip.travellerId,
      travellerName: trip.travellerName,
      parcelTitle: parcel.title,
      fromDistrict: parcel.fromDistrict,
      toDistrict: parcel.toDistrict,
      agreedPrice: acceptedOffer.price,
      agreedTerms: terms,
      status: DealStatus.agreed,
      pickupOtp: pickupOtp,
      deliveryOtp: deliveryOtp,
      paymentDeadline: currentTime.add(escrowPaymentWindow),
      agreedAt: currentTime,
    );

    final newBookedKg = trip.bookedKg + parcelWeight;
    final isTripFull = newBookedKg >= (trip.capacityKg - 0.001);
    final updatedTrip = trip.copyWith(
      bookedKg: newBookedKg,
      status: isTripFull ? TripStatus.full : trip.status,
    );

    final updatedParcel = parcel.copyWith(
      status: ParcelStatus.matched,
    );

    return Ok((
      deal: deal,
      updatedTrip: updatedTrip,
      updatedParcel: updatedParcel,
    ));
  }

  /// Sender pays into escrow from demo wallet (agreed → escrowed).
  ///
  /// Idempotent (double-tap safe).
  static Result<Deal> payToEscrow({
    required Deal deal,
    required String payerUserId,
    required double senderAvailableBalance,
    DateTime? now,
  }) {
    final currentTime = now ?? DateTime.now();

    // Idempotency: if already escrowed, succeed cleanly
    if (deal.status == DealStatus.escrowed) {
      return Ok<Deal>(deal);
    }

    if (deal.status != DealStatus.agreed) {
      return Err<Deal>(
        ValidationFailure('Cannot pay escrow for deal in status: ${deal.status.name}'),
      );
    }

    if (payerUserId != deal.senderId) {
      return const Err<Deal>(
        ValidationFailure('Only the sender of this deal can pay into escrow.'),
      );
    }

    if (deal.isPaymentExpiredAt(currentTime)) {
      return const Err<Deal>(
        ValidationFailure('Payment deadline has expired (24 hour limit elapsed).'),
      );
    }

    if (senderAvailableBalance < deal.agreedPrice) {
      return Err<Deal>(
        ValidationFailure(
          'Insufficient wallet balance (৳${senderAvailableBalance.toStringAsFixed(0)}). Required: ৳${deal.agreedPrice.toStringAsFixed(0)}.',
        ),
      );
    }

    final escrowedDeal = deal.copyWith(
      status: DealStatus.escrowed,
      escrowedAt: currentTime,
    );

    return Ok<Deal>(escrowedDeal);
  }

  /// Deals unpaid after 24h expire, releasing reserved kg and restoring parcel (agreed → expired).
  static Result<({Deal deal, Trip updatedTrip, Parcel updatedParcel})>
      expireUnpaidDeal({
    required Deal deal,
    required Trip trip,
    required Parcel parcel,
    DateTime? now,
  }) {
    final currentTime = now ?? DateTime.now();

    if (deal.status != DealStatus.agreed) {
      return const Err(
        ValidationFailure('Only agreed, unpaid deals can expire.'),
      );
    }

    if (!deal.isPaymentExpiredAt(currentTime)) {
      return const Err(
        ValidationFailure('Payment window has not elapsed yet.'),
      );
    }

    final expiredDeal = deal.copyWith(
      status: DealStatus.expired,
    );

    final newBooked = (trip.bookedKg - deal.agreedTerms.weightKg).clamp(0.0, trip.capacityKg);
    final updatedTrip = trip.copyWith(
      bookedKg: newBooked,
      status: trip.status == TripStatus.full ? TripStatus.open : trip.status,
    );

    final updatedParcel = parcel.copyWith(
      status: ParcelStatus.open,
    );

    return Ok((
      deal: expiredDeal,
      updatedTrip: updatedTrip,
      updatedParcel: updatedParcel,
    ));
  }

  /// Traveller enters sender's pickup OTP (escrowed → pickedUp). Max 5 attempts.
  static Result<({Deal deal, Parcel updatedParcel})> verifyPickupOtp({
    required Deal deal,
    required Parcel parcel,
    required String travellerUserId,
    required String enteredOtp,
    DateTime? now,
  }) {
    final currentTime = now ?? DateTime.now();

    if (travellerUserId != deal.travellerId) {
      return const Err(
        ValidationFailure('Only the assigned traveller can enter the pickup OTP.'),
      );
    }

    if (deal.status != DealStatus.escrowed) {
      return Err(
        ValidationFailure('Pickup OTP can only be entered when deal is escrowed (current: ${deal.status.name}).'),
      );
    }

    if (deal.pickupAttempts >= Deal.maxOtpAttempts) {
      return const Err(
        ValidationFailure('Maximum pickup OTP attempts exceeded (5/5). Pickup locked.'),
      );
    }

    if (enteredOtp.trim() != deal.pickupOtp.trim()) {
      final attempts = deal.pickupAttempts + 1;
      return Err(
        ValidationFailure('Incorrect pickup OTP. Attempt $attempts of ${Deal.maxOtpAttempts}.'),
      );
    }

    final pickedUpDeal = deal.copyWith(
      status: DealStatus.pickedUp,
      pickedUpAt: currentTime,
    );

    final updatedParcel = parcel.copyWith(
      status: ParcelStatus.inTransit,
    );

    return Ok((
      deal: pickedUpDeal,
      updatedParcel: updatedParcel,
    ));
  }

  /// Traveller enters receiver's delivery OTP (pickedUp → delivered → released). Max 5 attempts.
  static Result<({Deal deal, Parcel updatedParcel, double payoutAmount})>
      verifyDeliveryOtp({
    required Deal deal,
    required Parcel parcel,
    required String travellerUserId,
    required String enteredOtp,
    DateTime? now,
  }) {
    final currentTime = now ?? DateTime.now();

    if (travellerUserId != deal.travellerId) {
      return const Err(
        ValidationFailure('Only the assigned traveller can enter the delivery OTP.'),
      );
    }

    if (deal.status != DealStatus.pickedUp) {
      return Err(
        ValidationFailure('Delivery OTP can only be entered when parcel is picked up (current: ${deal.status.name}).'),
      );
    }

    if (deal.deliveryAttempts >= Deal.maxOtpAttempts) {
      return const Err(
        ValidationFailure('Maximum delivery OTP attempts exceeded (5/5). Delivery verification locked.'),
      );
    }

    if (enteredOtp.trim() != deal.deliveryOtp.trim()) {
      final attempts = deal.deliveryAttempts + 1;
      return Err(
        ValidationFailure('Incorrect delivery OTP. Attempt $attempts of ${Deal.maxOtpAttempts}.'),
      );
    }

    // Success: pickedUp -> delivered -> released (atomic release to traveller)
    final releasedDeal = deal.copyWith(
      status: DealStatus.released,
      deliveredAt: currentTime,
      releasedAt: currentTime,
    );

    final updatedParcel = parcel.copyWith(
      status: ParcelStatus.delivered,
    );

    return Ok((
      deal: releasedDeal,
      updatedParcel: updatedParcel,
      payoutAmount: deal.agreedPrice,
    ));
  }

  /// Cancellation rules (Part 1.6):
  /// - Before escrow: either side cancels free.
  /// - After escrow, before pickup:
  ///   - Sender cancels -> 100% refund to sender.
  ///   - Traveller cancels -> 100% refund to sender plus rating penalty on traveller.
  /// - After pickup: no cancel, dispute only.
  static Result<({Deal deal, Trip updatedTrip, Parcel updatedParcel, double refundAmount, bool travellerPenalty})>
      cancelDeal({
    required Deal deal,
    required Trip trip,
    required Parcel parcel,
    required String cancellingUserId,
    required String reason,
    DateTime? now,
  }) {
    final currentTime = now ?? DateTime.now();

    final isSender = cancellingUserId == deal.senderId;
    final isTraveller = cancellingUserId == deal.travellerId;
    if (!isSender && !isTraveller) {
      return const Err(
        ValidationFailure('Unauthorized: only deal participants can cancel.'),
      );
    }

    if (!deal.status.canCancel) {
      return Err(
        ValidationFailure('Cannot cancel deal in status: ${deal.status.name}. Once picked up, dispute must be opened.'),
      );
    }

    double refund = 0.0;
    bool penalty = false;

    if (deal.status == DealStatus.escrowed) {
      refund = deal.agreedPrice;
      if (isTraveller) {
        penalty = true; // Traveller cancelled post-escrow
      }
    }

    final cancelledDeal = deal.copyWith(
      status: DealStatus.cancelled,
      cancelledAt: currentTime,
      cancelledBy: cancellingUserId,
      cancellationReason: reason,
    );

    final newBooked = (trip.bookedKg - deal.agreedTerms.weightKg).clamp(0.0, trip.capacityKg);
    final updatedTrip = trip.copyWith(
      bookedKg: newBooked,
      status: trip.status == TripStatus.full ? TripStatus.open : trip.status,
    );

    final updatedParcel = parcel.copyWith(
      status: ParcelStatus.open,
    );

    return Ok((
      deal: cancelledDeal,
      updatedTrip: updatedTrip,
      updatedParcel: updatedParcel,
      refundAmount: refund,
      travellerPenalty: penalty,
    ));
  }

  /// Opens a dispute (either party in escrowed, pickedUp, or delivered states). Freezes release.
  static Result<({Deal deal, Parcel updatedParcel})> openDispute({
    required Deal deal,
    required Parcel parcel,
    required String reportingUserId,
    required String reason,
    DateTime? now,
  }) {
    final currentTime = now ?? DateTime.now();

    if (reportingUserId != deal.senderId && reportingUserId != deal.travellerId) {
      return const Err(
        ValidationFailure('Only deal participants can open a dispute.'),
      );
    }

    if (!deal.status.canDispute) {
      return Err(
        ValidationFailure('Dispute can only be opened for escrowed, picked up, or delivered deals (current: ${deal.status.name}).'),
      );
    }

    final disputedDeal = deal.copyWith(
      status: DealStatus.disputed,
      disputedAt: currentTime,
      disputedBy: reportingUserId,
      disputeReason: reason,
    );

    final updatedParcel = parcel.copyWith(
      status: ParcelStatus.disputed,
    );

    return Ok((
      deal: disputedDeal,
      updatedParcel: updatedParcel,
    ));
  }

  /// Admin resolves dispute.
  static Result<({Deal deal, Parcel updatedParcel, double refundSender, double payoutTraveller})>
      resolveDispute({
    required Deal deal,
    required Parcel parcel,
    required Trip trip,
    required DisputeResolution resolution,
    required String adminNotes,
    DateTime? now,
  }) {
    final currentTime = now ?? DateTime.now();

    if (deal.status != DealStatus.disputed) {
      return const Err(
        ValidationFailure('Only disputed deals can be resolved by admin.'),
      );
    }

    double refund = 0.0;
    double payout = 0.0;

    DealStatus nextStatus;
    ParcelStatus parcelNextStatus;

    if (resolution == DisputeResolution.refundSender) {
      refund = deal.agreedPrice;
      nextStatus = DealStatus.refunded;
      parcelNextStatus = ParcelStatus.cancelled;
    } else {
      payout = deal.agreedPrice;
      nextStatus = DealStatus.released;
      parcelNextStatus = ParcelStatus.delivered;
    }

    final resolvedDeal = deal.copyWith(
      status: nextStatus,
      disputeResolvedAt: currentTime,
      disputeResolution: resolution.name,
    );

    final updatedParcel = parcel.copyWith(
      status: parcelNextStatus,
    );

    return Ok((
      deal: resolvedDeal,
      updatedParcel: updatedParcel,
      refundSender: refund,
      payoutTraveller: payout,
    ));
  }
}
