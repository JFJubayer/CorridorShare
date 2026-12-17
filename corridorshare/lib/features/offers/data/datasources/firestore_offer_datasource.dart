import 'package:cloud_firestore/cloud_firestore.dart';
import 'package:corridorshare/core/errors/failure.dart';
import 'package:corridorshare/features/delivery/data/datasources/firestore_delivery_datasource.dart';
import 'package:corridorshare/features/delivery/data/models/delivery_dto.dart';
import 'package:corridorshare/features/offers/data/datasources/offer_datasource.dart';
import 'package:corridorshare/features/offers/data/models/offer_dto.dart';

/// Offers stored in Cloud Firestore (`offers/{offerId}`).
///
/// Every read comes from the server and every state change runs in a
/// transaction, so both people in a negotiation always act on the same
/// offer. Nothing is cached or seeded, and failures are thrown as [Failure].
///
/// The acceptance that completes an agreement is one transaction over four
/// documents: the offer becomes accepted, the parcel is matched to it, the
/// trip's capacity is reserved and the delivery is created. Either all of it
/// happens or none of it, whichever of the two people accepts last.
class FirestoreOfferDataSource implements OfferDataSource {
  FirestoreOfferDataSource({
    required this._firestore,
    required this._currentUserId,
    DateTime Function()? clock,
  }) : _clock = clock ?? DateTime.now;

  static const Set<String> _openStatuses = <String>{
    'proposed',
    'pendingSender',
    'pendingTraveller',
  };

  /// Slack, in kilograms, when comparing weights, so that sums of fractions
  /// (0.1 + 0.2) do not turn a trip that is exactly full into an overbooked
  /// one. The security rules use the same value.
  static const double _weightTolerance = 0.001;

  final FirebaseFirestore _firestore;
  final String? Function() _currentUserId;
  final DateTime Function() _clock;

  CollectionReference<Map<String, dynamic>> get _offers =>
      _firestore.collection('offers');

  @override
  bool get settlesAgreementAtomically => true;

  @override
  Future<OfferDto> createOffer(OfferDto offer) async {
    if (offer.senderId.isEmpty ||
        offer.travellerId.isEmpty ||
        offer.senderId == offer.travellerId) {
      throw const ValidationFailure(
        'An offer needs a sender and a different traveller.',
      );
    }
    // The server assigns the id; client-made ids could collide and overwrite.
    final DocumentReference<Map<String, dynamic>> ref = _offers.doc();
    final bool proposedBySender = offer.senderId == offer.lastCounterBy;
    final OfferDto item = offer.copyWith(
      id: ref.id,
      senderAccepted: proposedBySender,
      travellerAccepted: !proposedBySender,
    );
    try {
      await ref.set(item.toJson());
    } catch (error) {
      throw _mapError(error);
    }
    return item;
  }

  @override
  Future<OfferDto> counterOffer({
    required String offerId,
    required double newPrice,
    required String counterByUserId,
  }) {
    return _update(offerId, (OfferDto current) {
      _requireOpen(current);
      _requireParticipant(current, counterByUserId);
      if (newPrice <= 0) {
        throw const ValidationFailure('Enter a price above zero.');
      }
      final bool bySender = counterByUserId == current.senderId;
      return <String, dynamic>{
        'price': newPrice,
        'status': bySender ? 'pendingTraveller' : 'pendingSender',
        'lastCounterBy': counterByUserId,
        'senderAccepted': bySender,
        'travellerAccepted': !bySender,
      };
    });
  }

