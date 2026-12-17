import 'package:cloud_firestore/cloud_firestore.dart';
import 'package:corridorshare/core/errors/failure.dart';
import 'package:corridorshare/features/reviews/data/datasources/review_datasource.dart';
import 'package:corridorshare/features/reviews/data/models/review_dto.dart';

/// Reviews stored in Cloud Firestore (`reviews/{deliveryId}_{reviewerId}`).
///
/// The id makes a review unique per person and delivery: each of the two
/// people can review the other once. Reviews are never edited. Every read
/// comes from the server, nothing is cached or seeded, and failures are
/// thrown as [Failure].
///
/// The security rules accept a review only from the sender or the traveller
/// of a delivered delivery, about the other one, under their own names as
/// the delivery has them.
class FirestoreReviewDataSource implements ReviewDataSource {
  FirestoreReviewDataSource({
    required this._firestore,
    required this._currentUserId,
  });

  /// The longest comment a review may have. The security rules enforce the
  /// same number.
  static const int maxCommentLength = 1000;

  final FirebaseFirestore _firestore;
  final String? Function() _currentUserId;

  CollectionReference<Map<String, dynamic>> get _reviews =>
      _firestore.collection('reviews');

  /// The id of the one review [reviewerId] can leave for [deliveryId].
  static String reviewId(String deliveryId, String reviewerId) =>
      '${deliveryId}_$reviewerId';

  @override
  Future<ReviewDto> createReview(ReviewDto review) async {
    final String userId = _currentUserId() ?? '';
    if (userId.isEmpty) {
      throw const AuthFailure('Please sign in again.');
    }
    if (review.reviewerId != userId) {
      throw const AuthFailure('You can only post a review in your own name.');
    }
    if (review.deliveryId.isEmpty) {
      throw const ValidationFailure(
        'A review belongs to a completed delivery.',
      );
    }
    if (review.comment.length > maxCommentLength) {
      throw const ValidationFailure(
        'A review can be at most $maxCommentLength characters long.',
      );
    }
    final DocumentReference<Map<String, dynamic>> ref =
        _reviews.doc(reviewId(review.deliveryId, userId));
    final ReviewDto stored = review.copyWith(id: ref.id);
    try {
      await _firestore.runTransaction<void>((Transaction transaction) async {
        if ((await transaction.get(ref)).exists) {
          throw const ValidationFailure(
            'You have already reviewed this delivery.',
          );
        }
        transaction.set(ref, stored.toJson());
      });
    } catch (error) {
      throw _mapError(
        error,
        denied: 'Only the sender and the traveller of a completed delivery '
            'can review each other.',
      );
    }
    return stored;
  }

  /// The reviews [userId] has received, newest first.
  @override
  Future<List<ReviewDto>> getReviewsForUser(String userId) async {
    if (userId.isEmpty) {
      return const <ReviewDto>[];
    }
    try {
      final QuerySnapshot<Map<String, dynamic>> snapshot =
          await _reviews.where('targetUserId', isEqualTo: userId).get();
      return snapshot.docs
          .map(
            (QueryDocumentSnapshot<Map<String, dynamic>> doc) =>
                ReviewDto.fromJson(<String, dynamic>{
              ...doc.data(),
              'id': doc.id,
            }),
          )
          .toList()
        ..sort(
          (ReviewDto a, ReviewDto b) => b.createdAt.compareTo(a.createdAt),
        );
    } catch (error) {
      throw _mapError(error);
    }
  }

  /// The mean of the ratings [userId] has received, or 0 without any.
  @override
  Future<double> getAverageRatingForUser(String userId) async {
    final List<ReviewDto> reviews = await getReviewsForUser(userId);
    if (reviews.isEmpty) {
      return 0.0;
    }
    final int sum = reviews.fold<int>(
      0,
      (int total, ReviewDto review) => total + review.rating,
    );
    return sum / reviews.length;
  }

  static Failure _mapError(
    Object error, {
    String denied = 'You do not have access to these reviews.',
  }) {
    if (error is Failure) {
      return error;
    }
    if (error is FirebaseException) {
      switch (error.code) {
        case 'permission-denied':
          return AuthFailure(denied);
        case 'unauthenticated':
          return const AuthFailure('Please sign in again.');
        case 'unavailable':
        case 'deadline-exceeded':
          return const NetworkFailure(
            'No connection. Check your internet and try again.',
          );
      }
      return ServerFailure(
        error.message ?? 'Something went wrong. Please try again.',
      );
    }
    return UnknownFailure(error.toString());
  }
}
