import 'package:corridorshare/features/auth/domain/entities/auth_user.dart';
import 'package:corridorshare/features/auth/presentation/providers/auth_providers.dart';
import 'package:corridorshare/features/parcels/domain/entities/parcel.dart';
import 'package:corridorshare/features/parcels/presentation/providers/parcel_providers.dart';
import 'package:corridorshare/features/trips/domain/entities/trip.dart';
import 'package:corridorshare/features/trips/domain/entities/trip_medium.dart';
import 'package:corridorshare/features/trips/domain/entities/trip_status.dart';
import 'package:corridorshare/features/trips/presentation/widgets/trip_details_sheet.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  testWidgets('TripDetailsSheet shows pickup/drop-off areas and departure time',
      (WidgetTester tester) async {
    final trip = Trip(
      id: 'trip-detail-1',
      travellerId: 'traveller-2',
      travellerName: 'Kamal Uddin',
      fromDistrict: 'Dhaka',
      fromArea: 'Dhanmondi 27',
      toDistrict: 'Chattogram',
      toArea: 'GEC Circle',
      departureDate: DateTime(2026, 12, 1, 14, 30),
      medium: TripMedium.train,
      capacityKg: 8.0,
      bookedKg: 2.0,
      noCarryTags: const <String>['liquids'],
      note: 'Taking morning bus',
      status: TripStatus.open,
      createdAt: DateTime(2026, 11, 25),
    );

    await tester.pumpWidget(
      ProviderScope(
        overrides: <Override>[
          currentUserProvider.overrideWithValue(
            const AuthUser(
              id: 'sender-1',
              phone: '+8801711111111',
              name: 'Nadia Rahman',
              verified: true,
              ratingAvg: 4.9,
            ),
          ),
          myParcelsProvider.overrideWith(
            (ref) => const <Parcel>[],
          ),
        ],
        child: MaterialApp(
          home: Scaffold(
            body: TripDetailsSheet(trip: trip),
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();

    expect(
      find.text('Dhaka (Dhanmondi 27) → Chattogram (GEC Circle)'),
      findsOneWidget,
    );
    expect(find.textContaining('2:30 PM'), findsOneWidget);
    expect(find.text('Travelling by Train'), findsOneWidget);
    expect(find.text('Kamal Uddin'), findsOneWidget);
  });
}
