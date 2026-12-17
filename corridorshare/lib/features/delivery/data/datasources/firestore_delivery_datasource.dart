import 'package:cloud_firestore/cloud_firestore.dart';
import 'package:corridorshare/core/errors/failure.dart';
import 'package:corridorshare/features/delivery/data/datasources/delivery_datasource.dart';
import 'package:corridorshare/features/delivery/data/models/delivery_dto.dart';

/// Deliveries stored in Cloud Firestore (`deliveries/{deliveryId}`), where
/// the id is the id of the accepted offer the delivery came from.
///
/// Every read comes from the server and every state change runs in a
/// transaction, so the sender and the traveller always act on the same
/// record. Nothing is cached or seeded, and failures are thrown as [Failure].
class FirestoreDeliveryDataSource implements DeliveryDataSource {
  FirestoreDeliveryDataSource({
    required this._firestore,
    required this._currentUserId,
    DateTime Function()? clock,
  }) : _clock = clock ?? DateTime.now;

  final FirebaseFirestore _firestore;
  final String? Function() _currentUserId;
  final DateTime Function() _clock;

  CollectionReference<Map<String, dynamic>> get _deliveries =>
      _firestore.collection('deliveries');

  @override
  Future<DeliveryDto> getDeliveryById(String id) async {
    try {
      return _fromSnapshot(await _doc(id).get());
    } catch (error) {
      throw _mapError(error);
    }
  }

  @override
  Future<DeliveryDto> getDeliveryByParcelId(String parcelId) async {
    // Security rules only let a user query the deliveries they take part in.
    final List<DeliveryDto> mine =
        await getDeliveriesForUser(_currentUserId() ?? '');
    for (final DeliveryDto delivery in mine) {
      if (delivery.parcelId == parcelId) {
        return delivery;
      }
    }
    throw const NotFoundFailure('Delivery record for parcel not found');
  }

  @override
  Future<List<DeliveryDto>> getDeliveriesForUser(String userId) async {
    if (userId.isEmpty) {
      return const <DeliveryDto>[];
    }
    try {
      // Two queries because security rules only allow reading deliveries the
      // signed-in user takes part in, and Firestore has no OR across fields
      // that those rules can verify.
      final List<QuerySnapshot<Map<String, dynamic>>> results =
          await Future.wait(<Future<QuerySnapshot<Map<String, dynamic>>>>[
        _deliveries.where('senderId', isEqualTo: userId).get(),
        _deliveries.where('travellerId', isEqualTo: userId).get(),
      ]);
      final Map<String, DeliveryDto> byId = <String, DeliveryDto>{};
      for (final QuerySnapshot<Map<String, dynamic>> result in results) {
        for (final QueryDocumentSnapshot<Map<String, dynamic>> doc
            in result.docs) {
          byId[doc.id] = _fromSnapshot(doc);
        }
      }
      return byId.values.toList()
        ..sort(
          (DeliveryDto a, DeliveryDto b) =>
              b.updatedAt.compareTo(a.updatedAt),
        );
    } catch (error) {
      throw _mapError(error);
    }
  }

  @override
  Future<List<DeliveryDto>> getAllDeliveries() async {
    try {
      // Security rules allow this for admins only.
      final QuerySnapshot<Map<String, dynamic>> snapshot =
          await _deliveries.get();
      return snapshot.docs.map(_fromSnapshot).toList();
    } catch (error) {
      throw _mapError(error);
    }
  }

  @override
  Future<DeliveryDto> createDelivery(DeliveryDto delivery) async {
    final String userId = _currentUserId() ?? '';
    if (userId.isEmpty) {
      throw const AuthFailure('Please sign in again.');
    }
    if (userId != delivery.senderId && userId != delivery.travellerId) {
      throw const AuthFailure('Only the sender or traveller can do this.');
    }
    if (delivery.id.isNotEmpty) {
      // Both phones create the delivery for an accepted offer under the
      // offer's id. Whoever comes second must get the record that is already
      // there, not reset its progress back to "matched".
      for (final DeliveryDto existing in await getDeliveriesForUser(userId)) {
        if (existing.id == delivery.id) {
          return existing;
        }
      }
    }
    try {
      final DocumentReference<Map<String, dynamic>> ref = delivery.id.isEmpty
          ? _deliveries.doc()
          : _deliveries.doc(delivery.id);
      final DeliveryDto item = delivery.copyWith(id: ref.id);
      await ref.set(item.toJson());
      return item;
    } catch (error) {
      throw _mapError(error);
    }
  }

