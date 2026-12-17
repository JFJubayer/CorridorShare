import 'package:corridorshare/core/utils/result.dart';
import 'package:corridorshare/features/offers/domain/entities/offer.dart';

abstract class OfferRepository {
  /// Whether [acceptOffer], when it completes an agreement, also marks the
  /// parcel as matched, reserves the trip's capacity and creates the delivery
  /// in the same atomic write. Callers must then not repeat those steps.
  bool get settlesAgreementAtomically;

  Future<Result<Offer>> createOffer(Offer offer);

  Future<Result<Offer>> counterOffer({
    required String offerId,
    required double newPrice,
    required String counterByUserId,
  });

  Future<Result<Offer>> acceptOffer(
    String offerId, {
    String? acceptedByUserId,
  });

  Future<Result<Offer>> rejectOffer(String offerId);

  Future<Result<Offer>> getOfferById(String offerId);

  Future<Result<List<Offer>>> getOffersForUser(String userId);

  Future<Result<List<Offer>>> getOffersForParcel(String parcelId);
}
