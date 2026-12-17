import 'package:corridorshare/core/errors/failure.dart';
import 'package:corridorshare/core/media/network_photo_thumbnail.dart';
import 'package:corridorshare/core/router/app_router.dart';
import 'package:corridorshare/features/auth/presentation/providers/auth_providers.dart';
import 'package:corridorshare/features/delivery/domain/entities/delivery.dart';
import 'package:corridorshare/features/delivery/domain/entities/delivery_status.dart';
import 'package:corridorshare/features/delivery/presentation/providers/delivery_providers.dart';
import 'package:corridorshare/features/delivery/presentation/widgets/pickup_handover_sheet.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';
import 'package:intl/intl.dart';

/// Deal Status / Deals Page driven by the real [Delivery] lifecycle between
/// sender and traveller (matched -> inTransit -> delivered / disputed / cancelled).
class DealsPage extends ConsumerStatefulWidget {
  const DealsPage({
    this.dealId,
    this.initialRole,
    super.key,
  });

  final String? dealId;

  /// Optional 'carrier' or 'sender' initial view override.
  final String? initialRole;

  @override
  ConsumerState<DealsPage> createState() => _DealsPageState();
}

class _DealsPageState extends ConsumerState<DealsPage> {
  // Handover code inputs
  final List<TextEditingController> _codeControllers = List.generate(
    4,
    (_) => TextEditingController(),
  );
  final List<FocusNode> _focusNodes = List.generate(
    4,
    (_) => FocusNode(),
  );

  int _focusedIndex = 0;
  String? _errorMessage;
  String? _selectedDealId;
  String? _selectedRoleTab;

  @override
  void initState() {
    super.initState();
    for (int i = 0; i < 4; i++) {
      final index = i;
      _focusNodes[index].addListener(() {
        if (_focusNodes[index].hasFocus && mounted) {
          setState(() {
            _focusedIndex = index;
          });
        }
      });
    }
  }

  @override
  void dispose() {
    for (final controller in _codeControllers) {
      controller.dispose();
    }
    for (final node in _focusNodes) {
      node.dispose();
    }
    super.dispose();
  }

  void _onDigitChanged(int index, String value) {
    setState(() {
      _errorMessage = null;
    });

    if (value.isNotEmpty) {
      if (value.length > 1) {
        _codeControllers[index].text = value.substring(value.length - 1);
        _codeControllers[index].selection =
            const TextSelection.collapsed(offset: 1);
      }
      if (index < 3) {
        _focusNodes[index + 1].requestFocus();
      } else {
        _focusNodes[index].unfocus();
      }
    }
  }

  void _handleBackspace(int index) {
    if (_codeControllers[index].text.isEmpty && index > 0) {
      _focusNodes[index - 1].requestFocus();
    }
  }

