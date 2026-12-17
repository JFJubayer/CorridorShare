import 'package:cloud_firestore/cloud_firestore.dart';
import 'package:corridorshare/core/errors/failure.dart';
import 'package:corridorshare/features/admin/data/datasources/admin_datasource.dart';
import 'package:corridorshare/features/admin/domain/entities/platform_metrics.dart';
import 'package:corridorshare/features/delivery/data/datasources/firestore_delivery_datasource.dart';
import 'package:corridorshare/features/delivery/data/models/delivery_dto.dart';
import 'package:corridorshare/features/parcels/data/datasources/in_memory_parcel_datasource.dart';
import 'package:corridorshare/features/trips/data/datasources/in_memory_trip_datasource.dart';
import 'package:corridorshare/features/wallet/data/datasources/firestore_wallet_datasource.dart';
import 'package:corridorshare/features/wallet/data/datasources/in_memory_wallet_datasource.dart';
import 'package:corridorshare/features/wallet/data/models/wallet_transaction_dto.dart';
import 'package:corridorshare/features/wallet/domain/entities/wallet.dart';
import 'package:corridorshare/features/wallet/domain/entities/wallet_transaction.dart';
import 'package:corridorshare/features/wallet/domain/entities/wallet_transaction_type.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:mock_exceptions/mock_exceptions.dart';

import '../../../../support/transactional_fake_firestore.dart';

