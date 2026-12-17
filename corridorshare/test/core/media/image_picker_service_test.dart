import 'package:corridorshare/core/errors/failure.dart';
import 'package:corridorshare/core/media/image_picker_service.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:image_picker/image_picker.dart';

class _PickRequest {
  const _PickRequest(
    this.source,
    this.maxWidth,
    this.maxHeight,
    this.imageQuality,
  );

  final ImageSource source;
  final double? maxWidth;
  final double? maxHeight;
  final int? imageQuality;
}

/// The plugin with the platform taken out: every pick ends as [outcome] says.
class _StubPicker extends ImagePicker {
  _StubPicker(this.outcome);

  final Future<XFile?> Function() outcome;
  final List<_PickRequest> requests = <_PickRequest>[];

  @override
  Future<XFile?> pickImage({
    required ImageSource source,
    double? maxWidth,
    double? maxHeight,
    int? imageQuality,
    CameraDevice preferredCameraDevice = CameraDevice.rear,
    bool requestFullMetadata = true,
  }) {
    requests.add(_PickRequest(source, maxWidth, maxHeight, imageQuality));
    return outcome();
  }
}

void main() {
  final Uint8List bytes = Uint8List.fromList(<int>[9, 8, 7]);

  test('returns the picked photo as bytes, scaled down for mobile data',
      () async {
    final _StubPicker picker = _StubPicker(
      () async => XFile.fromData(bytes, path: '/cache/IMG_0042.jpg'),
    );
    final DeviceImagePickerService service =
        DeviceImagePickerService(picker: picker);

    final PickedImage? fromCamera = await service.pickImage(PhotoSource.camera);
    await service.pickImage(PhotoSource.gallery);

    expect(fromCamera?.bytes, bytes);
    expect(fromCamera?.fileName, 'IMG_0042.jpg');
    expect(
      picker.requests.map((_PickRequest request) => request.source),
      <ImageSource>[ImageSource.camera, ImageSource.gallery],
    );
    for (final _PickRequest request in picker.requests) {
      expect(request.maxWidth, 1600);
      expect(request.maxHeight, 1600);
      expect(request.imageQuality, 80);
    }
  });

  test('returns null when the user cancels', () async {
    final DeviceImagePickerService service =
        DeviceImagePickerService(picker: _StubPicker(() async => null));

    expect(await service.pickImage(PhotoSource.camera), isNull);
  });

  test('a refused camera permission is explained, not thrown raw', () {
    final DeviceImagePickerService service = DeviceImagePickerService(
      picker: _StubPicker(
        () async => throw PlatformException(code: 'camera_access_denied'),
      ),
    );

    expect(
      service.pickImage(PhotoSource.camera),
      throwsA(
        isA<ValidationFailure>().having(
          (ValidationFailure failure) => failure.message,
          'message',
          contains('not allowed to use the camera'),
        ),
      ),
    );
  });

  test('an empty photo is refused instead of being uploaded', () {
    final DeviceImagePickerService service = DeviceImagePickerService(
      picker: _StubPicker(
        () async => XFile.fromData(Uint8List(0), path: '/cache/empty.jpg'),
      ),
    );

    expect(
      service.pickImage(PhotoSource.gallery),
      throwsA(isA<ValidationFailure>()),
    );
  });
}
