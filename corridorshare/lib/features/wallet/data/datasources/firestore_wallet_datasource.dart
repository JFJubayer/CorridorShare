import 'package:cloud_firestore/cloud_firestore.dart';
import 'package:corridorshare/core/errors/failure.dart';
import 'package:corridorshare/features/wallet/data/datasources/wallet_datasource.dart';
import 'package:corridorshare/features/wallet/data/models/wallet_transaction_dto.dart';
import 'package:corridorshare/features/wallet/domain/entities/wallet.dart';

/// What a ledger entry does to a wallet.
///
/// The kind is the prefix of the entry's id, because the `type` the app
/// displays is not enough to tell entries apart: a refund and a withdrawal
/// share one, and so do the two sides of a release. The security rules tie
/// each prefix to its type, to the owner's role in the delivery and to the
/// state of that delivery.
enum _Kind {
  /// Free demo credit: balance up.
  topUp('topup', 'topUp'),

  /// Simulated payout: balance down.
  withdrawal('withdraw', 'refund'),

  /// The sender sets the agreed price aside: balance down, escrow up.
  hold('hold', 'escrowHold'),

  /// The sender's escrow leaves for the traveller: escrow down.
  release('release', 'escrowRelease'),

  /// The traveller is paid for a completed delivery: balance up.
  payout('payout', 'escrowRelease'),

  /// The sender's escrow comes back: escrow down, balance up.
  refund('refund', 'refund');

  const _Kind(this.prefix, this.type);

  final String prefix;
  final String type;

  String id(String suffix) => '${prefix}_$suffix';

  static _Kind? of(String id) {
    for (final _Kind kind in values) {
      if (id.startsWith('${kind.prefix}_')) {
        return kind;
      }
    }
    return null;
  }
}

/// The part of a delivery that decides what its two people owe and are owed.
class _Delivery {
  _Delivery(this.id, Map<String, dynamic> data)
      : senderId = _text(data['senderId']),
        travellerId = _text(data['travellerId']),
        status = _text(data['status']),
        title = _text(data['parcelTitle']),
        createdAt = _text(data['createdAt']),
        price = data['agreedPrice'] is num
            ? (data['agreedPrice'] as num).toDouble()
            : 0,
        _refundDecided =
            data[FirestoreWalletDataSource.refundDecisionField] == true;

  final String id;
  final String senderId;
  final String travellerId;
  final String status;
  final String title;
  final String createdAt;
  final double price;
  final bool _refundDecided;

  /// The sender gets the escrow back: the delivery was cancelled, or support
  /// closed its dispute in the sender's favour.
  bool get isRefunded => status == 'cancelled' || _refundDecided;

  /// The traveller is paid: the delivery was completed.
  bool get isPaidOut => status == 'delivered' && !_refundDecided;

  static String _text(Object? value) => value is String ? value : '';
}

/// The demo wallet stored in Cloud Firestore as a ledger,
/// `users/{userId}/wallet_transactions/{entryId}`.
///
/// This is play money: topping up is free. There is no stored balance. The
/// balance and the escrow are computed from the ledger with the arithmetic
/// of the in-memory wallet, so nothing can drift apart, and failures are
/// thrown as [Failure].
///
/// There is no server, so the security rules are the only trusted party and
/// this class is written to match them:
///
/// * A user writes only their own ledger, and entries are never changed or
///   deleted.
/// * An entry that belongs to a delivery has an id made from the delivery's
///   id (`hold_`, `release_`, `payout_`, `refund_`), so it exists at most
///   once, and the rules check it against the delivery: the right person,
///   the right state, the agreed price.
/// * The app often asks for an entry on the other person's phone (the
///   traveller completes the hand-over that releases the sender's escrow).
///   That half is skipped here, and [getWallet] makes up for it: before
///   showing the signed-in user's wallet it records whatever their
///   deliveries call for and their ledger does not have yet.
/// * Support cannot write a user's ledger either. Closing a dispute in the
///   sender's favour is recorded on the delivery ([refundDecisionField]),
///   which only an admin can do, and the sender's refund follows from it.
///
/// The rules cannot add up a ledger, so "not more than the balance" is
/// checked here only, for holds and withdrawals.
class FirestoreWalletDataSource implements WalletDataSource {
  FirestoreWalletDataSource({
    required this._firestore,
    required this._currentUserId,
    Future<bool> Function()? isAdmin,
    DateTime Function()? clock,
  })  : _isAdmin = isAdmin ?? (() async => false),
        _clock = clock ?? DateTime.now;

