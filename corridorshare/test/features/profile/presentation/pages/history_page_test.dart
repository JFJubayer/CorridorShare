import 'package:corridorshare/features/auth/domain/entities/auth_user.dart';
import 'package:corridorshare/features/auth/presentation/providers/auth_providers.dart';
import 'package:corridorshare/features/parcels/data/datasources/in_memory_parcel_datasource.dart';
import 'package:corridorshare/features/parcels/data/models/parcel_dto.dart';
import 'package:corridorshare/features/parcels/presentation/providers/parcel_providers.dart';
import 'package:corridorshare/features/profile/presentation/pages/history_page.dart';
import 'package:corridorshare/features/trips/data/datasources/in_memory_trip_datasource.dart';
import 'package:corridorshare/features/trips/data/models/trip_dto.dart';
import 'package:corridorshare/features/trips/presentation/providers/trip_providers.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:go_router/go_router.dart';

Widget _buildHistoryHarness({
  required InMemoryParcelDataSource parcelDs,
  required InMemoryTripDataSource tripDs,
}) {
  final router = GoRouter(
    initialLocation: '/history',
    routes: <RouteBase>[
      GoRoute(
        path: '/history',
        builder: (_, __) => const HistoryPage(),
      ),
      GoRoute(
        path: '/deals/:id',
        builder: (_, __) => const Scaffold(body: Text('Deal Detail Screen')),
      ),
    ],
  );

  return ProviderScope(
    overrides: <Override>[
      parcelDataSourceProvider.overrideWithValue(parcelDs),
      tripDataSourceProvider.overrideWithValue(tripDs),
      currentUserProvider.overrideWithValue(
        const AuthUser(
          id: 'user-1',
          phone: '+880 1711 000000',
          name: 'Tanvir Ahmed',
          verified: true,
          ratingAvg: 4.8,
        ),
      ),
    ],
    child: MaterialApp.router(routerConfig: router),
  );
}

void main() {
  testWidgets(
      'HistoryPage separates past parcels and past trips and marks expired/unmatched as Not matched',
      (WidgetTester tester) async {
    await tester.binding.setSurfaceSize(const Size(800, 1600));
    addTearDown(() => tester.binding.setSurfaceSize(null));

    final now = DateTime.now();

    final parcelDs = InMemoryParcelDataSource(
      initialParcels: <ParcelDto>[
        // Past deadline with no match -> should show in Past parcels as 'Not matched'
        ParcelDto(
          id: 'p-expired',
          senderId: 'user-1',
          senderName: 'Tanvir Ahmed',
          title: 'Old Books',
          fromDistrict: 'Dhaka',
          fromArea: 'Mirpur',
          toDistrict: 'Sylhet',
          toArea: 'Zindabazar',
          weightKg: 2.0,
          size: 'medium',
          deadline: now.subtract(const Duration(days: 2)).toIso8601String(),
          offeredPrice: 400.0,
          status: 'open',
          createdAt: now.subtract(const Duration(days: 5)).toIso8601String(),
        ),
        // Delivered -> should show in Past parcels as 'Delivered'
        ParcelDto(
          id: 'p-delivered',
          senderId: 'user-1',
          senderName: 'Tanvir Ahmed',
          title: 'Gift Box',
          fromDistrict: 'Dhaka',
          fromArea: 'Banani',
          toDistrict: 'Chattogram',
          toArea: 'Agrabad',
          weightKg: 1.5,
          size: 'small',
          deadline: now.subtract(const Duration(days: 1)).toIso8601String(),
          offeredPrice: 500.0,
          status: 'delivered',
          createdAt: now.subtract(const Duration(days: 4)).toIso8601String(),
        ),
        // Active future open parcel -> must NOT show in History
        ParcelDto(
          id: 'p-active',
          senderId: 'user-1',
          senderName: 'Tanvir Ahmed',
          title: 'Active Laptop',
          fromDistrict: 'Dhaka',
          fromArea: 'Uttara',
          toDistrict: 'Rajshahi',
          toArea: 'Shaheb Bazar',
          weightKg: 2.5,
          size: 'medium',
          deadline: now.add(const Duration(days: 3)).toIso8601String(),
          offeredPrice: 700.0,
          status: 'open',
          createdAt: now.toIso8601String(),
        ),
      ],
    );

    final tripDs = InMemoryTripDataSource(
      initialTrips: <TripDto>[
        // Past departure with 0 booked -> should show in Past trips as 'Not matched'
        TripDto(
          id: 't-unmatched',
          travellerId: 'user-1',
          travellerName: 'Tanvir Ahmed',
          fromDistrict: 'Dhaka',
          fromArea: 'Gabtoli',
          toDistrict: 'Khulna',
          toArea: 'Sonadanga',
          departureDate: now.subtract(const Duration(days: 3)).toIso8601String(),
          medium: 'bus',
          capacityKg: 5.0,
          bookedKg: 0.0,
          status: 'open',
          createdAt: now.subtract(const Duration(days: 6)).toIso8601String(),
        ),
        // Completed trip -> should show in Past trips as 'Completed'
        TripDto(
          id: 't-completed',
          travellerId: 'user-1',
          travellerName: 'Tanvir Ahmed',
          fromDistrict: 'Dhaka',
          fromArea: 'Kamalapur',
          toDistrict: 'Chattogram',
          toArea: 'Station Road',
          departureDate: now.subtract(const Duration(days: 1)).toIso8601String(),
          medium: 'train',
          capacityKg: 8.0,
          bookedKg: 3.0,
          status: 'completed',
          createdAt: now.subtract(const Duration(days: 4)).toIso8601String(),
        ),
        // Future open trip -> must NOT show in History
        TripDto(
          id: 't-active',
          travellerId: 'user-1',
          travellerName: 'Tanvir Ahmed',
          fromDistrict: 'Dhaka',
          fromArea: 'Airport',
          toDistrict: 'Sylhet',
          toArea: 'Osmani',
          departureDate: now.add(const Duration(days: 2)).toIso8601String(),
          medium: 'plane',
          capacityKg: 6.0,
          bookedKg: 0.0,
          status: 'open',
          createdAt: now.toIso8601String(),
        ),
      ],
    );

    await tester.pumpWidget(
      _buildHistoryHarness(parcelDs: parcelDs, tripDs: tripDs),
    );
    await tester.pumpAndSettle();

    // Past parcels tab is active by default
    expect(find.text('History'), findsOneWidget);
    expect(find.text('Old Books · 2.0 kg'), findsOneWidget);
    expect(find.text('Gift Box · 1.5 kg'), findsOneWidget);
    expect(find.text('Not matched'), findsOneWidget);
    expect(find.text('Delivered'), findsOneWidget);
    expect(find.text('Active Laptop · 2.5 kg'), findsNothing);
    // Trips must not be mixed into Past parcels tab
    expect(find.text('Dhaka → Khulna'), findsNothing);

    // Switch to Past trips tab
    await tester.tap(find.byKey(const Key('historyTabTrips')));
    await tester.pumpAndSettle();

    expect(find.text('Dhaka → Khulna'), findsOneWidget);
    expect(find.text('Dhaka → Chattogram'), findsOneWidget);
    expect(find.text('Not matched'), findsOneWidget);
    expect(find.text('Completed'), findsOneWidget);
    expect(find.text('Dhaka → Sylhet'), findsNothing);
    // Parcels must not be mixed into Past trips tab
    expect(find.text('Old Books · 2.0 kg'), findsNothing);
  });
}

