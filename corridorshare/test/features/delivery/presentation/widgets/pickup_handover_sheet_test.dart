import 'dart:async';

import 'package:corridorshare/core/di/injection.dart';
import 'package:corridorshare/core/errors/failure.dart';
import 'package:corridorshare/core/media/image_picker_service.dart';
import 'package:corridorshare/features/delivery/data/datasources/in_memory_delivery_datasource.dart';
import 'package:corridorshare/features/delivery/data/models/delivery_dto.dart';
import 'package:corridorshare/features/delivery/presentation/widgets/pickup_handover_sheet.dart';
import 'package:corridorshare/l10n/generated/app_localizations.dart';
import 'package:flutter/material.dart';
import 'package:flutter_localizations/flutter_localizations.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';

import '../../../../support/fake_media.dart';

const String _deliveryId = 'delivery-1';

const Key _confirmButton = Key('confirmPickupButton');
const Key _takePhotoButton = Key('takePhotoButton');
const Key _choosePhotoButton = Key('choosePhotoButton');
const Key _removePhotoButton = Key('removePhotoButton');
const Key _preview = Key('pickedPhotoPreview');
const Key _requiredHint = Key('pickupPhotoRequiredHint');
const Key _errorText = Key('pickupErrorText');

/// Refuses the first [failures] pickups, as a dropped connection would.
class _FlakyDeliveryDataSource extends InMemoryDeliveryDataSource {
  _FlakyDeliveryDataSource({required this.failures}) : super(seed: true);

  int failures;

  @override
  Future<DeliveryDto> confirmPickup({
    required String deliveryId,
    required String photoUrl,
    String? notes,
  }) {
    if (failures > 0) {
      failures--;
      throw const NetworkFailure('No connection. Check your internet.');
    }
    return super.confirmPickup(
      deliveryId: deliveryId,
      photoUrl: photoUrl,
      notes: notes,
    );
  }
}

/// A page with one button that opens the pickup sheet for the seeded
/// delivery, the way the delivery pages do.
class _SheetHost extends StatelessWidget {
  const _SheetHost({required this.deliveries, required this.results});

  final InMemoryDeliveryDataSource deliveries;

  /// What the sheet closed with, once it has closed.
  final List<bool?> results;

