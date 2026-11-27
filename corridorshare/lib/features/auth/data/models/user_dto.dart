import 'package:corridorshare/features/auth/domain/entities/auth_user.dart';
import 'package:freezed_annotation/freezed_annotation.dart';

part 'user_dto.freezed.dart';
part 'user_dto.g.dart';

/// Firestore-shaped DTO for a `users/{uid}` document. Lives in the data
/// layer; presentation converts to [AuthUser].
@freezed
abstract class UserDto with _$UserDto {
  const factory UserDto({
    required String id,
    @Default('') String phone,
    @Default('') String email,
    @Default('') String name,
    @Default(false) bool verified,
    @Default(false) bool isPhoneVerified,
    @Default(false) bool isIdentityApproved,
    @Default(0.0) double ratingAvg,
  }) = _UserDto;

  factory UserDto.fromJson(Map<String, Object?> json) => _$UserDtoFromJson(json);
}

extension UserDtoX on UserDto {
  AuthUser toDomain() {
    return AuthUser(
      id: id,
      phone: phone,
      email: email,
      name: name,
      verified: verified,
      isPhoneVerified: isPhoneVerified || verified,
      isIdentityApproved: isIdentityApproved || verified,
      ratingAvg: ratingAvg,
    );
  }
}