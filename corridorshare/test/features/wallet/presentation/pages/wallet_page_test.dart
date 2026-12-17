import 'package:corridorshare/features/auth/domain/entities/auth_user.dart';
import 'package:corridorshare/features/auth/presentation/providers/auth_providers.dart';
import 'package:corridorshare/features/wallet/data/datasources/in_memory_wallet_datasource.dart';
import 'package:corridorshare/features/wallet/data/models/wallet_transaction_dto.dart';
import 'package:corridorshare/features/wallet/presentation/pages/wallet_page.dart';
import 'package:corridorshare/features/wallet/presentation/providers/wallet_providers.dart';
import 'package:corridorshare/features/wallet/presentation/widgets/top_up_dialog.dart';
import 'package:corridorshare/features/wallet/presentation/widgets/transaction_history_sheet.dart';
import 'package:corridorshare/l10n/generated/app_localizations.dart';
import 'package:flutter/material.dart';
import 'package:flutter_localizations/flutter_localizations.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';

final _kDefaultTestTransactions = [
  WalletTransactionDto(
    id: 'payout_delivery-1',
    userId: 'user-1',
    type: 'escrowRelease',
    amount: 450,
    description: 'Payment released for gift box',
    createdAt: DateTime(2026, 10, 17).toIso8601String(),
  ),
  WalletTransactionDto(
    id: 'tx-2',
    userId: 'user-1',
    type: 'escrowHold',
    amount: 300,
    description: 'Documents',
    createdAt: DateTime(2026, 10, 16).toIso8601String(),
  ),
  WalletTransactionDto(
    id: 'tx-3',
    userId: 'user-1',
    type: 'topUp',
    amount: 1000,
    description: 'Demo funds',
    createdAt: DateTime(2026, 10, 14).toIso8601String(),
  ),
  WalletTransactionDto(
    id: 'tx-4',
    userId: 'user-1',
    type: 'refund',
    amount: 250,
    description: 'Books cancelled',
    createdAt: DateTime(2026, 10, 12).toIso8601String(),
  ),
  WalletTransactionDto(
    id: 'release_delivery-2',
    userId: 'user-1',
    type: 'escrowRelease',
    amount: 300,
    description: 'From escrow to Rafi',
    createdAt: DateTime(2026, 10, 10).toIso8601String(),
  ),
];

Widget _buildWalletHarness({
  InMemoryWalletDataSource? walletDataSource,
  AuthUser? user,
}) {
  final ds = walletDataSource ??
      InMemoryWalletDataSource(
        initialBalances: {'user-1': 1250.0},
        initialEscrows: {'user-1': 300.0},
        initialTransactions: _kDefaultTestTransactions,
      );
  return ProviderScope(
    overrides: <Override>[
      walletDataSourceProvider.overrideWithValue(ds),
      currentUserProvider.overrideWithValue(
        user ??
            const AuthUser(
              id: 'user-1',
              phone: '+880 1711 000000',
              name: 'Tanvir Ahmed',
              verified: true,
              ratingAvg: 4.8,
            ),
      ),
    ],
    child: Consumer(
      builder: (context, ref, _) {
        final locale = ref.watch(localeControllerProvider);
        return MaterialApp(
          locale: locale,
          localizationsDelegates: const <LocalizationsDelegate<dynamic>>[
            AppLocalizations.delegate,
            GlobalMaterialLocalizations.delegate,
            GlobalWidgetsLocalizations.delegate,
            GlobalCupertinoLocalizations.delegate,
          ],
          supportedLocales: AppLocalizations.supportedLocales,
          home: const WalletPage(),
        );
      },
    ),
  );
}