  /// The most demo credit one top-up may add. The security rules enforce the
  /// same number.
  static const double maxTopUp = 50000;

  /// The longest description an entry may have. The security rules enforce
  /// the same number.
  static const int maxDescriptionLength = 200;

  /// Set to true on a delivery, by an admin, when its dispute is closed in
  /// the sender's favour. The delivery then counts as refunded, not paid.
  static const String refundDecisionField = 'escrowRefunded';

  static const String _releaseNote = 'Released to the traveller on delivery';
  static const String _payoutNote = 'Delivery completed, payment received';
  static const String _refundNote = 'Escrow refunded';

  final FirebaseFirestore _firestore;
  final String? Function() _currentUserId;
  final Future<bool> Function() _isAdmin;
  final DateTime Function() _clock;

  CollectionReference<Map<String, dynamic>> _ledger(String userId) =>
      _firestore.collection('users/$userId/wallet_transactions');

  /// The document an entry is stored as.
  static Map<String, dynamic> document(WalletTransactionDto entry) {
    return <String, dynamic>{
      'id': entry.id,
      'userId': entry.userId,
      'type': entry.type,
      'amount': entry.amount,
      if (entry.referenceId != null) 'referenceId': entry.referenceId,
      'description': entry.description,
      'createdAt': entry.createdAt,
    };
  }

  @override
  Future<Wallet> getWallet(String userId) async {
    if (userId.isEmpty) {
      throw const AuthFailure('Please sign in again.');
    }
    try {
      final Map<String, WalletTransactionDto> ledger =
          await _readLedger(userId);
      if (userId == _currentUserId()) {
        await _reconcile(userId, ledger);
      }
      return _walletOf(userId, ledger.values);
    } catch (error) {
      throw _mapError(error);
    }
  }

  @override
  Future<WalletTransactionDto> topUp({
    required String userId,
    required double amount,
  }) async {
    _requireOwner(userId);
    if (!(amount > 0) || amount > maxTopUp) {
      throw const ValidationFailure(
        'A demo top-up must be more than ৳0 and at most ৳50,000.',
      );
    }
    try {
      return await _record(
        _entry(
          _Kind.topUp,
          userId: userId,
          amount: amount,
          description: 'Demo wallet top-up',
        ),
      );
    } catch (error) {
      throw _mapError(error);
    }
  }

  @override
  Future<WalletTransactionDto> holdEscrow({
    required String userId,
    required double amount,
    required String referenceId,
    required String description,
  }) async {
    final WalletTransactionDto hold = _entry(
      _Kind.hold,
      userId: userId,
      amount: amount,
      referenceId: referenceId,
      description: description,
    );
    if (userId != _currentUserId()) {
      // Whoever accepts last asks for the hold, and that may be the
      // traveller. The sender's own phone records it: see getWallet.
      return hold;
    }
    try {
      final Map<String, WalletTransactionDto> ledger =
          await _readLedger(userId);
      final WalletTransactionDto? held = ledger[hold.id];
      if (held != null) {
        return held;
      }
      if (_totalsOf(ledger.values).balance < amount) {
        throw const ValidationFailure(
          'Insufficient available wallet balance for escrow hold. Please top '
          'up your wallet.',
        );
      }
      return await _record(hold);
    } catch (error) {
      throw _mapError(error);
    }
  }

