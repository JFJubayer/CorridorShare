import 'dart:io';
import 'dart:typed_data';

import 'package:cloudinary_public/cloudinary_public.dart';
import 'package:corridorshare/core/config/cloudinary_config.dart';
import 'package:corridorshare/core/errors/failure.dart';
import 'package:corridorshare/core/storage/storage_service.dart';

/// Cloudinary implementation of [StorageService] utilizing unsigned upload presets.
///
/// Failures are thrown as [Failure] with a message that can be shown to the
/// user: a [NetworkFailure] when Cloudinary could not be reached and a
/// [ServerFailure] when it answered but did not store the photo.
class CloudinaryStorageService implements StorageService {
  CloudinaryStorageService({
    CloudinaryPublic? client,
    String? cloudName,
    String? uploadPreset,
  }) : _client = client ??
            CloudinaryPublic(
              cloudName ?? CloudinaryConfig.cloudName,
              uploadPreset ?? CloudinaryConfig.uploadPreset,
              cache: false,
            );

  final CloudinaryPublic _client;

  @override
  Future<String> uploadImage({
    required String filePath,
    String? folder,
    String? fileName,
  }) async {
    try {
      final CloudinaryResponse response = await _client.uploadFile(
        CloudinaryFile.fromFile(
          filePath,
          folder: folder,
          resourceType: CloudinaryResourceType.Image,
        ),
      );
      return response.secureUrl;
    } catch (error) {
      throw _mapError(error);
    }
  }

  @override
  Future<String> uploadImageBytes({
    required Uint8List bytes,
    required String fileName,
    String? folder,
  }) async {
    try {
      final CloudinaryResponse response = await _client.uploadFile(
        CloudinaryFile.fromBytesData(
          bytes,
          identifier: fileName,
          folder: folder,
          resourceType: CloudinaryResourceType.Image,
        ),
      );
      return response.secureUrl;
    } catch (error) {
      throw _mapError(error);
    }
  }

  static Failure _mapError(Object error) {
    if (error is Failure) {
      return error;
    }
    final int? status = error is CloudinaryException
        ? error.statusCode
        : _httpStatusOf(error);
    if (status != null) {
      if (status >= 500) {
        return const ServerFailure(
          'The photo service is not responding right now. Please try again '
          'in a moment.',
        );
      }
      return const ServerFailure(
        'The photo service did not accept this photo. Try a different '
        'photo, and contact support if it keeps happening.',
      );
    }
    if (error is FileSystemException) {
      return const ValidationFailure(
        'That photo could not be read. Please choose it again.',
      );
    }
    if (error is Exception) {
      // The request never got an answer: offline, timed out, or cut off.
      return const NetworkFailure(
        'Could not upload the photo. Check your internet connection and '
        'try again.',
      );
    }
    return const UnknownFailure('Could not upload the photo. Please try again.');
  }

  /// The HTTP status Cloudinary answered with, or null if [error] carries
  /// no answer.
  ///
  /// `cloudinary_public` uploads with dio, which this app does not depend on
  /// directly, so dio's exception cannot be named here. It is recognised by
  /// its `response` field instead, which is only set when the server
  /// answered with an error status.
  static int? _httpStatusOf(Object error) {
    try {
      final Object? status = (error as dynamic).response?.statusCode;
      return status is int ? status : null;
    } on NoSuchMethodError {
      return null;
    }
  }
}
