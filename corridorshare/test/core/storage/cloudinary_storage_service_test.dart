import 'dart:io';
import 'dart:typed_data';

import 'package:cloudinary_public/cloudinary_public.dart';
import 'package:corridorshare/core/errors/failure.dart';
import 'package:corridorshare/core/storage/cloudinary_storage_service.dart';
import 'package:flutter_test/flutter_test.dart';

/// A Cloudinary client whose uploads end the way [outcome] says.
class _StubCloudinary extends CloudinaryPublic {
  _StubCloudinary(this.outcome) : super('test-cloud', 'test-preset');

  final Future<CloudinaryResponse> Function() outcome;
  final List<CloudinaryFile> sent = <CloudinaryFile>[];

  @override
  Future<CloudinaryResponse> uploadFile(
    CloudinaryFile file, {
    String? uploadPreset,
    void Function(int count, int total)? onProgress,
  }) {
    sent.add(file);
    return outcome();
  }
}

/// The shape of the error the HTTP client reports when the server answers
/// with an error status.
class _HttpStatusError implements Exception {
  _HttpStatusError(int statusCode) : response = _HttpAnswer(statusCode);

  final _HttpAnswer response;
}

class _HttpAnswer {
  _HttpAnswer(this.statusCode);

  final int statusCode;
}

/// The shape of the error the HTTP client reports when no answer arrived.
class _NoAnswerError implements Exception {
  final Object? response = null;
}

void main() {
  final Uint8List bytes = Uint8List.fromList(<int>[1, 2, 3, 4]);

  Future<String> uploadWith(Future<CloudinaryResponse> Function() outcome) {
    return CloudinaryStorageService(client: _StubCloudinary(outcome))
        .uploadImageBytes(
      bytes: bytes,
      fileName: 'proof.jpg',
      folder: 'pickup-proofs',
    );
  }

  Matcher throwsFailure<T extends Failure>(Matcher message) {
    return throwsA(
      isA<T>().having((T failure) => failure.message, 'message', message),
    );
  }

  test('returns the secure address of the stored photo', () async {
    final _StubCloudinary client = _StubCloudinary(
      () async => CloudinaryResponse.fromMap(<String, dynamic>{
        'created_at': '2026-12-18T00:00:00Z',
        'url': 'http://res.cloudinary.com/test-cloud/proof.jpg',
        'secure_url': 'https://res.cloudinary.com/test-cloud/proof.jpg',
      }),
    );

    final String url = await CloudinaryStorageService(client: client)
        .uploadImageBytes(
      bytes: bytes,
      fileName: 'proof.jpg',
      folder: 'pickup-proofs',
    );

    expect(url, 'https://res.cloudinary.com/test-cloud/proof.jpg');
    expect(client.sent.single.folder, 'pickup-proofs');
    expect(client.sent.single.identifier, 'proof.jpg');
  });

  test('a dropped connection is a network failure the user can act on', () {
    expect(
      uploadWith(() async => throw const SocketException('Network unreachable')),
      throwsFailure<NetworkFailure>(contains('Check your internet connection')),
    );
    expect(
      uploadWith(() async => throw _NoAnswerError()),
      throwsFailure<NetworkFailure>(contains('Check your internet connection')),
    );
  });

  test('an upload Cloudinary rejects is a server failure, not a network one',
      () {
    expect(
      uploadWith(
        () async => throw CloudinaryException(
          '{"error":{"message":"Upload preset not found"}}',
          400,
        ),
      ),
      throwsFailure<ServerFailure>(contains('did not accept this photo')),
    );
    expect(
      uploadWith(() async => throw _HttpStatusError(400)),
      throwsFailure<ServerFailure>(contains('did not accept this photo')),
    );
  });

  test('a Cloudinary outage asks the user to try again later', () {
    expect(
      uploadWith(() async => throw _HttpStatusError(503)),
      throwsFailure<ServerFailure>(contains('not responding right now')),
    );
  });

  test('the real client reports a rejected upload the same way', () async {
    // Under the test binding every HTTP request is answered with status 400,
    // so this goes through the real client and its own exception type.
    TestWidgetsFlutterBinding.ensureInitialized();

    await expectLater(
      CloudinaryStorageService(cloudName: 'test-cloud', uploadPreset: 'preset')
          .uploadImageBytes(bytes: bytes, fileName: 'proof.jpg'),
      throwsFailure<ServerFailure>(contains('did not accept this photo')),
    );
  });

  test('a photo that cannot be read from disk is reported as such', () {
    expect(
      CloudinaryStorageService(cloudName: 'test-cloud', uploadPreset: 'preset')
          .uploadImage(filePath: '/no/such/folder/photo.jpg'),
      throwsFailure<ValidationFailure>(contains('could not be read')),
    );
  });

  test('never leaks a raw exception', () {
    expect(
      uploadWith(() async => throw StateError('unexpected')),
      throwsFailure<UnknownFailure>(contains('Could not upload the photo')),
    );
  });
}
