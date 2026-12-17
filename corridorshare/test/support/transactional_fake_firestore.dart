import 'package:cloud_firestore/cloud_firestore.dart';
import 'package:fake_cloud_firestore/fake_cloud_firestore.dart';

/// A write a transaction has queued: a `set` or, if [isUpdate], an `update`.
class PendingWrite {
  const PendingWrite(this.reference, this.data, {required this.isUpdate});

  final DocumentReference<Object?> reference;
  final Map<String, dynamic> data;
  final bool isUpdate;
}

/// Stands in for the security rules: sees the writes of a transaction before
/// they are applied and throws to refuse them all.
typedef CommitRule = Future<void> Function(List<PendingWrite> writes);

/// The error the security rules answer a refused write with.
FirebaseException permissionDenied() =>
    FirebaseException(plugin: 'cloud_firestore', code: 'permission-denied');

/// [FakeFirebaseFirestore] with transactions that commit like the real ones.
///
/// The stock fake applies each write as soon as the handler makes it and
/// drops the write's errors. Here the writes are held back until the handler
/// has finished and are then applied together, so a handler that throws, or
/// a commit that [rule] refuses, changes nothing, and a write that fails
/// makes `runTransaction` fail.
class TransactionalFakeFirestore extends FakeFirebaseFirestore {
  CommitRule? rule;

  @override
  Future<T> runTransaction<T>(
    TransactionHandler<T> transactionHandler, {
    Duration timeout = const Duration(seconds: 30),
    int maxAttempts = 5,
  }) async {
    final _BufferedTransaction transaction = _BufferedTransaction();
    final T result = await transactionHandler(transaction);
    await rule?.call(List<PendingWrite>.unmodifiable(transaction.writes));
    for (final PendingWrite write in transaction.writes) {
      await (write.isUpdate
          ? write.reference.update(write.data)
          : write.reference.set(write.data));
    }
    return result;
  }
}

class _BufferedTransaction implements Transaction {
  final List<PendingWrite> writes = <PendingWrite>[];

  @override
  Future<DocumentSnapshot<T>> get<T extends Object?>(
    DocumentReference<T> documentReference,
  ) {
    if (writes.isNotEmpty) {
      throw StateError(
        'Firestore transactions require all reads to be executed before all '
        'writes',
      );
    }
    return documentReference.get();
  }

  @override
  Transaction update(
    DocumentReference<Object?> documentReference,
    Map<String, dynamic> data,
  ) {
    writes.add(PendingWrite(documentReference, data, isUpdate: true));
    return this;
  }

  @override
  Transaction set<T>(
    DocumentReference<T> documentReference,
    T data, [
    SetOptions? options,
  ]) {
    writes.add(
      PendingWrite(
        documentReference,
        data! as Map<String, dynamic>,
        isUpdate: false,
      ),
    );
    return this;
  }

  @override
  Transaction delete(DocumentReference<Object?> documentReference) {
    throw UnimplementedError('No transaction in the app deletes a document.');
  }
}
