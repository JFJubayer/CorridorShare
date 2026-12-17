import 'package:cloud_firestore/cloud_firestore.dart';
import 'package:corridorshare/core/errors/failure.dart';
import 'package:corridorshare/features/parcels/data/datasources/firestore_parcel_datasource.dart';
import 'package:corridorshare/features/parcels/data/models/parcel_dto.dart';
import 'package:fake_cloud_firestore/fake_cloud_firestore.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:mock_exceptions/mock_exceptions.dart';

final DateTime _now = DateTime(2026, 6, 15, 10);

ParcelDto _draft({String id = 'parcel_1718000000000'}) {
  return ParcelDto(
    id: id,
    senderId: 'alice',
    senderName: 'Alice',
    title: 'Documents',
    fromDistrict: 'Dhaka',
    fromArea: 'Banani',
    toDistrict: 'Sylhet',
    toArea: 'Zindabazar',
    categoryTags: const <String>['documents'],
    weightKg: 1.5,
    size: 'small',
    deadline: DateTime(2026, 6, 20, 18).toIso8601String(),
    offeredPrice: 350,
    receiverName: 'Rahim',
    receiverPhone: '01700000000',
    hasProhibitedItemsDeclaration: true,
    createdAt: _now.toIso8601String(),
  );
}

void main() {
  late FakeFirebaseFirestore firestore;
  late FirestoreParcelDataSource dataSource;

  /// Writes a parcel the way documents already in the database look: no `id`
  /// field, whole numbers stored as integers and the older declaration field.
  Future<void> store(
    String id, {
    String sender = 'alice',
    String from = 'Dhaka',
    String to = 'Sylhet',
    DateTime? deadline,
    String status = 'open',
    int createdMinutesAgo = 0,
  }) {
    return firestore.collection('parcels').doc(id).set(<String, dynamic>{
      'senderId': sender,
      'senderName': 'Sender',
      'title': 'Parcel',
      'fromDistrict': from,
      'fromArea': 'Area',
      'toDistrict': to,
      'toArea': 'Area',
      'weightKg': 2,
      'deadline': (deadline ?? DateTime(2026, 6, 20, 18)).toIso8601String(),
      'offeredPrice': 300,
      'status': status,
      'isDeclaredNoProhibited': true,
      'createdAt': _now
          .subtract(Duration(minutes: createdMinutesAgo))
          .toIso8601String(),
    });
  }

  setUp(() {
    firestore = FakeFirebaseFirestore();
    dataSource = FirestoreParcelDataSource(
      firestore: firestore,
      clock: () => _now,
    );
  });

  test('a posted parcel gets a server id and reads back unchanged', () async {
    final created = await dataSource.createParcel(_draft());

    expect(created.id, isNot('parcel_1718000000000'));
    expect(created, _draft().copyWith(id: created.id));
    expect(await dataSource.getParcelById(created.id), created);

    // Security rules check the declaration under either field name.
    final stored = await firestore.doc('parcels/${created.id}').get();
    expect(stored.data()!['isDeclaredNoProhibited'], isTrue);
    expect(stored.data()!['hasProhibitedItemsDeclaration'], isTrue);
  });

  test('an id chosen on purpose is kept', () async {
    final created = await dataSource.createParcel(_draft(id: 'parcel-gift'));

    expect(created.id, 'parcel-gift');
    expect((await dataSource.getParcelById('parcel-gift')).title, 'Documents');
  });

  test('the feed shows only open parcels whose deadline has not passed',
      () async {
    await store('due-today', deadline: DateTime(2026, 6, 15, 6));
    await store('overdue', deadline: DateTime(2026, 6, 14, 23));
    await store('matched', status: 'matched');
    await store('in-transit', status: 'inTransit');
    await store('next-week', createdMinutesAgo: 5);

    final feed = await dataSource.getParcels();

    expect(feed.map((p) => p.id), <String>['due-today', 'next-week']);
    expect(feed.first.hasProhibitedItemsDeclaration, isTrue);
  });

  test('the feed filters by district, newest first', () async {
    await store('older', createdMinutesAgo: 30);
    await store('newer', createdMinutesAgo: 1);
    await store('other-route', to: 'Khulna');
    await store('other-origin', from: 'Rajshahi');

    final feed = await dataSource.getParcels(
      fromDistrict: 'dhaka',
      toDistrict: 'SYLHET',
    );

    expect(feed.map((p) => p.id), <String>['newer', 'older']);
  });

  test('a busy feed is not cut off', () async {
    for (int i = 0; i < 25; i++) {
      await store('parcel-$i');
    }

    expect(await dataSource.getParcels(), hasLength(25));
  });

  test('my parcels lists only my own, whatever their status', () async {
    await store('mine-old', createdMinutesAgo: 10, status: 'delivered');
    await store('mine-new');
    await store('someone-else', sender: 'dave');

    final mine = await dataSource.getMyParcels('alice');

    expect(mine.map((p) => p.id), <String>['mine-new', 'mine-old']);
    expect(await dataSource.getMyParcels('carol'), isEmpty);
  });

  test('a status change is saved and takes the parcel off the feed',
      () async {
    await store('parcel-a');

    final matched = await dataSource.updateParcelStatus(
      id: 'parcel-a',
      status: 'matched',
    );

    expect(matched.status, 'matched');
    expect((await dataSource.getParcelById('parcel-a')).status, 'matched');
    expect(await dataSource.getParcels(), isEmpty);
  });

  test('a missing parcel is reported and is not created by an update',
      () async {
    await expectLater(
      dataSource.getParcelById('nope'),
      throwsA(isA<NotFoundFailure>()),
    );
    await expectLater(
      dataSource.updateParcelStatus(id: 'nope', status: 'matched'),
      throwsA(isA<NotFoundFailure>()),
    );
    expect((await firestore.collection('parcels').get()).docs, isEmpty);
  });

  test('server errors are reported instead of looking like success',
      () async {
    whenCalling(Invocation.method(#set, null))
        .on(firestore.doc('parcels/parcel-denied'))
        .thenThrow(
          FirebaseException(plugin: 'firestore', code: 'permission-denied'),
        );
    await expectLater(
      dataSource.createParcel(_draft(id: 'parcel-denied')),
      throwsA(isA<AuthFailure>()),
    );

    await store('parcel-a');
    whenCalling(Invocation.method(#get, null))
        .on(firestore.doc('parcels/parcel-a'))
        .thenThrow(FirebaseException(plugin: 'firestore', code: 'unavailable'));
    await expectLater(dataSource.getParcels(), throwsA(isA<NetworkFailure>()));
    await expectLater(
      dataSource.updateParcelStatus(id: 'parcel-a', status: 'matched'),
      throwsA(isA<NetworkFailure>()),
    );
  });
}
