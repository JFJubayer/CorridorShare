import 'package:corridorshare/core/di/injection.dart';
import 'package:corridorshare/features/auth/presentation/providers/auth_providers.dart';
import 'package:corridorshare/features/delivery/domain/entities/delivery.dart';
import 'package:corridorshare/features/delivery/domain/entities/delivery_status.dart';
import 'package:corridorshare/features/delivery/domain/usecases/confirm_pickup.dart';
import 'package:corridorshare/features/delivery/domain/usecases/get_delivery.dart';
import 'package:corridorshare/features/delivery/domain/usecases/report_dispute.dart';
import 'package:corridorshare/features/delivery/domain/usecases/verify_delivery.dart';
import 'package:corridorshare/features/offers/domain/entities/offer.dart';
import 'package:corridorshare/features/offers/domain/entities/offer_status.dart';
import 'package:corridorshare/features/parcels/presentation/providers/parcel_providers.dart';
import 'package:corridorshare/features/wallet/presentation/providers/wallet_providers.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

export 'package:corridorshare/core/di/injection.dart'
    show deliveryDataSourceProvider, deliveryRepositoryProvider;

final confirmPickupUseCaseProvider = Provider<ConfirmPickup>((ref) {
  return ConfirmPickup(
    ref.watch(deliveryRepositoryProvider),
    ref.watch(parcelRepositoryProvider),
  );
});

final verifyDeliveryUseCaseProvider = Provider<VerifyDelivery>((ref) {
  return VerifyDelivery(
    ref.watch(deliveryRepositoryProvider),
    ref.watch(parcelRepositoryProvider),
    releaseEscrow: ref.watch(releaseEscrowUseCaseProvider),
  );
});

final reportDisputeUseCaseProvider = Provider<ReportDispute>((ref) {
  return ReportDispute(
    ref.watch(deliveryRepositoryProvider),
    ref.watch(parcelRepositoryProvider),
  );
});

final getDeliveryUseCaseProvider = Provider<GetDelivery>((ref) {
  return GetDelivery(ref.watch(deliveryRepositoryProvider));
});

Future<Delivery?> _hydrateDeliveryFromOffer(Ref ref, Offer offer) async {
  if (offer.status != OfferStatus.accepted || offer.price <= 0) {
    return null;
  }
  final now = DateTime.now();
  final repository = ref.read(deliveryRepositoryProvider);
  // A repository that checks the PIN remotely issues it itself, to the
  // sender only; a PIN made up here would be shown but never accepted.
  final pin = repository.checksPinRemotely
      ? ''
      : ((offer.id.hashCode.abs() % 9000) + 1000).toString();
  final delivery = Delivery(
    id: offer.id,
    parcelId: offer.parcelId,
    tripId: offer.tripId,
    senderId: offer.senderId,
    senderName: offer.senderName,
    travellerId: offer.travellerId,
    travellerName: offer.travellerName,
    parcelTitle: offer.parcelTitle,
    fromDistrict: offer.fromDistrict,
    toDistrict: offer.toDistrict,
    agreedPrice: offer.price,
    status: DeliveryStatus.matched,
    verificationPin: pin,
    createdAt: offer.createdAt,
    updatedAt: now,
  );
  try {
    final created = await repository.createDelivery(delivery);
    return created.fold((d) => d, (_) => delivery);
  } catch (_) {
    return delivery;
  }
}

Future<Delivery?> _recoverDeliveryForKey(Ref ref, String key) async {
  final offerRepo = ref.read(offerRepositoryProvider);

  // 1. Direct lookup by offerId
  try {
    final offerRes = await offerRepo.getOfferById(key);
    if (offerRes.isOk) {
      final hydrated = await _hydrateDeliveryFromOffer(ref, offerRes.getOrThrow());
      if (hydrated != null) return hydrated;
    }
  } catch (_) {}

  // 2. Lookup by parcelId
  try {
    final parcelOffersRes = await offerRepo.getOffersForParcel(key);
    if (parcelOffersRes.isOk) {
      for (final offer in parcelOffersRes.getOrThrow()) {
        final hydrated = await _hydrateDeliveryFromOffer(ref, offer);
        if (hydrated != null) return hydrated;
      }
    }
  } catch (_) {}

  // 3. Scan current user's accepted offers (covers cross-device / Firestore sync)
  final uid = ref.read(currentUserProvider)?.id;
  if (uid != null && uid.isNotEmpty) {
    try {
      final userOffersRes = await offerRepo.getOffersForUser(uid);
      if (userOffersRes.isOk) {
        for (final offer in userOffersRes.getOrThrow()) {
          if (offer.id == key || offer.parcelId == key) {
            final hydrated = await _hydrateDeliveryFromOffer(ref, offer);
            if (hydrated != null) return hydrated;
          }
        }
      }
    } catch (_) {}
  }

  return null;
}

