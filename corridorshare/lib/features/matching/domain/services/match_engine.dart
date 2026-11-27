import 'package:corridorshare/features/matching/domain/entities/match_check.dart';
import 'package:corridorshare/features/parcels/domain/entities/parcel.dart';
import 'package:corridorshare/features/parcels/domain/entities/parcel_status.dart';
import 'package:corridorshare/features/trips/domain/entities/trip.dart';
import 'package:corridorshare/features/trips/domain/entities/trip_status.dart';

/// Failure reasons when a trip and parcel do not qualify as a match.
enum MatchFailureReason {
  routeMismatch,
  departureInPast,
  departureAfterDeadline,
  insufficientCapacity,
  prohibitedCategory,
  sameOwner,
  tripNotOpen,
  parcelNotOpen,
}

/// Comprehensive evaluation result for a (Trip, Parcel) pairing.
class MatchEvaluation {
  const MatchEvaluation({
    required this.isMatch,
    required this.failureReasons,
    required this.spareKg,
  });

  final bool isMatch;
  final List<MatchFailureReason> failureReasons;
  final double spareKg;

  bool hasFailure(MatchFailureReason reason) => failureReasons.contains(reason);
}

/// Single authoritative domain matching engine for CorridorShare (Part 1.3).
///
/// A trip and a parcel match ONLY IF all 6 rules pass:
/// 1. Same route: exact city match (from and to equal).
/// 2. Trip departure is on or before parcel deadline, and not in the past.
/// 3. Trip spare kg (capacity minus kg already booked/reserved) is at least parcel weight.
/// 4. Parcel category is NOT in the trip's no-carry list.
/// 5. Different owners (travellerId != senderId).
/// 6. Both posts are in 'open' status.
class MatchEngine {
  const MatchEngine._();

  /// Evaluates whether a [trip] and [parcel] meet all 6 matching criteria.
  ///
  /// [now] defaults to [DateTime.now()] and can be injected for deterministic testing.
  static MatchEvaluation evaluate({
    required Trip trip,
    required Parcel parcel,
    DateTime? now,
  }) {
    final currentTime = now ?? DateTime.now();
    final failures = <MatchFailureReason>[];

    // 1. Same route: from and to equal (exact district match)
    final sameOrigin = trip.fromDistrict.trim().toLowerCase() ==
        parcel.fromDistrict.trim().toLowerCase();
    final sameDestination = trip.toDistrict.trim().toLowerCase() ==
        parcel.toDistrict.trim().toLowerCase();
    if (!sameOrigin || !sameDestination) {
      failures.add(MatchFailureReason.routeMismatch);
    }

    // 2. Trip departure not in the past and on or before parcel deadline
    if (trip.departureDate.isBefore(currentTime)) {
      failures.add(MatchFailureReason.departureInPast);
    }
    if (trip.departureDate.isAfter(parcel.deadline)) {
      failures.add(MatchFailureReason.departureAfterDeadline);
    }

    // 3. Trip spare kg >= parcel weight
    final spareKg = trip.capacityKg - trip.bookedKg;
    if (parcel.weightKg <= 0 || spareKg < (parcel.weightKg - 0.001)) {
      failures.add(MatchFailureReason.insufficientCapacity);
    }

    // 4. Parcel category is NOT in the trip's no-carry list
    if (MatchCheck.isBlockedByNoCarry(trip: trip, parcel: parcel)) {
      failures.add(MatchFailureReason.prohibitedCategory);
    }

    // 5. Different owners (never match with self)
    if (trip.travellerId.isNotEmpty &&
        parcel.senderId.isNotEmpty &&
        trip.travellerId == parcel.senderId) {
      failures.add(MatchFailureReason.sameOwner);
    }

    // 6. Both posts are 'open'
    if (trip.status != TripStatus.open) {
      failures.add(MatchFailureReason.tripNotOpen);
    }
    if (parcel.status != ParcelStatus.open) {
      failures.add(MatchFailureReason.parcelNotOpen);
    }

    return MatchEvaluation(
      isMatch: failures.isEmpty,
      failureReasons: failures,
      spareKg: spareKg > 0 ? spareKg : 0.0,
    );
  }

  /// Convenience boolean check wrapping [evaluate].
  static bool isMatch({
    required Trip trip,
    required Parcel parcel,
    DateTime? now,
  }) {
    return evaluate(trip: trip, parcel: parcel, now: now).isMatch;
  }
}