  @override
  Future<DeliveryDto> confirmPickup({
    required String deliveryId,
    required String photoUrl,
    String? notes,
  }) {
    return _update(deliveryId, (DeliveryDto current, String now) {
      if (current.status != 'matched') {
        throw const ValidationFailure(
          'Only matched deliveries can be picked up',
        );
      }
      return <String, dynamic>{
        'status': 'inTransit',
        'pickupPhotoUrl': photoUrl,
        'pickupNotes': notes,
        'pickedUpAt': now,
      };
    });
  }

  @override
  Future<DeliveryDto> verifyDelivery({
    required String deliveryId,
    required String inputPin,
    String? photoUrl,
  }) {
    return _update(deliveryId, (DeliveryDto current, String now) {
      // "disputed" is accepted as well: an admin closes a dispute this way.
      if (current.status != 'inTransit' && current.status != 'disputed') {
        throw const ValidationFailure(
          'Only deliveries in transit can be verified and completed',
        );
      }
      if (inputPin.trim() != current.verificationPin) {
        throw const ValidationFailure(
          'Incorrect verification PIN. Please verify code with recipient.',
        );
      }
      return <String, dynamic>{'status': 'delivered', 'deliveredAt': now};
    });
  }

  @override
  Future<DeliveryDto> reportDispute({
    required String deliveryId,
    required String reason,
    required String reporterId,
  }) {
    return _update(deliveryId, (DeliveryDto current, String now) {
      if (current.status == 'delivered' || current.status == 'cancelled') {
        throw const ValidationFailure(
          'Cannot dispute a completed or cancelled delivery',
        );
      }
      return <String, dynamic>{
        'status': 'disputed',
        'isDisputed': true,
        'disputeReason': reason,
        'disputedBy': reporterId,
        'disputedAt': now,
      };
    });
  }

  /// Reads the delivery, lets [change] validate it and compute the new
  /// fields, and writes them atomically.
  Future<DeliveryDto> _update(
    String deliveryId,
    Map<String, dynamic> Function(DeliveryDto current, String now) change,
  ) async {
    try {
      final DocumentReference<Map<String, dynamic>> ref = _doc(deliveryId);
      return await _firestore.runTransaction<DeliveryDto>(
        (Transaction transaction) async {
          final DeliveryDto current =
              _fromSnapshot(await transaction.get(ref));
          final String now = _clock().toIso8601String();
          final Map<String, dynamic> changes = <String, dynamic>{
            ...change(current, now),
            'updatedAt': now,
          };
          transaction.update(ref, changes);
          return DeliveryDto.fromJson(<String, dynamic>{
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
      throw const NotFoundFailure('Delivery record not found');
    }
    return _deliveries.doc(id);
  }

  static DeliveryDto _fromSnapshot(
    DocumentSnapshot<Map<String, dynamic>> doc,
  ) {
    final Map<String, dynamic>? data = doc.data();
    if (!doc.exists || data == null) {
      throw const NotFoundFailure('Delivery record not found');
    }
    return DeliveryDto.fromJson(<String, dynamic>{...data, 'id': doc.id});
  }

  static Failure _mapError(Object error) {
    if (error is Failure) {
      return error;
    }
    if (error is FirebaseException) {
      switch (error.code) {
        case 'permission-denied':
          return const AuthFailure('You do not have access to this delivery.');
        case 'unauthenticated':
          return const AuthFailure('Please sign in again.');
        case 'unavailable':
        case 'deadline-exceeded':
          return const NetworkFailure(
            'No connection. Check your internet and try again.',
          );
        case 'not-found':
          return const NotFoundFailure('Delivery record not found');
      }
      return ServerFailure(
        error.message ?? 'Something went wrong. Please try again.',
      );
    }
    return UnknownFailure(error.toString());
  }
}
