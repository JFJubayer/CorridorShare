import 'package:corridorshare/core/errors/failure.dart';
import 'package:corridorshare/core/utils/result.dart';
import 'package:corridorshare/features/matching/domain/services/match_engine.dart';
import 'package:corridorshare/features/offers/domain/entities/offer.dart';
import 'package:corridorshare/features/offers/domain/entities/offer_status.dart';
import 'package:corridorshare/features/offers/domain/entities/offer_terms.dart';
import 'package:corridorshare/features/parcels/domain/entities/parcel.dart';
import 'package:corridorshare/features/trips/domain/entities/trip.dart';

/// Pure Dart domain service managing the offer negotiation lifecycle (Part 1.4).
///
/// Handles proposing v1, countering v2+ (marking predecessor superseded),
/// version-locked acceptance, rejection, post-edit invalidation (outdated),
/// sibling closure, and 48-hour expiration.
class OfferNegotiationService {
  const OfferNegotiationService._();

  static const double minPrice = 1.0;
  static const double maxPrice = 50000.0;
  static const Duration offerExpirationDuration = Duration(hours: 48);

  /// Creates a version 1 proposal for a matched (trip, parcel) pair.
  static Result<Offer> createInitialProposal({
    required Trip trip,
    required Parcel parcel,
    required String proposerId,
    required double price,
    required String pickupLocation,
    required String pickupTimeWindow,
    required String dropLocation,
    required String dropTimeWindow,
    required String receiverName,
    required String receiverPhone,
    DateTime? now,
  }) {
    final currentTime = now ?? DateTime.now();

    // 1. Proposer role validation
    final isSender = proposerId == parcel.senderId;
    final isTraveller = proposerId == trip.travellerId;
    if (!isSender && !isTraveller) {
      return const Err<Offer>(
        ValidationFailure('Proposer must be either the sender or traveller.'),
      );
    }
    if (parcel.senderId == trip.travellerId) {
      return const Err<Offer>(
        ValidationFailure('Cannot make an offer on your own post.'),
      );
    }

    // 2. Strict matching rules re-check
    final matchEval = MatchEngine.evaluate(trip: trip, parcel: parcel, now: currentTime);
    if (!matchEval.isMatch) {
      return Err<Offer>(
        ValidationFailure(
          'Trip and Parcel do not meet matching criteria: ${matchEval.failureReasons.map((e) => e.name).join(", ")}',
        ),
      );
    }

    // 3. Price validation
    if (price < minPrice || price > maxPrice) {
      return const Err<Offer>(
        ValidationFailure('Price must be between ৳1 and ৳50,000.'),
      );
    }

    final terms = OfferTerms(
      price: price,
      pickupLocation: pickupLocation,
      pickupTimeWindow: pickupTimeWindow,
      dropLocation: dropLocation,
      dropTimeWindow: dropTimeWindow,
      receiverName: receiverName,
      receiverPhone: receiverPhone,
      parcelSummary:
          '${parcel.title} · ${parcel.weightKg} kg · ${parcel.categoryTags.join(", ")}',
      weightKg: parcel.weightKg,
      noCarryAcknowledged: true,
    );

    final offer = Offer(
      id: 'offer_${currentTime.millisecondsSinceEpoch}',
      parcelId: parcel.id,
      tripId: trip.id,
      senderId: parcel.senderId,
      senderName: parcel.senderName,
      travellerId: trip.travellerId,
      travellerName: trip.travellerName,
      parcelTitle: parcel.title,
      fromDistrict: parcel.fromDistrict,
      toDistrict: parcel.toDistrict,
      price: price,
      status: OfferStatus.proposed,
      version: 1,
      terms: terms,
      lastCounterBy: proposerId,
      lastProposedBy: proposerId,
      expiresAt: currentTime.add(offerExpirationDuration),
      createdAt: currentTime,
      updatedAt: currentTime,
    );

    return Ok<Offer>(offer);
  }