  @override
  Future<OfferDto> acceptOffer(
    String offerId, {
    String? acceptedByUserId,
  }) async {
    final DocumentReference<Map<String, dynamic>> ref = _offers.doc(offerId);
    try {
      return await _firestore.runTransaction<OfferDto>(
        (Transaction transaction) async {
          final OfferDto current = _fromSnapshot(await transaction.get(ref));
          _requireOpen(current);
          final String userId = _currentUserId() ?? '';
          final String by =
              (acceptedByUserId == null || acceptedByUserId.isEmpty)
                  ? userId
                  : acceptedByUserId;
          _requireParticipant(current, by);
          if (userId.isNotEmpty && by != userId) {
            // The security rules refuse an acceptance made in the other
            // person's name; say so instead of "no access".
            throw const AuthFailure(
              'Only the other person can accept this offer now.',
            );
          }

          final bool senderAccepted =
              current.senderAccepted || by == current.senderId;
          final bool travellerAccepted =
              current.travellerAccepted || by == current.travellerId;
          final String status;
          if (senderAccepted && travellerAccepted) {
            status = 'accepted';
          } else {
            status = senderAccepted ? 'pendingTraveller' : 'pendingSender';
          }
          final String now = _clock().toIso8601String();
          final Map<String, dynamic> changes = <String, dynamic>{
            'status': status,
            'senderAccepted': senderAccepted,
            'travellerAccepted': travellerAccepted,
            'updatedAt': now,
          };
          if (status == 'accepted') {
            await _settleAgreement(transaction, current, now);
          }
          transaction.update(ref, changes);
          return OfferDto.fromJson(<String, dynamic>{
            ...current.toJson(),
            ...changes,
          });
        },
      );
    } catch (error) {
      throw _mapError(error);
    }
  }

  /// The rest of an agreement, in the transaction that accepts [offer]: the
  /// parcel is matched to the offer, its weight is reserved on the trip and
  /// the delivery is created, without a PIN. Throws, before writing
  /// anything, if the parcel or the trip is no longer free.
  Future<void> _settleAgreement(
    Transaction transaction,
    OfferDto offer,
    String now,
  ) async {
    if (offer.parcelId.isEmpty || offer.tripId.isEmpty) {
      throw const ValidationFailure(
        'This offer is not linked to a parcel and a trip.',
      );
    }
    final DocumentReference<Map<String, dynamic>> parcelRef =
        _firestore.collection('parcels').doc(offer.parcelId);
    final DocumentReference<Map<String, dynamic>> tripRef =
        _firestore.collection('trips').doc(offer.tripId);
    // A transaction must finish reading before it writes.
    final Map<String, dynamic>? parcel =
        (await transaction.get(parcelRef)).data();
    final Map<String, dynamic>? trip = (await transaction.get(tripRef)).data();

    if (parcel == null || parcel['status'] != 'open') {
      throw const ValidationFailure(
        'This parcel is no longer available: it has been matched with '
        'another traveller or withdrawn.',
      );
    }
    if (trip == null || trip['status'] != 'open') {
      throw const ValidationFailure(
        'This trip is no longer taking parcels.',
      );
    }
    if (parcel['senderId'] != offer.senderId ||
        trip['travellerId'] != offer.travellerId) {
      throw const ValidationFailure(
        'This offer does not belong to the parcel and trip it names.',
      );
    }
    final double weight = _kilograms(parcel['weightKg']);
    final double capacity = _kilograms(trip['capacityKg']);
    final double booked = _kilograms(trip['bookedKg']);
    final double bookedAfter = booked + weight;
    if (weight <= 0 || bookedAfter > capacity + _weightTolerance) {
      final double free = capacity - booked;
      throw ValidationFailure(
        'This trip does not have room for the parcel: it weighs '
        '${_format(weight)} kg and only '
        '${_format(free < 0 ? 0 : free)} kg is free.',
      );
    }

    transaction.update(parcelRef, <String, dynamic>{
      'status': 'matched',
      'offerId': offer.id,
      'tripId': offer.tripId,
    });
    transaction.update(tripRef, <String, dynamic>{
      'bookedKg': bookedAfter,
      'status': bookedAfter >= capacity - _weightTolerance ? 'full' : 'open',
      'lastBookedOfferId': offer.id,
    });
    transaction.set(
      _firestore.collection('deliveries').doc(offer.id),
      FirestoreDeliveryDataSource.initialDocument(
        DeliveryDto(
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
          status: 'matched',
          verificationPin: '',
          createdAt: now,
          updatedAt: now,
        ),
      ),
    );
  }

  static double _kilograms(Object? value) =>
      value is num ? value.toDouble() : 0;

  static String _format(double kilograms) {
    final String text = kilograms.toStringAsFixed(2);
    return text.replaceFirst(RegExp(r'\.?0+$'), '');
  }

