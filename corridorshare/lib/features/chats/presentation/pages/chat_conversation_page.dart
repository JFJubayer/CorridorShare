import 'package:corridorshare/core/router/app_router.dart';
import 'package:corridorshare/core/theme/app_colors.dart';
import 'package:corridorshare/features/auth/presentation/providers/auth_providers.dart';
import 'package:corridorshare/features/chats/domain/entities/chat_conversation.dart';
import 'package:corridorshare/features/chats/domain/entities/chat_ids.dart';
import 'package:corridorshare/features/chats/domain/entities/chat_message.dart';
import 'package:corridorshare/features/chats/presentation/providers/chat_providers.dart';
import 'package:corridorshare/features/offers/domain/entities/offer.dart';
import 'package:corridorshare/features/offers/domain/entities/offer_status.dart';
import 'package:corridorshare/features/offers/presentation/providers/offer_providers.dart';
import 'package:corridorshare/l10n/generated/app_localizations.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';
import 'package:intl/intl.dart';

class ChatConversationPage extends ConsumerStatefulWidget {
  const ChatConversationPage({
    required this.offerId,
    this.counterpartName,
    super.key,
  });

  /// Conversation id: an offer id, or a direct id from [ChatIds.direct].
  final String offerId;

  /// Name to show for a direct chat that has no messages yet.
  final String? counterpartName;

  @override
  ConsumerState<ChatConversationPage> createState() =>
      _ChatConversationPageState();
}

class _ChatConversationPageState extends ConsumerState<ChatConversationPage> {
  final _messageController = TextEditingController();
  final _scrollController = ScrollController();
  ProviderSubscription<AsyncValue<List<ChatConversation>>>? _unreadSub;

  bool get _isDirect =>
      ChatIds.isDirect(widget.offerId) ||
      widget.offerId.startsWith('traveller_') ||
      widget.offerId.startsWith('sender_');

  @override
  void initState() {
    super.initState();
    // While this screen is open, anything that arrives counts as read.
    _unreadSub = ref.listenManual<AsyncValue<List<ChatConversation>>>(
      conversationsProvider,
      (_, next) {
        final hasUnread = next.asData?.value.any(
              (c) => c.offerId == widget.offerId && c.unreadCount > 0,
            ) ??
            false;
        if (hasUnread) {
          ref.read(chatRepositoryProvider).markConversationRead(
                conversationId: widget.offerId,
                userId: _currentUserId,
              );
        }
      },
      fireImmediately: true,
    );
  }

  String get _currentUserId {
    final user = ref.read(currentUserProvider);
    if (user != null && user.id.isNotEmpty) return user.id;
    final offer = ref.read(offerByIdProvider(widget.offerId)).asData?.value;
    return offer?.travellerId ?? 'traveller-1';
  }

