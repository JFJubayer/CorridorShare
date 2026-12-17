import 'dart:async';
import 'dart:convert';
import 'dart:typed_data';

import 'package:corridorshare/core/media/image_picker_service.dart';
import 'package:corridorshare/core/storage/storage_service.dart';

/// A valid one-pixel PNG, small enough to stand in for a camera photo.
final Uint8List onePixelPng = base64Decode(
  'iVBORw0KGgoAAAANSUhEUgAAAAEAAAABCAYAAAAfFcSJAAAADUlEQVR42mNkYPhfDwAChwGA'
  '60e6kgAAAABJRU5ErkJggg==',
);

PickedImage testPhoto({String fileName = 'IMG_0042.jpg'}) =>
    PickedImage(bytes: onePixelPng, fileName: fileName);

/// Stands in for the camera and the photo library.
class FakeImagePickerService implements ImagePickerService {
  FakeImagePickerService({
    this.nextImage,
    this.lostImage,
    this.supportsCamera = true,
  });

  /// What the next pick returns. Null is the user cancelling.
  PickedImage? nextImage;

  /// Thrown by the next pick instead of returning [nextImage].
  Object? nextError;

  /// The photo Android kept from before it restarted the app, if any.
  PickedImage? lostImage;

  /// Every time the picker was opened, in order.
  final List<PhotoSource> requests = <PhotoSource>[];

  @override
  final bool supportsCamera;

  @override
  Future<PickedImage?> pickImage(PhotoSource source) async {
    requests.add(source);
    final Object? error = nextError;
    if (error != null) {
      throw error;
    }
    return nextImage;
  }

  @override
  Future<PickedImage?> retrieveLostImage() async => lostImage;
}

class RecordedUpload {
  const RecordedUpload({
    required this.bytes,
    required this.fileName,
    required this.folder,
  });

  final Uint8List bytes;
  final String fileName;
  final String? folder;
}

/// Stands in for the image host and records what was sent to it.
class FakeStorageService implements StorageService {
  FakeStorageService({
    this.url = 'https://res.cloudinary.com/test/image/upload/v1/proof.jpg',
  });

  /// The address every upload is stored at.
  final String url;

  /// Thrown by uploads instead of storing anything, until set back to null.
  Object? failWith;

  /// While set, uploads wait for it to complete.
  Completer<void>? gate;

  final List<RecordedUpload> uploads = <RecordedUpload>[];

  @override
  Future<String> uploadImage({
    required String filePath,
    String? folder,
    String? fileName,
  }) {
    throw UnimplementedError('Tests upload bytes, not files.');
  }

  @override
  Future<String> uploadImageBytes({
    required Uint8List bytes,
    required String fileName,
    String? folder,
  }) async {
    uploads.add(
      RecordedUpload(bytes: bytes, fileName: fileName, folder: folder),
    );
    await gate?.future;
    final Object? error = failWith;
    if (error != null) {
      throw error;
    }
    return url;
  }
}