final deliveryByIdProvider =
    FutureProvider.family<Delivery, String>((ref, id) async {
  final useCase = ref.watch(getDeliveryUseCaseProvider);
  final result = await useCase.byId(id);
  if (result.isOk) {
    return result.getOrThrow();
  }

  final byParcel = await useCase.byParcelId(id);
  if (byParcel.isOk) {
    return byParcel.getOrThrow();
  }

  final recovered = await _recoverDeliveryForKey(ref, id);
  if (recovered != null) {
    return recovered;
  }

  return result.fold(
    (delivery) => delivery,
    (failure) => throw failure,
  );
});

final deliveryForParcelProvider =
    FutureProvider.family<Delivery, String>((ref, parcelId) async {
  final result = await ref.watch(getDeliveryUseCaseProvider).byParcelId(parcelId);
  if (result.isOk) {
    return result.getOrThrow();
  }

  final recovered = await _recoverDeliveryForKey(ref, parcelId);
  if (recovered != null) {
    return recovered;
  }

  return result.fold(
    (delivery) => delivery,
    (failure) => throw failure,
  );
});

final userDeliveriesProvider =
    FutureProvider.family<List<Delivery>, String>((ref, userId) async {
  final result = await ref.watch(getDeliveryUseCaseProvider).forUser(userId);
  final existing = result.fold(
    (deliveries) => List<Delivery>.from(deliveries),
    (failure) => throw failure,
  );

  // Backfill any accepted offers whose Delivery record was not yet persisted locally/remotely
  try {
    final offersRes = await ref.read(offerRepositoryProvider).getOffersForUser(userId);
    if (offersRes.isOk) {
      for (final offer in offersRes.getOrThrow()) {
        final alreadyPresent = existing.any(
          (d) => d.id == offer.id || d.parcelId == offer.parcelId,
        );
        if (!alreadyPresent) {
          final hydrated = await _hydrateDeliveryFromOffer(ref, offer);
          if (hydrated != null) {
            existing.add(hydrated);
          }
        }
      }
    }
  } catch (_) {}

  return existing;
});

class DeliveryActionController extends StateNotifier<AsyncValue<void>> {
  DeliveryActionController(this._ref) : super(const AsyncValue<void>.data(null));

  final Ref _ref;

  Future<bool> confirmPickup({
    required String deliveryId,
    required String photoUrl,
    String? notes,
  }) async {
    state = const AsyncValue<void>.loading();
    final result = await _ref.read(confirmPickupUseCaseProvider)(
      deliveryId: deliveryId,
      photoUrl: photoUrl,
      notes: notes,
    );
    return result.fold(
      (delivery) {
        state = const AsyncValue<void>.data(null);
        _ref.invalidate(deliveryByIdProvider(deliveryId));
        _ref.invalidate(deliveryForParcelProvider(delivery.parcelId));
        _ref.invalidate(userDeliveriesProvider);
        _ref.invalidate(parcelsFeedProvider);
        _ref.invalidate(myParcelsProvider);
        return true;
      },
      (failure) {
        state = AsyncValue<void>.error(failure, StackTrace.current);
        return false;
      },
    );
  }

  Future<bool> verifyDelivery({
    required String deliveryId,
    required String inputPin,
    String? photoUrl,
  }) async {
    state = const AsyncValue<void>.loading();
    final result = await _ref.read(verifyDeliveryUseCaseProvider)(
      deliveryId: deliveryId,
      inputPin: inputPin,
      photoUrl: photoUrl,
    );
    return result.fold(
      (delivery) {
        state = const AsyncValue<void>.data(null);
        _ref.invalidate(deliveryByIdProvider(deliveryId));
        _ref.invalidate(deliveryForParcelProvider(delivery.parcelId));
        _ref.invalidate(userDeliveriesProvider);
        _ref.invalidate(parcelsFeedProvider);
        _ref.invalidate(myParcelsProvider);
        return true;
      },
      (failure) {
        state = AsyncValue<void>.error(failure, StackTrace.current);
        return false;
      },
    );
  }

  Future<bool> reportDispute({
    required String deliveryId,
    required String reason,
    required String reporterId,
  }) async {
    state = const AsyncValue<void>.loading();
    final result = await _ref.read(reportDisputeUseCaseProvider)(
      deliveryId: deliveryId,
      reason: reason,
      reporterId: reporterId,
    );
    return result.fold(
      (delivery) {
        state = const AsyncValue<void>.data(null);
        _ref.invalidate(deliveryByIdProvider(deliveryId));
        _ref.invalidate(deliveryForParcelProvider(delivery.parcelId));
        _ref.invalidate(userDeliveriesProvider);
        _ref.invalidate(parcelsFeedProvider);
        _ref.invalidate(myParcelsProvider);
        return true;
      },
      (failure) {
        state = AsyncValue<void>.error(failure, StackTrace.current);
        return false;
      },
    );
  }
}

final deliveryActionControllerProvider =
    StateNotifierProvider<DeliveryActionController, AsyncValue<void>>((ref) {
  return DeliveryActionController(ref);
});
