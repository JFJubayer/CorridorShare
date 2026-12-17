import 'package:corridorshare/features/offers/data/models/offer_dto.dart';

abstract class OfferDataSource {
  /// Whether [acceptOffer], when it completes an agreement, also marks the
  /// parcel as matched, reserves the trip's capacity and creates the delivery
  /// in the same atomic write. Callers must then not repeat those steps.
  bool get settlesAgreementAtomically;

  Future<OfferDto> createOffer(OfferDto offer);

  Future<OfferDto> counterOffer({
    required String offerId,
    required double newPrice,
    required String counterByUserId,
  });

  Future<OfferDto> acceptOffer(
    String offerId, {
    String? acceptedByUserId,
  });

  Future<OfferDto> rejectOffer(String offerId);

  Future<OfferDto> getOfferById(String offerId);

  Future<List<OfferDto>> getOffersForUser(String userId);

  Future<List<OfferDto>> getOffersForParcel(String parcelId);
}
