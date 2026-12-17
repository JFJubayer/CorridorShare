import 'package:corridorshare/core/errors/failure.dart';
import 'package:corridorshare/features/reviews/data/datasources/in_memory_review_datasource.dart';
import 'package:corridorshare/features/reviews/data/models/review_dto.dart';
import 'package:corridorshare/features/reviews/presentation/providers/review_providers.dart';
import 'package:corridorshare/features/reviews/presentation/widgets/submit_review_dialog.dart';
import 'package:corridorshare/l10n/generated/app_localizations.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';

/// Refuses every review the way the Firestore data source refuses a second
/// one for the same delivery.
class _AlreadyReviewed extends InMemoryReviewDataSource {
  @override
  Future<ReviewDto> createReview(ReviewDto review) async {
    throw const ValidationFailure('You have already reviewed this delivery.');
  }
}

void main() {
  testWidgets('a review that is refused says why and keeps the dialog open',
      (WidgetTester tester) async {
    await tester.pumpWidget(
      ProviderScope(
        overrides: <Override>[
          reviewDataSourceProvider.overrideWithValue(_AlreadyReviewed()),
        ],
        child: const MaterialApp(
          localizationsDelegates: AppLocalizations.localizationsDelegates,
          supportedLocales: AppLocalizations.supportedLocales,
          home: Scaffold(
            body: SubmitReviewDialog(
              deliveryId: 'offer-1',
              reviewerId: 'alice',
              reviewerName: 'Alice',
              targetUserId: 'bob',
              targetUserName: 'Bob',
            ),
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();

    await tester.enterText(
      find.byKey(const Key('reviewCommentField')),
      'Careful and on time.',
    );
    await tester.tap(find.byKey(const Key('submitReviewButton')));
    await tester.pumpAndSettle();

    expect(
      find.text('You have already reviewed this delivery.'),
      findsOneWidget,
    );
    expect(find.byType(SubmitReviewDialog), findsOneWidget);
  });
}
