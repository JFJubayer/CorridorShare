import 'package:corridorshare/features/deals/domain/entities/deal_status.dart';
import 'package:corridorshare/features/offers/domain/entities/offer_terms.dart';

/// Authoritative Deal entity representing an accepted and locked agreement (Part 1.4 & 1.6).
class Deal {
  const Deal({
    required this.id,
    required this.offerId,
    required this.parcelId,
    required this.tripId,
    required this.senderId,
    required this.senderName,
    required this.travellerId,
    required this.travellerName,
    required this.parcelTitle,
    required this.fromDistrict,
    required this.toDistrict,
    required this.agreedPrice,
    required this.agreedTerms,
    this.status = DealStatus.agreed,
    required this.pickupOtp,
    required this.deliveryOtp,
    this.pickupAttempts = 0,
    this.deliveryAttempts = 0,
    required this.paymentDeadline,
    required this.agreedAt,
    this.escrowedAt,
    this.pickedUpAt,
    this.deliveredAt,
    this.releasedAt,
    this.cancelledAt,
    this.cancelledBy,
    this.cancellationReason,
    this.disputedAt,
    this.disputedBy,
    this.disputeReason,
    this.disputeResolvedAt,
    this.disputeResolution,
  });

  factory Deal.fromJson(Map<String, dynamic> json) => Deal(
        id: json['id'] as String? ?? '',
        offerId: json['offerId'] as String? ?? '',
        parcelId: json['parcelId'] as String? ?? '',
        tripId: json['tripId'] as String? ?? '',
        senderId: json['senderId'] as String? ?? '',
        senderName: json['senderName'] as String? ?? '',
        travellerId: json['travellerId'] as String? ?? '',
        travellerName: json['travellerName'] as String? ?? '',
        parcelTitle: json['parcelTitle'] as String? ?? '',
        fromDistrict: json['fromDistrict'] as String? ?? '',
        toDistrict: json['toDistrict'] as String? ?? '',
        agreedPrice: (json['agreedPrice'] as num?)?.toDouble() ?? 0.0,
        agreedTerms: OfferTerms.fromJson(
          json['agreedTerms'] as Map<String, dynamic>? ?? {},
        ),
        status: DealStatus.values.firstWhere(
          (e) => e.name == json['status'],
          orElse: () => DealStatus.agreed,
        ),
        pickupOtp: json['pickupOtp'] as String? ?? '',
        deliveryOtp: json['deliveryOtp'] as String? ?? '',
        pickupAttempts: json['pickupAttempts'] as int? ?? 0,
        deliveryAttempts: json['deliveryAttempts'] as int? ?? 0,
        paymentDeadline: DateTime.parse(
          json['paymentDeadline'] as String? ??
              DateTime.now().toIso8601String(),
        ),
        agreedAt: DateTime.parse(
          json['agreedAt'] as String? ?? DateTime.now().toIso8601String(),
        ),
        escrowedAt: json['escrowedAt'] != null
            ? DateTime.tryParse(json['escrowedAt'] as String)
            : null,
        pickedUpAt: json['pickedUpAt'] != null
            ? DateTime.tryParse(json['pickedUpAt'] as String)
            : null,
        deliveredAt: json['deliveredAt'] != null
            ? DateTime.tryParse(json['deliveredAt'] as String)
            : null,
        releasedAt: json['releasedAt'] != null
            ? DateTime.tryParse(json['releasedAt'] as String)
            : null,
        cancelledAt: json['cancelledAt'] != null
            ? DateTime.tryParse(json['cancelledAt'] as String)
            : null,
        cancelledBy: json['cancelledBy'] as String?,
        cancellationReason: json['cancellationReason'] as String?,
        disputedAt: json['disputedAt'] != null
            ? DateTime.tryParse(json['disputedAt'] as String)
            : null,
        disputedBy: json['disputedBy'] as String?,
        disputeReason: json['disputeReason'] as String?,
        disputeResolvedAt: json['disputeResolvedAt'] != null
            ? DateTime.tryParse(json['disputeResolvedAt'] as String)
            : null,
        disputeResolution: json['disputeResolution'] as String?,
      );

  final String id;
  final String offerId;
  final String parcelId;
  final String tripId;
  final String senderId;
  final String senderName;
  final String travellerId;
  final String travellerName;
  final String parcelTitle;
  final String fromDistrict;
  final String toDistrict;
  final double agreedPrice;
  final OfferTerms agreedTerms;
  final DealStatus status;
  final String pickupOtp;
  final String deliveryOtp;
  final int pickupAttempts;
  final int deliveryAttempts;
  final DateTime paymentDeadline;
  final DateTime agreedAt;
  final DateTime? escrowedAt;
  final DateTime? pickedUpAt;
  final DateTime? deliveredAt;
  final DateTime? releasedAt;
  final DateTime? cancelledAt;
  final String? cancelledBy;
  final String? cancellationReason;
  final DateTime? disputedAt;
  final String? disputedBy;
  final String? disputeReason;
  final DateTime? disputeResolvedAt;
  final String? disputeResolution;