  /// Returns the traveller's entry, whether or not this phone is the one
  /// that records it.
  @override
  Future<WalletTransactionDto> releaseEscrow({
    required String senderId,
    required String travellerId,
    required double amount,
    required String referenceId,
  }) async {
    final WalletTransactionDto payout = _entry(
      _Kind.payout,
      userId: travellerId,
      amount: amount,
      referenceId: referenceId,
      description: _payoutNote,
    );
    final String? userId = _currentUserId();
    try {
      if (userId == senderId) {
        final Map<String, WalletTransactionDto> ledger =
            await _readLedger(senderId);
        // Like the in-memory wallet, releasing what was never held changes
        // nothing.
        if (_isHeld(ledger, referenceId)) {
          await _record(
            _entry(
              _Kind.release,
              userId: senderId,
              amount: amount,
              referenceId: referenceId,
              description: _releaseNote,
            ),
          );
        }
      }
      if (userId == travellerId) {
        return await _record(payout);
      }
      return payout;
    } catch (error) {
      throw _mapError(error);
    }
  }

  @override
  Future<WalletTransactionDto> refundEscrow({
    required String userId,
    required double amount,
    required String referenceId,
  }) async {
    final WalletTransactionDto refund = _entry(
      _Kind.refund,
      userId: userId,
      amount: amount,
      referenceId: referenceId,
      description: _refundNote,
    );
    try {
      if (userId != _currentUserId()) {
        if (await _isAdmin()) {
          // Support decides, the sender's own phone records the refund.
          // Without this the delivery would be closed as delivered and the
          // traveller would be paid.
          await _firestore.collection('deliveries').doc(referenceId).update(
            <String, dynamic>{refundDecisionField: true},
          );
        }
        return refund;
      }
      final Map<String, WalletTransactionDto> ledger =
          await _readLedger(userId);
      final WalletTransactionDto? refunded = ledger[refund.id];
      if (refunded != null) {
        return refunded;
      }
      // The in-memory wallet would pay out a refund of nothing. That is a
      // way to make money, and the rules refuse it.
      if (!_isHeld(ledger, referenceId)) {
        throw const ValidationFailure(
          'Nothing is held in escrow for this delivery.',
        );
      }
      return await _record(refund);
    } catch (error) {
      throw _mapError(error);
    }
  }

  @override
  Future<WalletTransactionDto> withdraw({
    required String userId,
    required double amount,
  }) async {
    _requireOwner(userId);
    if (!(amount > 0)) {
      throw const ValidationFailure('A payout must be more than ৳0.');
    }
    try {
      final Map<String, WalletTransactionDto> ledger =
          await _readLedger(userId);
      if (_totalsOf(ledger.values).balance < amount) {
        throw const ValidationFailure(
          'Insufficient available balance for simulated payout.',
        );
      }
      return await _record(
        _entry(
          _Kind.withdrawal,
          userId: userId,
          amount: amount,
          description: 'Simulated payout',
        ),
      );
    } catch (error) {
      throw _mapError(error);
    }
  }

  /// Records the entries that the deliveries of [userId] call for and that
  /// [ledger] does not have yet, adding them to [ledger].
  ///
  /// An entry that is refused does not stop the others, or the wallet from
  /// loading: it is tried again the next time. Failing to read the
  /// deliveries does, because the wallet shown would silently be incomplete.
  Future<void> _reconcile(
    String userId,
    Map<String, WalletTransactionDto> ledger,
  ) async {
    final List<_Delivery> deliveries = await _deliveriesOf(userId);

    // Money coming in first, so that it can cover the holds below.
    for (final _Delivery delivery in deliveries) {
      if (delivery.travellerId == userId && delivery.isPaidOut) {
        await _ensure(
          ledger,
          _entry(
            _Kind.payout,
            userId: userId,
            amount: delivery.price,
            referenceId: delivery.id,
            description: _payoutNote,
          ),
        );
      }
      if (delivery.senderId == userId &&
          delivery.isRefunded &&
          _isHeld(ledger, delivery.id)) {
        await _ensure(
          ledger,
          _entry(
            _Kind.refund,
            userId: userId,
            amount: delivery.price,
            referenceId: delivery.id,
            description: _refundNote,
          ),
        );
      }
    }

    for (final _Delivery delivery in deliveries) {
      if (delivery.senderId != userId || delivery.isRefunded) {
        continue;
      }
      // A hold the balance cannot cover waits for a top-up, as it would be
      // refused when the deal is agreed.
      if (_totalsOf(ledger.values).balance >= delivery.price) {
        await _ensure(
          ledger,
          _entry(
            _Kind.hold,
            userId: userId,
            amount: delivery.price,
            referenceId: delivery.id,
            description: 'Escrow hold for ${delivery.title}',
          ),
        );
      }
      if (delivery.isPaidOut && _isHeld(ledger, delivery.id)) {
        await _ensure(
          ledger,
          _entry(
            _Kind.release,
            userId: userId,
            amount: delivery.price,
            referenceId: delivery.id,
            description: _releaseNote,
          ),
        );
      }
    }
  }

