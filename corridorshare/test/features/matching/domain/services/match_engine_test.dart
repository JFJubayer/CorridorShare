import 'package:corridorshare/features/matching/domain/services/match_engine.dart';
import 'package:corridorshare/features/parcels/domain/entities/parcel.dart';
import 'package:corridorshare/features/parcels/domain/entities/parcel_status.dart';
import 'package:corridorshare/features/trips/domain/entities/trip.dart';
import 'package:corridorshare/features/trips/domain/entities/trip_status.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  final testNow = DateTime(2026, 10, 20, 10, 0);

  Trip createTestTrip({
    String id = 'trip-1',
    String travellerId = 'traveller-1',
    String from = 'Dhaka',
    String to = 'Chattogram',
    DateTime? departureDate,
    double capacityKg = 10.0,
    double bookedKg = 0.0,
    List<String> noCarry = const <String>['liquids', 'fragile'],
    TripStatus status = TripStatus.open,
  }) {
    return Trip(
      id: id,
      travellerId: travellerId,
      travellerName: 'Test Traveller',
      fromDistrict: from,
      fromArea: 'Uttara',
      toDistrict: to,
      toArea: 'Agrabad',
      departureDate: departureDate ?? testNow.add(const Duration(days: 2)),
      capacityKg: capacityKg,
      bookedKg: bookedKg,
      noCarryTags: noCarry,
      status: status,
      createdAt: testNow.subtract(const Duration(days: 1)),
    );
  }

  Parcel createTestParcel({
    String id = 'parcel-1',
    String senderId = 'sender-1',
    String from = 'Dhaka',
    String to = 'Chattogram',
    DateTime? deadline,
    double weightKg = 3.0,
    List<String> categories = const <String>['documents'],
    ParcelStatus status = ParcelStatus.open,
  }) {
    return Parcel(
      id: id,
      senderId: senderId,
      senderName: 'Test Sender',
      title: 'Business Contract',
      fromDistrict: from,
      fromArea: 'Uttara',
      toDistrict: to,
      toArea: 'Agrabad',
      categoryTags: categories,
      weightKg: weightKg,
      deadline: deadline ?? testNow.add(const Duration(days: 3)),
      offeredPrice: 500.0,
      status: status,
      hasProhibitedItemsDeclaration: true,
      createdAt: testNow.subtract(const Duration(days: 1)),
    );
  }

  group('MatchEngine Rule 1.3: Authoritative Matching Rules', () {
    test('1. Valid pair passes all 6 rules', () {
      final trip = createTestTrip();
      final parcel = createTestParcel();

      final evaluation = MatchEngine.evaluate(trip: trip, parcel: parcel, now: testNow);
      expect(evaluation.isMatch, isTrue);
      expect(evaluation.failureReasons, isEmpty);
      expect(evaluation.spareKg, 10.0);
    });

    group('Rule 1: Route Matching', () {
      test('case-insensitive and trimmed city names match', () {
        final trip = createTestTrip(from: ' Dhaka ', to: 'CHATTOGRAM');
        final parcel = createTestParcel(from: 'dhaka', to: 'Chattogram ');

        expect(MatchEngine.isMatch(trip: trip, parcel: parcel, now: testNow), isTrue);
      });

      test('different origin district fails with routeMismatch', () {
        final trip = createTestTrip(from: 'Sylhet', to: 'Chattogram');
        final parcel = createTestParcel(from: 'Dhaka', to: 'Chattogram');

        final eval = MatchEngine.evaluate(trip: trip, parcel: parcel, now: testNow);
        expect(eval.isMatch, isFalse);
        expect(eval.hasFailure(MatchFailureReason.routeMismatch), isTrue);
      });

      test('different destination district fails with routeMismatch', () {
        final trip = createTestTrip(from: 'Dhaka', to: 'Rajshahi');
        final parcel = createTestParcel(from: 'Dhaka', to: 'Chattogram');

        final eval = MatchEngine.evaluate(trip: trip, parcel: parcel, now: testNow);
        expect(eval.isMatch, isFalse);
        expect(eval.hasFailure(MatchFailureReason.routeMismatch), isTrue);
      });
    });

    group('Rule 2: Departure Timing & Deadline', () {
      test('departure in the past fails with departureInPast', () {
        final trip = createTestTrip(departureDate: testNow.subtract(const Duration(hours: 1)));
        final parcel = createTestParcel(deadline: testNow.add(const Duration(days: 2)));

        final eval = MatchEngine.evaluate(trip: trip, parcel: parcel, now: testNow);
        expect(eval.isMatch, isFalse);
        expect(eval.hasFailure(MatchFailureReason.departureInPast), isTrue);
      });

      test('departure after parcel deadline fails with departureAfterDeadline', () {
        final trip = createTestTrip(departureDate: testNow.add(const Duration(days: 4)));
        final parcel = createTestParcel(deadline: testNow.add(const Duration(days: 2)));

        final eval = MatchEngine.evaluate(trip: trip, parcel: parcel, now: testNow);
        expect(eval.isMatch, isFalse);
        expect(eval.hasFailure(MatchFailureReason.departureAfterDeadline), isTrue);
      });

      test('departure exactly on deadline succeeds', () {
        final exactTime = testNow.add(const Duration(days: 2));
        final trip = createTestTrip(departureDate: exactTime);
        final parcel = createTestParcel(deadline: exactTime);

        expect(MatchEngine.isMatch(trip: trip, parcel: parcel, now: testNow), isTrue);
      });
    });

    group('Rule 3: Spare Weight Capacity', () {
      test('spare capacity (capacity - bookedKg) sufficient succeeds', () {
        final trip = createTestTrip(capacityKg: 10.0, bookedKg: 6.0); // 4 kg spare
        final parcel = createTestParcel(weightKg: 3.5);

        final eval = MatchEngine.evaluate(trip: trip, parcel: parcel, now: testNow);
        expect(eval.isMatch, isTrue);
        expect(eval.spareKg, 4.0);
      });

      test('spare capacity insufficient fails with insufficientCapacity', () {
        final trip = createTestTrip(capacityKg: 10.0, bookedKg: 7.0); // 3 kg spare
        final parcel = createTestParcel(weightKg: 4.0);

        final eval = MatchEngine.evaluate(trip: trip, parcel: parcel, now: testNow);
        expect(eval.isMatch, isFalse);
        expect(eval.hasFailure(MatchFailureReason.insufficientCapacity), isTrue);
      });

      test('parcel weight greater than total capacity fails', () {
        final trip = createTestTrip(capacityKg: 5.0, bookedKg: 0.0);
        final parcel = createTestParcel(weightKg: 6.0);

        final eval = MatchEngine.evaluate(trip: trip, parcel: parcel, now: testNow);
        expect(eval.isMatch, isFalse);
        expect(eval.hasFailure(MatchFailureReason.insufficientCapacity), isTrue);
      });

      test('non-positive parcel weight fails with insufficientCapacity', () {
        final trip = createTestTrip(capacityKg: 10.0);
        final parcel = createTestParcel(weightKg: 0.0);

        final eval = MatchEngine.evaluate(trip: trip, parcel: parcel, now: testNow);
        expect(eval.isMatch, isFalse);
        expect(eval.hasFailure(MatchFailureReason.insufficientCapacity), isTrue);
      });
    });

    group('Rule 4: Prohibited Categories', () {
      test('parcel with restricted category fails with prohibitedCategory', () {
        final trip = createTestTrip(noCarry: const <String>['liquids', 'fragile']);
        final parcel = createTestParcel(categories: const <String>['electronics', 'liquids']);

        final eval = MatchEngine.evaluate(trip: trip, parcel: parcel, now: testNow);
        expect(eval.isMatch, isFalse);
        expect(eval.hasFailure(MatchFailureReason.prohibitedCategory), isTrue);
      });

      test('parcel without restricted categories succeeds', () {
        final trip = createTestTrip(noCarry: const <String>['liquids']);
        final parcel = createTestParcel(categories: const <String>['clothes', 'books']);

        expect(MatchEngine.isMatch(trip: trip, parcel: parcel, now: testNow), isTrue);
      });
    });

    group('Rule 5: Owner Separation (No Self-Dealing)', () {
      test('same user for traveller and sender fails with sameOwner', () {
        final trip = createTestTrip(travellerId: 'user-42');
        final parcel = createTestParcel(senderId: 'user-42');

        final eval = MatchEngine.evaluate(trip: trip, parcel: parcel, now: testNow);
        expect(eval.isMatch, isFalse);
        expect(eval.hasFailure(MatchFailureReason.sameOwner), isTrue);
      });

      test('different users succeed', () {
        final trip = createTestTrip(travellerId: 'user-101');
        final parcel = createTestParcel(senderId: 'user-202');

        expect(MatchEngine.isMatch(trip: trip, parcel: parcel, now: testNow), isTrue);
      });
    });

    group('Rule 6: Post Open Status', () {
      test('trip not open fails with tripNotOpen', () {
        for (final status in TripStatus.values.where((s) => s != TripStatus.open)) {
          final trip = createTestTrip(status: status);
          final parcel = createTestParcel();

          final eval = MatchEngine.evaluate(trip: trip, parcel: parcel, now: testNow);
          expect(eval.isMatch, isFalse, reason: 'Failed for trip status: $status');
          expect(eval.hasFailure(MatchFailureReason.tripNotOpen), isTrue);
        }
      });

      test('parcel not open fails with parcelNotOpen', () {
        for (final status in ParcelStatus.values.where((s) => s != ParcelStatus.open)) {
          final trip = createTestTrip();
          final parcel = createTestParcel(status: status);

          final eval = MatchEngine.evaluate(trip: trip, parcel: parcel, now: testNow);
          expect(eval.isMatch, isFalse, reason: 'Failed for parcel status: $status');
          expect(eval.hasFailure(MatchFailureReason.parcelNotOpen), isTrue);
        }
      });
    });

    test('Multiple simultaneous violations are all captured in failureReasons', () {
      final trip = createTestTrip(
        travellerId: 'same-user',
        from: 'Dhaka',
        to: 'Sylhet',
        status: TripStatus.full,
      );
      final parcel = createTestParcel(
        senderId: 'same-user',
        from: 'Dhaka',
        to: 'Chattogram',
        status: ParcelStatus.matched,
      );

      final eval = MatchEngine.evaluate(trip: trip, parcel: parcel, now: testNow);
      expect(eval.isMatch, isFalse);
      expect(eval.hasFailure(MatchFailureReason.routeMismatch), isTrue);
      expect(eval.hasFailure(MatchFailureReason.sameOwner), isTrue);
      expect(eval.hasFailure(MatchFailureReason.tripNotOpen), isTrue);
      expect(eval.hasFailure(MatchFailureReason.parcelNotOpen), isTrue);
    });
  });
}