  static const int maxOtpAttempts = 5;

  bool get isPaymentExpired =>
      status == DealStatus.agreed && DateTime.now().isAfter(paymentDeadline);

  bool isPaymentExpiredAt(DateTime now) =>
      status == DealStatus.agreed && now.isAfter(paymentDeadline);

  Deal copyWith({
    String? id,
    String? offerId,
    String? parcelId,
    String? tripId,
    String? senderId,
    String? senderName,
    String? travellerId,
    String? travellerName,
    String? parcelTitle,
    String? fromDistrict,
    String? toDistrict,
    double? agreedPrice,
    OfferTerms? agreedTerms,
    DealStatus? status,
    String? pickupOtp,
    String? deliveryOtp,
    int? pickupAttempts,
    int? deliveryAttempts,
    DateTime? paymentDeadline,
    DateTime? agreedAt,
    DateTime? escrowedAt,
    DateTime? pickedUpAt,
    DateTime? deliveredAt,
    DateTime? releasedAt,
    DateTime? cancelledAt,
    String? cancelledBy,
    String? cancellationReason,
    DateTime? disputedAt,
    String? disputedBy,
    String? disputeReason,
    DateTime? disputeResolvedAt,
    String? disputeResolution,
  }) {
    return Deal(
      id: id ?? this.id,
      offerId: offerId ?? this.offerId,
      parcelId: parcelId ?? this.parcelId,
      tripId: tripId ?? this.tripId,
      senderId: senderId ?? this.senderId,
      senderName: senderName ?? this.senderName,
      travellerId: travellerId ?? this.travellerId,
      travellerName: travellerName ?? this.travellerName,
      parcelTitle: parcelTitle ?? this.parcelTitle,
      fromDistrict: fromDistrict ?? this.fromDistrict,
      toDistrict: toDistrict ?? this.toDistrict,
      agreedPrice: agreedPrice ?? this.agreedPrice,
      agreedTerms: agreedTerms ?? this.agreedTerms,
      status: status ?? this.status,
      pickupOtp: pickupOtp ?? this.pickupOtp,
      deliveryOtp: deliveryOtp ?? this.deliveryOtp,
      pickupAttempts: pickupAttempts ?? this.pickupAttempts,
      deliveryAttempts: deliveryAttempts ?? this.deliveryAttempts,
      paymentDeadline: paymentDeadline ?? this.paymentDeadline,
      agreedAt: agreedAt ?? this.agreedAt,
      escrowedAt: escrowedAt ?? this.escrowedAt,
      pickedUpAt: pickedUpAt ?? this.pickedUpAt,
      deliveredAt: deliveredAt ?? this.deliveredAt,
      releasedAt: releasedAt ?? this.releasedAt,
      cancelledAt: cancelledAt ?? this.cancelledAt,
      cancelledBy: cancelledBy ?? this.cancelledBy,
      cancellationReason: cancellationReason ?? this.cancellationReason,
      disputedAt: disputedAt ?? this.disputedAt,
      disputedBy: disputedBy ?? this.disputedBy,
      disputeReason: disputeReason ?? this.disputeReason,
      disputeResolvedAt: disputeResolvedAt ?? this.disputeResolvedAt,
      disputeResolution: disputeResolution ?? this.disputeResolution,
    );
  }

  Map<String, dynamic> toJson() => {
        'id': id,
        'offerId': offerId,
        'parcelId': parcelId,
        'tripId': tripId,
        'senderId': senderId,
        'senderName': senderName,
        'travellerId': travellerId,
        'travellerName': travellerName,
        'parcelTitle': parcelTitle,
        'fromDistrict': fromDistrict,
        'toDistrict': toDistrict,
        'agreedPrice': agreedPrice,
        'agreedTerms': agreedTerms.toJson(),
        'status': status.name,
        'pickupOtp': pickupOtp,
        'deliveryOtp': deliveryOtp,
        'pickupAttempts': pickupAttempts,
        'deliveryAttempts': deliveryAttempts,
        'paymentDeadline': paymentDeadline.toIso8601String(),
        'agreedAt': agreedAt.toIso8601String(),
        'escrowedAt': escrowedAt?.toIso8601String(),
        'pickedUpAt': pickedUpAt?.toIso8601String(),
        'deliveredAt': deliveredAt?.toIso8601String(),
        'releasedAt': releasedAt?.toIso8601String(),
        'cancelledAt': cancelledAt?.toIso8601String(),
        'cancelledBy': cancelledBy,
        'cancellationReason': cancellationReason,
        'disputedAt': disputedAt?.toIso8601String(),
        'disputedBy': disputedBy,
        'disputeReason': disputeReason,
        'disputeResolvedAt': disputeResolvedAt?.toIso8601String(),
        'disputeResolution': disputeResolution,
      };
}
