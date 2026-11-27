import 'package:corridorshare/features/trips/domain/entities/trip.dart';
import 'package:corridorshare/features/trips/domain/entities/trip_medium.dart';
import 'package:corridorshare/features/trips/domain/entities/trip_status.dart';
import 'package:corridorshare/features/trips/presentation/widgets/trip_card.dart';
import 'package:corridorshare/l10n/generated/app_localizations.dart';
import 'package:flutter/material.dart';
import 'package:flutter_localizations/flutter_localizations.dart';
import 'package:flutter_test/flutter_test.dart';

Trip _makeTrip(TripMedium medium) => Trip(
      id: 'trip-${medium.name}',
      travellerId: 'traveller-1',
      travellerName: 'Rafiqul Islam',
      fromDistrict: 'Dhaka',
      fromArea: 'Uttara',
      toDistrict: 'Chattogram',
      toArea: 'GEC Circle',
      departureDate: DateTime(2026, 12, 1, 9, 0),
      medium: medium,
      capacityKg: 6.0,
      status: TripStatus.open,
      createdAt: DateTime(2026, 11, 25),
    );

Widget _wrap(Widget child) => MaterialApp(
      locale: const Locale('en'),
      localizationsDelegates: const <LocalizationsDelegate<dynamic>>[
        AppLocalizations.delegate,
        GlobalMaterialLocalizations.delegate,
        GlobalWidgetsLocalizations.delegate,
        GlobalCupertinoLocalizations.delegate,
      ],
      supportedLocales: AppLocalizations.supportedLocales,
      home: Scaffold(body: child),
    );

void main() {
  testWidgets('TripCard displays bus icons for bus medium', (tester) async {
    await tester.pumpWidget(_wrap(TripCard(trip: _makeTrip(TripMedium.bus))));
    await tester.pumpAndSettle();

    expect(find.byIcon(Icons.directions_bus), findsNWidgets(2));
    expect(find.byIcon(Icons.flight), findsNothing);
    expect(find.byIcon(Icons.train), findsNothing);
  });

  testWidgets('TripCard displays train icons for train medium', (tester) async {
    await tester.pumpWidget(_wrap(TripCard(trip: _makeTrip(TripMedium.train))));
    await tester.pumpAndSettle();

    expect(find.byIcon(Icons.train), findsNWidgets(2));
    expect(find.byIcon(Icons.flight), findsNothing);
    expect(find.byIcon(Icons.directions_bus), findsNothing);
  });

  testWidgets('TripCard displays plane icons for plane medium', (tester) async {
    await tester.pumpWidget(_wrap(TripCard(trip: _makeTrip(TripMedium.plane))));
    await tester.pumpAndSettle();

    expect(find.byIcon(Icons.flight), findsOneWidget);
    expect(find.byIcon(Icons.flight_takeoff), findsOneWidget);
    expect(find.byIcon(Icons.directions_bus), findsNothing);
    expect(find.byIcon(Icons.train), findsNothing);
  });
}