  Future<void> _ensure(
    Map<String, WalletTransactionDto> ledger,
    WalletTransactionDto entry,
  ) async {
    if (ledger.containsKey(entry.id)) {
      return;
    }
    try {
      ledger[entry.id] = await _record(entry);
    } on FirebaseException {
      // Refused, or not sent. The ledger is unchanged and is shown as it is.
    }
  }

  /// The deliveries [userId] sends or carries that have a price, oldest
  /// first.
  Future<List<_Delivery>> _deliveriesOf(String userId) async {
    final CollectionReference<Map<String, dynamic>> deliveries =
        _firestore.collection('deliveries');
    // Two queries: the rules let a user list only the deliveries they take
    // part in, one role at a time.
    final List<QuerySnapshot<Map<String, dynamic>>> results =
        await Future.wait(<Future<QuerySnapshot<Map<String, dynamic>>>>[
      deliveries.where('senderId', isEqualTo: userId).get(),
      deliveries.where('travellerId', isEqualTo: userId).get(),
    ]);
    final Map<String, _Delivery> byId = <String, _Delivery>{};
    for (final QuerySnapshot<Map<String, dynamic>> result in results) {
      for (final QueryDocumentSnapshot<Map<String, dynamic>> doc
          in result.docs) {
        final _Delivery delivery = _Delivery(doc.id, doc.data());
        if (delivery.price > 0) {
          byId[doc.id] = delivery;
        }
      }
    }
    return byId.values.toList()
      ..sort((_Delivery a, _Delivery b) {
        final int byAge = a.createdAt.compareTo(b.createdAt);
        return byAge != 0 ? byAge : a.id.compareTo(b.id);
      });
  }

  /// The entries of [userId] by id. Reads the whole ledger: it is what the
  /// balance is made of.
  Future<Map<String, WalletTransactionDto>> _readLedger(String userId) async {
    final QuerySnapshot<Map<String, dynamic>> snapshot =
        await _ledger(userId).get();
    final Map<String, WalletTransactionDto> ledger =
        <String, WalletTransactionDto>{};
    for (final QueryDocumentSnapshot<Map<String, dynamic>> doc
        in snapshot.docs) {
      // The rules accept no other entries.
      if (_Kind.of(doc.id) != null) {
        ledger[doc.id] = _fromData(userId, doc.id, doc.data());
      }
    }
    return ledger;
  }

  /// Stores [entry] unless an entry with its id is already there, in which
  /// case that one stands and is returned. Entries are never overwritten.
  Future<WalletTransactionDto> _record(WalletTransactionDto entry) {
    final DocumentReference<Map<String, dynamic>> ref =
        _ledger(entry.userId).doc(entry.id);
    return _firestore.runTransaction<WalletTransactionDto>(
      (Transaction transaction) async {
        final DocumentSnapshot<Map<String, dynamic>> existing =
            await transaction.get(ref);
        final Map<String, dynamic>? data = existing.data();
        if (existing.exists && data != null) {
          return _fromData(entry.userId, ref.id, data);
        }
        transaction.set(ref, document(entry));
        return entry;
      },
    );
  }

  WalletTransactionDto _entry(
    _Kind kind, {
    required String userId,
    required double amount,
    required String description,
    String? referenceId,
  }) {
    if (userId.isEmpty) {
      throw const AuthFailure('Please sign in again.');
    }
    if (referenceId != null && referenceId.isEmpty) {
      throw const ValidationFailure(
        'Escrow needs the delivery it belongs to.',
      );
    }
    return WalletTransactionDto(
      // The server assigns the id of an entry that is not tied to a delivery.
      id: kind.id(referenceId ?? _ledger(userId).doc().id),
      userId: userId,
      type: kind.type,
      amount: amount,
      referenceId: referenceId,
      // A parcel with a very long title must not make its hold unstorable.
      description: String.fromCharCodes(
        description.runes.take(maxDescriptionLength),
      ),
      createdAt: _clock().toIso8601String(),
    );
  }