  Future<void> _open(BuildContext context) async {
    final delivery = (await deliveries.getDeliveryById(_deliveryId)).toDomain();
    if (!context.mounted) return;
    results.add(
      await showModalBottomSheet<bool>(
        context: context,
        isScrollControlled: true,
        builder: (context) => PickupHandoverSheet(delivery: delivery),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      body: Center(
        child: ElevatedButton(
          onPressed: () => _open(context),
          child: const Text('Open pickup sheet'),
        ),
      ),
    );
  }
}

void main() {
  late InMemoryDeliveryDataSource deliveries;
  late FakeImagePickerService picker;
  late FakeStorageService storage;
  late List<bool?> results;

  setUp(() {
    deliveries = InMemoryDeliveryDataSource(seed: true);
    picker = FakeImagePickerService(nextImage: testPhoto());
    storage = FakeStorageService();
    results = <bool?>[];
  });

  Future<void> openSheet(WidgetTester tester) async {
    await tester.binding.setSurfaceSize(const Size(800, 1600));
    addTearDown(() => tester.binding.setSurfaceSize(null));

    await tester.pumpWidget(
      ProviderScope(
        overrides: <Override>[
          deliveryDataSourceProvider.overrideWithValue(deliveries),
          imagePickerServiceProvider.overrideWithValue(picker),
          storageServiceProvider.overrideWithValue(storage),
        ],
        child: MaterialApp(
          locale: const Locale('en'),
          localizationsDelegates: const <LocalizationsDelegate<dynamic>>[
            AppLocalizations.delegate,
            GlobalMaterialLocalizations.delegate,
            GlobalWidgetsLocalizations.delegate,
            GlobalCupertinoLocalizations.delegate,
          ],
          supportedLocales: AppLocalizations.supportedLocales,
          home: _SheetHost(deliveries: deliveries, results: results),
        ),
      ),
    );
    await tester.tap(find.text('Open pickup sheet'));
    await tester.pumpAndSettle();
    expect(find.byType(PickupHandoverSheet), findsOneWidget);
  }

  bool canConfirm(WidgetTester tester) =>
      tester.widget<FilledButton>(find.byKey(_confirmButton)).enabled;

  Future<DeliveryDto> storedDelivery() =>
      deliveries.getDeliveryById(_deliveryId);

  testWidgets('pickup cannot be confirmed without a photo, and says why',
      (WidgetTester tester) async {
    await openSheet(tester);

    expect(canConfirm(tester), isFalse);
    expect(find.byKey(_requiredHint), findsOneWidget);
    expect(
      find.textContaining('Add a photo of the parcel to confirm pickup'),
      findsOneWidget,
    );
    expect(find.byKey(_preview), findsNothing);

    await tester.tap(find.byKey(_confirmButton), warnIfMissed: false);
    await tester.pumpAndSettle();

    expect(storage.uploads, isEmpty);
    expect((await storedDelivery()).status, 'matched');
    expect(find.byType(PickupHandoverSheet), findsOneWidget);
  });

  testWidgets('a photo taken with the camera is previewed and enables confirm',
      (WidgetTester tester) async {
    await openSheet(tester);

    await tester.tap(find.byKey(_takePhotoButton));
    await tester.pumpAndSettle();

    expect(picker.requests, <PhotoSource>[PhotoSource.camera]);
    expect(find.byKey(_preview), findsOneWidget);
    expect(find.byKey(_requiredHint), findsNothing);
    expect(canConfirm(tester), isTrue);
    // Nothing is uploaded until the traveller confirms.
    expect(storage.uploads, isEmpty);
  });

  testWidgets('a photo can be chosen from the library instead',
      (WidgetTester tester) async {
    await openSheet(tester);

    await tester.tap(find.byKey(_choosePhotoButton));
    await tester.pumpAndSettle();

    expect(picker.requests, <PhotoSource>[PhotoSource.gallery]);
    expect(find.byKey(_preview), findsOneWidget);
    expect(canConfirm(tester), isTrue);
  });

  testWidgets('a device without a camera only offers choosing a photo',
      (WidgetTester tester) async {
    picker = FakeImagePickerService(supportsCamera: false);
    await openSheet(tester);

    expect(find.byKey(_takePhotoButton), findsNothing);
    expect(find.byKey(_choosePhotoButton), findsOneWidget);
  });

  testWidgets('confirming uploads the photo and records its address as proof',
      (WidgetTester tester) async {
    await openSheet(tester);

    await tester.tap(find.byKey(_takePhotoButton));
    await tester.pumpAndSettle();
    await tester.enterText(
      find.byKey(const Key('pickupNotesField')),
      'Sealed box, no damage.',
    );
    await tester.tap(find.byKey(_confirmButton));
    await tester.pumpAndSettle();

    expect(storage.uploads, hasLength(1));
    final upload = storage.uploads.single;
    expect(upload.bytes, onePixelPng);
    expect(upload.folder, 'pickup-proofs');
    expect(upload.fileName, startsWith('pickup_${_deliveryId}_'));
    expect(upload.fileName, endsWith('.jpg'));

    final stored = await storedDelivery();
    expect(stored.status, 'inTransit');
    expect(stored.pickupPhotoUrl, storage.url);
    expect(stored.pickupNotes, 'Sealed box, no damage.');

    expect(find.byType(PickupHandoverSheet), findsNothing);
    expect(results, <bool?>[true]);
  });

  testWidgets(
      'a failed upload is explained, keeps the sheet open and confirms nothing',
      (WidgetTester tester) async {
    storage.failWith = const NetworkFailure(
      'Could not upload the photo. Check your internet connection and try '
      'again.',
    );
    await openSheet(tester);

    await tester.tap(find.byKey(_takePhotoButton));
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(_confirmButton));
    await tester.pumpAndSettle();

    expect(
      tester.widget<Text>(find.byKey(_errorText)).data,
      'Could not upload the photo. Check your internet connection and try '
      'again.',
    );
    expect(find.byType(PickupHandoverSheet), findsOneWidget);
    expect(results, isEmpty);
    final stored = await storedDelivery();
    expect(stored.status, 'matched');
    expect(stored.pickupPhotoUrl, isNull);

    // The photo is still there and the traveller can simply try again.
    expect(find.byKey(_preview), findsOneWidget);
    expect(canConfirm(tester), isTrue);

    storage.failWith = null;
    await tester.tap(find.byKey(_confirmButton));
    await tester.pumpAndSettle();

    expect(find.byType(PickupHandoverSheet), findsNothing);
    expect(results, <bool?>[true]);
    expect((await storedDelivery()).pickupPhotoUrl, storage.url);
  });

