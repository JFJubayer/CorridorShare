import 'package:corridorshare/features/parcels/domain/entities/parcel.dart';
import 'package:corridorshare/features/parcels/domain/entities/parcel_status.dart';
import 'package:corridorshare/features/trips/domain/entities/trip.dart';
import 'package:corridorshare/features/trips/domain/entities/trip_status.dart';

/// Returns true if [parcel] belongs in history (terminal status or past deadline while open).
bool isParcelPast(Parcel parcel, {DateTime? now}) {
  final current = now ?? DateTime.now();
  if (parcel.status.isTerminal) return true;
  if (parcel.status == ParcelStatus.open && parcel.deadline.isBefore(current)) {
    return true;
  }
  return false;
}

/// Returns true if [parcel] went past its deadline without being matched.
bool isParcelNotMatched(Parcel parcel, {DateTime? now}) {
  final current = now ?? DateTime.now();
  if (parcel.status == ParcelStatus.expired) return true;
  return parcel.status == ParcelStatus.open &&
      parcel.deadline.isBefore(current);
}

/// Returns true if [trip] belongs in history (terminal status or departure date has passed).
bool isTripPast(Trip trip, {DateTime? now}) {
  final current = now ?? DateTime.now();
  if (trip.status.isTerminal) return true;
  return trip.departureDate.isBefore(current);
}

/// Returns true if [trip] went past its departure time without any matched/booked parcels.
bool isTripNotMatched(Trip trip, {DateTime? now}) {
  final current = now ?? DateTime.now();
  if (trip.bookedKg > 0) return false;
  if (trip.status == TripStatus.expired) return true;
  return trip.status == TripStatus.open &&
      trip.departureDate.isBefore(current);
}