  /// Pickup needs a photo of the parcel as proof, so it is confirmed in the
  /// pickup sheet, which reports its own errors and closes with `true` once
  /// the pickup is recorded.
  Future<void> _confirmPickup(Delivery delivery) async {
    setState(() => _errorMessage = null);

    final confirmed = await showModalBottomSheet<bool>(
      context: context,
      isScrollControlled: true,
      builder: (context) => PickupHandoverSheet(delivery: delivery),
    );

    if (!mounted) return;

    if (confirmed ?? false) {
      await HapticFeedback.mediumImpact();
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          content: const Row(
            children: <Widget>[
              Icon(Icons.check_circle, color: Color(0xFFCFE02C)),
              SizedBox(width: 10),
              Expanded(
                child: Text(
                  'Pickup confirmed! Parcel is now in transit.',
                  style: TextStyle(fontWeight: FontWeight.w600),
                ),
              ),
            ],
          ),
          backgroundColor: const Color(0xFF16211A),
          behavior: SnackBarBehavior.floating,
          shape:
              RoundedRectangleBorder(borderRadius: BorderRadius.circular(14)),
          duration: const Duration(seconds: 3),
        ),
      );
    }
  }

  Future<void> _confirmDelivery(Delivery delivery) async {
    final enteredCode = _codeControllers.map((c) => c.text).join();
    if (enteredCode.length < 4) {
      setState(() {
        _errorMessage = 'Please enter all 4 digits of the handover code.';
      });
      return;
    }

    setState(() => _errorMessage = null);

    final ok = await ref
        .read(deliveryActionControllerProvider.notifier)
        .verifyDelivery(
          deliveryId: delivery.id,
          inputPin: enteredCode,
        );

    if (!mounted) return;

    if (ok) {
      await HapticFeedback.mediumImpact();
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          content: const Row(
            children: <Widget>[
              Icon(Icons.check_circle, color: Color(0xFFCFE02C)),
              SizedBox(width: 10),
              Expanded(
                child: Text(
                  'Delivery verified! Escrow released.',
                  style: TextStyle(fontWeight: FontWeight.w600),
                ),
              ),
            ],
          ),
          backgroundColor: const Color(0xFF16211A),
          behavior: SnackBarBehavior.floating,
          shape:
              RoundedRectangleBorder(borderRadius: BorderRadius.circular(14)),
          duration: const Duration(seconds: 3),
        ),
      );
    } else {
      final err = ref.read(deliveryActionControllerProvider).error;
      setState(() {
        _errorMessage = err is Failure
            ? err.message
            : 'Incorrect handover code. Please check with the sender.';
      });
    }
  }

  void _openChat(Delivery delivery) {
    try {
      context.push('${AppRoutes.chats}/${delivery.id}');
    } catch (_) {
      context.push(AppRoutes.chats);
    }
  }

  void _showReportProblemSheet(Delivery delivery, String reporterId) {
    showModalBottomSheet<void>(
      context: context,
      isScrollControlled: true,
      backgroundColor: Colors.transparent,
      builder: (ctx) => _ReportProblemBottomSheet(
        deliveryId: delivery.id,
        reporterId: reporterId,
      ),
    );
  }

  static String _initials(String name) {
    final parts = name.trim().split(' ').where((p) => p.isNotEmpty).toList();
    if (parts.length >= 2) {
      return '${parts[0][0]}${parts[1][0]}'.toUpperCase();
    } else if (parts.isNotEmpty && parts[0].isNotEmpty) {
      return parts[0].substring(0, parts[0].length >= 2 ? 2 : 1).toUpperCase();
    }
    return '?';
  }

  int _timelineStepForStatus(DeliveryStatus status) {
    switch (status) {
      case DeliveryStatus.matched:
        return 2;
      case DeliveryStatus.inTransit:
        return 3;
      case DeliveryStatus.delivered:
        return 5;
      case DeliveryStatus.disputed:
      case DeliveryStatus.cancelled:
        return 2;
    }
  }

  @override
  Widget build(BuildContext context) {
    const bgWarmIvory = Color(0xFFF6F4EB);
    const darkCharcoal = Color(0xFF16211A);

    final currentUser = ref.watch(currentUserProvider);
    final actionState = ref.watch(deliveryActionControllerProvider);
    final isSubmitting = actionState.isLoading;

    // Resolve Delivery when a specific dealId is passed or selected
    final activeDealId = (widget.dealId != null && widget.dealId!.isNotEmpty)
        ? widget.dealId!
        : _selectedDealId;

    AsyncValue<Delivery?> resolvedDeliveryAsync;
    AsyncValue<List<Delivery>>? userDealsListAsync;
    if (activeDealId != null && activeDealId.isNotEmpty) {
      final byIdAsync = ref.watch(deliveryByIdProvider(activeDealId));
      if (byIdAsync.hasValue && byIdAsync.value != null) {
        resolvedDeliveryAsync = AsyncValue.data(byIdAsync.value);
      } else if (byIdAsync.hasError) {
        final byParcelAsync =
            ref.watch(deliveryForParcelProvider(activeDealId));
        resolvedDeliveryAsync = byParcelAsync.when(
          data: (d) => AsyncValue.data(d),
          loading: () => const AsyncValue.loading(),
          error: (e, st) => AsyncValue.error(e, st),
        );
      } else {
        resolvedDeliveryAsync = const AsyncValue.loading();
      }
    } else if (currentUser != null && currentUser.id.isNotEmpty) {
      userDealsListAsync = ref.watch(userDeliveriesProvider(currentUser.id));
      resolvedDeliveryAsync = const AsyncValue.data(null);
    } else {
      resolvedDeliveryAsync = const AsyncValue.data(null);
    }

    return Scaffold(
      backgroundColor: bgWarmIvory,
      body: SafeArea(
        child: Column(
          children: <Widget>[
            // Top App Bar
            Padding(
              padding: const EdgeInsets.fromLTRB(8, 10, 16, 12),
              child: Row(
                children: <Widget>[
                  IconButton(
                    icon: const Icon(
                      Icons.arrow_back,
                      size: 24,
                      color: darkCharcoal,
                    ),
                    onPressed: () {
                      if (widget.dealId == null && _selectedDealId != null) {
                        setState(() {
                          _selectedDealId = null;
                          _errorMessage = null;
                        });
                      } else if (context.canPop()) {
                        context.pop();
                      } else {
                        context.go(AppRoutes.home);
                      }
                    },
                  ),
                  const SizedBox(width: 4),
                  Text(
                    activeDealId != null ? 'Deal status' : 'Deals',
                    style: const TextStyle(
                      fontSize: 24,
                      fontWeight: FontWeight.w800,
                      color: darkCharcoal,
                      letterSpacing: -0.4,
                    ),
                  ),
                ],
              ),
            ),

            // Body
            Expanded(
              child: userDealsListAsync != null
                  ? userDealsListAsync.when(
                      loading: () => const Center(
                        child: CircularProgressIndicator(color: darkCharcoal),
                      ),
                      error: (_, _) => _EmptyDealState(
                        onBack: () {
                          if (context.canPop()) {
                            context.pop();
                          } else {
                            context.go(AppRoutes.home);
                          }
                        },
                      ),
                      data: (deliveries) {
                        if (deliveries.isEmpty) {
                          return _EmptyDealState(
                            onBack: () {
                              if (context.canPop()) {
                                context.pop();
                              } else {
                                context.go(AppRoutes.home);
                              }
                            },
                          );
                        }
                        return _buildDealsListOverview(
                          context: context,
                          deliveries: deliveries,
                          currentUserId: currentUser!.id,
                        );
                      },
                    )
                  : resolvedDeliveryAsync.when(
                      loading: () => const Center(
                        child: CircularProgressIndicator(color: darkCharcoal),
                      ),
                      error: (_, _) => _EmptyDealState(
                        onBack: () {
                          if (context.canPop()) {
                            context.pop();
                          } else {
                            context.go(AppRoutes.home);
                          }
                        },
                      ),
                      data: (delivery) {
                        if (delivery == null) {
                          return _EmptyDealState(
                            onBack: () {
                              if (context.canPop()) {
                                context.pop();
                              } else {
                                context.go(AppRoutes.home);
                              }
                            },
                          );
                        }

                        final bool isCarrier;
                        if (widget.initialRole == 'sender') {
                          isCarrier = false;
                        } else if (widget.initialRole == 'carrier') {
                          isCarrier = true;
                        } else if (currentUser != null) {
                          isCarrier = currentUser.id == delivery.travellerId;
                        } else {
                          isCarrier = true;
                        }

                        return _buildDealContent(
                          context: context,
                          delivery: delivery,
                          isCarrier: isCarrier,
                          isSubmitting: isSubmitting,
                          currentUserId: currentUser?.id ??
                              (isCarrier
                                  ? delivery.travellerId
                                  : delivery.senderId),
                        );
                      },
                    ),
            ),
          ],
        ),
      ),
    );
  }

  Widget _buildDealsListOverview({
    required BuildContext context,
    required List<Delivery> deliveries,
    required String currentUserId,
  }) {
    const darkCharcoal = Color(0xFF16211A);
    const cardBorderColor = Color(0xFFE8E6DB);
    const limeAccent = Color(0xFFCFE02C);

    final carryingDeals =
        deliveries.where((d) => d.travellerId == currentUserId).toList();
    final sendingDeals =
        deliveries.where((d) => d.senderId == currentUserId).toList();

    final effectiveTab = _selectedRoleTab ??
        (widget.initialRole == 'sender'
            ? 'sender'
            : (carryingDeals.isNotEmpty || widget.initialRole == 'carrier'
                ? 'carrier'
                : 'sender'));
    final isCarrierTab = effectiveTab == 'carrier';
    final visibleDeals = isCarrierTab ? carryingDeals : sendingDeals;

    return Column(
      children: <Widget>[
        // Role Toggle: Carrying | Sending
        Padding(
          padding: const EdgeInsets.fromLTRB(16, 0, 16, 12),
          child: Container(
            padding: const EdgeInsets.all(4),
            decoration: BoxDecoration(
              color: const Color(0xFFEBE8DC),
              borderRadius: BorderRadius.circular(24),
            ),
            child: Row(
              children: <Widget>[
                Expanded(
                  child: GestureDetector(
                    key: const Key('dealsTabCarrying'),
                    onTap: () => setState(() => _selectedRoleTab = 'carrier'),
                    child: AnimatedContainer(
                      duration: const Duration(milliseconds: 160),
                      padding: const EdgeInsets.symmetric(vertical: 10),
                      decoration: BoxDecoration(
                        color: isCarrierTab ? darkCharcoal : Colors.transparent,
                        borderRadius: BorderRadius.circular(20),
                      ),
                      alignment: Alignment.center,
                      child: Text(
                        'Carrying (${carryingDeals.length})',
                        style: TextStyle(
                          fontSize: 13.5,
                          fontWeight: FontWeight.w800,
                          color: isCarrierTab ? Colors.white : darkCharcoal,
                        ),
                      ),
                    ),
                  ),
                ),
                Expanded(
                  child: GestureDetector(
                    key: const Key('dealsTabSending'),
                    onTap: () => setState(() => _selectedRoleTab = 'sender'),
                    child: AnimatedContainer(
                      duration: const Duration(milliseconds: 160),
                      padding: const EdgeInsets.symmetric(vertical: 10),
                      decoration: BoxDecoration(
                        color: !isCarrierTab ? darkCharcoal : Colors.transparent,
                        borderRadius: BorderRadius.circular(20),
                      ),
                      alignment: Alignment.center,
                      child: Text(
                        'Sending (${sendingDeals.length})',
                        style: TextStyle(
                          fontSize: 13.5,
                          fontWeight: FontWeight.w800,
                          color: !isCarrierTab ? Colors.white : darkCharcoal,
                        ),
                      ),
                    ),
                  ),
                ),
              ],
            ),
          ),
        ),

        Expanded(
          child: visibleDeals.isEmpty
              ? Center(
                  child: Padding(
                    padding: const EdgeInsets.symmetric(horizontal: 28),
                    child: Text(
                      isCarrierTab
                          ? 'You are not carrying any parcels yet.'
                          : 'You have no active sent parcel deals yet.',
                      textAlign: TextAlign.center,
                      style: const TextStyle(
                        fontSize: 14.5,
                        fontWeight: FontWeight.w600,
                        color: Color(0xFF6E786B),
                      ),
                    ),
                  ),
                )
              : ListView.builder(
                  padding: const EdgeInsets.fromLTRB(16, 4, 16, 24),
                  itemCount: visibleDeals.length,
                  itemBuilder: (context, index) {
                    final deal = visibleDeals[index];
                    final statusLabel = switch (deal.status) {
                      DeliveryStatus.matched => 'Matched',
                      DeliveryStatus.inTransit => 'In transit',
                      DeliveryStatus.delivered => 'Delivered',
                      DeliveryStatus.disputed => 'Disputed',
                      DeliveryStatus.cancelled => 'Cancelled',
                    };
                    final statusBg = switch (deal.status) {
                      DeliveryStatus.matched => limeAccent,
                      DeliveryStatus.inTransit => darkCharcoal,
                      DeliveryStatus.delivered => const Color(0xFFE0EDC7),
                      DeliveryStatus.disputed => const Color(0xFFFDE4E4),
                      DeliveryStatus.cancelled => const Color(0xFFEAE7DC),
                    };
                    final statusFg = switch (deal.status) {
                      DeliveryStatus.inTransit => Colors.white,
                      DeliveryStatus.disputed => const Color(0xFFB83A3A),
                      DeliveryStatus.delivered => const Color(0xFF1F4E2E),
                      _ => darkCharcoal,
                    };
                    final ctaLabel = isCarrierTab
                        ? switch (deal.status) {
                            DeliveryStatus.matched => 'Confirm pickup',
                            DeliveryStatus.inTransit => 'Enter handover PIN',
                            _ => 'View deal',
                          }
                        : 'Open deal';

                    return Container(
                      key: Key('dealListCard_${deal.id}'),
                      margin: const EdgeInsets.only(bottom: 12),
                      padding: const EdgeInsets.all(18),
                      decoration: BoxDecoration(
                        color: Colors.white,
                        borderRadius: BorderRadius.circular(24),
                        border: Border.all(color: cardBorderColor, width: 1.2),
                      ),
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: <Widget>[
                          Row(
                            children: <Widget>[
                              Expanded(
                                child: Text(
                                  deal.parcelTitle,
                                  style: const TextStyle(
                                    fontSize: 16.5,
                                    fontWeight: FontWeight.w800,
                                    color: darkCharcoal,
                                  ),
                                ),
                              ),
                              const SizedBox(width: 8),
                              Container(
                                padding: const EdgeInsets.symmetric(
                                  horizontal: 12,
                                  vertical: 5,
                                ),
                                decoration: BoxDecoration(
                                  color: statusBg,
                                  borderRadius: BorderRadius.circular(16),
                                ),
                                child: Text(
                                  statusLabel,
                                  style: TextStyle(
                                    fontSize: 12,
                                    fontWeight: FontWeight.w800,
                                    color: statusFg,
                                  ),
                                ),
                              ),
                            ],
                          ),
                          const SizedBox(height: 6),
                          Text(
                            '${deal.fromDistrict} → ${deal.toDistrict}',
                            style: const TextStyle(
                              fontSize: 13.5,
                              fontWeight: FontWeight.w600,
                              color: Color(0xFF3D473E),
                            ),
                          ),
                          const SizedBox(height: 4),
                          Row(
                            mainAxisAlignment: MainAxisAlignment.spaceBetween,
                            children: <Widget>[
                              Expanded(
                                child: Text(
                                  isCarrierTab
                                      ? 'Sender: ${deal.senderName}'
                                      : 'Traveller: ${deal.travellerName}',
                                  style: const TextStyle(
                                    fontSize: 13,
                                    color: Color(0xFF6E786B),
                                  ),
                                  overflow: TextOverflow.ellipsis,
                                ),
                              ),
                              Text(
                                '৳${deal.agreedPrice.toInt()}',
                                style: const TextStyle(
                                  fontSize: 20,
                                  fontWeight: FontWeight.w900,
                                  color: darkCharcoal,
                                ),
                              ),
                            ],
                          ),
                          const SizedBox(height: 14),
                          SizedBox(
                            width: double.infinity,
                            height: 46,
                            child: FilledButton(
                              key: Key('openDealCard_${deal.id}'),
                              onPressed: () {
                                setState(() {
                                  _selectedDealId = deal.id;
                                  _errorMessage = null;
                                });
                              },
                              style: FilledButton.styleFrom(
                                backgroundColor: darkCharcoal,
                                foregroundColor: Colors.white,
                                shape: const StadiumBorder(),
                                elevation: 0,
                              ),
                              child: Text(
                                ctaLabel,
                                style: const TextStyle(
                                  fontSize: 14.5,
                                  fontWeight: FontWeight.w700,
                                ),
                              ),
                            ),
                          ),
                        ],
                      ),
                    );
                  },
                ),
        ),
      ],
    );
  }

  Widget _buildDealContent({
    required BuildContext context,
    required Delivery delivery,
    required bool isCarrier,
    required bool isSubmitting,
    required String currentUserId,
  }) {
    const bgWarmIvory = Color(0xFFF6F4EB);
    const cardBorderColor = Color(0xFFE8E6DB);
    const darkCharcoal = Color(0xFF16211A);
    const limeAccent = Color(0xFFCFE02C);

    final dateTimeFmt = DateFormat('EEE d MMM, h:mm a');
    final dateOnlyFmt = DateFormat('EEE d MMM');
    final timelineStep = _timelineStepForStatus(delivery.status);

    final partnerName =
        isCarrier ? delivery.senderName : delivery.travellerName;
    final partnerInitials = _initials(partnerName);
    final partnerSubtitle = isCarrier
        ? 'Sender · ${delivery.parcelTitle}'
        : 'Carrying your ${delivery.parcelTitle}';
    final routeText =
        '${delivery.fromDistrict} → ${delivery.toDistrict} · ${dateOnlyFmt.format(delivery.createdAt)}';
    final priceAmount = delivery.agreedPrice.toInt();

    final pinDigits = delivery.verificationPin.padRight(4, '•').split('');

    return Column(
      children: <Widget>[
        Expanded(
          child: SingleChildScrollView(
            physics: const BouncingScrollPhysics(),
            padding: const EdgeInsets.fromLTRB(16, 4, 16, 16),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: <Widget>[
                // Card 1: Partner & Escrow Summary Card
                Container(
                  decoration: BoxDecoration(
                    color: Colors.white,
                    borderRadius: BorderRadius.circular(24),
                    border: Border.all(color: cardBorderColor, width: 1.2),
                  ),
                  padding: const EdgeInsets.all(18),
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: <Widget>[
                      Row(
                        crossAxisAlignment: CrossAxisAlignment.center,
                        children: <Widget>[
                          Container(
                            width: 50,
                            height: 50,
                            decoration: const BoxDecoration(
                              color: limeAccent,
                              shape: BoxShape.circle,
                            ),
                            alignment: Alignment.center,
                            child: Text(
                              partnerInitials,
                              style: const TextStyle(
                                fontSize: 17,
                                fontWeight: FontWeight.w800,
                                color: darkCharcoal,
                              ),
                            ),
                          ),
                          const SizedBox(width: 14),
                          Expanded(
                            child: Column(
                              crossAxisAlignment: CrossAxisAlignment.start,
                              children: <Widget>[
                                Text(
                                  partnerName,
                                  style: const TextStyle(
                                    fontSize: 17,
                                    fontWeight: FontWeight.w800,
                                    color: darkCharcoal,
                                    letterSpacing: -0.2,
                                  ),
                                ),
                                const SizedBox(height: 2),
                                Text(
                                  partnerSubtitle,
                                  style: const TextStyle(
                                    fontSize: 13.5,
                                    fontWeight: FontWeight.w400,
                                    color: Color(0xFF6E786B),
                                  ),
                                ),
                                const SizedBox(height: 2),
                                Text(
                                  routeText,
                                  style: const TextStyle(
                                    fontSize: 13.5,
                                    fontWeight: FontWeight.w600,
                                    color: darkCharcoal,
                                  ),
                                ),
                              ],
                            ),
                          ),
                        ],
                      ),
                      const SizedBox(height: 14),
                      const Divider(
                        color: Color(0xFFEFEEDA),
                        height: 1,
                        thickness: 1,
                      ),
                      const SizedBox(height: 14),
                      Row(
                        children: <Widget>[
                          const Icon(
                            Icons.lock_outline_rounded,
                            size: 16,
                            color: Color(0xFF555E52),
                          ),
                          const SizedBox(width: 6),
                          const Text(
                            'ESCROW',
                            style: TextStyle(
                              fontSize: 12,
                              fontWeight: FontWeight.w700,
                              letterSpacing: 1.1,
                              color: Color(0xFF555E52),
                            ),
                          ),
                          const SizedBox(width: 10),
                          Expanded(
                            child: Text(
                              delivery.status == DeliveryStatus.delivered
                                  ? (isCarrier
                                      ? '৳$priceAmount released to you'
                                      : '৳$priceAmount released')
                                  : (isCarrier
                                      ? 'You earn ৳$priceAmount on delivery'
                                      : '৳$priceAmount held until delivery'),
                              textAlign: TextAlign.end,
                              style: const TextStyle(
                                fontSize: 14.5,
                                fontWeight: FontWeight.w800,
                                color: darkCharcoal,
                                letterSpacing: -0.2,
                              ),
                            ),
                          ),
                        ],
                      ),
                    ],
                  ),
                ),

                const SizedBox(height: 14),

                // Card 2: 5-step Deal Status Timeline
                Container(
                  decoration: BoxDecoration(
                    color: Colors.white,
                    borderRadius: BorderRadius.circular(24),
                    border: Border.all(color: cardBorderColor, width: 1.2),
                  ),
                  padding:
                      const EdgeInsets.symmetric(horizontal: 20, vertical: 22),
                  child: Column(
                    children: <Widget>[
                      _TimelineItem(
                        title: 'Agreed',
                        subtitle:
                            'Price ৳$priceAmount · ${dateTimeFmt.format(delivery.createdAt)}',
                        isCompleted: timelineStep > 0,
                        isActive: timelineStep == 0,
                        hasConnector: true,
                        isConnectorActive: timelineStep > 0,
                      ),
                      _TimelineItem(
                        title: 'Paid (escrow)',
                        subtitle: 'Held in CorridorShare escrow',
                        isCompleted: timelineStep > 1,
                        isActive: timelineStep == 1,
                        hasConnector: true,
                        isConnectorActive: timelineStep > 1,
                      ),
                      _TimelineItem(
                        title: 'Picked up',
                        subtitle: delivery.pickedUpAt != null
                            ? 'Picked up · ${dateTimeFmt.format(delivery.pickedUpAt!)}'
                            : 'Waiting for carrier pickup',
                        isCompleted: timelineStep > 2,
                        isActive: timelineStep == 2,
                        hasConnector: true,
                        isConnectorActive: timelineStep > 2,
                      ),
                      _TimelineItem(
                        title: 'Delivered',
                        subtitle: delivery.deliveredAt != null
                            ? 'Delivered · ${dateTimeFmt.format(delivery.deliveredAt!)}'
                            : 'Waiting for handover code',
                        isCompleted: timelineStep > 3,
                        isActive: timelineStep == 3,
                        hasConnector: true,
                        isConnectorActive: timelineStep > 3,
                      ),
                      _TimelineItem(
                        title: 'Money released',
                        subtitle: delivery.status == DeliveryStatus.delivered
                            ? 'Released to ${delivery.travellerName}'
                            : 'To ${delivery.travellerName} after delivery',
                        isCompleted: timelineStep >= 4,
                        isActive: timelineStep == 4,
                        hasConnector: false,
                        isConnectorActive: false,
                      ),
                    ],
                  ),
                ),

                const SizedBox(height: 14),

                // Pickup proof photo, for both the sender and the carrier
                if (isNetworkPhotoUrl(delivery.pickupPhotoUrl)) ...<Widget>[
                  Container(
                    decoration: BoxDecoration(
                      color: Colors.white,
                      borderRadius: BorderRadius.circular(24),
                      border: Border.all(color: cardBorderColor, width: 1.2),
                    ),
                    padding: const EdgeInsets.all(20),
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: <Widget>[
                        const Text(
                          'PICKUP PHOTO',
                          style: TextStyle(
                            fontSize: 12,
                            fontWeight: FontWeight.w700,
                            letterSpacing: 0.9,
                            color: Color(0xFF6E786B),
                          ),
                        ),
                        const SizedBox(height: 12),
                        NetworkPhotoThumbnail(
                          key: const Key('pickupPhotoThumbnail'),
                          url: delivery.pickupPhotoUrl!,
                        ),
                      ],
                    ),
                  ),
                  const SizedBox(height: 14),
                ],

                // Card 3: Contextual Status / Handover Action Card
                if (delivery.status == DeliveryStatus.disputed)
                  Container(
                    decoration: BoxDecoration(
                      color: const Color(0xFFFDECEC),
                      borderRadius: BorderRadius.circular(24),
                      border: Border.all(
                        color: const Color(0xFFF5C2C2),
                        width: 1.2,
                      ),
                    ),
                    padding: const EdgeInsets.all(20),
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: <Widget>[
                        const Row(
                          children: <Widget>[
                            Icon(
                              Icons.warning_amber_rounded,
                              color: Color(0xFFB83A3A),
                              size: 20,
                            ),
                            SizedBox(width: 8),
                            Text(
                              'DISPUTE REPORTED',
                              style: TextStyle(
                                fontSize: 12,
                                fontWeight: FontWeight.w800,
                                letterSpacing: 1.0,
                                color: Color(0xFFB83A3A),
                              ),
                            ),
                          ],
                        ),
                        const SizedBox(height: 8),
                        Text(
                          delivery.disputeReason ??
                              'This deal is currently under review by support.',
                          style: const TextStyle(
                            fontSize: 14,
                            fontWeight: FontWeight.w600,
                            color: darkCharcoal,
                          ),
                        ),
                      ],
                    ),
                  )
                else if (delivery.status == DeliveryStatus.cancelled)
                  Container(
                    decoration: BoxDecoration(
                      color: const Color(0xFFEBE8DC),
                      borderRadius: BorderRadius.circular(24),
                    ),
                    padding: const EdgeInsets.all(20),
                    child: const Text(
                      'This deal has been cancelled.',
                      style: TextStyle(
                        fontSize: 14.5,
                        fontWeight: FontWeight.w700,
                        color: Color(0xFF555E52),
                      ),
                    ),
                  )
                else if (delivery.status == DeliveryStatus.delivered)
                  Container(
                    decoration: BoxDecoration(
                      color: darkCharcoal,
                      borderRadius: BorderRadius.circular(24),
                    ),
                    padding: const EdgeInsets.all(20),
                    child: Row(
                      children: <Widget>[
                        const Icon(
                          Icons.check_circle,
                          color: limeAccent,
                          size: 28,
                        ),
                        const SizedBox(width: 12),
                        Expanded(
                          child: Text(
                            isCarrier
                                ? 'Delivery completed! ৳$priceAmount has been released to your wallet.'
                                : 'Delivery completed! ৳$priceAmount has been released to ${delivery.travellerName}.',
                            style: const TextStyle(
                              fontSize: 14,
                              fontWeight: FontWeight.w600,
                              color: Colors.white,
                            ),
                          ),
                        ),
                      ],
                    ),
                  )
                else if (isCarrier && delivery.status == DeliveryStatus.matched)
                  Container(
                    decoration: BoxDecoration(
                      color: Colors.white,
                      borderRadius: BorderRadius.circular(24),
                      border: Border.all(color: cardBorderColor, width: 1.2),
                    ),
                    padding: const EdgeInsets.all(20),
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: <Widget>[
                        const Text(
                          'PICKUP HANDOVER',
                          style: TextStyle(
                            fontSize: 12,
                            fontWeight: FontWeight.w700,
                            letterSpacing: 0.9,
                            color: Color(0xFF6E786B),
                          ),
                        ),
                        const SizedBox(height: 8),
                        Text(
                          'Meet ${delivery.senderName} to collect "${delivery.parcelTitle}", then confirm pickup.',
                          style: const TextStyle(
                            fontSize: 14,
                            fontWeight: FontWeight.w500,
                            color: darkCharcoal,
                          ),
                        ),
                        const SizedBox(height: 16),
                        SizedBox(
                          width: double.infinity,
                          height: 54,
                          child: FilledButton(
                            key: const Key('confirmPickupActionBtn'),
                            onPressed: isSubmitting
                                ? null
                                : () => _confirmPickup(delivery),
                            style: FilledButton.styleFrom(
                              backgroundColor: limeAccent,
                              foregroundColor: darkCharcoal,
                              elevation: 0,
                              shape: RoundedRectangleBorder(
                                borderRadius: BorderRadius.circular(28),
                              ),
                            ),
                            child: isSubmitting
                                ? const SizedBox(
                                    width: 22,
                                    height: 22,
                                    child: CircularProgressIndicator(
                                      strokeWidth: 2,
                                      color: darkCharcoal,
                                    ),
                                  )
                                : const Text(
                                    'Confirm pickup',
                                    style: TextStyle(
                                      fontSize: 16,
                                      fontWeight: FontWeight.w800,
                                    ),
                                  ),
                          ),
                        ),
                      ],
                    ),
                  )
                else if (isCarrier &&
                    delivery.status == DeliveryStatus.inTransit)
                  Container(
                    decoration: BoxDecoration(
                      color: Colors.white,
                      borderRadius: BorderRadius.circular(24),
                      border: Border.all(color: cardBorderColor, width: 1.2),
                    ),
                    padding: const EdgeInsets.all(20),
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: <Widget>[
                        const Text(
                          'ENTER HANDOVER CODE',
                          style: TextStyle(
                            fontSize: 12,
                            fontWeight: FontWeight.w700,
                            letterSpacing: 0.9,
                            color: Color(0xFF6E786B),
                          ),
                        ),
                        const SizedBox(height: 16),
                        Row(
                          mainAxisAlignment: MainAxisAlignment.spaceBetween,
                          children: List.generate(4, (index) {
                            final isSelected = _focusedIndex == index;
                            return _PinInputBox(
                              controller: _codeControllers[index],
                              focusNode: _focusNodes[index],
                              isSelected: isSelected,
                              onChanged: (val) => _onDigitChanged(index, val),
                              onBackspace: () => _handleBackspace(index),
                            );
                          }),
                        ),
                        if (_errorMessage != null) ...<Widget>[
                          const SizedBox(height: 10),
                          Text(
                            _errorMessage!,
                            style: const TextStyle(
                              color: Color(0xFFB83A3A),
                              fontSize: 12.5,
                              fontWeight: FontWeight.w600,
                            ),
                          ),
                        ],
                        const SizedBox(height: 20),
                        SizedBox(
                          width: double.infinity,
                          height: 54,
                          child: FilledButton(
                            key: const Key('confirmDeliveryActionBtn'),
                            onPressed: isSubmitting
                                ? null
                                : () => _confirmDelivery(delivery),
                            style: FilledButton.styleFrom(
                              backgroundColor: limeAccent,
                              foregroundColor: darkCharcoal,
                              elevation: 0,
                              shape: RoundedRectangleBorder(
                                borderRadius: BorderRadius.circular(28),
                              ),
                            ),
                            child: isSubmitting
                                ? const SizedBox(
                                    width: 22,
                                    height: 22,
                                    child: CircularProgressIndicator(
                                      strokeWidth: 2,
                                      color: darkCharcoal,
                                    ),
                                  )
                                : const Text(
                                    'Confirm delivery',
                                    style: TextStyle(
                                      fontSize: 16,
                                      fontWeight: FontWeight.w800,
                                    ),
                                  ),
                          ),
                        ),
                      ],
                    ),
                  )
                else
                  // Sender View: Real Handover Code Card
                  Container(
                    decoration: BoxDecoration(
                      color: darkCharcoal,
                      borderRadius: BorderRadius.circular(24),
                    ),
                    padding: const EdgeInsets.symmetric(
                      horizontal: 20,
                      vertical: 22,
                    ),
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: <Widget>[
                        const Text(
                          'HANDOVER CODE',
                          style: TextStyle(
                            fontSize: 12,
                            fontWeight: FontWeight.w800,
                            letterSpacing: 1.1,
                            color: limeAccent,
                          ),
                        ),
                        const SizedBox(height: 16),
                        Row(
                          mainAxisAlignment: MainAxisAlignment.spaceBetween,
                          children: pinDigits
                              .take(4)
                              .map((d) => _CodeDigitBox(digit: d))
                              .toList(),
                        ),
                        const SizedBox(height: 14),
                        Text(
                          "Share this with ${delivery.travellerName} at delivery. Don't share it earlier.",
                          style: const TextStyle(
                            fontSize: 13,
                            fontWeight: FontWeight.w400,
                            color: Color(0xFFC0C9C2),
                          ),
                        ),
                      ],
                    ),
                  ),

                const SizedBox(height: 14),

                // Detailed Delivery Tracking Page Link
                OutlinedButton.icon(
                  key: const Key('openDeliveryTrackingBtn'),
                  onPressed: () {
                    context.push('/deliveries/${delivery.id}');
                  },
                  style: OutlinedButton.styleFrom(
                    foregroundColor: darkCharcoal,
                    side: const BorderSide(color: Color(0xFFDCD8C8)),
                    shape: RoundedRectangleBorder(
                      borderRadius: BorderRadius.circular(16),
                    ),
                    padding: const EdgeInsets.symmetric(vertical: 12),
                  ),
                  icon: const Icon(Icons.timeline_rounded, size: 18),
                  label: const Text(
                    'Open Detailed Delivery Tracking',
                    style: TextStyle(fontWeight: FontWeight.w700),
                  ),
                ),

                const SizedBox(height: 20),
              ],
            ),
          ),
        ),

        // Fixed Bottom Action Bar: Chat & Report a Problem
        Container(
          padding: const EdgeInsets.fromLTRB(16, 10, 16, 12),
          color: bgWarmIvory,
          child: Row(
            children: <Widget>[
              Expanded(
                child: SizedBox(
                  height: 52,
                  child: FilledButton.icon(
                    key: const Key('dealChatBtn'),
                    onPressed: () => _openChat(delivery),
                    style: FilledButton.styleFrom(
                      backgroundColor: darkCharcoal,
                      foregroundColor: Colors.white,
                      elevation: 0,
                      shape: RoundedRectangleBorder(
                        borderRadius: BorderRadius.circular(26),
                      ),
                    ),
                    icon: const Icon(
                      Icons.chat_bubble_outline_rounded,
                      size: 19,
                    ),
                    label: const Text(
                      'Chat',
                      style: TextStyle(
                        fontSize: 15.5,
                        fontWeight: FontWeight.w700,
                      ),
                    ),
                  ),
                ),
              ),
              const SizedBox(width: 12),
              Expanded(
                child: SizedBox(
                  height: 52,
                  child: FilledButton.icon(
                    key: const Key('dealReportProblemBtn'),
                    onPressed: delivery.status.isTerminal
                        ? null
                        : () => _showReportProblemSheet(delivery, currentUserId),
                    style: FilledButton.styleFrom(
                      backgroundColor: const Color(0xFFEFECE1),
                      foregroundColor: const Color(0xFFB83A3A),
                      elevation: 0,
                      shape: RoundedRectangleBorder(
                        borderRadius: BorderRadius.circular(26),
                      ),
                    ),
                    icon: const Icon(
                      Icons.outlined_flag_rounded,
                      size: 20,
                      color: Color(0xFFB83A3A),
                    ),
                    label: const Text(
                      'Report a problem',
                      style: TextStyle(
                        fontSize: 15.5,
                        fontWeight: FontWeight.w700,
                        color: Color(0xFFB83A3A),
                      ),
                    ),
                  ),
                ),
              ),
            ],
          ),
        ),
      ],
    );
  }
}

