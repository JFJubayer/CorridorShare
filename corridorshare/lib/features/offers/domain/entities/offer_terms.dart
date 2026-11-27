/// Versioned terms snapshot for an offer agreement (Part 1.4).
///
/// Both parties review and agree to identical terms snapshot with no hidden fields.
class OfferTerms {
  const OfferTerms({
    required this.price,
    required this.pickupLocation,
    required this.pickupTimeWindow,
    required this.dropLocation,
    required this.dropTimeWindow,
    required this.receiverName,
    required this.receiverPhone,
    required this.parcelSummary,
    required this.weightKg,
    this.noCarryAcknowledged = true,
    this.paymentRule = 'Sender pays into escrow within 24 hours of agreement',
    this.cancellationRule =
        'Free cancel before escrow; full refund before pickup; dispute only after pickup',
  });

  factory OfferTerms.fromJson(Map<String, dynamic> json) => OfferTerms(
        price: (json['price'] as num?)?.toDouble() ?? 0.0,
        pickupLocation: json['pickupLocation'] as String? ?? '',
        pickupTimeWindow: json['pickupTimeWindow'] as String? ?? '',
        dropLocation: json['dropLocation'] as String? ?? '',
        dropTimeWindow: json['dropTimeWindow'] as String? ?? '',
        receiverName: json['receiverName'] as String? ?? '',
        receiverPhone: json['receiverPhone'] as String? ?? '',
        parcelSummary: json['parcelSummary'] as String? ?? '',
        weightKg: (json['weightKg'] as num?)?.toDouble() ?? 0.0,
        noCarryAcknowledged: json['noCarryAcknowledged'] as bool? ?? true,
        paymentRule: json['paymentRule'] as String? ??
            'Sender pays into escrow within 24 hours of agreement',
        cancellationRule: json['cancellationRule'] as String? ??
            'Free cancel before escrow; full refund before pickup; dispute only after pickup',
      );

  final double price;
  final String pickupLocation;
  final String pickupTimeWindow;
  final String dropLocation;
  final String dropTimeWindow;
  final String receiverName;
  final String receiverPhone;
  final String parcelSummary;
  final double weightKg;
  final bool noCarryAcknowledged;
  final String paymentRule;
  final String cancellationRule;

  Map<String, dynamic> toJson() => {
        'price': price,
        'pickupLocation': pickupLocation,
        'pickupTimeWindow': pickupTimeWindow,
        'dropLocation': dropLocation,
        'dropTimeWindow': dropTimeWindow,
        'receiverName': receiverName,
        'receiverPhone': receiverPhone,
        'parcelSummary': parcelSummary,
        'weightKg': weightKg,
        'noCarryAcknowledged': noCarryAcknowledged,
        'paymentRule': paymentRule,
        'cancellationRule': cancellationRule,
      };

  OfferTerms copyWith({
    double? price,
    String? pickupLocation,
    String? pickupTimeWindow,
    String? dropLocation,
    String? dropTimeWindow,
    String? receiverName,
    String? receiverPhone,
    String? parcelSummary,
    double? weightKg,
    bool? noCarryAcknowledged,
    String? paymentRule,
    String? cancellationRule,
  }) {
    return OfferTerms(
      price: price ?? this.price,
      pickupLocation: pickupLocation ?? this.pickupLocation,
      pickupTimeWindow: pickupTimeWindow ?? this.pickupTimeWindow,
      dropLocation: dropLocation ?? this.dropLocation,
      dropTimeWindow: dropTimeWindow ?? this.dropTimeWindow,
      receiverName: receiverName ?? this.receiverName,
      receiverPhone: receiverPhone ?? this.receiverPhone,
      parcelSummary: parcelSummary ?? this.parcelSummary,
      weightKg: weightKg ?? this.weightKg,
      noCarryAcknowledged: noCarryAcknowledged ?? this.noCarryAcknowledged,
      paymentRule: paymentRule ?? this.paymentRule,
      cancellationRule: cancellationRule ?? this.cancellationRule,
    );
  }
}
