import 'package:corridorshare/core/di/injection.dart'
    show storageServiceProvider;
import 'package:corridorshare/core/media/image_picker_service.dart';
import 'package:corridorshare/core/media/network_photo_thumbnail.dart';
import 'package:corridorshare/features/auth/domain/entities/auth_user.dart';
import 'package:corridorshare/features/auth/presentation/providers/auth_providers.dart';
import 'package:corridorshare/features/deals/presentation/pages/deals_page.dart';
import 'package:corridorshare/features/delivery/data/datasources/in_memory_delivery_datasource.dart';
import 'package:corridorshare/features/delivery/data/models/delivery_dto.dart';
import 'package:corridorshare/features/delivery/presentation/providers/delivery_providers.dart';
import 'package:corridorshare/features/delivery/presentation/widgets/pickup_handover_sheet.dart';
import 'package:corridorshare/features/offers/data/datasources/in_memory_offer_datasource.dart';
import 'package:corridorshare/features/offers/data/models/offer_dto.dart';
import 'package:corridorshare/features/offers/presentation/providers/offer_providers.dart';
import 'package:corridorshare/features/parcels/data/datasources/in_memory_parcel_datasource.dart';
import 'package:corridorshare/features/parcels/data/models/parcel_dto.dart';
import 'package:corridorshare/features/parcels/presentation/providers/parcel_providers.dart';
import 'package:corridorshare/features/wallet/data/datasources/in_memory_wallet_datasource.dart';
import 'package:corridorshare/features/wallet/presentation/providers/wallet_providers.dart';
import 'package:corridorshare/l10n/generated/app_localizations.dart';
import 'package:flutter/material.dart';
import 'package:flutter_localizations/flutter_localizations.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';

import '../../../../support/fake_media.dart';

DeliveryDto _makeDeliveryDto({
  String id = 'del-1',
  String parcelId = 'parcel-1',
  String status = 'matched',
  String verificationPin = '9315',
  double agreedPrice = 550.0,
}) {
  final now = DateTime(2026, 11, 25, 10, 0);
  return DeliveryDto(
    id: id,
    parcelId: parcelId,
    tripId: 'trip-1',
    senderId: 'sender-1',
    senderName: 'Sara Hossain',
    travellerId: 'traveller-1',
    travellerName: 'Kamal Hasan',
    parcelTitle: 'Medical Kit',
    fromDistrict: 'Dhaka',
    toDistrict: 'Sylhet',
    agreedPrice: agreedPrice,
    status: status,
    verificationPin: verificationPin,
    createdAt: now.toIso8601String(),
    updatedAt: now.toIso8601String(),
  );
}

ParcelDto _makeParcelDto({String id = 'parcel-1'}) {
  final now = DateTime(2026, 11, 25, 10, 0);
  return ParcelDto(
    id: id,
    senderId: 'sender-1',
    senderName: 'Sara Hossain',
    title: 'Medical Kit',
    fromDistrict: 'Dhaka',
    fromArea: 'Banani',
    toDistrict: 'Sylhet',
    toArea: 'Zindabazar',
    weightKg: 1.5,
    size: 'small',
    deadline: now.add(const Duration(days: 2)).toIso8601String(),
    offeredPrice: 550.0,
    status: 'matched',
    createdAt: now.toIso8601String(),
  );
}

Widget _buildHarness({
  String? dealId,
  String? initialRole,
  required AuthUser user,
  required InMemoryDeliveryDataSource deliveryDs,
  InMemoryOfferDataSource? offerDs,
  InMemoryParcelDataSource? parcelDs,
  InMemoryWalletDataSource? walletDs,
  FakeStorageService? storage,
}) {
  return ProviderScope(
    overrides: <Override>[
      deliveryDataSourceProvider.overrideWithValue(deliveryDs),
      imagePickerServiceProvider.overrideWithValue(
        FakeImagePickerService(nextImage: testPhoto()),
      ),
      storageServiceProvider.overrideWithValue(
        storage ?? FakeStorageService(),
      ),
      if (offerDs != null) offerDataSourceProvider.overrideWithValue(offerDs),
      parcelDataSourceProvider.overrideWithValue(
        parcelDs ?? InMemoryParcelDataSource(initialParcels: [_makeParcelDto()]),
      ),
      walletDataSourceProvider.overrideWithValue(
        walletDs ?? InMemoryWalletDataSource(),
      ),
      currentUserProvider.overrideWithValue(user),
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
      home: DealsPage(
        dealId: dealId,
        initialRole: initialRole,
      ),
    ),
  );
}