class _EmptyDealState extends StatelessWidget {
  const _EmptyDealState({required this.onBack});

  final VoidCallback onBack;

  @override
  Widget build(BuildContext context) {
    const darkCharcoal = Color(0xFF16211A);

    return Center(
      child: Padding(
        padding: const EdgeInsets.symmetric(horizontal: 28),
        child: Column(
          mainAxisAlignment: MainAxisAlignment.center,
          children: <Widget>[
            Container(
              width: 80,
              height: 80,
              decoration: const BoxDecoration(
                color: Color(0xFFE8E5DD),
                shape: BoxShape.circle,
              ),
              alignment: Alignment.center,
              child: const Icon(
                Icons.handshake_outlined,
                size: 38,
                color: darkCharcoal,
              ),
            ),
            const SizedBox(height: 20),
            const Text(
              'No active deal found',
              style: TextStyle(
                fontSize: 18,
                fontWeight: FontWeight.w800,
                color: darkCharcoal,
              ),
            ),
            const SizedBox(height: 8),
            const Text(
              'Once an offer is accepted between sender and traveller, the live deal status will appear here.',
              textAlign: TextAlign.center,
              style: TextStyle(
                fontSize: 13.5,
                fontWeight: FontWeight.w500,
                height: 1.4,
                color: Color(0xFF6E786B),
              ),
            ),
            const SizedBox(height: 24),
            FilledButton(
              onPressed: onBack,
              style: FilledButton.styleFrom(
                backgroundColor: darkCharcoal,
                foregroundColor: Colors.white,
                shape: RoundedRectangleBorder(
                  borderRadius: BorderRadius.circular(24),
                ),
                padding:
                    const EdgeInsets.symmetric(horizontal: 28, vertical: 14),
              ),
              child: const Text(
                'Go back',
                style: TextStyle(fontSize: 14.5, fontWeight: FontWeight.w800),
              ),
            ),
          ],
        ),
      ),
    );
  }
}