  Future<void> _confirmDeleteChat() async {
    final confirmed = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        backgroundColor: AppColors.warmIvory,
        shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(20)),
        title: const Text(
          'Delete chat?',
          style: TextStyle(
            fontWeight: FontWeight.w800,
            color: AppColors.darkCharcoal,
          ),
        ),
        content: const Text(
          'All messages in this conversation will be deleted.',
        ),
        actions: <Widget>[
          TextButton(
            onPressed: () => Navigator.of(ctx).pop(false),
            child: const Text('Cancel'),
          ),
          FilledButton(
            key: const Key('confirmDeleteChatDialogBtn'),
            style: FilledButton.styleFrom(
              backgroundColor: const Color(0xFFD94848),
            ),
            onPressed: () => Navigator.of(ctx).pop(true),
            child: const Text('Delete'),
          ),
        ],
      ),
    );
    if (confirmed == true && mounted) {
      final ok = await ref
          .read(chatSendControllerProvider.notifier)
          .deleteConversation(widget.offerId);
      if (ok && mounted) {
        await Navigator.of(context).maybePop();
      }
    }
  }

  Future<void> _confirmDeleteMessage(String messageId) async {
    final confirmed = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        backgroundColor: AppColors.warmIvory,
        shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(20)),
        title: const Text(
          'Delete message?',
          style: TextStyle(
            fontWeight: FontWeight.w800,
            color: AppColors.darkCharcoal,
          ),
        ),
        actions: <Widget>[
          TextButton(
            onPressed: () => Navigator.of(ctx).pop(false),
            child: const Text('Cancel'),
          ),
          FilledButton(
            style: FilledButton.styleFrom(
              backgroundColor: const Color(0xFFD94848),
            ),
            onPressed: () => Navigator.of(ctx).pop(true),
            child: const Text('Delete'),
          ),
        ],
      ),
    );
    if (confirmed == true && mounted) {
      await ref.read(chatSendControllerProvider.notifier).deleteMessage(
            offerId: widget.offerId,
            messageId: messageId,
          );
    }
  }

  @override
  void dispose() {
    _unreadSub?.close();
    _messageController.dispose();
    _scrollController.dispose();
    super.dispose();
  }

  Future<void> _sendMessage([String? overrideText]) async {
    final text = (overrideText ?? _messageController.text).trim();
    if (text.isEmpty) return;

    if (overrideText == null) {
      _messageController.clear();
    }
    final controller = ref.read(chatSendControllerProvider.notifier);
    final sent = await controller.send(offerId: widget.offerId, text: text);
    if (!mounted) return;
    if (!sent) {
      // Put the text back so nothing the user typed is lost.
      if (overrideText == null && _messageController.text.isEmpty) {
        _messageController.text = text;
      }
      final reason = ref.read(chatSendControllerProvider).errorMessage;
      ScaffoldMessenger.of(context)
        ..hideCurrentSnackBar()
        ..showSnackBar(
          SnackBar(
            key: const Key('chatSendFailedSnackBar'),
            content: Text(
              reason == null || reason.isEmpty
                  ? 'Message not sent. Please try again.'
                  : 'Message not sent. $reason',
            ),
          ),
        );
      return;
    }

    // Scroll to bottom smoothly
    if (_scrollController.hasClients) {
      await Future<void>.delayed(const Duration(milliseconds: 50));
      if (_scrollController.hasClients) {
        await _scrollController.animateTo(
          _scrollController.position.maxScrollExtent + 120,
          duration: const Duration(milliseconds: 300),
          curve: Curves.easeOut,
        );
      }
    }
  }

  Future<void> _showCounterDialog(double currentPrice) async {
    final controller = TextEditingController(
      text: currentPrice.toStringAsFixed(0),
    );
    final l10n = AppLocalizations.of(context);

    final newPrice = await showDialog<double>(
      context: context,
      builder: (context) {
        return AlertDialog(
          backgroundColor: AppColors.warmIvory,
          shape: RoundedRectangleBorder(
            borderRadius: BorderRadius.circular(20),
          ),
          title: Text(
            l10n.counterOffer,
            style: const TextStyle(
              fontWeight: FontWeight.w800,
              color: AppColors.darkCharcoal,
            ),
          ),
          content: TextField(
            key: const Key('counterPriceField'),
            controller: controller,
            keyboardType: const TextInputType.numberWithOptions(decimal: true),
            style: const TextStyle(
              fontSize: 18,
              fontWeight: FontWeight.bold,
              color: AppColors.darkCharcoal,
            ),
            decoration: InputDecoration(
              labelText: l10n.offerPrice,
              prefixText: '৳ ',
              filled: true,
              fillColor: Colors.white,
              border: OutlineInputBorder(
                borderRadius: BorderRadius.circular(12),
              ),
            ),
          ),
          actions: <Widget>[
            TextButton(
              onPressed: () => Navigator.of(context).pop(),
              child: Text(
                l10n.commonCancel,
                style: const TextStyle(color: AppColors.ticketMutedText),
              ),
            ),
            FilledButton(
              key: const Key('submitCounterPriceButton'),
              onPressed: () {
                final parsed = double.tryParse(controller.text.trim());
                if (parsed != null && parsed > 0) {
                  Navigator.of(context).pop(parsed);
                }
              },
              style: FilledButton.styleFrom(
                backgroundColor: AppColors.darkCharcoal,
              ),
              child: Text(l10n.counterOffer),
            ),
          ],
        );
      },
    );

    if (newPrice != null) {
      final offer = ref.read(offerByIdProvider(widget.offerId)).asData?.value;
      String counterBy = _currentUserId;
      if (offer != null) {
        if (_currentUserId == offer.senderId) {
          counterBy = offer.senderId;
        } else if (_currentUserId == offer.travellerId) {
          counterBy = offer.travellerId;
        } else {
          counterBy = (offer.lastCounterBy == offer.senderId)
              ? offer.travellerId
              : offer.senderId;
        }
      }

      await ref.read(offerActionControllerProvider.notifier).counterOffer(
            offerId: widget.offerId,
            newPrice: newPrice,
            counterByUserId: counterBy,
          );

      if (mounted) {
        ref.invalidate(offerByIdProvider(widget.offerId));
      }

      if (_scrollController.hasClients) {
        await Future<void>.delayed(const Duration(milliseconds: 100));
        if (_scrollController.hasClients) {
          await _scrollController.animateTo(
            _scrollController.position.maxScrollExtent + 120,
            duration: const Duration(milliseconds: 300),
            curve: Curves.easeOut,
          );
        }
      }
    }
  }

  void _openDealDetails(dynamic offer) {
    final isSender = offer.senderId == _currentUserId;
    final roleParam = isSender ? 'sender' : 'carrier';
    context.push('${AppRoutes.deals}/${offer.id}?role=$roleParam');
  }

  String _getInitials(String name) {
    if (name.isEmpty) return '?';
    final parts = name.trim().split(' ');
    if (parts.length >= 2) {
      return '${parts[0][0]}${parts[1][0]}'.toUpperCase();
    }
    return name.substring(0, name.length >= 2 ? 2 : 1).toUpperCase();
  }

  @override
  Widget build(BuildContext context) {
    final l10n = AppLocalizations.of(context);
    // A direct chat has no offer behind it, so there is nothing to load.
    final AsyncValue<Offer> offerAsync = _isDirect
        ? const AsyncValue<Offer>.error('direct', StackTrace.empty)
        : ref.watch(offerByIdProvider(widget.offerId));
    final messagesAsync = ref.watch(chatMessagesStreamProvider(widget.offerId));

    // Offer changes made by the other person arrive as a status message.
    ref.listen<AsyncValue<List<ChatMessage>>>(
      chatMessagesStreamProvider(widget.offerId),
      (previous, next) {
        final before = previous?.asData?.value;
        final after = next.asData?.value;
        if (_isDirect || before == null || after == null || after.isEmpty) {
          return;
        }
        final last = after.last;
        final isNew = before.isEmpty || before.last.id != last.id;
        if (isNew && last.senderName == ChatIds.systemSenderName) {
          ref.invalidate(offerByIdProvider(widget.offerId));
        }
      },
    );

    return Scaffold(
      backgroundColor: AppColors.warmIvory,
      appBar: AppBar(
        backgroundColor: AppColors.warmIvory,
        elevation: 0,
        surfaceTintColor: Colors.transparent,
        leading: IconButton(
          icon: const Icon(Icons.arrow_back, color: AppColors.darkCharcoal),
          onPressed: () => context.pop(),
        ),
        titleSpacing: 0,
        title: offerAsync.when(
          data: (offer) {
            final isSender = offer.senderId == _currentUserId;
            final counterpartName =
                isSender ? offer.travellerName : offer.senderName;
            final initials = _getInitials(counterpartName);
            final role = isSender ? 'Traveller' : 'Sender';
            // The offer only carries the traveller's rating and verification.
            final showTravellerInfo = isSender;
            final subtitle = showTravellerInfo && offer.travellerRating > 0
                ? '${offer.travellerRating.toStringAsFixed(1)} · $role'
                : role;

            return Row(
              children: <Widget>[
                Container(
                  width: 38,
                  height: 38,
                  decoration: const BoxDecoration(
                    color: AppColors.limeAccent,
                    shape: BoxShape.circle,
                  ),
                  alignment: Alignment.center,
                  child: Text(
                    initials,
                    style: const TextStyle(
                      fontSize: 15,
                      fontWeight: FontWeight.w900,
                      color: AppColors.darkCharcoal,
                    ),
                  ),
                ),
                const SizedBox(width: 10),
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: <Widget>[
                      Row(
                        children: <Widget>[
                          Flexible(
                            child: Text(
                              counterpartName,
                              style: const TextStyle(
                                fontSize: 16,
                                fontWeight: FontWeight.w800,
                                color: AppColors.darkCharcoal,
                              ),
                              maxLines: 1,
                              overflow: TextOverflow.ellipsis,
                            ),
                          ),
                          if (showTravellerInfo &&
                              offer.isTravellerVerified) ...<Widget>[
                            const SizedBox(width: 4),
                            const Icon(
                              Icons.check_circle_rounded,
                              size: 16,
                              color: Color(0xFF7CB342),
                            ),
                          ],
                        ],
                      ),
                      const SizedBox(height: 1),
                      Row(
                        children: <Widget>[
                          if (showTravellerInfo &&
                              offer.travellerRating > 0) ...<Widget>[
                            const Icon(
                              Icons.star_rounded,
                              size: 14,
                              color: AppColors.ticketMutedText,
                            ),
                            const SizedBox(width: 2),
                          ],
                          Text(
                            subtitle,
                            style: const TextStyle(
                              fontSize: 12,
                              fontWeight: FontWeight.w600,
                              color: AppColors.ticketMutedText,
                            ),
                          ),
                        ],
                      ),
                    ],
                  ),
                ),
              ],
            );
          },
          loading: () => Text(l10n.tabChats),
          error: (_, _) {
            final listed = ref
                .watch(conversationsProvider)
                .asData
                ?.value
                .where((c) => c.offerId == widget.offerId)
                .map((c) => c.counterpartName)
                .firstOrNull;
            final label = _isDirect
                ? (listed ?? widget.counterpartName ?? 'Direct chat')
                : 'Conversation';
            return Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: <Widget>[
                Text(
                  label,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: const TextStyle(
                    fontSize: 16,
                    fontWeight: FontWeight.w800,
                    color: AppColors.darkCharcoal,
                  ),
                ),
                Text(
                  _isDirect ? 'Question before an offer' : 'Offer unavailable',
                  style: const TextStyle(
                    fontSize: 12,
                    fontWeight: FontWeight.w600,
                    color: AppColors.ticketMutedText,
                  ),
                ),
              ],
            );
          },
        ),
        actions: <Widget>[
          PopupMenuButton<String>(
            key: const Key('chatOptionsMenuButton'),
            icon: const Icon(Icons.more_vert, color: AppColors.darkCharcoal),
            onSelected: (value) {
              if (value == 'delete') {
                _confirmDeleteChat();
              }
            },
            itemBuilder: (context) => const <PopupMenuEntry<String>>[
              PopupMenuItem<String>(
                key: Key('deleteChatMenuItem'),
                value: 'delete',
                child: Row(
                  children: <Widget>[
                    Icon(
                      Icons.delete_outline_rounded,
                      color: Color(0xFFD94848),
                      size: 20,
                    ),
                    SizedBox(width: 8),
                    Text(
                      'Delete chat',
                      style: TextStyle(
                        color: Color(0xFFD94848),
                        fontWeight: FontWeight.w700,
                      ),
                    ),
                  ],
                ),
              ),
            ],
          ),
        ],
      ),
      body: SafeArea(
        child: Column(
          children: <Widget>[
            // Pinned Deal Banner & Action Section
            offerAsync.when(
              data: (offer) => _OfferHeaderBanner(
                offer: offer,
                currentUserId: _currentUserId,
                onOpenDeal: () => _openDealDetails(offer),
                onAccept: () async {
                  String? acceptedBy;
                  final currentUid = _currentUserId;
                  if (currentUid == offer.senderId ||
                      currentUid == offer.travellerId) {
                    // Each person can only accept for themselves.
                    acceptedBy = currentUid;
                  } else {
                    if (offer.senderAccepted && !offer.travellerAccepted) {
                      acceptedBy = offer.travellerId;
                    } else if (offer.travellerAccepted && !offer.senderAccepted) {
                      acceptedBy = offer.senderId;
                    } else if (offer.status == OfferStatus.pendingSender) {
                      acceptedBy = offer.senderId;
                    } else {
                      acceptedBy = offer.travellerId;
                    }
                  }

                  await ref
                      .read(offerActionControllerProvider.notifier)
                      .acceptOffer(offer.id, acceptedByUserId: acceptedBy);
                  if (mounted) {
                    ref.invalidate(offerByIdProvider(offer.id));
                  }
                },
                onReject: () async {
                  await ref
                      .read(offerActionControllerProvider.notifier)
                      .rejectOffer(offer.id);
                  if (mounted) {
                    ref.invalidate(offerByIdProvider(offer.id));
                  }
                },
                onCounter: () => _showCounterDialog(offer.price),
                l10n: l10n,
              ),
              loading: () => const SizedBox.shrink(),
              error: (_, _) => const SizedBox.shrink(),
            ),

            // Handover & phone masking safety banner (Part 1.5)
            Container(
              padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 10),
              margin: const EdgeInsets.fromLTRB(16, 8, 16, 4),
              decoration: BoxDecoration(
                color: const Color(0xFFFFFBEA),
                borderRadius: BorderRadius.circular(14),
                border: Border.all(color: const Color(0xFFFDE68A)),
              ),
              child: const Row(
                children: <Widget>[
                  Icon(
                    Icons.shield_outlined,
                    size: 17,
                    color: Color(0xFFB45309),
                  ),
                  SizedBox(width: 8),
                  Expanded(
                    child: Text(
                      'Keep all communication inside CorridorShare. Phone numbers are masked until escrow is funded.',
                      style: TextStyle(
                        fontSize: 12,
                        fontWeight: FontWeight.w600,
                        color: Color(0xFF92400E),
                        height: 1.25,
                      ),
                    ),
                  ),
                ],
              ),
            ),

            // Message Stream List
            Expanded(
              child: messagesAsync.when(
                data: (messages) {
                  if (messages.isEmpty) {
                    return Center(
                      child: Text(
                        l10n.chatEmptyPrompt,
                        style: const TextStyle(
                          fontSize: 14,
                          fontWeight: FontWeight.w600,
                          color: AppColors.ticketMutedText,
                        ),
                      ),
                    );
                  }
                  final isEscrowed = offerAsync.asData?.value.status == OfferStatus.accepted;

                  return ListView.builder(
                    controller: _scrollController,
                    padding: const EdgeInsets.symmetric(
                      horizontal: 16,
                      vertical: 6,
                    ),
                    itemCount: messages.length,
                    itemBuilder: (context, index) {
                      final msg = messages[index];
                      final isSystem =
                          msg.senderId == 'system' || msg.senderName == 'System';
                      final isMine = !isSystem && msg.senderId == _currentUserId;
                      final bubble = _MessageBubble(
                        message: msg,
                        isMine: isMine,
                        isEscrowed: isEscrowed,
                        onLongPress: isMine
                            ? () => _confirmDeleteMessage(msg.id)
                            : null,
                      );
                      final startsNewDay = index == 0 ||
                          !DateUtils.isSameDay(
                            messages[index - 1].createdAt,
                            msg.createdAt,
                          );
                      if (!startsNewDay) return bubble;
                      return Column(
                        children: <Widget>[
                          _DaySeparator(day: msg.createdAt),
                          bubble,
                        ],
                      );
                    },
                  );
                },
                loading: () => const Center(
                  child: CircularProgressIndicator(color: AppColors.darkCharcoal),
                ),
                error: (err, _) => Center(child: Text(err.toString())),
              ),
            ),

            // Quick reply suggestion pills
            _QuickRepliesBar(
              onSelected: (text) => _sendMessage(text),
            ),

            // Bottom Message Input Bar or Closed Negotiation Banner
            offerAsync.maybeWhen(
              data: (offer) {
                final isClosed = offer.status == OfferStatus.rejected ||
                    offer.status == OfferStatus.superseded ||
                    offer.status == OfferStatus.outdated ||
                    offer.status == OfferStatus.closed ||
                    offer.status == OfferStatus.expired;

                if (isClosed) {
                  return Container(
                    padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 14),
                    margin: const EdgeInsets.fromLTRB(16, 8, 16, 12),
                    decoration: BoxDecoration(
                      color: const Color(0xFFF3F4F6),
                      borderRadius: BorderRadius.circular(16),
                      border: Border.all(color: const Color(0xFFE5E7EB)),
                    ),
                    child: const Row(
                      children: <Widget>[
                        Icon(Icons.lock_outline, size: 18, color: Color(0xFF6B7280)),
                        SizedBox(width: 10),
                        Expanded(
                          child: Text(
                            'This negotiation is closed. New messages cannot be sent.',
                            style: TextStyle(
                              fontSize: 13,
                              fontWeight: FontWeight.w600,
                              color: Color(0xFF4B5563),
                            ),
                          ),
                        ),
                      ],
                    ),
                  );
                }

                final isSender = offer.senderId == _currentUserId;
                final counterpartName =
                    isSender ? offer.travellerName : offer.senderName;
                final firstName = counterpartName.split(' ').first;
                return _MessageInputBar(
                  controller: _messageController,
                  onSend: () => _sendMessage(),
                  hintText: 'Message $firstName',
                );
              },
              orElse: () => _MessageInputBar(
                controller: _messageController,
                onSend: () => _sendMessage(),
                hintText: l10n.chatInputHint,
              ),
            ),
          ],
        ),
      ),
    );
  }
}

