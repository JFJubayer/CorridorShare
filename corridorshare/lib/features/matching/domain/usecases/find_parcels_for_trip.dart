import 'package:corridorshare/core/utils/result.dart';
import 'package:corridorshare/features/matching/domain/services/match_engine.dart';
import 'package:corridorshare/features/parcels/domain/entities/parcel.dart';
import 'package:corridorshare/features/parcels/domain/repositories/parcel_repository.dart';
import 'package:corridorshare/features/trips/domain/entities/trip.dart';

/// Finds all parcels that strictly qualify as a match for the given [trip].
///
/// Uses the single authoritative domain [MatchEngine] (Part 1.3).
class FindParcelsForTrip {
  const FindParcelsForTrip(this._parcelRepository);

  final ParcelRepository _parcelRepository;

  Future<Result<List<Parcel>>> call(Trip trip, {DateTime? now}) async {
    final result = await _parcelRepository.getParcels(
      fromDistrict: trip.fromDistrict,
      toDistrict: trip.toDistrict,
    );

    return result.fold(
      (parcels) {
        final matches = parcels
            .where((parcel) => MatchEngine.isMatch(
                  trip: trip,
                  parcel: parcel,
                  now: now,
                ))
            .toList();

        return Ok<List<Parcel>>(matches);
      },
      (failure) => Err<List<Parcel>>(failure),
    );
  }
}