/// A single step in the deal status timeline
class _TimelineItem extends StatelessWidget {
  const _TimelineItem({
    required this.title,
    required this.subtitle,
    required this.isCompleted,
    required this.isActive,
    required this.hasConnector,
    required this.isConnectorActive,
  });

  final String title;
  final String subtitle;
  final bool isCompleted;
  final bool isActive;
  final bool hasConnector;
  final bool isConnectorActive;

  @override
  Widget build(BuildContext context) {
    const darkCharcoal = Color(0xFF16211A);
    const limeAccent = Color(0xFFCFE02C);
    const mutedLineColor = Color(0xFFDEDBD0);

    return Row(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: <Widget>[
        SizedBox(
          width: 28,
          child: Column(
            children: <Widget>[
              if (isCompleted)
                Container(
                  width: 26,
                  height: 26,
                  decoration: const BoxDecoration(
                    color: darkCharcoal,
                    shape: BoxShape.circle,
                  ),
                  child: const Center(
                    child: Icon(
                      Icons.check,
                      size: 15,
                      color: Colors.white,
                    ),
                  ),
                )
              else if (isActive)
                Container(
                  width: 26,
                  height: 26,
                  decoration: BoxDecoration(
                    color: limeAccent,
                    shape: BoxShape.circle,
                    border: Border.all(color: darkCharcoal, width: 2.8),
                  ),
                )
              else
                Container(
                  width: 26,
                  height: 26,
                  decoration: BoxDecoration(
                    color: Colors.transparent,
                    shape: BoxShape.circle,
                    border:
                        Border.all(color: const Color(0xFFD0CDC2), width: 2),
                  ),
                ),
              if (hasConnector)
                Container(
                  width: 2,
                  height: 28,
                  color: isConnectorActive ? darkCharcoal : mutedLineColor,
                ),
            ],
          ),
        ),
        const SizedBox(width: 14),
        Expanded(
          child: Padding(
            padding: const EdgeInsets.only(top: 2, bottom: 8),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: <Widget>[
                Text(
                  title,
                  style: TextStyle(
                    fontSize: 15.5,
                    fontWeight: (isCompleted || isActive)
                        ? FontWeight.w800
                        : FontWeight.w600,
                    color: (isCompleted || isActive)
                        ? darkCharcoal
                        : const Color(0xFF6E786B),
                    letterSpacing: -0.2,
                  ),
                ),
                const SizedBox(height: 2),
                Text(
                  subtitle,
                  style: const TextStyle(
                    fontSize: 13,
                    fontWeight: FontWeight.w400,
                    color: Color(0xFF6E786B),
                  ),
                ),
              ],
            ),
          ),
        ),
      ],
    );
  }
}