const _carrierUser = AuthUser(
  id: 'traveller-1',
  phone: '+8801700000000',
  name: 'Kamal Hasan',
  verified: true,
  ratingAvg: 4.9,
);

const _senderUser = AuthUser(
  id: 'sender-1',
  phone: '+8801800000000',
  name: 'Sara Hossain',
  verified: true,
  ratingAvg: 4.8,
);

void main() {
  testWidgets('carrier completes full pickup -> handover PIN -> delivered flow',
      (WidgetTester tester) async {
    await tester.binding.setSurfaceSize(const Size(800, 1600));
    addTearDown(() => tester.binding.setSurfaceSize(null));

    final deliveryDs = InMemoryDeliveryDataSource(
      initialDeliveries: <DeliveryDto>[_makeDeliveryDto()],
    );
    final storage = FakeStorageService();

    await tester.pumpWidget(
      _buildHarness(
        dealId: 'del-1',
        user: _carrierUser,
        deliveryDs: deliveryDs,
        storage: storage,
      ),
    );
    await tester.pumpAndSettle();

    // Real partner & deal info
    expect(find.text('Deal status'), findsOneWidget);
    expect(find.text('Sara Hossain'), findsOneWidget);
    expect(find.text('Sender · Medical Kit'), findsOneWidget);
    expect(find.text('Agreed price: ৳550'), findsOneWidget);
    expect(find.text('Paid (escrow)'), findsNothing);

    // Step 1: Confirm pickup (matched -> inTransit), which asks for a photo
    // of the parcel as proof before it can be confirmed
    expect(find.byKey(const Key('confirmPickupActionBtn')), findsOneWidget);
    await tester.tap(find.byKey(const Key('confirmPickupActionBtn')));
    await tester.pumpAndSettle();

    expect(find.byType(PickupHandoverSheet), findsOneWidget);
    expect((await deliveryDs.getDeliveryById('del-1')).status, 'matched');

    await tester.tap(find.byKey(const Key('takePhotoButton')));
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const Key('confirmPickupButton')));
    await tester.pumpAndSettle();

    expect(find.byType(PickupHandoverSheet), findsNothing);
    expect(
      (await deliveryDs.getDeliveryById('del-1')).pickupPhotoUrl,
      storage.url,
    );
    expect(
      tester
          .widget<NetworkPhotoThumbnail>(
            find.byKey(const Key('pickupPhotoThumbnail')),
          )
          .url,
      storage.url,
    );

    // Now inTransit: PIN entry boxes appear
    expect(find.text('ENTER HANDOVER CODE'), findsOneWidget);
    expect(find.byKey(const Key('confirmDeliveryActionBtn')), findsOneWidget);

    // Enter wrong PIN first -> shows validation error
    final textFields = find.byType(TextField);
    expect(textFields, findsNWidgets(4));
    await tester.enterText(textFields.at(0), '1');
    await tester.enterText(textFields.at(1), '1');
    await tester.enterText(textFields.at(2), '1');
    await tester.enterText(textFields.at(3), '1');
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const Key('confirmDeliveryActionBtn')));
    await tester.pumpAndSettle();

    expect(find.textContaining('Incorrect verification PIN'), findsOneWidget);

    // Enter real PIN (9315) -> completes delivery & releases escrow
    await tester.enterText(textFields.at(0), '9');
    await tester.enterText(textFields.at(1), '3');
    await tester.enterText(textFields.at(2), '1');
    await tester.enterText(textFields.at(3), '5');
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const Key('confirmDeliveryActionBtn')));
    await tester.pumpAndSettle();

    expect(
      find.text('Delivery completed. Check your demo wallet for transactions.'),
      findsOneWidget,
    );
    expect(find.text('Money released'), findsNothing);
  });

  testWidgets('sender view auto-detects role and shows real handover PIN',
      (WidgetTester tester) async {
    await tester.binding.setSurfaceSize(const Size(800, 1600));
    addTearDown(() => tester.binding.setSurfaceSize(null));

    final deliveryDs = InMemoryDeliveryDataSource(
      initialDeliveries: <DeliveryDto>[
        _makeDeliveryDto(verificationPin: '9315'),
      ],
    );

    await tester.pumpWidget(
      _buildHarness(
        dealId: 'parcel-1',
        user: _senderUser,
        deliveryDs: deliveryDs,
      ),
    );
    await tester.pumpAndSettle();

    expect(find.text('Kamal Hasan'), findsOneWidget);
    expect(find.text('Carrying your Medical Kit'), findsOneWidget);
    expect(find.text('Agreed price: ৳550'), findsOneWidget);
    expect(find.text('HANDOVER CODE'), findsOneWidget);
    expect(find.text('9'), findsOneWidget);
    expect(find.text('3'), findsOneWidget);
    expect(find.text('1'), findsOneWidget);
    expect(find.text('5'), findsOneWidget);
    expect(
      find.text(
          "Share this with Kamal Hasan at delivery. Don't share it earlier."),
      findsOneWidget,
    );
  });

  testWidgets('reporting a problem submits dispute and updates deal status',
      (WidgetTester tester) async {
    await tester.binding.setSurfaceSize(const Size(800, 1600));
    addTearDown(() => tester.binding.setSurfaceSize(null));

    final deliveryDs = InMemoryDeliveryDataSource(
      initialDeliveries: <DeliveryDto>[
        _makeDeliveryDto(status: 'inTransit'),
      ],
    );

    await tester.pumpWidget(
      _buildHarness(
        dealId: 'del-1',
        user: _senderUser,
        deliveryDs: deliveryDs,
      ),
    );
    await tester.pumpAndSettle();

    await tester.tap(find.byKey(const Key('dealReportProblemBtn')));
    await tester.pumpAndSettle();

    await tester.tap(find.text('Partner unreachable via phone/chat'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Submit report'));
    await tester.pumpAndSettle();

    expect(find.text('DISPUTE REPORTED'), findsOneWidget);
    expect(find.text('Partner unreachable via phone/chat'), findsOneWidget);
  });

  testWidgets('shows empty state when user has no active deals',
      (WidgetTester tester) async {
    await tester.binding.setSurfaceSize(const Size(800, 1600));
    addTearDown(() => tester.binding.setSurfaceSize(null));

    final deliveryDs = InMemoryDeliveryDataSource();

    await tester.pumpWidget(
      _buildHarness(
        user: _carrierUser,
        deliveryDs: deliveryDs,
      ),
    );
    await tester.pumpAndSettle();

    expect(find.text('No active deal found'), findsOneWidget);
  });

  testWidgets(
      'traveller sees all parcels he is carrying on DealsPage and can open each deal',
      (WidgetTester tester) async {
    await tester.binding.setSurfaceSize(const Size(412, 915));
    addTearDown(() => tester.binding.setSurfaceSize(null));

    final now = DateTime(2026, 11, 25, 10, 0);
    final deliveryDs = InMemoryDeliveryDataSource(
      initialDeliveries: <DeliveryDto>[
        _makeDeliveryDto(
          id: 'del-carry-1',
          parcelId: 'parcel-c1',
          status: 'matched',
          agreedPrice: 550.0,
        ),
        DeliveryDto(
          id: 'del-carry-2',
          parcelId: 'parcel-c2',
          tripId: 'trip-1',
          senderId: 'sender-2',
          senderName: 'Rafi Mahmud',
          travellerId: 'traveller-1',
          travellerName: 'Kamal Hasan',
          parcelTitle: 'Lab Documents',
          fromDistrict: 'Dhaka',
          toDistrict: 'Mymensingh',
          agreedPrice: 350.0,
          status: 'inTransit',
          verificationPin: '7742',
          createdAt: now.toIso8601String(),
          updatedAt: now.toIso8601String(),
        ),
        DeliveryDto(
          id: 'del-send-1',
          parcelId: 'parcel-s1',
          tripId: 'trip-9',
          senderId: 'traveller-1',
          senderName: 'Kamal Hasan',
          travellerId: 'traveller-9',
          travellerName: 'Nila Akter',
          parcelTitle: 'Sent Gift Box',
          fromDistrict: 'Dhaka',
          toDistrict: 'Chattogram',
          agreedPrice: 400.0,
          status: 'matched',
          verificationPin: '1234',
          createdAt: now.toIso8601String(),
          updatedAt: now.toIso8601String(),
        ),
      ],
    );

    await tester.pumpWidget(
      _buildHarness(
        user: _carrierUser,
        deliveryDs: deliveryDs,
      ),
    );
    await tester.pumpAndSettle();

    // Sees Carrying (2) and Sending (1) tabs, and both parcels being carried
    expect(find.text('Deals'), findsOneWidget);
    expect(find.text('Carrying (2)'), findsOneWidget);
    expect(find.text('Sending (1)'), findsOneWidget);
    expect(find.text('Medical Kit'), findsOneWidget);
    expect(find.text('Lab Documents'), findsOneWidget);
    expect(find.text('Sent Gift Box'), findsNothing);

    // Open the second carrying parcel deal
    await tester.tap(find.byKey(const Key('openDealCard_del-carry-2')));
    await tester.pumpAndSettle();

    expect(find.text('Deal status'), findsOneWidget);
    expect(find.text('Sender · Lab Documents'), findsOneWidget);
    expect(find.text('Agreed price: ৳350'), findsOneWidget);

    // Back returns to Deals overview list
    await tester.tap(find.byIcon(Icons.arrow_back));
    await tester.pumpAndSettle();
    expect(find.text('Carrying (2)'), findsOneWidget);

    // Switch to Sending tab
    await tester.tap(find.byKey(const Key('dealsTabSending')));
    await tester.pumpAndSettle();
    expect(find.text('Sent Gift Box'), findsOneWidget);
    expect(find.text('Lab Documents'), findsNothing);
    expect(tester.takeException(), isNull);
  });

  testWidgets(
      'recovers active deal from accepted offer when delivery record is missing',
      (WidgetTester tester) async {
    await tester.binding.setSurfaceSize(const Size(412, 915));
    addTearDown(() => tester.binding.setSurfaceSize(null));

    final now = DateTime(2026, 11, 25, 10, 0);
    final offerDs = InMemoryOfferDataSource(
      seed: false,
      initialOffers: <OfferDto>[
        OfferDto(
          id: 'offer-accepted-1',
          parcelId: 'parcel-accepted-1',
          tripId: 'trip-1',
          senderId: 'sender-1',
          senderName: 'Sara Hossain',
          travellerId: 'traveller-1',
          travellerName: 'Kamal Hasan',
          parcelTitle: 'Important Contract',
          fromDistrict: 'Dhaka',
          toDistrict: 'Sylhet',
          price: 600.0,
          status: 'accepted',
          lastCounterBy: 'traveller-1',
          senderAccepted: true,
          travellerAccepted: true,
          createdAt: now.toIso8601String(),
          updatedAt: now.toIso8601String(),
        ),
      ],
    );

    // Delivery datasource starts empty (e.g. missing persisted record)
    final deliveryDs = InMemoryDeliveryDataSource();

    // Open by parcelId -> recovers delivery from accepted offer
    await tester.pumpWidget(
      _buildHarness(
        dealId: 'parcel-accepted-1',
        user: _carrierUser,
        deliveryDs: deliveryDs,
        offerDs: offerDs,
      ),
    );
    await tester.pumpAndSettle();

    expect(find.text('No active deal found'), findsNothing);
    expect(find.text('Deal status'), findsOneWidget);
    expect(find.text('Sender · Important Contract'), findsOneWidget);
    expect(find.text('Agreed price: ৳600'), findsOneWidget);
  });
}