void main() {
  late TransactionalFakeFirestore firestore;
  late DateTime now;

  // One instance per device: they share nothing except the database.
  FirestoreWalletDataSource as(String uid, {bool admin = false}) =>
      FirestoreWalletDataSource(
        firestore: firestore,
        currentUserId: () => uid,
        isAdmin: () async => admin,
        clock: () => now,
      );

  /// What [uid] sees on opening the wallet: (balance, escrow).
  Future<(double, double)> totals(String uid) async {
    final Wallet wallet = await as(uid).getWallet(uid);
    return (wallet.balance, wallet.escrowBalance);
  }

  /// The ids of the entries stored for [uid], whoever wrote them.
  Future<List<String>> ledger(String uid) async {
    final QuerySnapshot<Map<String, dynamic>> stored =
        await firestore.collection('users/$uid/wallet_transactions').get();
    return stored.docs
        .map((QueryDocumentSnapshot<Map<String, dynamic>> doc) => doc.id)
        .toList()
      ..sort();
  }

  Future<Map<String, dynamic>?> raw(String path) async =>
      (await firestore.doc(path).get()).data();

  /// A delivery as the agreement between [sender] and [traveller] creates
  /// it; its id is the offer id.
  Future<void> agree(
    String id, {
    required double price,
    String sender = 'alice',
    String traveller = 'bob',
    String status = 'matched',
    String title = 'Documents',
  }) {
    now = now.add(const Duration(minutes: 1));
    return firestore.doc('deliveries/$id').set(<String, dynamic>{
      ...FirestoreDeliveryDataSource.initialDocument(
        DeliveryDto(
          id: id,
          parcelId: 'parcel-$id',
          tripId: 'trip-1',
          senderId: sender,
          senderName: 'Sender',
          travellerId: traveller,
          travellerName: 'Traveller',
          parcelTitle: title,
          fromDistrict: 'Dhaka',
          toDistrict: 'Sylhet',
          agreedPrice: price,
          status: 'matched',
          verificationPin: '',
          createdAt: now.toIso8601String(),
          updatedAt: now.toIso8601String(),
        ),
      ),
      'status': status,
    });
  }

  Future<void> move(String id, String status) {
    now = now.add(const Duration(minutes: 1));
    return firestore
        .doc('deliveries/$id')
        .update(<String, dynamic>{'status': status});
  }

  setUp(() {
    firestore = TransactionalFakeFirestore();
    now = DateTime(2026, 6, 15, 12);
  });

  test('balance and escrow match the in-memory wallet, step for step',
      () async {
    final InMemoryWalletDataSource memory = InMemoryWalletDataSource();

    Future<void> expectBoth(
      (double, double) alice,
      (double, double) bob,
    ) async {
      for (final (String uid, (double, double) expected)
          in <(String, (double, double))>[('alice', alice), ('bob', bob)]) {
        final Wallet inMemory = await memory.getWallet(uid);
        expect(
          (inMemory.balance, inMemory.escrowBalance),
          expected,
          reason: 'in memory, $uid',
        );
        expect(await totals(uid), expected, reason: 'in Firestore, $uid');
      }
    }

    await memory.topUp(userId: 'alice', amount: 1000);
    await as('alice').topUp(userId: 'alice', amount: 1000);
    await expectBoth((1000, 0), (0, 0));

    // Two deals are agreed; the sender's phone holds each price.
    await agree('offer-1', price: 450);
    await memory.holdEscrow(
      userId: 'alice',
      amount: 450,
      referenceId: 'offer-1',
      description: 'Escrow hold for Documents',
    );
    await as('alice').holdEscrow(
      userId: 'alice',
      amount: 450,
      referenceId: 'offer-1',
      description: 'Escrow hold for Documents',
    );
    await expectBoth((550, 450), (0, 0));

    await agree('offer-2', price: 300);
    await memory.holdEscrow(
      userId: 'alice',
      amount: 300,
      referenceId: 'offer-2',
      description: 'Escrow hold for Documents',
    );
    await as('alice').holdEscrow(
      userId: 'alice',
      amount: 300,
      referenceId: 'offer-2',
      description: 'Escrow hold for Documents',
    );
    await expectBoth((250, 750), (0, 0));

    // The first is delivered: the traveller's phone asks for the release.
    await move('offer-1', 'delivered');
    await memory.releaseEscrow(
      senderId: 'alice',
      travellerId: 'bob',
      amount: 450,
      referenceId: 'offer-1',
    );
    await as('bob').releaseEscrow(
      senderId: 'alice',
      travellerId: 'bob',
      amount: 450,
      referenceId: 'offer-1',
    );
    await expectBoth((250, 300), (450, 0));

    // The second is cancelled: the sender gets the escrow back.
    await move('offer-2', 'cancelled');
    await memory.refundEscrow(
      userId: 'alice',
      amount: 300,
      referenceId: 'offer-2',
    );
    await as('alice').refundEscrow(
      userId: 'alice',
      amount: 300,
      referenceId: 'offer-2',
    );
    await expectBoth((550, 0), (450, 0));

    await memory.withdraw(userId: 'bob', amount: 200);
    await as('bob').withdraw(userId: 'bob', amount: 200);
    await expectBoth((550, 0), (250, 0));
  });

  test('what the balance cannot cover is refused, as it is in memory',
      () async {
    final InMemoryWalletDataSource memory = InMemoryWalletDataSource();
    await memory.topUp(userId: 'alice', amount: 100);
    await as('alice').topUp(userId: 'alice', amount: 100);
    await agree('offer-1', price: 450);

    for (final Future<Object?> Function() refused
        in <Future<Object?> Function()>[
      () => memory.holdEscrow(
            userId: 'alice',
            amount: 450,
            referenceId: 'offer-1',
            description: 'Escrow hold',
          ),
      () => as('alice').holdEscrow(
            userId: 'alice',
            amount: 450,
            referenceId: 'offer-1',
            description: 'Escrow hold',
          ),
      () => memory.withdraw(userId: 'alice', amount: 101),
      () => as('alice').withdraw(userId: 'alice', amount: 101),
      // The cap on a top-up is also in the security rules.
      () => as('alice').topUp(userId: 'alice', amount: 50001),
      () => as('alice').topUp(userId: 'alice', amount: 0),
    ]) {
      await expectLater(refused(), throwsA(isA<ValidationFailure>()));
    }

    // Opening the wallet does not overdraw it either.
    expect(await totals('alice'), (100, 0));
    expect(await ledger('alice'), hasLength(1));
  });

  test('a hold and a payout are stored once, under the delivery\'s id',
      () async {
    await as('alice').topUp(userId: 'alice', amount: 1000);
    await agree('offer-1', price: 450);

    Future<WalletTransactionDto> hold() => as('alice').holdEscrow(
          userId: 'alice',
          amount: 450,
          referenceId: 'offer-1',
          description: 'Escrow hold for Documents',
        );
    final WalletTransactionDto held = await hold();
    now = now.add(const Duration(hours: 1));
    // Again, from the same phone or from the sender's other one.
    expect(await hold(), held);
    expect(await totals('alice'), (550, 450));
    expect(
      await raw('users/alice/wallet_transactions/hold_offer-1'),
      <String, dynamic>{
        'id': 'hold_offer-1',
        'userId': 'alice',
        'type': 'escrowHold',
        'amount': 450.0,
        'referenceId': 'offer-1',
        'description': 'Escrow hold for Documents',
        'createdAt': held.createdAt,
      },
    );

    await move('offer-1', 'delivered');
    Future<WalletTransactionDto> release() => as('bob').releaseEscrow(
          senderId: 'alice',
          travellerId: 'bob',
          amount: 450,
          referenceId: 'offer-1',
        );
    final WalletTransactionDto paid = await release();
    now = now.add(const Duration(hours: 1));
    expect(await release(), paid);
    expect(paid.id, 'payout_offer-1');
    expect(await totals('bob'), (450, 0));
    expect(await totals('bob'), (450, 0));
    expect(await ledger('bob'), <String>['payout_offer-1']);

    expect(await totals('alice'), (550, 0));
    final List<String> entries = await ledger('alice');
    expect(entries, hasLength(3));
    expect(entries, containsAll(<String>['hold_offer-1', 'release_offer-1']));
    // A top-up is not tied to anything and gets a server id.
    final String topUpId =
        entries.singleWhere((String id) => id.startsWith('topup_'));
    expect(
      (await raw('users/alice/wallet_transactions/$topUpId'))!.keys,
      isNot(contains('referenceId')),
    );
  });

  test(
      'the other person\'s side is skipped and nobody else\'s ledger is '
      'written', () async {
    await as('alice').topUp(userId: 'alice', amount: 1000);
    await agree('offer-1', price: 450);

    // Bob accepts last, so his phone is asked to hold Alice's money.
    final WalletTransactionDto hold = await as('bob').holdEscrow(
      userId: 'alice',
      amount: 450,
      referenceId: 'offer-1',
      description: 'Escrow hold for Documents',
    );
    expect((hold.userId, hold.type, hold.amount), ('alice', 'escrowHold', 450));
    expect(await ledger('alice'), hasLength(1));
    expect(await ledger('bob'), isEmpty);

    // Bob completes the hand-over: his phone records his payout only.
    await move('offer-1', 'delivered');
    await as('bob').releaseEscrow(
      senderId: 'alice',
      travellerId: 'bob',
      amount: 450,
      referenceId: 'offer-1',
    );
    expect(await ledger('bob'), <String>['payout_offer-1']);
    expect(await ledger('alice'), hasLength(1));

    // A stranger changes nothing, and nobody tops up for someone else.
    await as('carol').releaseEscrow(
      senderId: 'alice',
      travellerId: 'bob',
      amount: 450,
      referenceId: 'offer-1',
    );
    await as('carol').refundEscrow(
      userId: 'alice',
      amount: 450,
      referenceId: 'offer-1',
    );
    await expectLater(
      as('carol').topUp(userId: 'alice', amount: 500),
      throwsA(isA<AuthFailure>()),
    );
    await expectLater(
      as('carol').withdraw(userId: 'alice', amount: 500),
      throwsA(isA<AuthFailure>()),
    );
    expect(await ledger('alice'), hasLength(1));
    expect(await ledger('bob'), <String>['payout_offer-1']);
    expect(await ledger('carol'), isEmpty);
    expect(
      (await raw('deliveries/offer-1'))!.keys,
      isNot(contains(FirestoreWalletDataSource.refundDecisionField)),
    );
  });

  test(
      'opening the wallet records what the deliveries call for, in both '
      'roles, once', () async {
    await as('alice').topUp(userId: 'alice', amount: 2000);
    await agree('sent-1', price: 450);
    await agree('sent-2', price: 100);
    // Nobody asked Alice's phone for these holds: Bob accepted last.
    expect(await totals('alice'), (1450, 550));

    await move('sent-1', 'delivered');
    await move('sent-2', 'cancelled');
    // Alice carried a parcel for Carol, and a deal of hers was cancelled
    // before she ever held its price.
    await agree(
      'carried-1',
      price: 200,
      sender: 'carol',
      traveller: 'alice',
      status: 'delivered',
    );
    await agree('sent-3', price: 150, status: 'cancelled');
    await agree('sent-4', price: 50, status: 'inTransit');

    final Wallet wallet = await as('alice').getWallet('alice');
    expect((wallet.balance, wallet.escrowBalance), (1700, 50));
    final List<String> entries = await ledger('alice');
    expect(entries, hasLength(7));
    expect(
      entries,
      containsAll(<String>[
        'hold_sent-1',
        'release_sent-1',
        'hold_sent-2',
        'refund_sent-2',
        'payout_carried-1',
        'hold_sent-4',
      ]),
    );

    // The wallet page shows an entry whose description says "release" as
    // money going out, and a release without that word as an earning.
    WalletTransaction shown(String id) =>
        wallet.transactions.singleWhere((WalletTransaction t) => t.id == id);
    final WalletTransaction released = shown('release_sent-1');
    final WalletTransaction earned = shown('payout_carried-1');
    expect(released.type, WalletTransactionType.escrowRelease);
    expect(released.description.toLowerCase(), contains('release'));
    expect(earned.type, WalletTransactionType.escrowRelease);
    expect(earned.description.toLowerCase(), isNot(contains('release')));
    expect((earned.amount, earned.referenceId), (200, 'carried-1'));
    expect(shown('refund_sent-2').type, WalletTransactionType.refund);
    expect(wallet.transactions, hasLength(7));

    // Opening it again, on this phone or another, changes nothing.
    now = now.add(const Duration(hours: 1));
    expect(await as('alice').getWallet('alice'), wallet);
    expect(await ledger('alice'), entries);

    // Bob and Carol get their sides when they open theirs.
    expect(await totals('bob'), (450, 0));
    expect(await ledger('bob'), <String>['payout_sent-1']);
    expect(await totals('carol'), (0, 0));
    expect(await ledger('carol'), isEmpty);
    // An admin reading a user's wallet records nothing in it.
    await as('carol').topUp(userId: 'carol', amount: 500);
    final Wallet carols = await as('root', admin: true).getWallet('carol');
    expect((carols.balance, carols.escrowBalance), (500, 0));
    expect(await ledger('carol'), hasLength(1));
  });

  test('a sender who opens the wallet late still pays, once there is credit',
      () async {
    await agree(
      'offer-1',
      price: 450,
      status: 'delivered',
      title: 'Documents ' * 40,
    );

    // No credit: nothing is held, and the balance does not go negative.
    expect(await totals('alice'), (0, 0));
    expect(await ledger('alice'), isEmpty);
    // The traveller is paid all the same, as in the in-memory wallet.
    expect(await totals('bob'), (450, 0));

    await as('alice').topUp(userId: 'alice', amount: 500);
    expect(await totals('alice'), (50, 0));
    expect(
      await ledger('alice'),
      containsAll(<String>['hold_offer-1', 'release_offer-1']),
    );
    // The description is cut to what the security rules accept.
    final Map<String, dynamic>? hold =
        await raw('users/alice/wallet_transactions/hold_offer-1');
    expect(
      hold!['description'],
      hasLength(FirestoreWalletDataSource.maxDescriptionLength),
    );
  });

  test('support closing a dispute decides who gets the escrow', () async {
    FirestoreDeliveryDataSource deliveriesAs(String uid) =>
        FirestoreDeliveryDataSource(
          firestore: firestore,
          currentUserId: () => uid,
          clock: () => now,
        );
    // The admin dashboard's data source, on the admin's device.
    final InMemoryAdminDataSource support = InMemoryAdminDataSource(
      tripDataSource: InMemoryTripDataSource(),
      parcelDataSource: InMemoryParcelDataSource(),
      deliveryDataSource: deliveriesAs('root'),
      walletDataSource: as('root', admin: true),
    );

    await as('alice').topUp(userId: 'alice', amount: 1000);
    await agree('offer-1', price: 450);
    await agree('offer-2', price: 300);
    expect(await totals('alice'), (250, 750));
    for (final String id in <String>['offer-1', 'offer-2']) {
      await deliveriesAs('bob').reportDispute(
        deliveryId: id,
        reason: 'Nobody came to collect it',
        reporterId: 'bob',
      );
    }

    final DeliveryDto closed = await support.resolveDispute(
      deliveryId: 'offer-1',
      resolution: DisputeResolution.refundSender,
      adminNotes: 'Never picked up',
    );
    await support.resolveDispute(
      deliveryId: 'offer-2',
      resolution: DisputeResolution.payoutTraveller,
      adminNotes: 'Delivered, confirmed by phone',
    );
    expect(closed.status, 'delivered');
    expect(
      (await raw('deliveries/offer-1'))![
          FirestoreWalletDataSource.refundDecisionField],
      true,
    );
    // Support writes nobody's ledger, its own included.
    expect(await ledger('alice'), hasLength(3));
    expect(await ledger('bob'), isEmpty);
    expect(await ledger('root'), isEmpty);

    // Both are delivered on paper; only the second is paid for.
    expect(await totals('bob'), (300, 0));
    expect(await ledger('bob'), <String>['payout_offer-2']);
    expect(await totals('alice'), (700, 0));
    expect(
      await ledger('alice'),
      containsAll(<String>['refund_offer-1', 'release_offer-2']),
    );
    expect(await ledger('alice'), isNot(contains('release_offer-1')));
    expect(await ledger('alice'), isNot(contains('refund_offer-2')));

    // The refund is recorded once, and only for escrow that is held.
    await as('alice').refundEscrow(
      userId: 'alice',
      amount: 450,
      referenceId: 'offer-1',
    );
    expect(await totals('alice'), (700, 0));
    await agree('offer-3', price: 100, status: 'cancelled');
    await expectLater(
      as('alice').refundEscrow(
        userId: 'alice',
        amount: 100,
        referenceId: 'offer-3',
      ),
      throwsA(isA<ValidationFailure>()),
    );
    expect(await totals('alice'), (700, 0));
  });

  test('a refused entry does not stop the wallet from loading', () async {
    await as('alice').topUp(userId: 'alice', amount: 1000);
    await agree('offer-1', price: 450);
    await agree('offer-2', price: 300);
    // The security rules turn one entry down.
    firestore.rule = (List<PendingWrite> writes) async {
      if (writes.any((PendingWrite w) => w.reference.id == 'hold_offer-1')) {
        throw permissionDenied();
      }
    };

    expect(await totals('alice'), (700, 300));
    expect(await ledger('alice'), contains('hold_offer-2'));
    expect(await ledger('alice'), isNot(contains('hold_offer-1')));

    // It is tried again the next time the wallet is opened.
    firestore.rule = null;
    expect(await totals('alice'), (250, 750));
  });

  test('server errors are reported instead of looking like success',
      () async {
    await as('alice').topUp(userId: 'alice', amount: 1000);
    await agree('offer-1', price: 450);
    await agree('offer-2', price: 300);
    whenCalling(Invocation.method(#set, null))
        .on(firestore.doc('users/alice/wallet_transactions/hold_offer-1'))
        .thenThrow(
          FirebaseException(plugin: 'firestore', code: 'permission-denied'),
        );
    await expectLater(
      as('alice').holdEscrow(
        userId: 'alice',
        amount: 450,
        referenceId: 'offer-1',
        description: 'Escrow hold for Documents',
      ),
      throwsA(isA<AuthFailure>()),
    );
    expect(await totals('alice'), (700, 300));

    // Not being able to read the deliveries is not "nothing to record".
    whenCalling(Invocation.method(#get, null))
        .on(firestore.doc('deliveries/offer-2'))
        .thenThrow(FirebaseException(plugin: 'firestore', code: 'unavailable'));
    await expectLater(
      as('alice').getWallet('alice'),
      throwsA(isA<NetworkFailure>()),
    );

    // Nor is an unreadable ledger an empty wallet.
    whenCalling(Invocation.method(#get, null))
        .on(firestore.doc('users/alice/wallet_transactions/hold_offer-2'))
        .thenThrow(
          FirebaseException(plugin: 'firestore', code: 'permission-denied'),
        );
    await expectLater(
      as('alice').getWallet('alice'),
      throwsA(isA<AuthFailure>()),
    );
    await expectLater(
      as('alice').withdraw(userId: 'alice', amount: 100),
      throwsA(isA<AuthFailure>()),
    );
    await expectLater(
      as('').getWallet(''),
      throwsA(isA<AuthFailure>()),
    );
  });
}
