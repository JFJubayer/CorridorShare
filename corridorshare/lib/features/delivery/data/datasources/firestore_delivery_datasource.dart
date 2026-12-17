import 'dart:math';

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
///
/// The security rules are the only trusted party, so this class is written
/// to match them write for write:
///
/// * The hand-over PIN is not in the delivery. It lives in
///   `deliveries/{deliveryId}/private/handover`, which only the sender can
///   read and which the sender's own device creates, once, the first time
///   the sender looks at the delivery. [DeliveryDto.verificationPin] is
///   filled from it for the sender and is empty for everyone else.
/// * The traveller never learns the PIN. A hand-over first records the PIN
///   the traveller typed (which uses up one of [maxPinAttempts]) and then
///   asks for the delivery to be marked delivered, which the rules allow
///   only if the recorded PIN is the right one.
/// * The parcel changes status in the same transaction as its delivery.
class FirestoreDeliveryDataSource implements DeliveryDataSource {
  FirestoreDeliveryDataSource({
    required this._firestore,
    required this._currentUserId,
    DateTime Function()? clock,
    Random? random,
  })  : _clock = clock ?? DateTime.now,
        _random = random ?? Random.secure();

  /// Wrong PINs a traveller may enter before the hand-over is locked. The
  /// security rules enforce the same number.
  static const int maxPinAttempts = 5;

  static final RegExp _fourDigits = RegExp(r'^[0-9]{4}$');

  /// The statuses a parcel may be moved to from each status, following its
  /// delivery.
  static const Map<String, Set<String>> _parcelSteps = <String, Set<String>>{
    'matched': <String>{'inTransit', 'disputed'},
    'inTransit': <String>{'delivered', 'disputed'},
    'disputed': <String>{'delivered'},
  };

  final FirebaseFirestore _firestore;
  final String? Function() _currentUserId;
  final DateTime Function() _clock;
  final Random _random;

  CollectionReference<Map<String, dynamic>> get _deliveries =>
      _firestore.collection('deliveries');

  /// The document a new delivery is stored as: not picked up, no PIN
  /// attempts and, above all, no PIN.
  static Map<String, dynamic> initialDocument(DeliveryDto delivery) {
    return <String, dynamic>{
      'id': delivery.id,
      'parcelId': delivery.parcelId,
      'tripId': delivery.tripId,
      'senderId': delivery.senderId,
      'senderName': delivery.senderName,
      'travellerId': delivery.travellerId,
      'travellerName': delivery.travellerName,
      'parcelTitle': delivery.parcelTitle,
      'fromDistrict': delivery.fromDistrict,
      'toDistrict': delivery.toDistrict,
      'agreedPrice': delivery.agreedPrice,
      'status': 'matched',
      'isDisputed': false,
      'pinAttempts': 0,
      'createdAt': delivery.createdAt,
      'updatedAt': delivery.updatedAt,
    };
  }

  @override
  bool get keepsParcelInStep => true;

  @override
  bool get checksPinRemotely => true;

  @override
  Future<DeliveryDto> getDeliveryById(String id) async {
    try {
      return await _withPin(_fromSnapshot(await _doc(id).get()));
    } catch (error) {
      throw _mapError(error);
    }
  }

  @override
  Future<DeliveryDto> getDeliveryByParcelId(String parcelId) async {
    // Security rules only let a user query the deliveries they take part in.
    final List<DeliveryDto> mine = await _deliveriesOf(_currentUserId() ?? '');
    for (final DeliveryDto delivery in mine) {
      if (delivery.parcelId == parcelId) {
        try {
          return await _withPin(delivery);
        } catch (error) {
          throw _mapError(error);
        }
      }
    }
    throw const NotFoundFailure('Delivery record for parcel not found');
  }

  @override
  Future<List<DeliveryDto>> getDeliveriesForUser(String userId) async {
    final List<DeliveryDto> deliveries = await _deliveriesOf(userId);
    try {
      return await Future.wait(deliveries.map(_withPin));
    } catch (error) {
      throw _mapError(error);
    }
  }