/// PIN input box for the carrier view
class _PinInputBox extends StatelessWidget {
  const _PinInputBox({
    required this.controller,
    required this.focusNode,
    required this.isSelected,
    required this.onChanged,
    required this.onBackspace,
  });

  final TextEditingController controller;
  final FocusNode focusNode;
  final bool isSelected;
  final ValueChanged<String> onChanged;
  final VoidCallback onBackspace;

  @override
  Widget build(BuildContext context) {
    const darkCharcoal = Color(0xFF16211A);

    return Container(
      width: 68,
      height: 70,
      decoration: BoxDecoration(
        color: const Color(0xFFFCFBF8),
        borderRadius: BorderRadius.circular(16),
        border: Border.all(
          color: isSelected ? darkCharcoal : const Color(0xFFD8D5C8),
          width: isSelected ? 2.0 : 1.2,
        ),
      ),
      child: Center(
        child: KeyboardListener(
          focusNode: FocusNode(),
          onKeyEvent: (event) {
            if (event is KeyDownEvent &&
                event.logicalKey == LogicalKeyboardKey.backspace) {
              onBackspace();
            }
          },
          child: TextField(
            controller: controller,
            focusNode: focusNode,
            textAlign: TextAlign.center,
            keyboardType: TextInputType.number,
            maxLength: 1,
            style: const TextStyle(
              fontSize: 28,
              fontWeight: FontWeight.w900,
              color: darkCharcoal,
            ),
            decoration: const InputDecoration(
              counterText: '',
              border: InputBorder.none,
              contentPadding: EdgeInsets.zero,
            ),
            inputFormatters: <TextInputFormatter>[
              FilteringTextInputFormatter.digitsOnly,
            ],
            onChanged: onChanged,
          ),
        ),
      ),
    );
  }
}