  @override
  Future<OfferDto> rejectOffer(String offerId) {
    return _update(offerId, (OfferDto current) {
      _requireOpen(current);
      return <String, dynamic>{'status': 'rejected'};
    });
  }

  @override
  Future<OfferDto> getOfferById(String offerId) async {
    try {
      return _fromSnapshot(await _offers.doc(offerId).get());
    } catch (error) {
      throw _mapError(error);
    }
  }

  @override
  Future<List<OfferDto>> getOffersForUser(String userId) async {
    if (userId.isEmpty) {
      return const <OfferDto>[];
    }
    try {
      // Two queries because security rules only allow reading offers the
      // signed-in user takes part in, and Firestore has no OR across fields
      // that those rules can verify.
      final List<QuerySnapshot<Map<String, dynamic>>> results =
          await Future.wait(<Future<QuerySnapshot<Map<String, dynamic>>>>[
        _offers.where('senderId', isEqualTo: userId).get(),
        _offers.where('travellerId', isEqualTo: userId).get(),
      ]);
      final Map<String, OfferDto> byId = <String, OfferDto>{};
      for (final QuerySnapshot<Map<String, dynamic>> result in results) {
        for (final QueryDocumentSnapshot<Map<String, dynamic>> doc
            in result.docs) {
          byId[doc.id] = _fromSnapshot(doc);
        }
      }
      return byId.values.toList();
    } catch (error) {
      throw _mapError(error);
    }
  }

  @override
  Future<List<OfferDto>> getOffersForParcel(String parcelId) async {
    final String? uid = _currentUserId();
    if (uid == null || uid.isEmpty) {
      return const <OfferDto>[];
    }
    final List<OfferDto> mine = await getOffersForUser(uid);
    return mine
        .where((OfferDto o) => o.parcelId == parcelId && o.status != 'rejected')
        .toList();
  }

  /// Reads the offer, lets [change] validate it and compute the new fields,
  /// and writes them atomically.
  Future<OfferDto> _update(
    String offerId,
    Map<String, dynamic> Function(OfferDto current) change,
  ) async {
    final DocumentReference<Map<String, dynamic>> ref = _offers.doc(offerId);
    try {
      return await _firestore.runTransaction<OfferDto>(
        (Transaction transaction) async {
          final OfferDto current = _fromSnapshot(await transaction.get(ref));
          final Map<String, dynamic> changes = <String, dynamic>{
            ...change(current),
            'updatedAt': _clock().toIso8601String(),
          };
          transaction.update(ref, changes);
          return OfferDto.fromJson(<String, dynamic>{
            ...current.toJson(),
            ...changes,
          });
        },
      );
    } catch (error) {
      throw _mapError(error);
    }
  }

  static void _requireOpen(OfferDto offer) {
    if (!_openStatuses.contains(offer.status)) {
      throw const ValidationFailure(
        'This offer is already closed and can no longer be changed.',
      );
    }
  }

  static void _requireParticipant(OfferDto offer, String userId) {
    if (userId != offer.senderId && userId != offer.travellerId) {
      throw const AuthFailure('Only the sender or traveller can do this.');
    }
  }

  static OfferDto _fromSnapshot(DocumentSnapshot<Map<String, dynamic>> doc) {
    final Map<String, dynamic>? data = doc.data();
    if (!doc.exists || data == null) {
      throw const NotFoundFailure('Offer not found');
    }
    return OfferDto.fromJson(<String, dynamic>{...data, 'id': doc.id});
  }

  static Failure _mapError(Object error) {
    if (error is Failure) {
      return error;
    }
    if (error is FirebaseException) {
      switch (error.code) {
        case 'permission-denied':
          return const AuthFailure('You do not have access to this offer.');
        case 'unauthenticated':
          return const AuthFailure('Please sign in again.');
        case 'unavailable':
        case 'deadline-exceeded':
          return const NetworkFailure(
            'No connection. Check your internet and try again.',
          );
        case 'not-found':
          return const NotFoundFailure('Offer not found');
      }
      return ServerFailure(
        error.message ?? 'Something went wrong. Please try again.',
      );
    }
    return UnknownFailure(error.toString());
  }
}