  /// The deliveries [userId] takes part in, most recently changed first and
  /// without any PIN.
  Future<List<DeliveryDto>> _deliveriesOf(String userId) async {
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
    try {
      final DocumentReference<Map<String, dynamic>> ref = delivery.id.isEmpty
          ? _deliveries.doc()
          : _deliveries.doc(delivery.id);
      final DeliveryDto stored = await _firestore.runTransaction<DeliveryDto>(
        (Transaction transaction) async {
          final DocumentSnapshot<Map<String, dynamic>> existing =
              await transaction.get(ref);
          if (existing.exists) {
            // Both phones may create the delivery for an accepted offer
            // under the offer's id. Whoever comes second must get the record
            // that is already there, not reset its progress to "matched".
            return _fromSnapshot(existing);
          }
          final Map<String, dynamic> document =
              initialDocument(delivery.copyWith(id: ref.id));
          transaction.set(ref, document);
          return _fromData(ref.id, document);
        },
      );
      return await _withPin(stored);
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
    return _update(
      deliveryId,
      parcelStatus: 'inTransit',
      (DeliveryDto current, String now) {
        if (current.status != 'matched') {
          throw const ValidationFailure(
            'Only matched deliveries can be picked up',
          );
        }
        if (_currentUserId() != current.travellerId) {
          throw const AuthFailure('Only the traveller can confirm the pickup.');
        }
        return <String, dynamic>{
          'status': 'inTransit',
          'pickupPhotoUrl': photoUrl,
          'pickupNotes': notes,
          'pickedUpAt': now,
        };
      },
    );
  }

  @override
  Future<DeliveryDto> verifyDelivery({
    required String deliveryId,
    required String inputPin,
    String? photoUrl,
  }) async {
    try {
      final DocumentReference<Map<String, dynamic>> ref = _doc(deliveryId);
      final String pin = inputPin.trim();
      // Two separate writes, because the rules cannot count a guess they
      // reject: the first always goes through and uses up an attempt, the
      // second is allowed only if the recorded PIN is the sender's.
      final int? attemptsUsed = await _recordPinAttempt(ref, pin);
      try {
        return await _markDelivered(
          ref,
          pin: attemptsUsed == null ? null : pin,
        );
      } on FirebaseException catch (error) {
        if (attemptsUsed == null || error.code != 'permission-denied') {
          rethrow;
        }
        throw _wrongPin(attemptsUsed);
      }
    } catch (error) {
      throw _mapError(error);
    }
  }

  @override
  Future<DeliveryDto> reportDispute({
    required String deliveryId,
    required String reason,
    required String reporterId,
  }) {
    return _update(
      deliveryId,
      parcelStatus: 'disputed',
      (DeliveryDto current, String now) {
        if (current.status == 'delivered' || current.status == 'cancelled') {
          throw const ValidationFailure(
            'Cannot dispute a completed or cancelled delivery',
          );
        }
        if (current.status == 'disputed') {
          throw const ValidationFailure(
            'A dispute is already open for this delivery.',
          );
        }
        return <String, dynamic>{
          'status': 'disputed',
          'isDisputed': true,
          'disputeReason': reason,
          'disputedBy': reporterId,
          'disputedAt': now,
        };
      },
    );
  }

  /// Step one of a hand-over: stores the PIN the traveller typed and counts
  /// the attempt. Returns how many attempts have now been used, or null when
  /// support is closing a dispute, which needs no PIN.
  Future<int?> _recordPinAttempt(
    DocumentReference<Map<String, dynamic>> ref,
    String pin,
  ) async {
    bool attempted = false;
    try {
      return await _firestore.runTransaction<int?>(
        (Transaction transaction) async {
          final DocumentSnapshot<Map<String, dynamic>> snapshot =
              await transaction.get(ref);
          final DeliveryDto current = _fromSnapshot(snapshot);
          final String userId = _currentUserId() ?? '';
          final bool isParty =
              userId == current.senderId || userId == current.travellerId;
          if (current.status == 'disputed') {
            if (isParty) {
              throw const ValidationFailure(
                'This delivery is in dispute and can only be closed by '
                'support.',
              );
            }
            return null;
          }
          if (current.status != 'inTransit') {
            throw const ValidationFailure(
              'Only deliveries in transit can be verified and completed',
            );
          }
          if (userId != current.travellerId) {
            throw const AuthFailure(
              'Only the traveller can complete the hand-over.',
            );
          }
          final int used = _pinAttempts(snapshot);
          if (used >= maxPinAttempts) {
            throw const ValidationFailure(
              'This delivery is locked after $maxPinAttempts incorrect PINs. '
              'Report a dispute so that support can resolve it.',
            );
          }
          if (!_fourDigits.hasMatch(pin)) {
            throw const ValidationFailure(
              'Verification PIN must be a 4-digit numeric code',
            );
          }
          attempted = true;
          transaction.update(ref, <String, dynamic>{
            'enteredPin': pin,
            'pinAttempts': used + 1,
            // The rules use this to refuse a PIN that is recorded and
            // checked in one write, which would make a wrong guess free.
            'pinEnteredAt': FieldValue.serverTimestamp(),
            'updatedAt': _clock().toIso8601String(),
          });
          return used + 1;
        },
      );
    } on FirebaseException catch (error) {
      if (!attempted || error.code != 'permission-denied') {
        rethrow;
      }
      // The write was refused although everything else the rules ask of it
      // was checked above: there is no PIN to compare with yet.
      throw const ValidationFailure(
        'The hand-over PIN is not ready yet. Ask the sender to open this '
        'delivery in the app, then try again.',
      );
    }
  }

  /// Step two of a hand-over: marks the delivery and its parcel delivered.
  /// The rules refuse this unless the recorded [pin] is the sender's; with
  /// no [pin], it is support closing a dispute.
  Future<DeliveryDto> _markDelivered(
    DocumentReference<Map<String, dynamic>> ref, {
    required String? pin,
  }) {
    return _firestore.runTransaction<DeliveryDto>(
      (Transaction transaction) async {
        final DocumentSnapshot<Map<String, dynamic>> snapshot =
            await transaction.get(ref);
        final DeliveryDto current = _fromSnapshot(snapshot);
        if (current.status != (pin == null ? 'disputed' : 'inTransit')) {
          throw const ValidationFailure(
            'Only deliveries in transit can be verified and completed',
          );
        }
        if (pin != null && snapshot.data()?['enteredPin'] != pin) {
          throw const ValidationFailure(
            'Another hand-over attempt was made at the same time. Please try '
            'again.',
          );
        }
        final String now = _clock().toIso8601String();
        final Map<String, dynamic> changes = <String, dynamic>{
          'status': 'delivered',
          'deliveredAt': now,
          'updatedAt': now,
        };
        final DocumentReference<Map<String, dynamic>>? parcel =
            await _parcelToMove(transaction, current, 'delivered');
        transaction.update(ref, changes);
        if (parcel != null) {
          transaction.update(parcel, <String, dynamic>{'status': 'delivered'});
        }
        return _fromData(ref.id, <String, dynamic>{
          ...current.toJson(),
          ...changes,
        });
      },
    );
  }

  static ValidationFailure _wrongPin(int attemptsUsed) {
    final int left = maxPinAttempts - attemptsUsed;
    if (left <= 0) {
      return const ValidationFailure(
        'Incorrect PIN. This delivery is now locked after $maxPinAttempts '
        'incorrect PINs. Report a dispute so that support can resolve it.',
      );
    }
    return ValidationFailure(
      'Incorrect PIN. $left ${left == 1 ? 'attempt' : 'attempts'} left.',
    );
  }

  /// Reads the delivery, lets [change] validate it and compute the new
  /// fields, and writes them atomically together with the parcel's move to
  /// [parcelStatus].
  Future<DeliveryDto> _update(
    String deliveryId,
    Map<String, dynamic> Function(DeliveryDto current, String now) change, {
    required String parcelStatus,
  }) async {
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
          final DocumentReference<Map<String, dynamic>>? parcel =
              await _parcelToMove(transaction, current, parcelStatus);
          transaction.update(ref, changes);
          if (parcel != null) {
            transaction.update(
              parcel,
              <String, dynamic>{'status': parcelStatus},
            );
          }
          return _fromData(ref.id, <String, dynamic>{
            ...current.toJson(),
            ...changes,
          });
        },
      );
    } catch (error) {
      throw _mapError(error);
    }
  }

  /// The parcel of [delivery] if it can follow the delivery to [status], or
  /// null if it has to be left alone.
  ///
  /// The rules let a traveller move only a parcel that was matched to this
  /// very delivery by the agreement, one step at a time. Parcels agreed
  /// before agreements were atomic carry no such link, and writing to them
  /// would make the whole transaction fail.
  Future<DocumentReference<Map<String, dynamic>>?> _parcelToMove(
    Transaction transaction,
    DeliveryDto delivery,
    String status,
  ) async {
    if (delivery.parcelId.isEmpty) {
      return null;
    }
    final DocumentReference<Map<String, dynamic>> ref =
        _firestore.collection('parcels').doc(delivery.parcelId);
    final Map<String, dynamic>? parcel = (await transaction.get(ref)).data();
    if (parcel == null) {
      return null;
    }
    final bool isLinked = parcel['offerId'] == delivery.id;
    final bool isOwner = parcel['senderId'] == _currentUserId();
    final bool isNextStep =
        _parcelSteps[parcel['status']]?.contains(status) ?? false;
    return (isLinked || isOwner) && isNextStep ? ref : null;
  }

  /// Adds the hand-over PIN for the sender, the only one allowed to read it,
  /// issuing it the first time the sender sees a delivery that is still
  /// under way.
  Future<DeliveryDto> _withPin(DeliveryDto delivery) async {
    if (delivery.senderId.isEmpty || delivery.senderId != _currentUserId()) {
      return delivery;
    }
    final DocumentReference<Map<String, dynamic>> ref =
        _deliveries.doc(delivery.id).collection('private').doc('handover');
    String? pin = _pinOf(await ref.get());
    if (pin == null) {
      if (delivery.status == 'delivered' || delivery.status == 'cancelled') {
        return delivery;
      }
      pin = await _firestore.runTransaction<String>(
        (Transaction transaction) async {
          // The sender's other device may have been first; a PIN is issued
          // once and never replaced.
          final String? issued = _pinOf(await transaction.get(ref));
          if (issued != null) {
            return issued;
          }
          final String fresh =
              _random.nextInt(10000).toString().padLeft(4, '0');
          transaction.set(ref, <String, dynamic>{
            'pin': fresh,
            'createdAt': _clock().toIso8601String(),
          });
          return fresh;
        },
      );
    }
    return delivery.copyWith(verificationPin: pin);
  }

  static String? _pinOf(DocumentSnapshot<Map<String, dynamic>> handover) {
    final Object? pin = handover.data()?['pin'];
    return pin is String && pin.isNotEmpty ? pin : null;
  }

  /// Deliveries stored before attempts were counted have no counter.
  static int _pinAttempts(DocumentSnapshot<Map<String, dynamic>> delivery) {
    final Object? attempts = delivery.data()?['pinAttempts'];
    return attempts is num ? attempts.toInt() : 0;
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
    return _fromData(doc.id, data);
  }

  /// Builds a delivery without a PIN, whatever [data] holds: deliveries
  /// stored before the PIN was moved out still carry a `verificationPin`,
  /// which no longer opens anything and must not be shown.
  static DeliveryDto _fromData(String id, Map<String, dynamic> data) {
    return DeliveryDto.fromJson(<String, dynamic>{
      ...data,
      'id': id,
      'verificationPin': '',
    });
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
