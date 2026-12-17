import 'package:corridorshare/core/utils/result.dart';
import 'package:corridorshare/features/delivery/domain/entities/delivery.dart';
import 'package:corridorshare/features/delivery/domain/entities/delivery_status.dart';
import 'package:corridorshare/features/delivery/domain/repositories/delivery_repository.dart';
import 'package:corridorshare/features/offers/domain/entities/offer.dart';
import 'package:corridorshare/features/offers/domain/entities/offer_status.dart';
import 'package:corridorshare/features/offers/domain/repositories/offer_repository.dart';
import 'package:corridorshare/features/parcels/domain/entities/parcel_status.dart';
import 'package:corridorshare/features/parcels/domain/repositories/parcel_repository.dart';
import 'package:corridorshare/features/trips/domain/entities/trip_status.dart';
import 'package:corridorshare/features/trips/domain/repositories/trip_repository.dart';
import 'package:corridorshare/features/wallet/domain/usecases/wallet_usecases.dart';

class AcceptOffer {
  const AcceptOffer(
    this._offerRepository,
    this._parcelRepository, {
    this._tripRepository,
    this._holdEscrow,
    this._deliveryRepository,
  });

  final OfferRepository _offerRepository;
  final ParcelRepository _parcelRepository;
  final TripRepository? _tripRepository;
  final HoldEscrow? _holdEscrow;
  final DeliveryRepository? _deliveryRepository;

  Future<Result<Offer>> call(
    String offerId, {
    String? acceptedByUserId,
  }) async {
    final result = await _offerRepository.acceptOffer(
      offerId,
      acceptedByUserId: acceptedByUserId,
    );

    switch (result) {
      case Ok<Offer>(:final value):
        if (value.status == OfferStatus.accepted) {
          // A repository that settles the agreement atomically has already
          // matched the parcel, reserved the trip and created the delivery,
          // in the same write that accepted the offer.
          final bool settled = _offerRepository.settlesAgreementAtomically;

          if (!settled) {
            try {
              await _parcelRepository.updateParcelStatus(
                id: value.parcelId,
                status: ParcelStatus.matched,
              );
            } catch (_) {
              // Parcel status transition non-blocking for offer acceptance
            }
          }

          // Decrement trip capacity & increment bookedKg (transition to full if capacity reached)
          if (!settled && _tripRepository != null && value.tripId.isNotEmpty) {
            try {
              final tripRes = await _tripRepository.getTripById(value.tripId);
              if (tripRes.isOk) {
                final trip = tripRes.getOrThrow();
                double parcelWeight = value.terms?.weightKg ?? 0.0;
                if (parcelWeight <= 0) {
                  final parcelRes =
                      await _parcelRepository.getParcelById(value.parcelId);
                  if (parcelRes.isOk) {
                    parcelWeight = parcelRes.getOrThrow().weightKg;
                  }
                }
                final newBookedKg = trip.bookedKg + parcelWeight;
                final isTripFull = newBookedKg >= (trip.capacityKg - 0.001);
                final updatedTrip = trip.copyWith(
                  bookedKg: newBookedKg,
                  status: isTripFull ? TripStatus.full : trip.status,
                );
                await _tripRepository.updateTrip(updatedTrip);
              }
            } catch (_) {
              // Trip capacity update non-blocking
            }
          }

          // Hold funds in escrow for agreed price
          if (_holdEscrow != null &&
              value.senderId.isNotEmpty &&
              value.price > 0) {
            try {
              await _holdEscrow(
                userId: value.senderId,
                amount: value.price,
                referenceId: value.id,
                description: 'Escrow hold for ${value.parcelTitle}',
              );
            } catch (_) {
              // Escrow hold non-blocking
            }
          }

          // Create authoritative Delivery record for lifecycle tracking
          if (!settled &&
              _deliveryRepository != null &&
              value.id.isNotEmpty) {
            try {
              final now = DateTime.now();
              final pin =
                  ((value.id.hashCode.abs() % 9000) + 1000).toString();
              await _deliveryRepository.createDelivery(
                Delivery(
                  id: value.id,
                  parcelId: value.parcelId,
                  tripId: value.tripId,
                  senderId: value.senderId,
                  senderName: value.senderName,
                  travellerId: value.travellerId,
                  travellerName: value.travellerName,
                  parcelTitle: value.parcelTitle,
                  fromDistrict: value.fromDistrict,
                  toDistrict: value.toDistrict,
                  agreedPrice: value.price,
                  status: DeliveryStatus.matched,
                  verificationPin: pin,
                  createdAt: now,
                  updatedAt: now,
                ),
              );
            } catch (_) {
              // Delivery creation non-blocking
            }
          }
        }
        return Ok<Offer>(value);
      case Err<Offer>(:final failure):
        return Err<Offer>(failure);
    }
  }
}
