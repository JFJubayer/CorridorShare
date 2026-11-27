import 'package:corridorshare/features/offers/domain/entities/offer_status.dart';
import 'package:corridorshare/features/offers/domain/entities/offer_terms.dart';
import 'package:freezed_annotation/freezed_annotation.dart';

part 'offer.freezed.dart';

/// Represents a negotiated, versioned offer between a sender and traveller (Part 1.4).
@freezed
abstract class Offer with _$Offer {
  const factory Offer({
    required String id,
    required String parcelId,
    required String tripId,
    required String senderId,
    required String senderName,
    required String travellerId,
    required String travellerName,
    required String parcelTitle,
    required String fromDistrict,
    required String toDistrict,
    required double price,
    required OfferStatus status,
    required String lastCounterBy,
    @Default(1) int version,
    OfferTerms? terms,
    String? lastProposedBy,
    DateTime? expiresAt,
    @Default(5.0) double travellerRating,
    @Default(0) int travellerTripsCount,
    @Default(false) bool isTravellerVerified,
    @Default(<String>[]) List<String> noCarryTags,
    @Default(false) bool senderAccepted,
    @Default(false) bool travellerAccepted,
    required DateTime createdAt,
    required DateTime updatedAt,
  }) = _Offer;
}

extension OfferX on Offer {
  /// The effective user ID who submitted the latest version of terms.
  String get effectiveProposedBy =>
      (lastProposedBy != null && lastProposedBy!.isNotEmpty)
          ? lastProposedBy!
          : lastCounterBy;

  /// Whether the offer is in an open/actionable state.
  bool get isActionable => status.isActionable;

  /// Whether this offer version has expired past its 48-hour window.
  bool isExpired({DateTime? now}) {
    if (status == OfferStatus.expired) return true;
    final currentTime = now ?? DateTime.now();
    if (expiresAt != null && currentTime.isAfter(expiresAt!)) {
      return true;
    }
    return false;
  }

  /// Whether a given [userId] is permitted to accept this offer version (Part 1.4 Rule 3).
  ///
  /// Only the party who did NOT make the latest version can accept.
  /// Acceptance is strictly tied to the version number.
  bool canAccept(String userId, {int? atVersion, DateTime? now}) {
    if (!isActionable) return false;
    if (isExpired(now: now)) return false;
    if (atVersion != null && version != atVersion) return false;
    if (userId == effectiveProposedBy) return false;
    return userId == senderId || userId == travellerId;
  }
}
