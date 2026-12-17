import 'package:corridorshare/core/errors/failure.dart';
import 'package:corridorshare/features/auth/domain/entities/auth_user.dart';
import 'package:corridorshare/features/auth/presentation/providers/auth_providers.dart';
import 'package:corridorshare/features/chats/data/datasources/in_memory_chat_datasource.dart';
import 'package:corridorshare/features/chats/data/models/chat_message_dto.dart';
import 'package:corridorshare/features/chats/domain/entities/chat_ids.dart';
import 'package:corridorshare/features/chats/presentation/pages/chat_conversation_page.dart';
import 'package:corridorshare/features/chats/presentation/providers/chat_providers.dart';
import 'package:corridorshare/features/offers/data/datasources/in_memory_offer_datasource.dart';
import 'package:corridorshare/features/offers/presentation/providers/offer_providers.dart';
import 'package:corridorshare/l10n/generated/app_localizations.dart';
import 'package:flutter/material.dart';
import 'package:flutter_localizations/flutter_localizations.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
class _OfflineChatDataSource extends InMemoryChatDataSource {
  _OfflineChatDataSource({required super.offerDataSource});

  @override
  Future<ChatMessageDto> sendMessage(ChatMessageDto message) {
    throw const NetworkFailure('No connection.');
  }
}

Widget _buildHarness({
  required String offerId,
  String? counterpartName,
  bool offline = false,
  String userId = 'traveller-1',
}) {
  final offerDs = InMemoryOfferDataSource(seed: true);
  final chatDs = offline
      ? _OfflineChatDataSource(offerDataSource: offerDs)
      : InMemoryChatDataSource(offerDataSource: offerDs, seed: true);
  return ProviderScope(
    overrides: <Override>[
      offerDataSourceProvider.overrideWithValue(offerDs),
      chatDataSourceProvider.overrideWithValue(chatDs),
      currentUserProvider.overrideWithValue(
        AuthUser(
          id: userId,
          phone: '+8801700000000',
          name: 'Rafiqul Islam',
          verified: true,
          ratingAvg: 4.9,
        ),
      ),
    ],
    child: MaterialApp(
      locale: const Locale('en'),
      localizationsDelegates: const <LocalizationsDelegate<dynamic>>[
        AppLocalizations.delegate,
        GlobalMaterialLocalizations.delegate,
        GlobalWidgetsLocalizations.delegate,
        GlobalCupertinoLocalizations.delegate,
      ],
      supportedLocales: AppLocalizations.supportedLocales,
      home: ChatConversationPage(
        offerId: offerId,
        counterpartName: counterpartName,
      ),
    ),
  );
}

