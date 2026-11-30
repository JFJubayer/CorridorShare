import 'package:corridorshare/core/router/app_shell.dart';
import 'package:corridorshare/features/auth/domain/entities/auth_user.dart';
import 'package:corridorshare/features/auth/presentation/providers/auth_providers.dart';
import 'package:corridorshare/features/chats/data/datasources/in_memory_chat_datasource.dart';
import 'package:corridorshare/features/chats/presentation/pages/chats_page.dart';
import 'package:corridorshare/features/chats/presentation/providers/chat_providers.dart';
import 'package:corridorshare/features/home/presentation/pages/home_page.dart';
import 'package:corridorshare/features/my_posts/presentation/pages/my_posts_page.dart';
import 'package:corridorshare/features/offers/data/datasources/in_memory_offer_datasource.dart';
import 'package:corridorshare/features/offers/presentation/providers/offer_providers.dart';
import 'package:corridorshare/features/parcels/data/datasources/in_memory_parcel_datasource.dart';
import 'package:corridorshare/features/parcels/presentation/providers/parcel_providers.dart';
import 'package:corridorshare/features/profile/presentation/pages/profile_page.dart';
import 'package:corridorshare/features/trips/data/datasources/in_memory_trip_datasource.dart';
import 'package:corridorshare/features/trips/presentation/providers/trip_providers.dart';
import 'package:corridorshare/l10n/generated/app_localizations.dart';
import 'package:flutter/material.dart';
import 'package:flutter_localizations/flutter_localizations.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:go_router/go_router.dart';

Widget _buildNavigationHarness() {
  final offerDs = InMemoryOfferDataSource(seed: true);
  final chatDs = InMemoryChatDataSource(offerDataSource: offerDs, seed: true);
  final tripDs = InMemoryTripDataSource(seed: false);
  final parcelDs = InMemoryParcelDataSource(seed: false);

  final router = GoRouter(
    initialLocation: '/home',
    routes: <RouteBase>[
      StatefulShellRoute.indexedStack(
        builder: (context, state, shell) => AppShell(navigationShell: shell),
        branches: <StatefulShellBranch>[
          StatefulShellBranch(
            routes: <RouteBase>[
              GoRoute(
                path: '/home',
                builder: (_, __) => const HomePage(),
              ),
            ],
          ),
          StatefulShellBranch(
            routes: <RouteBase>[
              GoRoute(
                path: '/posts',
                builder: (_, __) => const MyPostsPage(),
              ),
            ],
          ),
          StatefulShellBranch(
            routes: <RouteBase>[
              GoRoute(
                path: '/chats',
                builder: (_, __) => const ChatsPage(),
              ),
            ],
          ),
          StatefulShellBranch(
            routes: <RouteBase>[
              GoRoute(
                path: '/profile',
                builder: (_, __) => const ProfilePage(),
              ),
            ],
          ),
        ],
      ),
    ],
  );

  return ProviderScope(
    overrides: <Override>[
      offerDataSourceProvider.overrideWithValue(offerDs),
      chatDataSourceProvider.overrideWithValue(chatDs),
      tripDataSourceProvider.overrideWithValue(tripDs),
      parcelDataSourceProvider.overrideWithValue(parcelDs),
      currentUserProvider.overrideWithValue(
        const AuthUser(
          id: 'user-1',
          phone: '+880 1711 000000',
          name: 'Tanvir Ahmed',
          verified: true,
          ratingAvg: 4.8,
        ),
      ),
    ],
    child: MaterialApp.router(
      routerConfig: router,
      locale: const Locale('en'),
      localizationsDelegates: const <LocalizationsDelegate<dynamic>>[
        AppLocalizations.delegate,
        GlobalMaterialLocalizations.delegate,
        GlobalWidgetsLocalizations.delegate,
        GlobalCupertinoLocalizations.delegate,
      ],
      supportedLocales: AppLocalizations.supportedLocales,
    ),
  );
}

void main() {
  testWidgets(
      'AppShell has no bottom navbar and top-bar Chat/Home buttons navigate cleanly',
      (WidgetTester tester) async {
    await tester.binding.setSurfaceSize(const Size(800, 1600));
    addTearDown(() => tester.binding.setSurfaceSize(null));

    await tester.pumpWidget(_buildNavigationHarness());
    await tester.pumpAndSettle();

    // Bottom navigation bar is removed.
    expect(find.byType(BottomNavigationBar), findsNothing);
    expect(find.byType(NavigationBar), findsNothing);
    expect(find.byKey(const Key('navTab_home')), findsNothing);

    // Tap top-left chat button on HomePage -> navigates to ChatsPage.
    expect(find.byKey(const Key('homeChatsButton')), findsOneWidget);
    await tester.tap(find.byKey(const Key('homeChatsButton')));
    await tester.pumpAndSettle();
    expect(find.byType(ChatsPage), findsOneWidget);

    // Tap Home button on ChatsPage -> returns to HomePage.
    expect(find.byKey(const Key('navHomeButton')), findsOneWidget);
    await tester.tap(find.byKey(const Key('navHomeButton')));
    await tester.pumpAndSettle();
    expect(find.byType(HomePage), findsOneWidget);

    // Tap top-right profile button on HomePage -> navigates to ProfilePage.
    expect(find.byKey(const Key('homeProfileButton')), findsOneWidget);
    await tester.tap(find.byKey(const Key('homeProfileButton')));
    await tester.pumpAndSettle();
    expect(find.byType(ProfilePage), findsOneWidget);

    // Tap Home button on ProfilePage -> returns to HomePage.
    expect(find.byKey(const Key('navHomeButton')), findsOneWidget);
    await tester.tap(find.byKey(const Key('navHomeButton')));
    await tester.pumpAndSettle();
    expect(find.byType(HomePage), findsOneWidget);
  });
}