class _OfferHeaderBanner extends StatelessWidget {
  const _OfferHeaderBanner({
    required this.offer,
    required this.currentUserId,
    required this.onOpenDeal,
    required this.onAccept,
    required this.onReject,
    required this.onCounter,
    required this.l10n,
  });

  final dynamic offer;
  final String currentUserId;
  final VoidCallback onOpenDeal;
  final VoidCallback onAccept;
  final VoidCallback onReject;
  final VoidCallback onCounter;
  final AppLocalizations l10n;

  /// Whether the signed-in user has already accepted the current price.
  bool get _hasAccepted =>
      (currentUserId == offer.senderId && offer.senderAccepted == true) ||
      (currentUserId == offer.travellerId && offer.travellerAccepted == true);

  String get _counterpartFirstName {
    final String name = currentUserId == offer.senderId
        ? offer.travellerName as String
        : offer.senderName as String;
    return name.trim().split(' ').first;
  }

  @override
  Widget build(BuildContext context) {
    final status = offer.status is OfferStatus
        ? offer.status as OfferStatus
        : OfferStatus.values.firstWhere(
            (e) => e.name == offer.status.toString(),
            orElse: () => OfferStatus.pendingTraveller,
          );

    final isMyTurn = (status == OfferStatus.pendingTraveller &&
            offer.travellerId == currentUserId) ||
        (status == OfferStatus.pendingSender &&
            offer.senderId == currentUserId);

    final isAccepted = status == OfferStatus.accepted ||
        (offer.senderAccepted && offer.travellerAccepted);

    String statusText;
    Color statusColor;
    if (isAccepted) {
      statusText = 'Deal Agreed!';
      statusColor = AppColors.darkCharcoal;
    } else if (status.isTerminal) {
      statusText = status == OfferStatus.rejected ? 'Rejected' : 'Cancelled';
      statusColor = AppColors.danger;
    } else if (offer.senderAccepted && !offer.travellerAccepted) {
      statusText = 'Sender accepted · Awaiting traveller';
      statusColor = AppColors.warning;
    } else if (offer.travellerAccepted && !offer.senderAccepted) {
      statusText = 'Traveller accepted · Awaiting sender';
      statusColor = AppColors.warning;
    } else {
      statusText = isMyTurn ? l10n.offerStatusPendingYou : l10n.offerStatusPendingOther;
      statusColor = isMyTurn ? AppColors.warning : AppColors.ticketMutedText;
    }

    return Padding(
      padding: const EdgeInsets.fromLTRB(16, 6, 16, 6),
      child: Column(
        children: <Widget>[
          // Pinned Deal Card
          Container(
            padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 14),
            decoration: BoxDecoration(
              color: Colors.white,
              borderRadius: BorderRadius.circular(20),
              border: Border.all(color: AppColors.cardBorder, width: 1.2),
            ),
            child: Row(
              children: <Widget>[
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: <Widget>[
                      Row(
                        children: <Widget>[
                          Flexible(
                            child: Text(
                              offer.parcelTitle,
                              style: const TextStyle(
                                fontSize: 15,
                                fontWeight: FontWeight.w800,
                                color: AppColors.darkCharcoal,
                              ),
                              maxLines: 1,
                              overflow: TextOverflow.ellipsis,
                            ),
                          ),
                          const Text(
                            ' · ',
                            style: TextStyle(
                              fontSize: 15,
                              fontWeight: FontWeight.w800,
                              color: AppColors.darkCharcoal,
                            ),
                          ),
                          Flexible(
                            child: Text(
                              '${offer.fromDistrict} → ${offer.toDistrict}',
                              style: const TextStyle(
                                fontSize: 14,
                                fontWeight: FontWeight.w700,
                                color: AppColors.darkCharcoal,
                              ),
                              maxLines: 1,
                              overflow: TextOverflow.ellipsis,
                            ),
                          ),
                        ],
                      ),
                      const SizedBox(height: 4),
                      Wrap(
                        crossAxisAlignment: WrapCrossAlignment.center,
                        children: <Widget>[
                          const Text(
                            'Sat 24 Oct · ',
                            style: TextStyle(
                              fontSize: 12.5,
                              fontWeight: FontWeight.w500,
                              color: AppColors.ticketMutedText,
                            ),
                          ),
                          Text(
                            '৳ ${offer.price.toStringAsFixed(0)}',
                            style: const TextStyle(
                              fontSize: 13,
                              fontWeight: FontWeight.w800,
                              color: AppColors.darkCharcoal,
                            ),
                          ),
                          const Text(
                            ' in escrow · ',
                            style: TextStyle(
                              fontSize: 12.5,
                              fontWeight: FontWeight.w500,
                              color: AppColors.ticketMutedText,
                            ),
                          ),
                          Text(
                            statusText,
                            style: TextStyle(
                              fontSize: 12.5,
                              fontWeight: FontWeight.w800,
                              color: statusColor,
                            ),
                          ),
                        ],
                      ),
                    ],
                  ),
                ),
                const SizedBox(width: 8),
                GestureDetector(
                  onTap: onOpenDeal,
                  child: Container(
                    padding: const EdgeInsets.symmetric(
                      horizontal: 16,
                      vertical: 10,
                    ),
                    decoration: BoxDecoration(
                      color: AppColors.darkCharcoal,
                      borderRadius: BorderRadius.circular(20),
                    ),
                    child: const Text(
                      'Open deal',
                      style: TextStyle(
                        fontSize: 13,
                        fontWeight: FontWeight.w800,
                        color: Colors.white,
                      ),
                    ),
                  ),
                ),
              ],
            ),
          ),

          // Offer Accepted / Escrow status pill
          if (isAccepted) ...<Widget>[
            const SizedBox(height: 10),
            Container(
              padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 7),
              decoration: BoxDecoration(
                color: AppColors.bannerBg,
                borderRadius: BorderRadius.circular(18),
              ),
              child: Text(
                'Deal agreed · ৳${offer.price.toStringAsFixed(0)} held in Demo wallet',
                style: const TextStyle(
                  fontSize: 12.5,
                  fontWeight: FontWeight.w700,
                  color: AppColors.darkCharcoal,
                ),
              ),
            ),
          ] else if (offer.senderAccepted && !offer.travellerAccepted) ...<Widget>[
            const SizedBox(height: 10),
            Container(
              padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 7),
              decoration: BoxDecoration(
                color: const Color(0xFFFFF3CD),
                borderRadius: BorderRadius.circular(18),
                border: Border.all(color: const Color(0xFFFFEEBA)),
              ),
              child: const Text(
                'Sender accepted · Waiting for traveller confirmation',
                style: TextStyle(
                  fontSize: 12.5,
                  fontWeight: FontWeight.w700,
                  color: Color(0xFF856404),
                ),
              ),
            ),
          ] else if (offer.travellerAccepted && !offer.senderAccepted) ...<Widget>[
            const SizedBox(height: 10),
            Container(
              padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 7),
              decoration: BoxDecoration(
                color: const Color(0xFFFFF3CD),
                borderRadius: BorderRadius.circular(18),
                border: Border.all(color: const Color(0xFFFFEEBA)),
              ),
              child: const Text(
                'Traveller accepted · Waiting for sender confirmation',
                style: TextStyle(
                  fontSize: 12.5,
                  fontWeight: FontWeight.w700,
                  color: Color(0xFF856404),
                ),
              ),
            ),
          ],

          // Negotiation actions if pending & not terminal
          if (!status.isTerminal && !isAccepted) ...<Widget>[
            const SizedBox(height: 10),
            Row(
              children: <Widget>[
                Expanded(
                  child: FilledButton.icon(
                    key: const Key('acceptOfferButton'),
                    onPressed: _hasAccepted ? null : onAccept,
                    icon: Icon(
                      _hasAccepted ? Icons.hourglass_top : Icons.check,
                      size: 16,
                    ),
                    label: Text(
                      _hasAccepted
                          ? 'Waiting for $_counterpartFirstName'
                          : (offer.senderAccepted || offer.travellerAccepted
                              ? 'Confirm Deal'
                              : l10n.acceptOffer),
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                    ),
                    style: FilledButton.styleFrom(
                      backgroundColor: AppColors.darkCharcoal,
                      foregroundColor: AppColors.limeAccent,
                      shape: RoundedRectangleBorder(
                        borderRadius: BorderRadius.circular(14),
                      ),
                      padding: const EdgeInsets.symmetric(vertical: 10),
                    ),
                  ),
                ),
                const SizedBox(width: 8),
                Expanded(
                  child: OutlinedButton.icon(
                    key: const Key('counterOfferButton'),
                    onPressed: onCounter,
                    icon: const Icon(Icons.swap_horiz, size: 16),
                    label: Text(l10n.counterOffer),
                    style: OutlinedButton.styleFrom(
                      foregroundColor: AppColors.darkCharcoal,
                      side: const BorderSide(color: AppColors.cardBorder),
                      shape: RoundedRectangleBorder(
                        borderRadius: BorderRadius.circular(14),
                      ),
                      padding: const EdgeInsets.symmetric(vertical: 10),
                    ),
                  ),
                ),
                const SizedBox(width: 8),
                IconButton.outlined(
                  key: const Key('rejectOfferButton'),
                  onPressed: onReject,
                  icon: const Icon(Icons.close, color: AppColors.danger),
                  tooltip: l10n.rejectOffer,
                  style: IconButton.styleFrom(
                    side: const BorderSide(color: AppColors.cardBorder),
                    shape: RoundedRectangleBorder(
                      borderRadius: BorderRadius.circular(14),
                    ),
                  ),
                ),
              ],
            ),
          ],
        ],
      ),
    );
  }
}