  testWidgets('an upload that fails for an unknown reason still gets a message',
      (WidgetTester tester) async {
    storage.failWith = StateError('socket closed');
    await openSheet(tester);

    await tester.tap(find.byKey(_takePhotoButton));
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(_confirmButton));
    await tester.pumpAndSettle();

    expect(
      find.text('Could not upload the photo. Please try again.'),
      findsOneWidget,
    );
    expect(find.byType(PickupHandoverSheet), findsOneWidget);
    expect((await storedDelivery()).status, 'matched');
  });

  testWidgets('cancelling the picker changes nothing',
      (WidgetTester tester) async {
    picker.nextImage = null;
    await openSheet(tester);

    // Cancelled with no photo yet: still none, still not confirmable.
    await tester.tap(find.byKey(_takePhotoButton));
    await tester.pumpAndSettle();

    expect(picker.requests, hasLength(1));
    expect(find.byKey(_preview), findsNothing);
    expect(find.byKey(_errorText), findsNothing);
    expect(find.byKey(_requiredHint), findsOneWidget);
    expect(canConfirm(tester), isFalse);

    // Cancelled while replacing a photo: the first photo is kept.
    final first = testPhoto(fileName: 'first.jpg');
    picker.nextImage = first;
    await tester.tap(find.byKey(_takePhotoButton));
    await tester.pumpAndSettle();
    picker.nextImage = null;
    await tester.tap(find.byKey(_choosePhotoButton));
    await tester.pumpAndSettle();

    expect(picker.requests, hasLength(3));
    expect(find.byKey(_preview), findsOneWidget);
    expect(canConfirm(tester), isTrue);

    await tester.tap(find.byKey(_confirmButton));
    await tester.pumpAndSettle();
    expect(storage.uploads.single.bytes, first.bytes);
  });

  testWidgets('removing the photo makes it required again',
      (WidgetTester tester) async {
    await openSheet(tester);

    await tester.tap(find.byKey(_takePhotoButton));
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(_removePhotoButton));
    await tester.pumpAndSettle();

    expect(find.byKey(_preview), findsNothing);
    expect(find.byKey(_requiredHint), findsOneWidget);
    expect(canConfirm(tester), isFalse);
  });

  testWidgets('a picker that cannot open says why and adds no photo',
      (WidgetTester tester) async {
    picker.nextError = const ValidationFailure(
      'CorridorShare is not allowed to use the camera.',
    );
    await openSheet(tester);

    await tester.tap(find.byKey(_takePhotoButton));
    await tester.pumpAndSettle();

    expect(
      find.text('CorridorShare is not allowed to use the camera.'),
      findsOneWidget,
    );
    expect(find.byKey(_preview), findsNothing);
    expect(canConfirm(tester), isFalse);
  });

  testWidgets('shows progress while uploading and cannot be submitted twice',
      (WidgetTester tester) async {
    final gate = Completer<void>();
    storage.gate = gate;
    await openSheet(tester);

    await tester.tap(find.byKey(_takePhotoButton));
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(_confirmButton));
    await tester.pump();

    expect(find.text('Uploading photo…'), findsOneWidget);
    expect(canConfirm(tester), isFalse);

    await tester.tap(find.byKey(_confirmButton), warnIfMissed: false);
    await tester.pump();
    // Tapping outside the sheet does not abandon the upload either.
    await tester.tapAt(const Offset(20, 20));
    await tester.pump(const Duration(seconds: 1));

    expect(storage.uploads, hasLength(1));
    expect(find.byType(PickupHandoverSheet), findsOneWidget);

    gate.complete();
    await tester.pumpAndSettle();

    expect(storage.uploads, hasLength(1));
    expect(find.byType(PickupHandoverSheet), findsNothing);
    expect(results, <bool?>[true]);
    expect((await storedDelivery()).pickupPhotoUrl, storage.url);
  });

  testWidgets(
      'a pickup that fails after the upload is retried without uploading again',
      (WidgetTester tester) async {
    deliveries = _FlakyDeliveryDataSource(failures: 1);
    await openSheet(tester);

    await tester.tap(find.byKey(_takePhotoButton));
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(_confirmButton));
    await tester.pumpAndSettle();

    expect(
      find.text('No connection. Check your internet.'),
      findsOneWidget,
    );
    expect(find.byType(PickupHandoverSheet), findsOneWidget);
    expect((await storedDelivery()).status, 'matched');

    await tester.tap(find.byKey(_confirmButton));
    await tester.pumpAndSettle();

    expect(storage.uploads, hasLength(1));
    expect(find.byType(PickupHandoverSheet), findsNothing);
    final stored = await storedDelivery();
    expect(stored.status, 'inTransit');
    expect(stored.pickupPhotoUrl, storage.url);
  });

  testWidgets('a photo taken before Android restarted the app is restored',
      (WidgetTester tester) async {
    picker = FakeImagePickerService(lostImage: testPhoto());
    await openSheet(tester);

    expect(find.byKey(_preview), findsOneWidget);
    expect(canConfirm(tester), isTrue);
    expect(picker.requests, isEmpty);
  });
}
