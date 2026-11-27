import 'package:corridorshare/core/utils/result.dart';
import 'package:corridorshare/features/matching/domain/services/match_engine.dart';
import 'package:corridorshare/features/parcels/domain/entities/parcel.dart';
import 'package:corridorshare/features/trips/domain/entities/trip.dart';
import 'package:corridorshare/features/trips/domain/repositories/trip_repository.dart';

/// Finds all trips that strictly qualify as a match for the given [parcel].
///
/// Uses the single authoritative domain [MatchEngine] (Part 1.3).
class FindTripsForParcel {
  const FindTripsForParcel(this._tripRepository);

  final TripRepository _tripRepository;

  Future<Result<List<Trip>>> call(Parcel parcel, {DateTime? now}) async {
    final result = await _tripRepository.getTrips(
      fromDistrict: parcel.fromDistrict,
      toDistrict: parcel.toDistrict,
    );

    return result.fold(
      (trips) {
        final matches = trips
            .where((trip) => MatchEngine.isMatch(
                  trip: trip,
                  parcel: parcel,
                  now: now,
                ))
            .toList();

        return Ok<List<Trip>>(matches);
      },
      (failure) => Err<List<Trip>>(failure),
    );
  }
}