class _MessageBubble extends StatelessWidget {
  const _MessageBubble({
    required this.message,
    required this.isMine,
    this.isEscrowed = false,
    this.onLongPress,
  });

  final dynamic message;
  final bool isMine;
  final bool isEscrowed;
  final VoidCallback? onLongPress;

  static String _maskPhone(String text, bool isEscrowed) {
    if (isEscrowed) return text;
    final regex = RegExp(r'(\+?880\s?1[3-9]\d{2}|\b01[3-9]\d{2})[\s\-]?(\d{3})[\s\-]?(\d{3})');
    return text.replaceAllMapped(regex, (m) {
      final prefix = m.group(1) ?? '';
      final lastPart = m.group(3) ?? '';
      return '$prefix****$lastPart';
    });
  }

  @override
  Widget build(BuildContext context) {
    if (message.senderId == 'system' || message.senderName == 'System') {
      return Center(
        child: Container(
          margin: const EdgeInsets.symmetric(vertical: 8, horizontal: 16),
          padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 8),
          decoration: BoxDecoration(
            color: const Color(0xFFEBE8DC),
            borderRadius: BorderRadius.circular(16),
            border: Border.all(color: const Color(0xFFDDD9CB)),
          ),
          child: Row(
            mainAxisSize: MainAxisSize.min,
            children: <Widget>[
              const Icon(
                Icons.info_outline_rounded,
                size: 15,
                color: Color(0xFF5A6357),
              ),
              const SizedBox(width: 8),
              Flexible(
                child: Text(
                  message.text as String,
                  textAlign: TextAlign.center,
                  style: const TextStyle(
                    fontSize: 12.5,
                    fontWeight: FontWeight.w700,
                    color: Color(0xFF333B31),
                  ),
                ),
              ),
            ],
          ),
        ),
      );
    }

