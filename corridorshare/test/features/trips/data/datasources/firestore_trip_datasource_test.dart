import 'package:cloud_firestore/cloud_firestore.dart';
import 'package:corridorshare/core/errors/failure.dart';
import 'package:corridorshare/features/trips/data/datasources/firestore_trip_datasource.dart';
import 'package:corridorshare/features/trips/data/models/trip_dto.dart';
import 'package:fake_cloud_firestore/fake_cloud_firestore.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:mock_exceptions/mock_exceptions.dart';

final DateTime _now = DateTime(2026, 6, 15, 10);

TripDto _draft({String id = 'trip_1718000000000', String traveller = 'bob'}) {
  return TripDto(
    id: id,
    travellerId: traveller,
    travellerName: 'Bob',
    fromDistrict: 'Dhaka',
    fromArea: 'Uttara',
    toDistrict: 'Sylhet',
    toArea: 'Zindabazar',
    departureDate: DateTime(2026, 6, 20, 9).toIso8601String(),
    medium: 'train',
    capacityKg: 5,
    noCarryTags: const <String>['liquids'],
    note: 'Parabat Express',
    createdAt: _now.toIso8601String(),
  );
}

void main() {
  late FakeFirebaseFirestore firestore;
  late FirestoreTripDataSource dataSource;

  /// Writes a trip the way documents already in the database look: no `id`
  /// field and whole numbers stored as integers.
  Future<void> store(
    String id, {
    String traveller = 'bob',
    String from = 'Dhaka',
    String to = 'Sylhet',
    DateTime? departure,
    String status = 'open',
    int capacityKg = 5,
    int createdMinutesAgo = 0,
  }) {
    return firestore.collection('trips').doc(id).set(<String, dynamic>{
      'travellerId': traveller,
      'travellerName': 'Traveller',
      'fromDistrict': from,
      'fromArea': 'Area',
      'toDistrict': to,
      'toArea': 'Area',
      'departureDate':
          (departure ?? DateTime(2026, 6, 20, 9)).toIso8601String(),
      'capacityKg': capacityKg,
      'status': status,
      'createdAt': _now
          .subtract(Duration(minutes: createdMinutesAgo))
          .toIso8601String(),
    });
  }

  setUp(() {
    firestore = FakeFirebaseFirestore();
    dataSource = FirestoreTripDataSource(
      firestore: firestore,
      clock: () => _now,
    );
  });

  test('a posted trip gets a server id and reads back unchanged', () async {
    final created = await dataSource.createTrip(_draft());

    expect(created.id, isNot('trip_1718000000000'));
    expect(created, _draft().copyWith(id: created.id));
    expect(await dataSource.getTripById(created.id), created);
  });

  test('an id chosen on purpose is kept', () async {
    final created = await dataSource.createTrip(_draft(id: 'trip-eid-special'));

    expect(created.id, 'trip-eid-special');
    expect(
      (await dataSource.getTripById('trip-eid-special')).note,
      'Parabat Express',
    );
  });

  test('the feed shows only open trips with space that have not left yet',
      () async {
    await store('leaves-today', departure: DateTime(2026, 6, 15, 6));
    await store('left-yesterday', departure: DateTime(2026, 6, 14, 23));
    await store('full', status: 'full');
    await store('cancelled', status: 'cancelled');
    await store('no-space', capacityKg: 0);
    await store('next-week', createdMinutesAgo: 5);

    final feed = await dataSource.getTrips();

    expect(feed.map((t) => t.id), <String>['leaves-today', 'next-week']);
  });

  test('the feed filters by district and day, newest first', () async {
    await store('older', createdMinutesAgo: 30);
    await store('newer', createdMinutesAgo: 1);
    await store('other-route', to: 'Khulna');
    await store('other-day', departure: DateTime(2026, 6, 21, 9));

    final feed = await dataSource.getTrips(
      fromDistrict: 'dhaka',
      toDistrict: 'SYLHET',
      date: DateTime(2026, 6, 20).toIso8601String(),
    );

    expect(feed.map((t) => t.id), <String>['newer', 'older']);
  });

  test('a busy feed is not cut off', () async {
    for (int i = 0; i < 25; i++) {
      await store('trip-$i');
    }

    expect(await dataSource.getTrips(), hasLength(25));
  });

  test('my trips lists only my own, whatever their status', () async {
    await store('mine-old', createdMinutesAgo: 10, status: 'completed');
    await store('mine-new');
    await store('someone-else', traveller: 'dave');

    final mine = await dataSource.getMyTrips('bob');

    expect(mine.map((t) => t.id), <String>['mine-new', 'mine-old']);
    expect(await dataSource.getMyTrips('carol'), isEmpty);
  });

  test('status and detail changes are saved', () async {
    await store('trip-a');

    final full = await dataSource.updateTripStatus(
      id: 'trip-a',
      status: 'full',
    );
    expect(full.status, 'full');

    final edited = await dataSource.updateTrip(
      full.copyWith(bookedKg: 5, note: 'No more space'),
    );
    expect(edited.bookedKg, 5);

    final stored = await dataSource.getTripById('trip-a');
    expect(stored.status, 'full');
    expect(stored.note, 'No more space');
    expect(stored.travellerId, 'bob');
  });

  test('a missing trip is reported and is not created by an update',
      () async {
    await expectLater(
      dataSource.getTripById('nope'),
      throwsA(isA<NotFoundFailure>()),
    );
    await expectLater(
      dataSource.updateTripStatus(id: 'nope', status: 'full'),
      throwsA(isA<NotFoundFailure>()),
    );
    await expectLater(
      dataSource.updateTrip(_draft(id: 'nope')),
      throwsA(isA<NotFoundFailure>()),
    );
    expect((await firestore.collection('trips').get()).docs, isEmpty);
  });

  test('server errors are reported instead of looking like success',
      () async {
    whenCalling(Invocation.method(#set, null))
        .on(firestore.doc('trips/trip-denied'))
        .thenThrow(
          FirebaseException(plugin: 'firestore', code: 'permission-denied'),
        );
    await expectLater(
      dataSource.createTrip(_draft(id: 'trip-denied')),
      throwsA(isA<AuthFailure>()),
    );

    await store('trip-a');
    whenCalling(Invocation.method(#get, null))
        .on(firestore.doc('trips/trip-a'))
        .thenThrow(FirebaseException(plugin: 'firestore', code: 'unavailable'));
    await expectLater(dataSource.getTrips(), throwsA(isA<NetworkFailure>()));
    await expectLater(
      dataSource.updateTripStatus(id: 'trip-a', status: 'full'),
      throwsA(isA<NetworkFailure>()),
    );
  });
}
