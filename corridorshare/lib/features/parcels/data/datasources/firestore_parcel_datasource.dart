import 'package:cloud_firestore/cloud_firestore.dart';
import 'package:corridorshare/core/errors/failure.dart';
import 'package:corridorshare/features/parcels/data/datasources/parcel_datasource.dart';
import 'package:corridorshare/features/parcels/data/models/parcel_dto.dart';

/// Parcels stored in Cloud Firestore (`parcels/{parcelId}`).
///
/// Every read comes from the server and every status change runs in a
/// transaction. Nothing is cached or seeded, and failures are thrown as
/// [Failure].
class FirestoreParcelDataSource implements ParcelDataSource {
  FirestoreParcelDataSource({
    required this._firestore,
    DateTime Function()? clock,
  }) : _clock = clock ?? DateTime.now;

  /// Ids such as `parcel_1718000000000`, made on the device from its clock.
  static final RegExp _clientGeneratedId = RegExp(r'^[a-z]+_\d{10,}$');

  final FirebaseFirestore _firestore;
  final DateTime Function() _clock;

  CollectionReference<Map<String, dynamic>> get _parcels =>
      _firestore.collection('parcels');

  @override
  Future<ParcelDto> createParcel(ParcelDto parcel) async {
    if (parcel.senderId.isEmpty) {
      throw const ValidationFailure('A parcel needs a sender.');
    }
    // The server assigns the id; ids made from a device clock could collide
    // and overwrite someone else's parcel.
    final DocumentReference<Map<String, dynamic>> ref =
        parcel.id.isEmpty || _clientGeneratedId.hasMatch(parcel.id)
            ? _parcels.doc()
            : _parcels.doc(parcel.id);
    final ParcelDto item = parcel.copyWith(id: ref.id);
    try {
      await ref.set(item.toFirestoreMap());
    } catch (error) {
      throw _mapError(error);
    }
    return item;
  }

  @override
  Future<List<ParcelDto>> getParcels({
    String? fromDistrict,
    String? toDistrict,
  }) async {
    final DateTime now = _clock();
    final DateTime today = DateTime(now.year, now.month, now.day);
    final List<ParcelDto> current;
    try {
      // Deadlines are ISO-8601 strings, so they sort like dates. Asking only
      // for parcels whose deadline has not passed keeps the read bounded
      // without a composite index; the day of slack covers time-zone
      // differences and the exact rules are applied below.
      final QuerySnapshot<Map<String, dynamic>> snapshot = await _parcels
          .where(
            'deadline',
            isGreaterThanOrEqualTo:
                _dayKey(DateTime(now.year, now.month, now.day - 1)),
          )
          .get();
      current = snapshot.docs.map(_fromSnapshot).toList();
    } catch (error) {
      throw _mapError(error);
    }

    return current.where((ParcelDto parcel) {
      if (parcel.status != 'open') {
        return false;
      }
      final DateTime? deadline = DateTime.tryParse(parcel.deadline);
      if (deadline != null &&
          DateTime(deadline.year, deadline.month, deadline.day)
              .isBefore(today)) {
        return false;
      }
      return _matchesDistrict(fromDistrict, parcel.fromDistrict) &&
          _matchesDistrict(toDistrict, parcel.toDistrict);
    }).toList()
      ..sort(
        (ParcelDto a, ParcelDto b) => b.createdAt.compareTo(a.createdAt),
      );
  }

  @override
  Future<List<ParcelDto>> getMyParcels(String senderId) async {
    if (senderId.isEmpty) {
      return const <ParcelDto>[];
    }
    try {
      final QuerySnapshot<Map<String, dynamic>> snapshot =
          await _parcels.where('senderId', isEqualTo: senderId).get();
      return snapshot.docs.map(_fromSnapshot).toList()
        ..sort(
          (ParcelDto a, ParcelDto b) => b.createdAt.compareTo(a.createdAt),
        );
    } catch (error) {
      throw _mapError(error);
    }
  }

  @override
  Future<ParcelDto> getParcelById(String id) async {
    try {
      return _fromSnapshot(await _doc(id).get());
    } catch (error) {
      throw _mapError(error);
    }
  }

  @override
  Future<ParcelDto> updateParcelStatus({
    required String id,
    required String status,
  }) async {
    try {
      final DocumentReference<Map<String, dynamic>> ref = _doc(id);
      return await _firestore.runTransaction<ParcelDto>(
        (Transaction transaction) async {
          final ParcelDto current = _fromSnapshot(await transaction.get(ref));
          transaction.update(ref, <String, dynamic>{'status': status});
          return current.copyWith(status: status);
        },
      );
    } catch (error) {
      throw _mapError(error);
    }
  }

  DocumentReference<Map<String, dynamic>> _doc(String id) {
    if (id.isEmpty) {
      throw const NotFoundFailure('Parcel not found');
    }
    return _parcels.doc(id);
  }

  static String _dayKey(DateTime day) =>
      '${day.year.toString().padLeft(4, '0')}-'
      '${day.month.toString().padLeft(2, '0')}-'
      '${day.day.toString().padLeft(2, '0')}';

  static bool _matchesDistrict(String? wanted, String actual) =>
      wanted == null ||
      wanted.isEmpty ||
      wanted.toLowerCase() == actual.toLowerCase();

  static ParcelDto _fromSnapshot(DocumentSnapshot<Map<String, dynamic>> doc) {
    final Map<String, dynamic>? data = doc.data();
    if (!doc.exists || data == null) {
      throw const NotFoundFailure('Parcel not found');
    }
    return ParcelDto.fromJson(<String, dynamic>{...data, 'id': doc.id});
  }

  static Failure _mapError(Object error) {
    if (error is Failure) {
      return error;
    }
    if (error is FirebaseException) {
      switch (error.code) {
        case 'permission-denied':
          return const AuthFailure('You do not have access to this parcel.');
        case 'unauthenticated':
          return const AuthFailure('Please sign in again.');
        case 'unavailable':
        case 'deadline-exceeded':
          return const NetworkFailure(
            'No connection. Check your internet and try again.',
          );
        case 'not-found':
          return const NotFoundFailure('Parcel not found');
      }
      return ServerFailure(
        error.message ?? 'Something went wrong. Please try again.',
      );
    }
    return UnknownFailure(error.toString());
  }
}