    final timeFormat = DateFormat('h:mm a');
    final formattedTime = timeFormat.format(message.createdAt as DateTime).toLowerCase();

    return Align(
      alignment: isMine ? Alignment.centerRight : Alignment.centerLeft,
      child: GestureDetector(
        onLongPress: onLongPress,
        child: Container(
        margin: const EdgeInsets.symmetric(vertical: 4),
        padding: const EdgeInsets.fromLTRB(16, 12, 16, 10),
        constraints: BoxConstraints(
          maxWidth: MediaQuery.of(context).size.width * 0.76,
        ),
        decoration: BoxDecoration(
          color: isMine ? AppColors.darkCharcoal : Colors.white,
          borderRadius: BorderRadius.only(
            topLeft: const Radius.circular(20),
            topRight: const Radius.circular(20),
            bottomLeft: Radius.circular(isMine ? 20 : 4),
            bottomRight: Radius.circular(isMine ? 4 : 20),
          ),
          border: isMine ? null : Border.all(color: AppColors.cardBorder, width: 1.0),
        ),
        child: Column(
          crossAxisAlignment:
              isMine ? CrossAxisAlignment.end : CrossAxisAlignment.start,
          children: <Widget>[
            Text(
              _maskPhone(message.text as String, isEscrowed),
              style: TextStyle(
                color: isMine ? Colors.white : AppColors.darkCharcoal,
                fontSize: 15,
                fontWeight: FontWeight.w500,
                height: 1.3,
              ),
            ),
            const SizedBox(height: 4),
            Row(
              mainAxisSize: MainAxisSize.min,
              children: <Widget>[
                Text(
                  formattedTime,
                  style: TextStyle(
                    color: isMine ? Colors.white70 : AppColors.ticketMutedText,
                    fontSize: 11,
                    fontWeight: FontWeight.w600,
                  ),
                ),
                if (isMine) ...<Widget>[
                  const SizedBox(width: 4),
                  const Icon(
                    Icons.done_rounded,
                    size: 14,
                    color: AppColors.limeAccent,
                  ),
                ],
              ],
            ),
          ],
        ),
      ),
      ),
    );
  }
}

