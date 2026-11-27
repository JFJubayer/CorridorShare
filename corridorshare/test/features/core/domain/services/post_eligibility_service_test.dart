import 'package:corridorshare/core/utils/result.dart';
import 'package:corridorshare/features/auth/domain/entities/auth_user.dart';
import 'package:corridorshare/features/core/domain/services/post_eligibility_service.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  AuthUser createUser({
    String id = 'user-1',
    String name = 'Test User',
    bool verified = false,
    bool isPhoneVerified = false,
    bool isIdentityApproved = false,
  }) {
    return AuthUser(
      id: id,
      name: name,
      verified: verified,
      isPhoneVerified: isPhoneVerified,
      isIdentityApproved: isIdentityApproved,
      ratingAvg: 5.0,
    );
  }

  group('PostEligibilityService (Part 1.1: Who Can Do What)', () {
    test('Browsing allowed only with verified phone', () {
      expect(PostEligibilityService.canBrowse(null), isFalse);
      expect(PostEligibilityService.canBrowse(createUser(isPhoneVerified: false)), isFalse);
      expect(PostEligibilityService.canBrowse(createUser(isPhoneVerified: true)), isTrue);
      expect(PostEligibilityService.canBrowse(createUser(verified: true)), isTrue);
    });

    group('checkCanPostParcel', () {
      test('fails when unauthenticated', () {
        final res = PostEligibilityService.checkCanPostParcel(
          user: null,
          hasProhibitedItemsDeclaration: true,
          receiverName: 'Tania',
          receiverPhone: '+8801711223344',
        );
        expect(res, isA<Err<void>>());
      });

      test('fails when phone is not verified', () {
        final res = PostEligibilityService.checkCanPostParcel(
          user: createUser(isPhoneVerified: false),
          hasProhibitedItemsDeclaration: true,
          receiverName: 'Tania',
          receiverPhone: '+8801711223344',
        );
        expect(res, isA<Err<void>>());
      });

      test('fails when profile name is empty', () {
        final res = PostEligibilityService.checkCanPostParcel(
          user: createUser(isPhoneVerified: true, name: '   '),
          hasProhibitedItemsDeclaration: true,
          receiverName: 'Tania',
          receiverPhone: '+8801711223344',
        );
        expect(res, isA<Err<void>>());
      });

      test('fails when declaration of no prohibited items is missing', () {
        final res = PostEligibilityService.checkCanPostParcel(
          user: createUser(isPhoneVerified: true, name: 'Nila Akter'),
          hasProhibitedItemsDeclaration: false,
          receiverName: 'Tania',
          receiverPhone: '+8801711223344',
        );
        expect(res, isA<Err<void>>());
      });

      test('fails when receiver details are missing', () {
        final resMissingName = PostEligibilityService.checkCanPostParcel(
          user: createUser(isPhoneVerified: true, name: 'Nila Akter'),
          hasProhibitedItemsDeclaration: true,
          receiverName: '',
          receiverPhone: '+8801711223344',
        );
        expect(resMissingName, isA<Err<void>>());

        final resMissingPhone = PostEligibilityService.checkCanPostParcel(
          user: createUser(isPhoneVerified: true, name: 'Nila Akter'),
          hasProhibitedItemsDeclaration: true,
          receiverName: 'Tania',
          receiverPhone: '',
        );
        expect(resMissingPhone, isA<Err<void>>());
      });

      test('succeeds when all sender conditions are met', () {
        final res = PostEligibilityService.checkCanPostParcel(
          user: createUser(isPhoneVerified: true, name: 'Nila Akter'),
          hasProhibitedItemsDeclaration: true,
          receiverName: 'Tania Rahman',
          receiverPhone: '+8801711223344',
        );
        expect(res, isA<Ok<void>>());
      });
    });

    group('checkCanPostTrip', () {
      test('fails when unauthenticated', () {
        final res = PostEligibilityService.checkCanPostTrip(user: null);
        expect(res, isA<Err<void>>());
      });

      test('fails when phone is not verified', () {
        final res = PostEligibilityService.checkCanPostTrip(
          user: createUser(isPhoneVerified: false, isIdentityApproved: true),
        );
        expect(res, isA<Err<void>>());
      });

      test('fails when identity is not approved by admin', () {
        final res = PostEligibilityService.checkCanPostTrip(
          user: createUser(isPhoneVerified: true, isIdentityApproved: false),
        );
        expect(res, isA<Err<void>>());
      });

      test('succeeds when phone verified AND identity approved by admin', () {
        final res = PostEligibilityService.checkCanPostTrip(
          user: createUser(isPhoneVerified: true, isIdentityApproved: true),
        );
        expect(res, isA<Ok<void>>());
      });
    });

    group('checkCanEditOrCancelPost', () {
      test('fails when post has an active accepted deal', () {
        final res = PostEligibilityService.checkCanEditOrCancelPost(
          hasActiveAcceptedDeal: true,
        );
        expect(res, isA<Err<void>>());
      });

      test('succeeds when post has no accepted deal', () {
        final res = PostEligibilityService.checkCanEditOrCancelPost(
          hasActiveAcceptedDeal: false,
        );
        expect(res, isA<Ok<void>>());
      });
    });
  });
}
