import 'dart:typed_data';

import 'package:corridorshare/core/errors/failure.dart';
import 'package:corridorshare/core/storage/storage_service.dart';

/// [StorageService] for a live app that has no image host set up.
///
/// It refuses every upload with a [Failure] rather than handing back an
/// address where no image was stored, which would be saved as if it were
/// real proof.
class UnconfiguredStorageService implements StorageService {
  const UnconfiguredStorageService();

  static const String message =
      'Photo upload is not configured for this app yet, so the photo could '
      'not be sent. Please contact support.';

  @override
  Future<String> uploadImage({
    required String filePath,
    String? folder,
    String? fileName,
  }) async {
    throw const ServerFailure(message);
  }

  @override
  Future<String> uploadImageBytes({
    required Uint8List bytes,
    required String fileName,
    String? folder,
  }) async {
    throw const ServerFailure(message);
  }
}