class _DaySeparator extends StatelessWidget {
  const _DaySeparator({required this.day});

  final DateTime day;

  @override
  Widget build(BuildContext context) {
    final now = DateTime.now();
    final String label;
    if (DateUtils.isSameDay(day, now)) {
      label = 'TODAY';
    } else if (DateUtils.isSameDay(day, now.subtract(const Duration(days: 1)))) {
      label = 'YESTERDAY';
    } else {
      label = DateFormat('d MMM yyyy').format(day).toUpperCase();
    }
    return Padding(
      padding: const EdgeInsets.symmetric(vertical: 8),
      child: Text(
        label,
        style: const TextStyle(
          fontSize: 11,
          fontWeight: FontWeight.w800,
          letterSpacing: 0.8,
          color: AppColors.ticketMutedText,
        ),
      ),
    );
  }
}

class _QuickRepliesBar extends StatelessWidget {
  const _QuickRepliesBar({required this.onSelected});

  final ValueChanged<String> onSelected;

  @override
  Widget build(BuildContext context) {
    const replies = <String>[
      'Thanks!',
      'Share pickup point',
      "I'm here",
    ];

    return SingleChildScrollView(
      scrollDirection: Axis.horizontal,
      padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 8),
      child: Row(
        children: replies.map((text) {
          return Padding(
            padding: const EdgeInsets.only(right: 8),
            child: GestureDetector(
              onTap: () => onSelected(text),
              child: Container(
                padding: const EdgeInsets.symmetric(
                  horizontal: 16,
                  vertical: 8,
                ),
                decoration: BoxDecoration(
                  color: AppColors.pillInactive,
                  borderRadius: BorderRadius.circular(20),
                ),
                child: Text(
                  text,
                  style: const TextStyle(
                    fontSize: 13,
                    fontWeight: FontWeight.w700,
                    color: AppColors.darkCharcoal,
                  ),
                ),
              ),
            ),
          );
        }).toList(),
      ),
    );
  }
}

