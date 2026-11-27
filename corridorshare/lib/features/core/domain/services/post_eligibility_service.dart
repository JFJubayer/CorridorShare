import 'package:corridorshare/core/errors/failure.dart';
import 'package:corridorshare/core/utils/result.dart';
import 'package:corridorshare/features/auth/domain/entities/auth_user.dart';

/// Pure Dart service validating who can browse, post, edit, and cancel (Part 1.1 & 1.2).
class PostEligibilityService {
  const PostEligibilityService._();

  /// Browse trips and parcels: Anyone logged in with verified phone.
  static bool canBrowse(AuthUser? user) {
    if (user == null) return false;
    return user.isPhoneVerified || user.verified;
  }

  /// Post parcel: Sender: Phone verified, profile name set, declaration of no prohibited items, receiver details.
  static Result<void> checkCanPostParcel({
    required AuthUser? user,
    required bool hasProhibitedItemsDeclaration,
    required String receiverName,
    required String receiverPhone,
  }) {
    if (user == null) {
      return const Err(
        AuthFailure('You must be signed in to post a parcel.'),
      );
    }

    if (!user.isPhoneVerified && !user.verified) {
      return const Err(
        ValidationFailure('Your phone number must be verified before posting a parcel.'),
      );
    }

    if (user.name.trim().isEmpty) {
      return const Err(
        ValidationFailure('Please set your profile name before posting a parcel.'),
      );
    }

    if (!hasProhibitedItemsDeclaration) {
      return const Err(
        ValidationFailure('You must declare that the parcel contains no prohibited items.'),
      );
    }

    if (receiverName.trim().isEmpty) {
      return const Err(
        ValidationFailure('Receiver name is required.'),
      );
    }

    if (receiverPhone.trim().isEmpty) {
      return const Err(
        ValidationFailure('Receiver phone number is required.'),
      );
    }

    return const Ok(null);
  }

  /// Post trip: Traveller: Phone verified AND identity approved by admin.
  static Result<void> checkCanPostTrip({
    required AuthUser? user,
  }) {
    if (user == null) {
      return const Err(
        AuthFailure('You must be signed in to post a trip.'),
      );
    }

    if (!user.isPhoneVerified && !user.verified) {
      return const Err(
        ValidationFailure('Your phone number must be verified before posting a trip.'),
      );
    }

    if (!user.isIdentityApproved && !user.verified) {
      return const Err(
        ValidationFailure('Your traveller identity must be approved by admin before posting a trip.'),
      );
    }

    return const Ok(null);
  }

  /// Convenience alias for canPostParcel
  static Result<void> canPostParcel(
    AuthUser? user, {
    required bool isDeclaredNoProhibited,
    String receiverName = 'Receiver',
    String receiverPhone = '01700000000',
  }) =>
      checkCanPostParcel(
        user: user,
        hasProhibitedItemsDeclaration: isDeclaredNoProhibited,
        receiverName: receiverName,
        receiverPhone: receiverPhone,
      );

  /// Convenience alias for canPostTrip
  static Result<void> canPostTrip(AuthUser? user) =>
      checkCanPostTrip(user: user);

  /// Edit or cancel a post: only while it has no accepted deal (Part 1.2).
  static Result<void> checkCanEditOrCancelPost({
    required bool hasActiveAcceptedDeal,
  }) {
    if (hasActiveAcceptedDeal) {
      return const Err(
        ValidationFailure('Cannot edit or cancel a post with an active accepted deal.'),
      );
    }
    return const Ok(null);
  }
}
