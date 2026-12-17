import 'package:corridorshare/features/delivery/data/models/delivery_dto.dart';

abstract class DeliveryDataSource {
  /// Whether pickup, hand-over and dispute also move the parcel to the same
  /// status, in the same atomic write. Callers must then not update the
  /// parcel themselves.
  bool get keepsParcelInStep;

  /// Whether the hand-over PIN is issued and checked by the backend and kept
  /// secret from the traveller. Callers must then neither make up a PIN nor
  /// compare one: [verifyDelivery] reports a wrong PIN itself.
  bool get checksPinRemotely;

  Future<DeliveryDto> getDeliveryById(String id);

  Future<DeliveryDto> getDeliveryByParcelId(String parcelId);

  Future<List<DeliveryDto>> getDeliveriesForUser(String userId);

  Future<List<DeliveryDto>> getAllDeliveries();

  Future<DeliveryDto> createDelivery(DeliveryDto delivery);

  Future<DeliveryDto> confirmPickup({
    required String deliveryId,
    required String photoUrl,
    String? notes,
  });

  Future<DeliveryDto> verifyDelivery({
    required String deliveryId,
    required String inputPin,
    String? photoUrl,
  });

  Future<DeliveryDto> reportDispute({
    required String deliveryId,
    required String reason,
    required String reporterId,
  });
}
