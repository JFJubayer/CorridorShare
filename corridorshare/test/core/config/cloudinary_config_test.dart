import 'package:corridorshare/core/config/cloudinary_config.dart';
import 'package:flutter_dotenv/flutter_dotenv.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  // Kept in its own file: once any test loads dotenv it stays loaded.
  test('counts as not configured when the .env file was never loaded', () {
    expect(dotenv.isInitialized, isFalse);

    expect(CloudinaryConfig.cloudName, isEmpty);
    expect(CloudinaryConfig.isConfigured, isFalse);
  });
}
