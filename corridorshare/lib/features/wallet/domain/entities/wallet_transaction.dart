import 'package:corridorshare/features/wallet/domain/entities/wallet_transaction_type.dart';
import 'package:freezed_annotation/freezed_annotation.dart';

part 'wallet_transaction.freezed.dart';

@freezed
abstract class WalletTransaction with _$WalletTransaction {
  const factory WalletTransaction({
    required String id,
    required String userId,
    required WalletTransactionType type,
    required double amount,
    String? referenceId,
    required String description,
    required DateTime createdAt,
  }) = _WalletTransaction;
}

extension WalletEntryDirection on WalletTransaction {
  // The ledger stores withdrawals as refunds, and uses escrowRelease for
  // both the sender's outgoing credit and the traveller's incoming payout.
  bool get isWithdrawal => id.startsWith('withdraw_');
  bool get isSenderRelease => id.startsWith('release_');
  bool get isCredit => type.isCredit && !isWithdrawal && !isSenderRelease;
}
