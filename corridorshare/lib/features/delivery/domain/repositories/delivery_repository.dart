import 'package:corridorshare/core/utils/result.dart';
import 'package:corridorshare/features/delivery/domain/entities/delivery.dart';

abstract class DeliveryRepository {
  /// Whether pickup, hand-over and dispute also move the parcel to the same
  /// status, in the same atomic write. Callers must then not update the
  /// parcel themselves.
  bool get keepsParcelInStep;

  /// Whether the hand-over PIN is issued and checked by the backend and kept
  /// secret from the traveller. Callers must then neither make up a PIN nor
  /// compare one: [verifyDelivery] reports a wrong PIN itself.
  bool get checksPinRemotely;

  Future<Result<Delivery>> getDeliveryById(String id);

  Future<Result<Delivery>> getDeliveryByParcelId(String parcelId);

  Future<Result<List<Delivery>>> getDeliveriesForUser(String userId);

  Future<Result<Delivery>> createDelivery(Delivery delivery);

  Future<Result<Delivery>> confirmPickup({
    required String deliveryId,
    required String photoUrl,
    String? notes,
  });

  Future<Result<Delivery>> verifyDelivery({
    required String deliveryId,
    required String inputPin,
    String? photoUrl,
  });

  Future<Result<Delivery>> reportDispute({
    required String deliveryId,
    required String reason,
    required String reporterId,
  });
}