void main() {
  testWidgets('renders Wallet page with dark card, balance, escrow, and action buttons',
      (WidgetTester tester) async {
    await tester.binding.setSurfaceSize(const Size(800, 1600));
    addTearDown(() => tester.binding.setSurfaceSize(null));

    final walletDs = InMemoryWalletDataSource(
      initialBalances: {'user-1': 1250.0},
      initialEscrows: {'user-1': 300.0},
      initialTransactions: _kDefaultTestTransactions,
    );

    await tester.pumpWidget(_buildWalletHarness(walletDataSource: walletDs));
    await tester.pumpAndSettle();

    // Top Bar
    expect(find.text('Wallet'), findsOneWidget);
    expect(find.byKey(const Key('langBnButton')), findsOneWidget);
    expect(find.byKey(const Key('langEnButton')), findsOneWidget);

    // Dark Card
    expect(find.text('Demo wallet'), findsOneWidget);
    expect(find.text('No real money'), findsOneWidget);
    expect(find.byKey(const Key('walletDemoCreditNotice')), findsOneWidget);
    expect(find.text('Available balance'), findsOneWidget);
    expect(find.text('৳1,250'), findsOneWidget);
    expect(find.text('In escrow'), findsOneWidget);
    expect(find.text('৳300'), findsOneWidget);
    expect(find.byKey(const Key('openTopUpDialogButton')), findsOneWidget);
    expect(find.byKey(const Key('withdrawSimulatedButton')), findsOneWidget);

    // Filter pills
    expect(find.text('All'), findsOneWidget);
    expect(find.text('In'), findsOneWidget);
    expect(find.text('Out'), findsOneWidget);

    // Default Transactions
    expect(find.text('Earning'), findsOneWidget);
    expect(find.text('Escrow hold'), findsOneWidget);
    expect(find.text('Top-up'), findsOneWidget);
    expect(find.text('Refund'), findsOneWidget);
    expect(find.text('Release'), findsOneWidget);
  });

  testWidgets('filter pills correctly filter transactions by In and Out',
      (WidgetTester tester) async {
    await tester.binding.setSurfaceSize(const Size(800, 1600));
    addTearDown(() => tester.binding.setSurfaceSize(null));

    await tester.pumpWidget(_buildWalletHarness());
    await tester.pumpAndSettle();

    // Tap "In" filter: should show incoming credits (Earning, Top-up, Refund) and hide Out (Escrow hold, Release)
    await tester.tap(find.text('In'));
    await tester.pumpAndSettle();

    expect(find.text('Earning'), findsOneWidget);
    expect(find.text('Top-up'), findsOneWidget);
    expect(find.text('Refund'), findsOneWidget);
    expect(find.text('Escrow hold'), findsNothing);
    expect(find.text('Release'), findsNothing);

    // Tap "Out" filter: should show outgoing debits (Escrow hold, Release) and hide In
    await tester.tap(find.text('Out'));
    await tester.pumpAndSettle();

    expect(find.text('Escrow hold'), findsOneWidget);
    expect(find.text('Release'), findsOneWidget);
    expect(find.text('Earning'), findsNothing);
    expect(find.text('Top-up'), findsNothing);
    expect(find.text('Refund'), findsNothing);

    // Tap "All" filter: shows all 5
    await tester.tap(find.text('All'));
    await tester.pumpAndSettle();

    expect(find.text('Earning'), findsOneWidget);
    expect(find.text('Escrow hold'), findsOneWidget);
    expect(find.text('Top-up'), findsOneWidget);
    expect(find.text('Refund'), findsOneWidget);
    expect(find.text('Release'), findsOneWidget);
  });

  testWidgets('tapping Add demo funds opens TopUpDialog and updates balance',
      (WidgetTester tester) async {
    await tester.binding.setSurfaceSize(const Size(800, 1600));
    addTearDown(() => tester.binding.setSurfaceSize(null));

    final walletDs = InMemoryWalletDataSource(
      initialBalances: {'user-1': 1250.0},
    );

    await tester.pumpWidget(_buildWalletHarness(walletDataSource: walletDs));
    await tester.pumpAndSettle();

    expect(find.text('৳1,250'), findsOneWidget);

    await tester.tap(find.byKey(const Key('openTopUpDialogButton')));
    await tester.pumpAndSettle();

    expect(find.byType(TopUpDialog), findsOneWidget);

    await tester.enterText(find.byKey(const Key('topUpAmountField')), '750');
    await tester.pump();

    await tester.tap(find.byKey(const Key('submitTopUpButton')));
    await tester.pumpAndSettle();

    expect(find.byType(TopUpDialog), findsNothing);
    // 1250 + 750 = 2000
    expect(find.text('৳2,000'), findsOneWidget);
  });

  testWidgets('tapping Withdraw simulated opens simulation modal',
      (WidgetTester tester) async {
    await tester.binding.setSurfaceSize(const Size(800, 1600));
    addTearDown(() => tester.binding.setSurfaceSize(null));

    await tester.pumpWidget(_buildWalletHarness());
    await tester.pumpAndSettle();

    await tester.tap(find.byKey(const Key('withdrawSimulatedButton')));
    await tester.pumpAndSettle();

    expect(find.text('Withdrawal (Simulation)'), findsOneWidget);
    expect(find.text('Confirm Simulated Payout'), findsOneWidget);

    await tester.tap(find.text('Confirm Simulated Payout'));
    await tester.pumpAndSettle();

    expect(find.text('Withdrawal (Simulation)'), findsNothing);
    // Balance is deducted from available demo balance
    expect(find.text('৳0'), findsOneWidget);
    expect(find.text('Withdrawal'), findsOneWidget);
    expect(find.text('-৳1,250'), findsOneWidget);
  });

  testWidgets('a refused payout shows the failure instead of reporting success',
      (WidgetTester tester) async {
    final ds = InMemoryWalletDataSource(initialBalances: {'user-1': 50});
    await tester.pumpWidget(_buildWalletHarness(walletDataSource: ds));
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const Key('withdrawSimulatedButton')));
    await tester.pumpAndSettle();

    // Another client spends the balance while the sheet is open.
    await ds.withdraw(userId: 'user-1', amount: 50);
    await tester.tap(find.text('Confirm Simulated Payout'));
    await tester.pumpAndSettle();
    expect(find.textContaining('Insufficient available balance'), findsOneWidget);
    expect(find.text('Simulated withdrawal request recorded.'), findsNothing);
    expect((await ds.getWallet('user-1')).transactions, hasLength(1));
  });

  testWidgets('withdrawal includes fractional credit and is a ledger debit',
      (WidgetTester tester) async {
    final ds = InMemoryWalletDataSource(initialBalances: {'user-1': 12.50});
    await tester.pumpWidget(_buildWalletHarness(walletDataSource: ds));
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const Key('withdrawSimulatedButton')));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Confirm Simulated Payout'));
    await tester.pumpAndSettle();
    expect((await ds.getWallet('user-1')).balance, 0);
    await tester.tap(find.byKey(const Key('walletLedgerButton')));
    await tester.pumpAndSettle();
    expect(
      find.descendant(
        of: find.byType(TransactionHistorySheet),
        matching: find.text('-৳12.5'),
      ),
      findsOneWidget,
    );
  });

  testWidgets('top-up errors are shown and the amount can be corrected',
      (WidgetTester tester) async {
    await tester.pumpWidget(_buildWalletHarness());
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const Key('openTopUpDialogButton')));
    await tester.pumpAndSettle();
    await tester.enterText(find.byKey(const Key('topUpAmountField')), '50001');
    await tester.tap(find.byKey(const Key('submitTopUpButton')));
    await tester.pumpAndSettle();
    expect(find.textContaining('Maximum demo top-up'), findsOneWidget);
    expect(find.widgetWithText(TextField, '50001'), findsOneWidget);
  });

  testWidgets('tapping Ledger history icon in AppBar opens TransactionHistorySheet',
      (WidgetTester tester) async {
    await tester.binding.setSurfaceSize(const Size(800, 1600));
    addTearDown(() => tester.binding.setSurfaceSize(null));

    await tester.pumpWidget(_buildWalletHarness());
    await tester.pumpAndSettle();

    await tester.tap(find.byKey(const Key('walletLedgerButton')));
    await tester.pumpAndSettle();

    expect(find.byType(TransactionHistorySheet), findsOneWidget);
  });
}
