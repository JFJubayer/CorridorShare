import 'package:corridorshare/core/router/app_router.dart';
import 'package:corridorshare/features/auth/domain/entities/auth_user.dart';
import 'package:corridorshare/features/auth/presentation/providers/auth_providers.dart';
import 'package:corridorshare/features/offers/data/datasources/in_memory_offer_datasource.dart';
import 'package:corridorshare/features/offers/presentation/providers/offer_providers.dart';
import 'package:corridorshare/features/offers/presentation/widgets/make_offer_sheet.dart';
import 'package:corridorshare/features/parcels/domain/entities/parcel.dart';
import 'package:corridorshare/features/parcels/domain/entities/parcel_size.dart';
import 'package:corridorshare/features/parcels/domain/entities/parcel_status.dart';
import 'package:corridorshare/features/parcels/presentation/widgets/parcel_details_sheet.dart';
import 'package:corridorshare/features/trips/data/datasources/in_memory_trip_datasource.dart';
import 'package:corridorshare/features/trips/data/models/trip_dto.dart';
import 'package:corridorshare/features/trips/presentation/pages/post_trip_page.dart';
import 'package:corridorshare/features/trips/presentation/providers/trip_providers.dart';
import 'package:corridorshare/l10n/generated/app_localizations.dart';
import 'package:flutter/material.dart';
import 'package:flutter_localizations/flutter_localizations.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:go_router/go_router.dart';

Parcel _sampleParcel() {
  final now = DateTime.now();
  return Parcel(
    id: 'parcel-dhk-syl',
    senderId: 'sender-other',
    senderName: 'Nila Akter',
    title: 'Documents',
    fromDistrict: 'Dhaka',
    fromArea: 'Uttara',
    toDistrict: 'Sylhet',
    toArea: 'Zindabazar',
    weightKg: 1.5,
    size: ParcelSize.small,
    categoryTags: const <String>['documents'],
    deadline: now.add(const Duration(days: 3)),
    offeredPrice: 400,
    status: ParcelStatus.open,
    createdAt: now,
  );
}

TripDto _tripDto({
  required String id,
  required String fromDistrict,
  required String toDistrict,
  double capacityKg = 5.0,
}) {
  final now = DateTime.now();
  return TripDto(
    id: id,
    travellerId: 'traveller-me',
    travellerName: 'Tanvir Ahmed',
    fromDistrict: fromDistrict,
    fromArea: 'Uttara',
    toDistrict: toDistrict,
    toArea: 'Center',
    departureDate: now.add(const Duration(days: 1)).toIso8601String(),
    capacityKg: capacityKg,
    bookedKg: 0.0,
    noCarryTags: const <String>['liquids'],
    status: 'open',
    createdAt: now.toIso8601String(),
  );
}

Widget _buildHarness({
  required Parcel parcel,
  required InMemoryTripDataSource tripDs,
}) {
  final offerDs = InMemoryOfferDataSource(seed: false);

  final router = GoRouter(
    initialLocation: '/test-home',
    routes: <RouteBase>[
      GoRoute(
        path: '/test-home',
        builder: (context, _) => Scaffold(
          body: Center(
            child: ElevatedButton(
              key: const Key('openParcelDetailsButton'),
              onPressed: () {
                showModalBottomSheet<void>(
                  context: context,
                  isScrollControlled: true,
                  backgroundColor: Colors.transparent,
                  builder: (_) => ParcelDetailsSheet(parcel: parcel),
                );
              },
              child: const Text('Open Parcel'),
            ),
          ),
        ),
      ),
      GoRoute(
        path: AppRoutes.newTrip,
        builder: (context, state) {
          final qp = state.uri.queryParameters;
          final deadlineMs = int.tryParse(qp['deadlineMs'] ?? '');
          return PostTripPage(
            initialFromDistrict: qp['fromDistrict'],
            initialToDistrict: qp['toDistrict'],
            initialFromArea: qp['fromArea'],
            initialToArea: qp['toArea'],
            initialCapacityKg: double.tryParse(qp['capacityKg'] ?? ''),
            initialDepartureDate: deadlineMs != null
                ? DateTime.fromMillisecondsSinceEpoch(deadlineMs)
                : null,
            excludedNoCarryTags: (qp['excludeTags'] ?? '')
                .split(',')
                .where((s) => s.isNotEmpty)
                .toList(),
          );
        },
      ),
    ],
  );

  return ProviderScope(
    overrides: <Override>[
      tripDataSourceProvider.overrideWithValue(tripDs),
      offerDataSourceProvider.overrideWithValue(offerDs),
      currentUserProvider.overrideWithValue(
        const AuthUser(
          id: 'traveller-me',
          phone: '+8801711000000',
          name: 'Tanvir Ahmed',
          verified: true,
          ratingAvg: 4.8,
        ),
      ),
    ],
    child: MaterialApp.router(
      routerConfig: router,
      locale: const Locale('en'),
      localizationsDelegates: const <LocalizationsDelegate<dynamic>>[
        AppLocalizations.delegate,
        GlobalMaterialLocalizations.delegate,
        GlobalWidgetsLocalizations.delegate,
        GlobalCupertinoLocalizations.delegate,
      ],
      supportedLocales: AppLocalizations.supportedLocales,
    ),
  );
}