/// Display box for sender view showing 4 large digits in dark card
class _CodeDigitBox extends StatelessWidget {
  const _CodeDigitBox({required this.digit});

  final String digit;

  @override
  Widget build(BuildContext context) {
    const limeAccent = Color(0xFFCFE02C);

    return Container(
      width: 68,
      height: 72,
      decoration: BoxDecoration(
        color: const Color(0xFF233027),
        borderRadius: BorderRadius.circular(16),
      ),
      alignment: Alignment.center,
      child: Text(
        digit,
        style: const TextStyle(
          fontSize: 34,
          fontWeight: FontWeight.w900,
          color: limeAccent,
          letterSpacing: -1,
        ),
      ),
    );
  }
}

/// Bottom sheet dialog for reporting a problem (wired to ReportDispute)
class _ReportProblemBottomSheet extends ConsumerStatefulWidget {
  const _ReportProblemBottomSheet({
    required this.deliveryId,
    required this.reporterId,
  });

  final String deliveryId;
  final String reporterId;

  @override
  ConsumerState<_ReportProblemBottomSheet> createState() =>
      _ReportProblemBottomSheetState();
}

class _ReportProblemBottomSheetState
    extends ConsumerState<_ReportProblemBottomSheet> {
  String? _selectedCategory;
  final TextEditingController _detailsController = TextEditingController();
  bool _submitting = false;

  static const List<String> _categories = <String>[
    'Handover delay / Partner not arriving',
    'Package item mismatch or damaged',
    'Partner unreachable via phone/chat',
    'Safety or security concern',
    'Other issue',
  ];

  @override
  void dispose() {
    _detailsController.dispose();
    super.dispose();
  }

  Future<void> _submit() async {
    if (_selectedCategory == null || _submitting) return;
    setState(() => _submitting = true);

    final details = _detailsController.text.trim();
    final reason = details.isNotEmpty
        ? '$_selectedCategory: $details'
        : _selectedCategory!;

    final ok = await ref
        .read(deliveryActionControllerProvider.notifier)
        .reportDispute(
          deliveryId: widget.deliveryId,
          reason: reason,
          reporterId: widget.reporterId,
        );

    if (!mounted) return;
    setState(() => _submitting = false);

    Navigator.of(context).pop();
    ScaffoldMessenger.of(context).showSnackBar(
      SnackBar(
        content: Text(
          ok
              ? 'Dispute submitted. Support team has been alerted.'
              : 'Could not submit dispute. Please try again.',
        ),
        backgroundColor: const Color(0xFF16211A),
        behavior: SnackBarBehavior.floating,
        shape: RoundedRectangleBorder(
          borderRadius: BorderRadius.circular(12),
        ),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    const darkCharcoal = Color(0xFF16211A);

    return Container(
      decoration: const BoxDecoration(
        color: Color(0xFFF6F4EB),
        borderRadius: BorderRadius.vertical(top: Radius.circular(28)),
      ),
      padding: EdgeInsets.fromLTRB(
        20,
        16,
        20,
        MediaQuery.of(context).viewInsets.bottom + 24,
      ),
      child: Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.start,
        children: <Widget>[
          Center(
            child: Container(
              width: 44,
              height: 4,
              decoration: BoxDecoration(
                color: const Color(0xFFDCD8CC),
                borderRadius: BorderRadius.circular(2),
              ),
            ),
          ),
          const SizedBox(height: 18),
          const Text(
            'Report a problem',
            style: TextStyle(
              fontSize: 20,
              fontWeight: FontWeight.w800,
              color: darkCharcoal,
            ),
          ),
          const SizedBox(height: 6),
          const Text(
            'Select the issue you are experiencing with this deal.',
            style: TextStyle(
              fontSize: 13.5,
              color: Color(0xFF6E786B),
            ),
          ),
          const SizedBox(height: 16),
          ..._categories.map((cat) {
            final isSelected = _selectedCategory == cat;
            return Padding(
              padding: const EdgeInsets.only(bottom: 8),
              child: InkWell(
                onTap: () => setState(() => _selectedCategory = cat),
                borderRadius: BorderRadius.circular(14),
                child: Container(
                  padding:
                      const EdgeInsets.symmetric(horizontal: 14, vertical: 12),
                  decoration: BoxDecoration(
                    color: isSelected
                        ? Colors.white
                        : Colors.white.withValues(alpha: 0.5),
                    borderRadius: BorderRadius.circular(14),
                    border: Border.all(
                      color:
                          isSelected ? darkCharcoal : const Color(0xFFE8E6DB),
                      width: isSelected ? 1.6 : 1.0,
                    ),
                  ),
                  child: Row(
                    children: <Widget>[
                      Icon(
                        isSelected
                            ? Icons.radio_button_checked
                            : Icons.radio_button_off,
                        size: 20,
                        color:
                            isSelected ? darkCharcoal : const Color(0xFF7E867B),
                      ),
                      const SizedBox(width: 12),
                      Expanded(
                        child: Text(
                          cat,
                          style: TextStyle(
                            fontSize: 14,
                            fontWeight:
                                isSelected ? FontWeight.w700 : FontWeight.w500,
                            color: darkCharcoal,
                          ),
                        ),
                      ),
                    ],
                  ),
                ),
              ),
            );
          }),
          const SizedBox(height: 12),
          TextField(
            controller: _detailsController,
            maxLines: 3,
            decoration: InputDecoration(
              hintText: 'Add details (optional)...',
              hintStyle:
                  const TextStyle(fontSize: 13.5, color: Color(0xFF8C9588)),
              filled: true,
              fillColor: Colors.white,
              border: OutlineInputBorder(
                borderRadius: BorderRadius.circular(14),
                borderSide: const BorderSide(color: Color(0xFFE8E6DB)),
              ),
              enabledBorder: OutlineInputBorder(
                borderRadius: BorderRadius.circular(14),
                borderSide: const BorderSide(color: Color(0xFFE8E6DB)),
              ),
              focusedBorder: OutlineInputBorder(
                borderRadius: BorderRadius.circular(14),
                borderSide: const BorderSide(color: darkCharcoal, width: 1.5),
              ),
            ),
          ),
          const SizedBox(height: 20),
          SizedBox(
            width: double.infinity,
            height: 50,
            child: FilledButton(
              onPressed:
                  (_selectedCategory == null || _submitting) ? null : _submit,
              style: FilledButton.styleFrom(
                backgroundColor: const Color(0xFFB83A3A),
                foregroundColor: Colors.white,
                shape: RoundedRectangleBorder(
                  borderRadius: BorderRadius.circular(25),
                ),
              ),
              child: _submitting
                  ? const SizedBox(
                      width: 20,
                      height: 20,
                      child: CircularProgressIndicator(
                        strokeWidth: 2,
                        color: Colors.white,
                      ),
                    )
                  : const Text(
                      'Submit report',
                      style:
                          TextStyle(fontSize: 15, fontWeight: FontWeight.w700),
                    ),
            ),
          ),
        ],
      ),
    );
  }
}