class _MessageInputBar extends StatelessWidget {
  const _MessageInputBar({
    required this.controller,
    required this.onSend,
    required this.hintText,
  });

  final TextEditingController controller;
  final VoidCallback onSend;
  final String hintText;

  @override
  Widget build(BuildContext context) {
    return Container(
      padding: const EdgeInsets.fromLTRB(16, 6, 16, 12),
      color: AppColors.warmIvory,
      child: Row(
        children: <Widget>[
          // Input pill
          Expanded(
            child: Container(
              decoration: BoxDecoration(
                color: const Color(0xFFF0EEE4),
                borderRadius: BorderRadius.circular(26),
                border: Border.all(color: AppColors.cardBorder, width: 1.2),
              ),
              child: TextField(
                key: const Key('chatInputField'),
                controller: controller,
                cursorColor: AppColors.darkCharcoal,
                style: const TextStyle(
                  fontSize: 15,
                  color: AppColors.darkCharcoal,
                ),
                decoration: InputDecoration(
                  hintText: hintText,
                  hintStyle: const TextStyle(
                    fontSize: 15,
                    color: AppColors.ticketMutedText,
                    fontWeight: FontWeight.w500,
                  ),
                  border: InputBorder.none,
                  filled: false,
                  fillColor: Colors.transparent,
                  contentPadding: const EdgeInsets.symmetric(
                    horizontal: 18,
                    vertical: 12,
                  ),
                ),
                onSubmitted: (_) => onSend(),
              ),
            ),
          ),
          const SizedBox(width: 10),

          // Send button
          GestureDetector(
            key: const Key('chatSendButton'),
            onTap: onSend,
            child: Container(
              width: 46,
              height: 46,
              decoration: const BoxDecoration(
                color: AppColors.limeAccent,
                shape: BoxShape.circle,
              ),
              child: const Center(
                child: Icon(
                  Icons.send_rounded,
                  size: 20,
                  color: AppColors.darkCharcoal,
                ),
              ),
            ),
          ),
        ],
      ),
    );
  }
}
