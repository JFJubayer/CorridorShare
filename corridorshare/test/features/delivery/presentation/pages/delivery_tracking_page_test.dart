import 'package:corridorshare/core/di/injection.dart'
    show storageServiceProvider;
import 'package:corridorshare/core/media/image_picker_service.dart';
import 'package:corridorshare/core/media/network_photo_thumbnail.dart';
import 'package:corridorshare/features/auth/domain/entities/auth_user.dart';
import 'package:corridorshare/features/auth/presentation/providers/auth_providers.dart';
import 'package:corridorshare/features/delivery/data/datasources/in_memory_delivery_datasource.dart';
import 'package:corridorshare/features/delivery/data/models/delivery_dto.dart';
import 'package:corridorshare/features/delivery/presentation/pages/delivery_tracking_page.dart';
import 'package:corridorshare/features/delivery/presentation/providers/delivery_providers.dart';
import 'package:corridorshare/features/delivery/presentation/widgets/pickup_handover_sheet.dart';
import 'package:corridorshare/features/delivery/presentation/widgets/report_dispute_dialog.dart';
import 'package:corridorshare/features/delivery/presentation/widgets/verify_handover_dialog.dart';
import 'package:corridorshare/l10n/generated/app_localizations.dart';
import 'package:flutter/material.dart';
import 'package:flutter_localizations/flutter_localizations.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';

import '../../../../support/fake_media.dart';

Widget _buildHarness({
  required String deliveryId,
  InMemoryDeliveryDataSource? deliveryDataSource,
  AuthUser? user,
  FakeImagePickerService? imagePicker,
  FakeStorageService? storage,
}) {
  return ProviderScope(
    overrides: <Override>[
      deliveryDataSourceProvider.overrideWithValue(
        deliveryDataSource ?? InMemoryDeliveryDataSource(seed: true),
      ),
      imagePickerServiceProvider.overrideWithValue(
        imagePicker ?? FakeImagePickerService(nextImage: testPhoto()),
      ),
      storageServiceProvider.overrideWithValue(
        storage ?? FakeStorageService(),
      ),
      currentUserProvider.overrideWithValue(
        user ??
            const AuthUser(
              id: 'traveller-1',
              phone: '+8801700000000',
              name: 'Rafiqul Islam',
              verified: true,
              ratingAvg: 4.8,
            ),
      ),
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
      home: DeliveryTrackingPage(deliveryId: deliveryId),
    ),
  );
}