  /// Counters an existing offer by creating version (N+1) and marking previous version superseded.
  static Result<({Offer supersededOffer, Offer counterOffer})> counterOffer({
    required Offer currentOffer,
    required String counterProposerId,
    required double newPrice,
    String? newPickupLocation,
    String? newPickupTimeWindow,
    String? newDropLocation,
    String? newDropTimeWindow,
    DateTime? now,
  }) {
    final currentTime = now ?? DateTime.now();

    if (!currentOffer.isActionable) {
      return Err(
        ValidationFailure('Cannot counter an offer with status: ${currentOffer.status.name}'),
      );
    }

    if (currentOffer.isExpired(now: currentTime)) {
      return const Err(
        ValidationFailure('Cannot counter an offer that has expired after 48 hours.'),
      );
    }

    // Only the other party can counter
    if (counterProposerId == currentOffer.effectiveProposedBy) {
      return const Err(
        ValidationFailure('You cannot counter your own latest offer proposal.'),
      );
    }
    if (counterProposerId != currentOffer.senderId &&
        counterProposerId != currentOffer.travellerId) {
      return const Err(
        ValidationFailure('Only participants of this negotiation can counter.'),
      );
    }

    if (newPrice < minPrice || newPrice > maxPrice) {
      return const Err(
        ValidationFailure('Counter price must be between ৳1 and ৳50,000.'),
      );
    }

    final updatedTerms = (currentOffer.terms ??
            OfferTerms(
              price: currentOffer.price,
              pickupLocation: '',
              pickupTimeWindow: '',
              dropLocation: '',
              dropTimeWindow: '',
              receiverName: '',
              receiverPhone: '',
              parcelSummary: currentOffer.parcelTitle,
              weightKg: 1.0,
            ))
        .copyWith(
      price: newPrice,
      pickupLocation: newPickupLocation,
      pickupTimeWindow: newPickupTimeWindow,
      dropLocation: newDropLocation,
      dropTimeWindow: newDropTimeWindow,
    );

    final superseded = currentOffer.copyWith(
      status: OfferStatus.superseded,
      updatedAt: currentTime,
    );

    final nextVersion = currentOffer.version + 1;
    final counter = currentOffer.copyWith(
      id: '${currentOffer.id}_v$nextVersion',
      version: nextVersion,
      price: newPrice,
      terms: updatedTerms,
      status: OfferStatus.proposed,
      lastCounterBy: counterProposerId,
      lastProposedBy: counterProposerId,
      senderAccepted: false,
      travellerAccepted: false,
      expiresAt: currentTime.add(offerExpirationDuration),
      updatedAt: currentTime,
    );

    return Ok((supersededOffer: superseded, counterOffer: counter));
  }

  /// Accepts an offer, tying agreement to the specific version number.
  static Result<Offer> acceptOffer({
    required Offer offer,
    required String acceptingUserId,
    required int atVersion,
    DateTime? now,
  }) {
    final currentTime = now ?? DateTime.now();

    if (!offer.isActionable) {
      return Err<Offer>(
        ValidationFailure('Offer cannot be accepted in status: ${offer.status.name}'),
      );
    }

    if (offer.isExpired(now: currentTime)) {
      return const Err<Offer>(
        ValidationFailure('Offer has expired (48 hour window elapsed). Acceptance is void.'),
      );
    }

    if (offer.version != atVersion) {
      return Err<Offer>(
        ValidationFailure(
          'Terms have changed (v${offer.version} active, attempted v$atVersion). Acceptance void.',
        ),
      );
    }

    if (acceptingUserId == offer.effectiveProposedBy) {
      return const Err<Offer>(
        ValidationFailure('Only the receiving counter-party can accept the proposal.'),
      );
    }

    if (acceptingUserId != offer.senderId && acceptingUserId != offer.travellerId) {
      return const Err<Offer>(
        ValidationFailure('Unauthorized user cannot accept this offer.'),
      );
    }

    final isSender = acceptingUserId == offer.senderId;

    final accepted = offer.copyWith(
      status: OfferStatus.accepted,
      senderAccepted: isSender ? true : offer.senderAccepted,
      travellerAccepted: !isSender ? true : offer.travellerAccepted,
      updatedAt: currentTime,
    );

    return Ok<Offer>(accepted);
  }

  /// Rejects an offer proposal.
  static Result<Offer> rejectOffer({
    required Offer offer,
    required String rejectingUserId,
    DateTime? now,
  }) {
    final currentTime = now ?? DateTime.now();

    if (!offer.isActionable) {
      return Err<Offer>(
        ValidationFailure('Cannot reject offer in status: ${offer.status.name}'),
      );
    }

    if (rejectingUserId != offer.senderId && rejectingUserId != offer.travellerId) {
      return const Err<Offer>(
        ValidationFailure('Unauthorized user cannot reject this offer.'),
      );
    }

    final rejected = offer.copyWith(
      status: OfferStatus.rejected,
      updatedAt: currentTime,
    );

    return Ok<Offer>(rejected);
  }

  /// Marks a pending offer as outdated when the underlying post (trip/parcel) is edited.
  static Offer markOutdated(Offer offer, {DateTime? now}) {
    return offer.copyWith(
      status: OfferStatus.outdated,
      updatedAt: now ?? DateTime.now(),
    );
  }

  /// Marks a pending offer as closed when another offer on the parcel is accepted.
  static Offer markClosed(Offer offer, {DateTime? now}) {
    return offer.copyWith(
      status: OfferStatus.closed,
      updatedAt: now ?? DateTime.now(),
    );
  }

  /// Expires an offer if 48 hours have elapsed without response.
  static Offer expireIfDue(Offer offer, {DateTime? now}) {
    final currentTime = now ?? DateTime.now();
    if (offer.isActionable && offer.isExpired(now: currentTime)) {
      return offer.copyWith(
        status: OfferStatus.expired,
        updatedAt: currentTime,
      );
    }
    return offer;
  }
}
