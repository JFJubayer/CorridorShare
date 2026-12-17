import 'package:cloud_firestore/cloud_firestore.dart';
import 'package:corridorshare/core/errors/failure.dart';
import 'package:corridorshare/features/trips/data/datasources/trip_datasource.dart';
import 'package:corridorshare/features/trips/data/models/trip_dto.dart';

/// Trips stored in Cloud Firestore (`trips/{tripId}`).
///
/// Every read comes from the server and every change to an existing trip runs
/// in a transaction. Nothing is cached or seeded, and failures are thrown as
/// [Failure].
class FirestoreTripDataSource implements TripDataSource {
  FirestoreTripDataSource({
    required this._firestore,
    DateTime Function()? clock,
  }) : _clock = clock ?? DateTime.now;

  /// Ids such as `trip_1718000000000`, made on the device from its clock.
  static final RegExp _clientGeneratedId = RegExp(r'^[a-z]+_\d{10,}$');

  final FirebaseFirestore _firestore;
  final DateTime Function() _clock;

  CollectionReference<Map<String, dynamic>> get _trips =>
      _firestore.collection('trips');

  @override
  Future<TripDto> createTrip(TripDto trip) async {
    if (trip.travellerId.isEmpty) {
      throw const ValidationFailure('A trip needs a traveller.');
    }
    // The server assigns the id; ids made from a device clock could collide
    // and overwrite someone else's trip.
    final DocumentReference<Map<String, dynamic>> ref =
        trip.id.isEmpty || _clientGeneratedId.hasMatch(trip.id)
            ? _trips.doc()
            : _trips.doc(trip.id);
    final TripDto item = trip.copyWith(id: ref.id);
    try {
      await ref.set(item.toJson());
    } catch (error) {
      throw _mapError(error);
    }
    return item;
  }

  @override
  Future<List<TripDto>> getTrips({
    String? fromDistrict,
    String? toDistrict,
    String? date,
  }) async {
    final DateTime now = _clock();
    final DateTime today = DateTime(now.year, now.month, now.day);
    final List<TripDto> upcoming;
    try {
      // Departure dates are ISO-8601 strings, so they sort like dates. Asking
      // only for trips that have not left yet keeps the read bounded without
      // a composite index; the day of slack covers time-zone differences and
      // the exact rules are applied below.
      final QuerySnapshot<Map<String, dynamic>> snapshot = await _trips
          .where(
            'departureDate',
            isGreaterThanOrEqualTo:
                _dayKey(DateTime(now.year, now.month, now.day - 1)),
          )
          .get();
      upcoming = snapshot.docs.map(_fromSnapshot).toList();
    } catch (error) {
      throw _mapError(error);
    }

    final DateTime? wantedDay =
        date == null || date.isEmpty ? null : DateTime.tryParse(date);
    return upcoming.where((TripDto trip) {
      if (trip.status != 'open' || trip.capacityKg <= 0) {
        return false;
      }
      final DateTime? departure = DateTime.tryParse(trip.departureDate);
      if (departure != null && _dayOf(departure).isBefore(today)) {
        return false;
      }
      if (!_matchesDistrict(fromDistrict, trip.fromDistrict) ||
          !_matchesDistrict(toDistrict, trip.toDistrict)) {
        return false;
      }
      if (wantedDay != null &&
          departure != null &&
          _dayOf(wantedDay) != _dayOf(departure)) {
        return false;
      }
      return true;
    }).toList()
      ..sort((TripDto a, TripDto b) => b.createdAt.compareTo(a.createdAt));
  }

  @override
  Future<List<TripDto>> getMyTrips(String travellerId) async {
    if (travellerId.isEmpty) {
      return const <TripDto>[];
    }
    try {
      final QuerySnapshot<Map<String, dynamic>> snapshot =
          await _trips.where('travellerId', isEqualTo: travellerId).get();
      return snapshot.docs.map(_fromSnapshot).toList()
        ..sort((TripDto a, TripDto b) => b.createdAt.compareTo(a.createdAt));
    } catch (error) {
      throw _mapError(error);
    }
  }

  @override
  Future<TripDto> getTripById(String id) async {
    try {
      return _fromSnapshot(await _doc(id).get());
    } catch (error) {
      throw _mapError(error);
    }
  }

  @override
  Future<TripDto> updateTrip(TripDto trip) {
    return _update(trip.id, (TripDto current) => trip.toJson());
  }

  @override
  Future<TripDto> updateTripStatus({
    required String id,
    required String status,
  }) {
    return _update(
      id,
      (TripDto current) => <String, dynamic>{'status': status},
    );
  }

  /// Reads the trip, which must exist, and writes [change] atomically.
  Future<TripDto> _update(
    String id,
    Map<String, dynamic> Function(TripDto current) change,
  ) async {
    try {
      final DocumentReference<Map<String, dynamic>> ref = _doc(id);
      return await _firestore.runTransaction<TripDto>(
        (Transaction transaction) async {
          final TripDto current = _fromSnapshot(await transaction.get(ref));
          final Map<String, dynamic> changes = change(current);
          transaction.update(ref, changes);
          return TripDto.fromJson(<String, dynamic>{
            ...current.toJson(),
            ...changes,
          });
        },
      );
    } catch (error) {
      throw _mapError(error);
    }
  }

  DocumentReference<Map<String, dynamic>> _doc(String id) {
    if (id.isEmpty) {
      throw const NotFoundFailure('Trip not found');
    }
    return _trips.doc(id);
  }

  static DateTime _dayOf(DateTime moment) =>
      DateTime(moment.year, moment.month, moment.day);

  static String _dayKey(DateTime day) =>
      '${day.year.toString().padLeft(4, '0')}-'
      '${day.month.toString().padLeft(2, '0')}-'
      '${day.day.toString().padLeft(2, '0')}';

  static bool _matchesDistrict(String? wanted, String actual) =>
      wanted == null ||
      wanted.isEmpty ||
      wanted.toLowerCase() == actual.toLowerCase();

  static TripDto _fromSnapshot(DocumentSnapshot<Map<String, dynamic>> doc) {
    final Map<String, dynamic>? data = doc.data();
    if (!doc.exists || data == null) {
      throw const NotFoundFailure('Trip not found');
    }
    return TripDto.fromJson(<String, dynamic>{...data, 'id': doc.id});
  }

  static Failure _mapError(Object error) {
    if (error is Failure) {
      return error;
    }
    if (error is FirebaseException) {
      switch (error.code) {
        case 'permission-denied':
          return const AuthFailure('You do not have access to this trip.');
        case 'unauthenticated':
          return const AuthFailure('Please sign in again.');
        case 'unavailable':
        case 'deadline-exceeded':
          return const NetworkFailure(
            'No connection. Check your internet and try again.',
          );
        case 'not-found':
          return const NotFoundFailure('Trip not found');
      }
      return ServerFailure(
        error.message ?? 'Something went wrong. Please try again.',
      );
    }
    return UnknownFailure(error.toString());
  }
}