void main() {
  testWidgets('renders conversation header, offer banner, and message stream',
      (WidgetTester tester) async {
    await tester.binding.setSurfaceSize(const Size(800, 1600));
    addTearDown(() => tester.binding.setSurfaceSize(null));

    await tester.pumpWidget(_buildHarness(offerId: 'offer-1'));
    await tester.pumpAndSettle();

    // Verify counterpart name and corridor
    expect(find.text('Tanvir Ahmed'), findsOneWidget);
    expect(find.text('Dhaka → Chattogram'), findsOneWidget);

    // Verify offer banner
    expect(find.text('Original Academic Transcripts'), findsOneWidget);
    expect(find.text('৳450'), findsOneWidget);
    expect(find.text('Open deal'), findsNothing);
    expect(find.byKey(const Key('acceptOfferButton')), findsOneWidget);
    expect(find.byKey(const Key('counterOfferButton')), findsOneWidget);
    expect(find.byKey(const Key('rejectOfferButton')), findsOneWidget);

    // Verify seed messages rendered
    expect(
      find.text('Hello! I saw you are travelling from Dhaka to Chattogram by train.'),
      findsOneWidget,
    );
  });

  testWidgets('sends new chat message and updates stream view',
      (WidgetTester tester) async {
    await tester.binding.setSurfaceSize(const Size(800, 1600));
    addTearDown(() => tester.binding.setSurfaceSize(null));

    await tester.pumpWidget(_buildHarness(offerId: 'offer-1'));
    await tester.pumpAndSettle();

    // Type a message
    await tester.enterText(
      find.byKey(const Key('chatInputField')),
      'I can meet you right outside Dhaka airport station.',
    );
    await tester.pump();

    // Send
    await tester.tap(find.byKey(const Key('chatSendButton')));
    await tester.pumpAndSettle();

    // Verify new message bubble is rendered
    expect(
      find.text('I can meet you right outside Dhaka airport station.'),
      findsOneWidget,
    );
  });

  testWidgets('accepting offer updates status banner to accepted',
      (WidgetTester tester) async {
    await tester.binding.setSurfaceSize(const Size(800, 1600));
    addTearDown(() => tester.binding.setSurfaceSize(null));

    await tester.pumpWidget(_buildHarness(offerId: 'offer-1'));
    await tester.pumpAndSettle();

    // Tap Accept button
    await tester.tap(find.byKey(const Key('acceptOfferButton')));
    await tester.pumpAndSettle();

    // Verify accepted status
    expect(find.text('Deal Agreed!'), findsOneWidget);
    expect(find.text('Open deal'), findsOneWidget);
    // Action buttons should now disappear since offer is terminal
    expect(find.byKey(const Key('acceptOfferButton')), findsNothing);
    // Verify system message is in chat stream
    expect(
      find.textContaining('Both sender and traveller have accepted the offer of ৳450'),
      findsOneWidget,
    );
  });

  testWidgets(
      'submitting a counter offer generates a default system message in chat with who and how much',
      (WidgetTester tester) async {
    await tester.binding.setSurfaceSize(const Size(800, 1600));
    addTearDown(() => tester.binding.setSurfaceSize(null));

    await tester.pumpWidget(_buildHarness(offerId: 'offer-1'));
    await tester.pumpAndSettle();

    // Tap Counter offer button
    await tester.tap(find.byKey(const Key('counterOfferButton')));
    await tester.pumpAndSettle();

    // Verify counter dialog opens
    expect(find.byKey(const Key('counterPriceField')), findsOneWidget);

    // Enter counter price
    await tester.enterText(find.byKey(const Key('counterPriceField')), '520');
    await tester.pump();

    // Submit counter offer
    await tester.tap(find.byKey(const Key('submitCounterPriceButton')));
    await tester.pumpAndSettle();

    // Verify the system message is displayed in the chat message stream
    expect(
      find.textContaining('countered with an offer of ৳520'),
      findsOneWidget,
    );
    expect(find.byIcon(Icons.info_outline_rounded), findsOneWidget);
  });

  testWidgets('someone who already accepted waits instead of accepting again',
      (WidgetTester tester) async {
    await tester.binding.setSurfaceSize(const Size(800, 1600));
    addTearDown(() => tester.binding.setSurfaceSize(null));

    // offer-1 was proposed (and so already accepted) by sender-1.
    await tester.pumpWidget(
      _buildHarness(offerId: 'offer-1', userId: 'sender-1'),
    );
    await tester.pumpAndSettle();

    expect(find.text('Waiting for Rafiqul'), findsOneWidget);
    final accept = tester.widget<FilledButton>(
      find.byKey(const Key('acceptOfferButton')),
    );
    expect(accept.onPressed, isNull);
  });

  testWidgets('a message that could not be sent is reported and kept',
      (WidgetTester tester) async {
    await tester.binding.setSurfaceSize(const Size(800, 1600));
    addTearDown(() => tester.binding.setSurfaceSize(null));

    await tester.pumpWidget(_buildHarness(offerId: 'offer-1', offline: true));
    await tester.pumpAndSettle();

    await tester.enterText(
      find.byKey(const Key('chatInputField')),
      'Are you still travelling on Friday?',
    );
    await tester.tap(find.byKey(const Key('chatSendButton')));
    await tester.pumpAndSettle();

    expect(find.byKey(const Key('chatSendFailedSnackBar')), findsOneWidget);
    expect(find.text('Message not sent. No connection.'), findsOneWidget);
    // The draft is restored so the user can retry without retyping.
    expect(
      find.widgetWithText(TextField, 'Are you still travelling on Friday?'),
      findsOneWidget,
    );
  });

  testWidgets('supports pre-deal chat without an offer and deleting chat',
      (WidgetTester tester) async {
    await tester.binding.setSurfaceSize(const Size(800, 1600));
    addTearDown(() => tester.binding.setSurfaceSize(null));

    await tester.pumpWidget(
      _buildHarness(
        offerId: ChatIds.direct('traveller-1', 'trav-99'),
        counterpartName: 'Karim Ullah',
      ),
    );
    await tester.pumpAndSettle();

    expect(find.text('Karim Ullah'), findsOneWidget);
    expect(find.text('Question before an offer'), findsOneWidget);

    await tester.enterText(
      find.byKey(const Key('chatInputField')),
      'Hello before making an offer!',
    );
    await tester.pump();
    await tester.tap(find.byKey(const Key('chatSendButton')));
    await tester.pumpAndSettle();

    expect(find.text('Hello before making an offer!'), findsOneWidget);

    // Open menu and delete chat
    await tester.tap(find.byKey(const Key('chatOptionsMenuButton')));
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const Key('deleteChatMenuItem')));
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const Key('confirmDeleteChatDialogBtn')));
    await tester.pumpAndSettle();
  });
}