void main() {
  testWidgets(
      'Offer to carry opens MakeOfferSheet directly when 1 compatible trip exists',
      (WidgetTester tester) async {
    await tester.binding.setSurfaceSize(const Size(412, 915));
    addTearDown(() => tester.binding.setSurfaceSize(null));

    final parcel = _sampleParcel();
    final tripDs = InMemoryTripDataSource(
      seed: false,
      initialTrips: <TripDto>[
        _tripDto(id: 't1', fromDistrict: 'Dhaka', toDistrict: 'Sylhet'),
      ],
    );

    await tester.pumpWidget(_buildHarness(parcel: parcel, tripDs: tripDs));
    await tester.pumpAndSettle();

    await tester.tap(find.byKey(const Key('openParcelDetailsButton')));
    await tester.pumpAndSettle();

    expect(find.byKey(const Key('offerToCarryButton')), findsOneWidget);
    await tester.tap(find.byKey(const Key('offerToCarryButton')));
    await tester.pumpAndSettle();

    expect(find.byType(MakeOfferSheet), findsOneWidget);
    expect(tester.takeException(), isNull);
  });

  testWidgets(
      'Offer to carry opens trip selector when multiple compatible trips exist',
      (WidgetTester tester) async {
    await tester.binding.setSurfaceSize(const Size(412, 915));
    addTearDown(() => tester.binding.setSurfaceSize(null));

    final parcel = _sampleParcel();
    final tripDs = InMemoryTripDataSource(
      seed: false,
      initialTrips: <TripDto>[
        _tripDto(id: 't1', fromDistrict: 'Dhaka', toDistrict: 'Sylhet'),
        _tripDto(
          id: 't2',
          fromDistrict: 'Dhaka',
          toDistrict: 'Sylhet',
          capacityKg: 8.0,
        ),
      ],
    );

    await tester.pumpWidget(_buildHarness(parcel: parcel, tripDs: tripDs));
    await tester.pumpAndSettle();

    await tester.tap(find.byKey(const Key('openParcelDetailsButton')));
    await tester.pumpAndSettle();

    await tester.tap(find.byKey(const Key('offerToCarryButton')));
    await tester.pumpAndSettle();

    expect(find.text('Select your trip to carry this parcel'), findsOneWidget);

    await tester.tap(find.textContaining('8 kg free'));
    await tester.pumpAndSettle();

    expect(find.byType(MakeOfferSheet), findsOneWidget);
    expect(tester.takeException(), isNull);
  });

  testWidgets(
      'Offer to carry prompts to log matching trip when none exists on route, pre-fills route, and opens MakeOfferSheet on submit',
      (WidgetTester tester) async {
    await tester.binding.setSurfaceSize(const Size(412, 915));
    addTearDown(() => tester.binding.setSurfaceSize(null));

    final parcel = _sampleParcel();
    // Only a trip on a DIFFERENT route exists
    final tripDs = InMemoryTripDataSource(
      seed: false,
      initialTrips: <TripDto>[
        _tripDto(id: 't-other', fromDistrict: 'Dhaka', toDistrict: 'Chattogram'),
      ],
    );

    await tester.pumpWidget(_buildHarness(parcel: parcel, tripDs: tripDs));
    await tester.pumpAndSettle();

    await tester.tap(find.byKey(const Key('openParcelDetailsButton')));
    await tester.pumpAndSettle();

    await tester.tap(find.byKey(const Key('offerToCarryButton')));
    await tester.pumpAndSettle();

    expect(find.text('Log a matching trip first'), findsOneWidget);
    await tester.tap(find.byKey(const Key('logTripToCarryButton')));
    await tester.pumpAndSettle();

    // PostTripPage opened with pre-filled route Dhaka -> Sylhet
    expect(find.byType(PostTripPage), findsOneWidget);
    expect(find.text('Sylhet'), findsWidgets);

    // Submit the pre-filled trip
    final submitBtn = find.byKey(const Key('submitTripButton'));
    await tester.scrollUntilVisible(
      submitBtn,
      300,
      scrollable: find.byType(Scrollable).first,
    );
    await tester.ensureVisible(submitBtn);
    await tester.pumpAndSettle();
    await tester.tap(submitBtn);
    await tester.pumpAndSettle();

    // Automatically returns and opens MakeOfferSheet
    expect(find.byType(MakeOfferSheet), findsOneWidget);
    expect(tester.takeException(), isNull);
  });
}
