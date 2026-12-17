import 'package:cloud_firestore/cloud_firestore.dart';
import 'package:corridorshare/core/errors/failure.dart';
import 'package:corridorshare/features/reviews/data/datasources/firestore_review_datasource.dart';
import 'package:corridorshare/features/reviews/data/datasources/in_memory_review_datasource.dart';
import 'package:corridorshare/features/reviews/data/models/review_dto.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:mock_exceptions/mock_exceptions.dart';

import '../../../../support/transactional_fake_firestore.dart';

const Map<String, String> _names = <String, String>{
  'alice': 'Alice',
  'bob': 'Bob',
  'carol': 'Carol',
};

/// The review the app builds: its id is a timestamp the data source is
/// expected to replace.
ReviewDto _review(
  String reviewer,
  String target, {
  String delivery = 'offer-1',
  int rating = 5,
  String comment = 'Careful and on time.',
  int day = 1,
}) {
  return ReviewDto(
    id: 'rev_1700000000000',
    deliveryId: delivery,
    reviewerId: reviewer,
    reviewerName: _names[reviewer]!,
    targetUserId: target,
    targetUserName: _names[target]!,
    rating: rating,
    comment: comment,
    createdAt: DateTime(2026, 6, day).toIso8601String(),
  );
}

void main() {
  late TransactionalFakeFirestore firestore;

  // One instance per device: they share nothing except the database.
  FirestoreReviewDataSource as(String uid) => FirestoreReviewDataSource(
        firestore: firestore,
        currentUserId: () => uid,
      );

  Future<Map<String, dynamic>?> raw(String path) async =>
      (await firestore.doc(path).get()).data();

  setUp(() {
    firestore = TransactionalFakeFirestore();
  });

  test('a review is stored under its delivery and reviewer and read by all',
      () async {
    final ReviewDto posted =
        await as('alice').createReview(_review('alice', 'bob', rating: 4));

    expect(
      posted,
      _review('alice', 'bob', rating: 4).copyWith(id: 'offer-1_alice'),
    );
    expect(await raw('reviews/offer-1_alice'), posted.toJson());
    expect(await as('carol').getReviewsForUser('bob'), <ReviewDto>[posted]);
    expect(await as('carol').getReviewsForUser('alice'), isEmpty);
  });

  test('each person reviews a delivery once', () async {
    await as('alice').createReview(_review('alice', 'bob', rating: 2));

    await expectLater(
      as('alice').createReview(_review('alice', 'bob', rating: 5)),
      throwsA(
        isA<ValidationFailure>().having(
          (ValidationFailure failure) => failure.message,
          'message',
          'You have already reviewed this delivery.',
        ),
      ),
    );
    expect((await raw('reviews/offer-1_alice'))!['rating'], 2);

    // The other person's review, and one for another delivery, are separate.
    await as('bob').createReview(_review('bob', 'alice'));
    await as('alice')
        .createReview(_review('alice', 'bob', delivery: 'offer-2'));
    expect(await as('alice').getReviewsForUser('bob'), hasLength(2));
    expect(await as('alice').getReviewsForUser('alice'), hasLength(1));
  });

  test('the average rating matches the in-memory source, newest review first',
      () async {
    final InMemoryReviewDataSource memory = InMemoryReviewDataSource();
    expect(await as('carol').getAverageRatingForUser('bob'), 0.0);
    expect(
      await as('carol').getAverageRatingForUser('bob'),
      await memory.getAverageRatingForUser('bob'),
    );

    final List<ReviewDto> reviews = <ReviewDto>[
      _review('alice', 'bob', rating: 5, day: 1),
      _review('carol', 'bob', delivery: 'offer-2', rating: 4, day: 3),
      _review('alice', 'bob', delivery: 'offer-3', rating: 2, day: 2),
      _review('bob', 'alice', rating: 1, day: 4),
    ];
    for (final ReviewDto review in reviews) {
      await memory.createReview(review);
      await as(review.reviewerId).createReview(review);
    }

    expect(
      await as('carol').getAverageRatingForUser('bob'),
      closeTo(11 / 3, 1e-9),
    );
    expect(
      await as('carol').getAverageRatingForUser('bob'),
      await memory.getAverageRatingForUser('bob'),
    );
    expect(await as('carol').getAverageRatingForUser('alice'), 1.0);
    expect(
      (await as('carol').getReviewsForUser('bob'))
          .map((ReviewDto review) => review.rating),
      <int>[4, 2, 5],
    );
  });

  test('a review is posted in your own name and is not overlong', () async {
    await expectLater(
      as('carol').createReview(_review('alice', 'bob')),
      throwsA(isA<AuthFailure>()),
    );
    await expectLater(
      as('').createReview(_review('alice', 'bob')),
      throwsA(isA<AuthFailure>()),
    );
    await expectLater(
      as('alice').createReview(_review('alice', 'bob', delivery: '')),
      throwsA(isA<ValidationFailure>()),
    );
    await expectLater(
      as('alice').createReview(
        _review(
          'alice',
          'bob',
          comment: 'x' * (FirestoreReviewDataSource.maxCommentLength + 1),
        ),
      ),
      throwsA(isA<ValidationFailure>()),
    );
    expect((await firestore.collection('reviews').get()).docs, isEmpty);
  });

  test('server errors are reported instead of looking like success',
      () async {
    // What the security rules answer when the delivery is not delivered or
    // the reviewer took no part in it.
    whenCalling(Invocation.method(#set, null))
        .on(firestore.doc('reviews/offer-9_alice'))
        .thenThrow(
          FirebaseException(plugin: 'firestore', code: 'permission-denied'),
        );
    await expectLater(
      as('alice').createReview(_review('alice', 'bob', delivery: 'offer-9')),
      throwsA(isA<AuthFailure>()),
    );

    await as('alice').createReview(_review('alice', 'bob'));
    whenCalling(Invocation.method(#get, null))
        .on(firestore.doc('reviews/offer-1_alice'))
        .thenThrow(FirebaseException(plugin: 'firestore', code: 'unavailable'));
    await expectLater(
      as('carol').getReviewsForUser('bob'),
      throwsA(isA<NetworkFailure>()),
    );
    await expectLater(
      as('carol').getAverageRatingForUser('bob'),
      throwsA(isA<NetworkFailure>()),
    );
    await expectLater(
      as('alice').createReview(_review('alice', 'bob')),
      throwsA(isA<NetworkFailure>()),
    );
  });
}
