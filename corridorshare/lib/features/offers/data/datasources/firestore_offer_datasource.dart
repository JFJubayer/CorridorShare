import 'package:cloud_firestore/cloud_firestore.dart';
import 'package:corridorshare/core/errors/failure.dart';
import 'package:corridorshare/features/offers/data/datasources/offer_datasource.dart';
import 'package:corridorshare/features/offers/data/models/offer_dto.dart';

/// Offers stored in Cloud Firestore (`offers/{offerId}`).
///
/// Every read comes from the server and every state change runs in a
/// transaction, so both people in a negotiation always act on the same
/// offer. Nothing is cached or seeded, and failures are thrown as [Failure].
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

  final FirebaseFirestore _firestore;
  final String? Function() _currentUserId;
  final DateTime Function() _clock;

  CollectionReference<Map<String, dynamic>> get _offers =>
      _firestore.collection('offers');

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
  Future<OfferDto> acceptOffer(String offerId, {String? acceptedByUserId}) {
    return _update(offerId, (OfferDto current) {
      _requireOpen(current);
      final String by = (acceptedByUserId == null || acceptedByUserId.isEmpty)
          ? (_currentUserId() ?? '')
          : acceptedByUserId;
      _requireParticipant(current, by);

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
      return <String, dynamic>{
        'status': status,
        'senderAccepted': senderAccepted,
        'travellerAccepted': travellerAccepted,
      };
    });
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