void main() {
  testWidgets('renders delivery tracking timeline, corridor summary, and actions',
      (WidgetTester tester) async {
    await tester.binding.setSurfaceSize(const Size(800, 1600));
    addTearDown(() => tester.binding.setSurfaceSize(null));

    await tester.pumpWidget(_buildHarness(deliveryId: 'delivery-1'));
    await tester.pumpAndSettle();

    expect(find.widgetWithText(AppBar, 'Delivery Tracking'), findsOneWidget);
    expect(find.text('Original Academic Transcripts'), findsOneWidget);
    expect(find.text('Dhaka → Chattogram'), findsOneWidget);
    expect(find.text('৳ 450'), findsOneWidget);

    // Timeline steps
    expect(find.text('Matched & Agreed'), findsWidgets);
    expect(find.text('In Transit'), findsWidgets);
    expect(find.text('Delivered'), findsWidgets);

    // Confirm Pickup button is visible for traveller on matched delivery
    expect(find.byKey(const Key('openPickupSheetButton')), findsOneWidget);
  });

  testWidgets('traveller confirms pickup handover through modal sheet',
      (WidgetTester tester) async {
    await tester.binding.setSurfaceSize(const Size(800, 1600));
    addTearDown(() => tester.binding.setSurfaceSize(null));

    final ds = InMemoryDeliveryDataSource(seed: true);
    final storage = FakeStorageService();
    await tester.pumpWidget(
      _buildHarness(
        deliveryId: 'delivery-1',
        deliveryDataSource: ds,
        storage: storage,
      ),
    );
    await tester.pumpAndSettle();

    // No pickup proof to show before the parcel is picked up
    expect(find.byKey(const Key('pickupPhotoThumbnail')), findsNothing);

    // Tap Confirm Pickup
    await tester.tap(find.byKey(const Key('openPickupSheetButton')));
    await tester.pumpAndSettle();

    // PickupHandoverSheet is displayed
    expect(find.byType(PickupHandoverSheet), findsOneWidget);
    expect(find.text('Confirm Parcel Pickup'), findsOneWidget);
    expect(find.byKey(const Key('confirmPickupButton')), findsOneWidget);

    // Take the pickup proof photo, enter notes and submit
    await tester.tap(find.byKey(const Key('takePhotoButton')));
    await tester.pumpAndSettle();
    await tester.enterText(
      find.byKey(const Key('pickupNotesField')),
      'Package verified clean and sealed.',
    );
    await tester.pump();

    await tester.tap(find.byKey(const Key('confirmPickupButton')));
    await tester.pumpAndSettle();

    // Sheet dismissed and button changed to Complete Handover
    expect(find.byType(PickupHandoverSheet), findsNothing);
    expect(find.byKey(const Key('openVerifyDialogButton')), findsOneWidget);

    // The uploaded photo is the recorded proof and is now shown on the page
    final picked = await ds.getDeliveryById('delivery-1');
    expect(picked.pickupPhotoUrl, storage.url);
    expect(
      tester
          .widget<NetworkPhotoThumbnail>(
            find.byKey(const Key('pickupPhotoThumbnail')),
          )
          .url,
      storage.url,
    );
  });

  testWidgets('sender sees the pickup photo and can open it larger',
      (WidgetTester tester) async {
    await tester.binding.setSurfaceSize(const Size(800, 1600));
    addTearDown(() => tester.binding.setSurfaceSize(null));

    const photoUrl = 'https://res.cloudinary.com/test/image/upload/v1/p.jpg';
    final now = DateTime.now().toIso8601String();
    DeliveryDto pickedUp(String id, String? pickupPhotoUrl) => DeliveryDto(
          id: id,
          parcelId: 'parcel-$id',
          tripId: 'trip-1',
          senderId: 'sender-1',
          senderName: 'Tanvir Ahmed',
          travellerId: 'traveller-1',
          travellerName: 'Rafiqul Islam',
          parcelTitle: 'Original Academic Transcripts',
          fromDistrict: 'Dhaka',
          toDistrict: 'Chattogram',
          agreedPrice: 450.0,
          status: 'inTransit',
          verificationPin: '4192',
          pickupPhotoUrl: pickupPhotoUrl,
          pickedUpAt: now,
          createdAt: now,
          updatedAt: now,
        );
    final ds = InMemoryDeliveryDataSource(
      initialDeliveries: <DeliveryDto>[
        pickedUp('with-photo', photoUrl),
        // Recorded before photos were uploaded: not an image address.
        pickedUp('placeholder', 'handover://pickup-confirmed'),
      ],
    );
    const sender = AuthUser(
      id: 'sender-1',
      phone: '+8801800000000',
      name: 'Tanvir Ahmed',
      verified: true,
      ratingAvg: 4.9,
    );

    await tester.pumpWidget(
      _buildHarness(
        deliveryId: 'with-photo',
        deliveryDataSource: ds,
        user: sender,
      ),
    );
    await tester.pumpAndSettle();

    final thumbnail = find.byKey(const Key('pickupPhotoThumbnail'));
    expect(thumbnail, findsOneWidget);
    expect(tester.widget<NetworkPhotoThumbnail>(thumbnail).url, photoUrl);
    // Tests have no network, so the photo falls back to its placeholder
    // instead of breaking the page.
    expect(find.text('Photo could not be loaded'), findsOneWidget);

    await tester.tap(thumbnail);
    await tester.pumpAndSettle();
    expect(find.byKey(const Key('closePhotoDialogButton')), findsOneWidget);

    await tester.tap(find.byKey(const Key('closePhotoDialogButton')));
    await tester.pumpAndSettle();
    expect(find.byKey(const Key('closePhotoDialogButton')), findsNothing);

    await tester.pumpWidget(
      _buildHarness(
        deliveryId: 'placeholder',
        deliveryDataSource: ds,
        user: sender,
      ),
    );
    await tester.pumpAndSettle();
    expect(find.byKey(const Key('pickupPhotoThumbnail')), findsNothing);
  });

  testWidgets('traveller enters 4-digit PIN to complete delivery',
      (WidgetTester tester) async {
    await tester.binding.setSurfaceSize(const Size(800, 1600));
    addTearDown(() => tester.binding.setSurfaceSize(null));

    final now = DateTime.now();
    final ds = InMemoryDeliveryDataSource(
      initialDeliveries: [
        DeliveryDto(
          id: 'delivery-transit',
          parcelId: 'parcel-1',
          tripId: 'trip-1',
          senderId: 'sender-demo-1',
          senderName: 'Tanvir Ahmed',
          travellerId: 'traveller-1',
          travellerName: 'Rafiqul Islam',
          parcelTitle: 'Original Academic Transcripts',
          fromDistrict: 'Dhaka',
          toDistrict: 'Chattogram',
          agreedPrice: 450.0,
          status: 'inTransit',
          verificationPin: '4192',
          createdAt: now.toIso8601String(),
          updatedAt: now.toIso8601String(),
        ),
      ],
    );

    await tester.pumpWidget(
      _buildHarness(deliveryId: 'delivery-transit', deliveryDataSource: ds),
    );
    await tester.pumpAndSettle();

    // Tap Complete Handover
    await tester.tap(find.byKey(const Key('openVerifyDialogButton')));
    await tester.pumpAndSettle();

    // VerifyHandoverDialog is displayed
    expect(find.byType(VerifyHandoverDialog), findsOneWidget);
    expect(find.byKey(const Key('handoverPinField')), findsOneWidget);

    // Enter correct 4-digit PIN
    await tester.enterText(find.byKey(const Key('handoverPinField')), '4192');
    await tester.pump();

    // Submit PIN
    await tester.tap(find.byKey(const Key('submitHandoverPinButton')));
    await tester.pumpAndSettle();

    // Dialog is closed
    expect(find.byType(VerifyHandoverDialog), findsNothing);
    // Verification action button disappears as delivery is now completed
    expect(find.byKey(const Key('openVerifyDialogButton')), findsNothing);
  });

  testWidgets('logs dispute through dispute dialog',
      (WidgetTester tester) async {
    await tester.binding.setSurfaceSize(const Size(800, 1600));
    addTearDown(() => tester.binding.setSurfaceSize(null));

    final ds = InMemoryDeliveryDataSource(seed: true);
    await tester.pumpWidget(
      _buildHarness(deliveryId: 'delivery-1', deliveryDataSource: ds),
    );
    await tester.pumpAndSettle();

    // Tap Report Dispute
    await tester.tap(find.byKey(const Key('openDisputeDialogButton')));
    await tester.pumpAndSettle();

    expect(find.byType(ReportDisputeDialog), findsOneWidget);

    await tester.enterText(
      find.byKey(const Key('disputeReasonField')),
      'Sender gave incorrect phone contact.',
    );
    await tester.pump();

    await tester.tap(find.byKey(const Key('submitDisputeButton')));
    await tester.pumpAndSettle();

    expect(find.byType(ReportDisputeDialog), findsNothing);
    // Dispute banner is shown in timeline
    expect(find.text('Dispute Raised'), findsOneWidget);
    expect(find.text('Sender gave incorrect phone contact.'), findsOneWidget);
  });

  testWidgets('verification PIN is hidden from traveller and visible to sender',
      (WidgetTester tester) async {
    await tester.binding.setSurfaceSize(const Size(800, 1600));
    addTearDown(() => tester.binding.setSurfaceSize(null));

    // When viewed as traveller
    await tester.pumpWidget(
      _buildHarness(
        deliveryId: 'delivery-1',
        user: const AuthUser(
          id: 'traveller-1',
          phone: '+8801700000000',
          name: 'Rafiqul Islam',
          verified: true,
          ratingAvg: 4.8,
        ),
      ),
    );
    await tester.pumpAndSettle();

    // Verification PIN must NEVER be exposed to traveller
    expect(find.byKey(const Key('displayVerificationPin')), findsNothing);

    // When viewed as sender
    await tester.pumpWidget(
      _buildHarness(
        deliveryId: 'delivery-1',
        user: const AuthUser(
          id: 'sender-1',
          phone: '+8801800000000',
          name: 'Tanvir Ahmed',
          verified: true,
          ratingAvg: 4.9,
        ),
      ),
    );
    await tester.pumpAndSettle();

    // Verification PIN is visible to sender/recipient
    expect(find.byKey(const Key('displayVerificationPin')), findsOneWidget);
  });
}
