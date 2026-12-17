import 'package:corridorshare/core/errors/failure.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:image_picker/image_picker.dart';

/// Where a photo comes from.
enum PhotoSource { camera, gallery }

/// A photo the user picked, held in memory so the same code works on web
/// (which has no file paths) and on mobile.
@immutable
class PickedImage {
  const PickedImage({required this.bytes, required this.fileName});

  final Uint8List bytes;
  final String fileName;
}

/// Lets the user take or choose a photo.
///
/// Widgets depend on this instead of the `image_picker` plugin, so tests can
/// replace it through [imagePickerServiceProvider].
abstract class ImagePickerService {
  /// Whether this device can take a photo. Desktop builds cannot.
  bool get supportsCamera;

  /// Opens the camera or the photo library and returns what the user picked,
  /// or null if they cancelled. Throws a [Failure] if the picker could not be
  /// opened or the photo could not be read.
  Future<PickedImage?> pickImage(PhotoSource source);

  /// Android may close the app while its camera is open to free memory, which
  /// loses the photo [pickImage] was waiting for. This returns that photo
  /// once the app is running again, or null if there is none.
  Future<PickedImage?> retrieveLostImage();
}

/// [ImagePickerService] backed by the `image_picker` plugin.
///
/// Photos are scaled down and re-encoded by the platform before they reach
/// the app, so an upload stays small on mobile data.
class DeviceImagePickerService implements ImagePickerService {
  DeviceImagePickerService({ImagePicker? picker})
      : _picker = picker ?? ImagePicker();

  /// Longest edge of a picked photo, in pixels.
  static const double maxEdgePixels = 1600;

  /// JPEG quality of a picked photo, out of 100.
  static const int jpegQuality = 80;

  final ImagePicker _picker;

  @override
  bool get supportsCamera => _picker.supportsImageSource(ImageSource.camera);

  @override
  Future<PickedImage?> pickImage(PhotoSource source) async {
    final XFile? file;
    try {
      file = await _picker.pickImage(
        source: source == PhotoSource.camera
            ? ImageSource.camera
            : ImageSource.gallery,
        maxWidth: maxEdgePixels,
        maxHeight: maxEdgePixels,
        imageQuality: jpegQuality,
        // The app only needs the picture. Without this iOS asks for access
        // to the whole photo library to read location and other metadata.
        requestFullMetadata: false,
      );
    } catch (error) {
      throw _mapPickerError(error, source);
    }
    return file == null ? null : _read(file);
  }

  @override
  Future<PickedImage?> retrieveLostImage() async {
    if (kIsWeb || defaultTargetPlatform != TargetPlatform.android) {
      return null;
    }
    try {
      final LostDataResponse response = await _picker.retrieveLostData();
      final XFile? file = response.file;
      if (response.isEmpty || file == null) {
        return null;
      }
      return await _read(file);
    } catch (_) {
      // Recovering a lost photo is a convenience: the user can pick again.
      return null;
    }
  }

  static Future<PickedImage> _read(XFile file) async {
    const Failure unreadable = ValidationFailure(
      'That photo could not be read. Please try another one.',
    );
    final Uint8List bytes;
    try {
      bytes = await file.readAsBytes();
    } catch (_) {
      throw unreadable;
    }
    if (bytes.isEmpty) {
      throw unreadable;
    }
    return PickedImage(
      bytes: bytes,
      fileName: file.name.isEmpty ? 'photo.jpg' : file.name,
    );
  }

  static Failure _mapPickerError(Object error, PhotoSource source) {
    if (error is Failure) {
      return error;
    }
    if (error is PlatformException) {
      switch (error.code) {
        case 'camera_access_denied':
          return const ValidationFailure(
            'CorridorShare is not allowed to use the camera. Allow it in '
            'your phone settings, or choose a photo instead.',
          );
        case 'photo_access_denied':
          return const ValidationFailure(
            'CorridorShare is not allowed to open your photos. Allow it in '
            'your phone settings, or take a photo instead.',
          );
        case 'no_available_camera':
          return const ValidationFailure(
            'This device has no camera available. Choose a photo instead.',
          );
      }
    }
    return UnknownFailure(
      source == PhotoSource.camera
          ? 'Could not open the camera. Please try again.'
          : 'Could not open your photos. Please try again.',
    );
  }
}

final imagePickerServiceProvider = Provider<ImagePickerService>((ref) {
  return DeviceImagePickerService();
});