  void _requireOwner(String userId) {
    final String? currentUserId = _currentUserId();
    if (currentUserId == null || currentUserId.isEmpty) {
      throw const AuthFailure('Please sign in again.');
    }
    if (userId != currentUserId) {
      throw const AuthFailure('You can only change your own wallet.');
    }
  }

  /// Whether escrow is held for [deliveryId] and has neither been released
  /// nor refunded.
  static bool _isHeld(
    Map<String, WalletTransactionDto> ledger,
    String deliveryId,
  ) {
    return ledger.containsKey(_Kind.hold.id(deliveryId)) &&
        !ledger.containsKey(_Kind.release.id(deliveryId)) &&
        !ledger.containsKey(_Kind.refund.id(deliveryId));
  }

  /// Adds the ledger up. Amounts are stored positive; the kind of an entry
  /// decides which way it counts.
  static ({double balance, double escrow}) _totalsOf(
    Iterable<WalletTransactionDto> entries,
  ) {
    double balance = 0;
    double escrow = 0;
    for (final WalletTransactionDto entry in entries) {
      switch (_Kind.of(entry.id)) {
        case _Kind.topUp:
        case _Kind.payout:
          balance += entry.amount;
        case _Kind.withdrawal:
          balance -= entry.amount;
        case _Kind.hold:
          balance -= entry.amount;
          escrow += entry.amount;
        case _Kind.release:
          escrow -= entry.amount;
        case _Kind.refund:
          escrow -= entry.amount;
          balance += entry.amount;
        case null:
          break;
      }
    }
    // Escrow never goes below zero, as in the in-memory wallet.
    return (balance: balance, escrow: escrow < 0 ? 0 : escrow);
  }

  /// The wallet a ledger adds up to, newest entry first.
  static Wallet _walletOf(
    String userId,
    Iterable<WalletTransactionDto> entries,
  ) {
    final ({double balance, double escrow}) totals = _totalsOf(entries);
    final List<WalletTransactionDto> newestFirst = entries.toList()
      ..sort((WalletTransactionDto a, WalletTransactionDto b) {
        final int byTime = DateTime.parse(b.createdAt)
            .compareTo(DateTime.parse(a.createdAt));
        if (byTime != 0) {
          return byTime;
        }
        // Entries one reconciliation made in the same instant: the later
        // step of a delivery is the newer one.
        final int byStep =
            (_Kind.of(b.id)?.index ?? 0) - (_Kind.of(a.id)?.index ?? 0);
        return byStep != 0 ? byStep : a.id.compareTo(b.id);
      });
    return Wallet(
      userId: userId,
      balance: totals.balance,
      escrowBalance: totals.escrow,
      transactions: newestFirst
          .map((WalletTransactionDto entry) => entry.toDomain())
          .toList(),
    );
  }

  static WalletTransactionDto _fromData(
    String userId,
    String id,
    Map<String, dynamic> data,
  ) {
    return WalletTransactionDto.fromJson(<String, dynamic>{
      ...data,
      'id': id,
      'userId': userId,
    });
  }

  static Failure _mapError(Object error) {
    if (error is Failure) {
      return error;
    }
    if (error is FirebaseException) {
      switch (error.code) {
        case 'permission-denied':
          return const AuthFailure('You do not have access to this wallet.');
        case 'unauthenticated':
          return const AuthFailure('Please sign in again.');
        case 'unavailable':
        case 'deadline-exceeded':
          return const NetworkFailure(
            'No connection. Check your internet and try again.',
          );
        case 'not-found':
          return const NotFoundFailure('Delivery record not found');
      }
      return ServerFailure(
        error.message ?? 'Something went wrong. Please try again.',
      );
    }
    return UnknownFailure(error.toString());
  }
}
