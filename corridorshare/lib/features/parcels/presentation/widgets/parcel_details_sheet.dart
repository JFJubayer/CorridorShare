import 'package:corridorshare/core/router/app_router.dart';
import 'package:corridorshare/core/theme/app_colors.dart';
import 'package:corridorshare/features/auth/presentation/providers/auth_providers.dart';
import 'package:corridorshare/features/chats/domain/entities/chat_ids.dart';
import 'package:corridorshare/features/matching/domain/services/match_engine.dart';
import 'package:corridorshare/features/offers/presentation/widgets/make_offer_sheet.dart';
import 'package:corridorshare/features/parcels/domain/entities/parcel.dart';
import 'package:corridorshare/features/trips/domain/entities/trip.dart';
import 'package:corridorshare/features/trips/domain/entities/trip_status.dart';
import 'package:corridorshare/features/trips/presentation/pages/post_trip_page.dart';
import 'package:corridorshare/features/trips/presentation/providers/trip_providers.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';
import 'package:intl/intl.dart';

/// Public parcel details sheet displayed to travellers browsing packages.
class ParcelDetailsSheet extends ConsumerStatefulWidget {
  const ParcelDetailsSheet({
    required this.parcel,
    super.key,
  });

  final Parcel parcel;

  @override
  ConsumerState<ParcelDetailsSheet> createState() => _ParcelDetailsSheetState();
}

class _ParcelDetailsSheetState extends ConsumerState<ParcelDetailsSheet> {
  bool _isProcessingOffer = false;

  Future<void> _handleOfferToCarry() async {
    if (_isProcessingOffer) return;

    final sheetNav = Navigator.of(context);
    final rootNav = Navigator.of(context, rootNavigator: true);
    final router = GoRouter.maybeOf(context);
    final messenger = ScaffoldMessenger.maybeOf(context);
    final currentUserId = ref.read(currentUserProvider)?.id ?? 'user';
    final parcel = widget.parcel;

    setState(() => _isProcessingOffer = true);

    List<Trip> trips;
    try {
      final tripsState = ref.read(myTripsProvider);
      if (tripsState.hasValue) {
        trips = tripsState.requireValue;
      } else {
        trips = await ref.read(myTripsProvider.future);
      }
    } catch (_) {
      if (mounted) {
        setState(() => _isProcessingOffer = false);
      }
      messenger?.showSnackBar(
        const SnackBar(
          content: Text('Could not load your trips. Please try again.'),
          backgroundColor: AppColors.danger,
        ),
      );
      return;
    }

    if (!mounted) return;
    setState(() => _isProcessingOffer = false);

    final compatibleTrips = trips
        .where((t) => MatchEngine.isMatch(trip: t, parcel: parcel))
        .toList();
    final otherOpenTrips = trips
        .where((t) => t.status == TripStatus.open && !compatibleTrips.contains(t))
        .toList();

    sheetNav.pop();

    if (!rootNav.context.mounted) return;

    if (compatibleTrips.length == 1) {
      _openMakeOfferSheet(
        rootNav.context,
        trip: compatibleTrips.single,
        parcel: parcel,
        currentUserId: currentUserId,
      );
    } else if (compatibleTrips.length > 1) {
      _showSelectTripSheet(
        rootNav,
        parcel: parcel,
        compatibleTrips: compatibleTrips,
        currentUserId: currentUserId,
      );
    } else {
      _showNoMatchingTripSheet(
        rootNav,
        router: router,
        parcel: parcel,
        currentUserId: currentUserId,
        hasOtherOpenTrips: otherOpenTrips.isNotEmpty,
      );
    }
  }

  void _openMakeOfferSheet(
    BuildContext rootContext, {
    required Trip trip,
    required Parcel parcel,
    required String currentUserId,
  }) {
    showModalBottomSheet<void>(
      context: rootContext,
      useRootNavigator: true,
      isScrollControlled: true,
      backgroundColor: const Color(0xFFF6F5EE),
      shape: const RoundedRectangleBorder(
        borderRadius: BorderRadius.vertical(top: Radius.circular(28)),
      ),
      builder: (_) => MakeOfferSheet(
        trip: trip,
        parcel: parcel,
        currentUserId: currentUserId,
      ),
    );
  }

  void _showSelectTripSheet(
    NavigatorState rootNav, {
    required Parcel parcel,
    required List<Trip> compatibleTrips,
    required String currentUserId,
  }) {
    final dateFormat = DateFormat('EEE, d MMM · h:mm a');
    showModalBottomSheet<void>(
      context: rootNav.context,
      useRootNavigator: true,
      isScrollControlled: true,
      backgroundColor: const Color(0xFFF6F5EE),
      shape: const RoundedRectangleBorder(
        borderRadius: BorderRadius.vertical(top: Radius.circular(28)),
      ),
      builder: (sheetContext) {
        return SafeArea(
          child: Padding(
            padding: const EdgeInsets.fromLTRB(20, 14, 20, 24),
            child: Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.start,
              children: <Widget>[
                Center(
                  child: Container(
                    width: 44,
                    height: 4,
                    decoration: BoxDecoration(
                      color: AppColors.cardBorder,
                      borderRadius: BorderRadius.circular(2),
                    ),
                  ),
                ),
                const SizedBox(height: 16),
                const Text(
                  'Select your trip to carry this parcel',
                  style: TextStyle(
                    fontSize: 17,
                    fontWeight: FontWeight.w800,
                    color: AppColors.darkCharcoal,
                  ),
                ),
                const SizedBox(height: 12),
                ...compatibleTrips.map((t) {
                  final freeKg = (t.capacityKg - t.bookedKg).clamp(0.0, 999.0);
                  final freeKgText = freeKg.truncateToDouble() == freeKg
                      ? freeKg.toInt().toString()
                      : freeKg.toStringAsFixed(1);
                  return Padding(
                    padding: const EdgeInsets.only(bottom: 8),
                    child: Material(
                      color: Colors.white,
                      shape: RoundedRectangleBorder(
                        borderRadius: BorderRadius.circular(16),
                        side: const BorderSide(color: AppColors.cardBorder),
                      ),
                      clipBehavior: Clip.antiAlias,
                      child: ListTile(
                        title: Text(
                          '${t.fromDistrict} → ${t.toDistrict}',
                          style: const TextStyle(
                            fontWeight: FontWeight.w800,
                            color: AppColors.darkCharcoal,
                          ),
                        ),
                        subtitle: Text(
                          '${dateFormat.format(t.departureDate)} · $freeKgText kg free',
                          style: const TextStyle(
                            fontSize: 12.5,
                            color: AppColors.ticketMutedText,
                          ),
                        ),
                        trailing: const Icon(
                          Icons.arrow_forward_ios,
                          size: 14,
                          color: AppColors.darkCharcoal,
                        ),
                        onTap: () {
                          final rootContext = rootNav.context;
                          Navigator.of(sheetContext).pop();
                          if (!rootContext.mounted) return;
                          _openMakeOfferSheet(
                            rootContext,
                            trip: t,
                            parcel: parcel,
                            currentUserId: currentUserId,
                          );
                        },
                      ),
                    ),
                  );
                }),
              ],
            ),
          ),
        );
      },
    );
  }

  void _showNoMatchingTripSheet(
    NavigatorState rootNav, {
    required GoRouter? router,
    required Parcel parcel,
    required String currentUserId,
    required bool hasOtherOpenTrips,
  }) {
    final deadlineText = DateFormat('EEE, d MMM').format(parcel.deadline);
    final weightText = parcel.weightKg.truncateToDouble() == parcel.weightKg
        ? parcel.weightKg.toInt().toString()
        : parcel.weightKg.toStringAsFixed(1);

    showModalBottomSheet<void>(
      context: rootNav.context,
      useRootNavigator: true,
      isScrollControlled: true,
      backgroundColor: const Color(0xFFF6F5EE),
      shape: const RoundedRectangleBorder(
        borderRadius: BorderRadius.vertical(top: Radius.circular(28)),
      ),
      builder: (sheetContext) {
        return SafeArea(
          child: Padding(
            padding: const EdgeInsets.fromLTRB(20, 14, 20, 24),
            child: Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.start,
              children: <Widget>[
                Center(
                  child: Container(
                    width: 44,
                    height: 4,
                    decoration: BoxDecoration(
                      color: AppColors.cardBorder,
                      borderRadius: BorderRadius.circular(2),
                    ),
                  ),
                ),
                const SizedBox(height: 16),
                const Text(
                  'Log a matching trip first',
                  style: TextStyle(
                    fontSize: 19,
                    fontWeight: FontWeight.w900,
                    color: AppColors.darkCharcoal,
                  ),
                ),
                const SizedBox(height: 8),
                Text(
                  hasOtherOpenTrips
                      ? 'None of your open trips match ${parcel.fromDistrict} → ${parcel.toDistrict} ($weightText kg by $deadlineText).'
                      : 'You haven\'t logged a trip from ${parcel.fromDistrict} to ${parcel.toDistrict} yet. Log it now and we\'ll take you right back to send your offer.',
                  style: const TextStyle(
                    fontSize: 13.5,
                    height: 1.4,
                    color: Color(0xFF5A6358),
                  ),
                ),
                const SizedBox(height: 18),
                Row(
                  children: <Widget>[
                    Expanded(
                      child: OutlinedButton(
                        onPressed: () => Navigator.of(sheetContext).pop(),
                        style: OutlinedButton.styleFrom(
                          foregroundColor: AppColors.darkCharcoal,
                          side: const BorderSide(color: AppColors.cardBorder),
                          minimumSize: const Size(0, 48),
                          shape: RoundedRectangleBorder(
                            borderRadius: BorderRadius.circular(24),
                          ),
                        ),
                        child: const Text('Cancel'),
                      ),
                    ),
                    const SizedBox(width: 10),
                    Expanded(
                      flex: 2,
                      child: FilledButton(
                        key: const Key('logTripToCarryButton'),
                        onPressed: () async {
                          final rootContext = rootNav.context;
                          Navigator.of(sheetContext).pop();
                          final Trip? createdTrip;
                          final suggestedDeparture = parcel.deadline.subtract(
                            const Duration(hours: 4),
                          );
                          if (router != null) {
                            final uri = Uri(
                              path: AppRoutes.newTrip,
                              queryParameters: <String, String>{
                                'fromDistrict': parcel.fromDistrict,
                                'toDistrict': parcel.toDistrict,
                                if (parcel.fromArea.isNotEmpty)
                                  'fromArea': parcel.fromArea,
                                if (parcel.toArea.isNotEmpty)
                                  'toArea': parcel.toArea,
                                'capacityKg': parcel.weightKg.toString(),
                                'deadlineMs': suggestedDeparture
                                    .millisecondsSinceEpoch
                                    .toString(),
                                if (parcel.categoryTags.isNotEmpty)
                                  'excludeTags': parcel.categoryTags.join(','),
                              },
                            );
                            createdTrip = await router.push<Trip>(uri.toString());
                          } else {
                            createdTrip = await rootNav.push<Trip>(
                              MaterialPageRoute<Trip>(
                                builder: (_) => PostTripPage(
                                  initialFromDistrict: parcel.fromDistrict,
                                  initialToDistrict: parcel.toDistrict,
                                  initialFromArea: parcel.fromArea,
                                  initialToArea: parcel.toArea,
                                  initialCapacityKg: parcel.weightKg,
                                  initialDepartureDate: suggestedDeparture,
                                  excludedNoCarryTags: parcel.categoryTags,
                                ),
                              ),
                            );
                          }

                          if (createdTrip != null && rootContext.mounted) {
                            _openMakeOfferSheet(
                              rootContext,
                              trip: createdTrip,
                              parcel: parcel,
                              currentUserId: currentUserId,
                            );
                          }
                        },
                        style: FilledButton.styleFrom(
                          backgroundColor: AppColors.darkCharcoal,
                          foregroundColor: Colors.white,
                          minimumSize: const Size(0, 48),
                          shape: RoundedRectangleBorder(
                            borderRadius: BorderRadius.circular(24),
                          ),
                          elevation: 0,
                        ),
                        child: const Text(
                          'Log trip & offer',
                          style: TextStyle(
                            fontSize: 14,
                            fontWeight: FontWeight.w800,
                          ),
                        ),
                      ),
                    ),
                  ],
                ),
              ],
            ),
          ),
        );
      },
    );
  }

  @override
  Widget build(BuildContext context) {
    final parcel = widget.parcel;
    final dateFormat = DateFormat('EEEE, d MMMM yyyy');
    final formattedDeadline = dateFormat.format(parcel.deadline);

    return Container(
      decoration: const BoxDecoration(
        color: Color(0xFFF6F5EE),
        borderRadius: BorderRadius.vertical(top: Radius.circular(28)),
      ),
      padding: const EdgeInsets.fromLTRB(20, 12, 20, 28),
      child: SafeArea(
        top: false,
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.start,
          children: <Widget>[
            // Grabber handle
            Center(
              child: Container(
                width: 44,
                height: 4,
                decoration: BoxDecoration(
                  color: AppColors.cardBorder,
                  borderRadius: BorderRadius.circular(2),
                ),
              ),
            ),
            const SizedBox(height: 16),

            // Title & Close Button
            Row(
              children: <Widget>[
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: <Widget>[
                      const Text(
                        'PARCEL REQUEST',
                        style: TextStyle(
                          fontSize: 11,
                          fontWeight: FontWeight.w800,
                          color: Color(0xFF7E867B),
                          letterSpacing: 1.2,
                        ),
                      ),
                      const SizedBox(height: 2),
                      Text(
                        '${parcel.title} · ${parcel.weightKg.toStringAsFixed(1)} kg',
                        style: const TextStyle(
                          fontSize: 20,
                          fontWeight: FontWeight.w900,
                          color: AppColors.darkCharcoal,
                          letterSpacing: -0.3,
                        ),
                      ),
                    ],
                  ),
                ),
                IconButton(
                  icon: const Icon(Icons.close, color: AppColors.darkCharcoal),
                  onPressed: () => Navigator.of(context).pop(),
                ),
              ],
            ),
            const SizedBox(height: 16),

            // Parcel Info Card
            Container(
              padding: const EdgeInsets.all(16),
              decoration: BoxDecoration(
                color: Colors.white,
                borderRadius: BorderRadius.circular(20),
                border: Border.all(color: const Color(0xFFE8E6DB)),
              ),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: <Widget>[
                  // Route
                  Row(
                    children: <Widget>[
                      const Icon(
                        Icons.place_outlined,
                        size: 18,
                        color: AppColors.darkCharcoal,
                      ),
                      const SizedBox(width: 8),
                      Expanded(
                        child: Text(
                          '${parcel.fromDistrict} (${parcel.fromArea.isNotEmpty ? parcel.fromArea : "City"}) → ${parcel.toDistrict} (${parcel.toArea.isNotEmpty ? parcel.toArea : "City"})',
                          style: const TextStyle(
                            fontSize: 13.5,
                            fontWeight: FontWeight.w700,
                            color: AppColors.darkCharcoal,
                          ),
                        ),
                      ),
                    ],
                  ),
                  const SizedBox(height: 10),

                  // Deadline
                  Row(
                    children: <Widget>[
                      const Icon(
                        Icons.event_outlined,
                        size: 18,
                        color: AppColors.darkCharcoal,
                      ),
                      const SizedBox(width: 8),
                      Expanded(
                        child: Text(
                          'Needed by: $formattedDeadline',
                          style: const TextStyle(
                            fontSize: 13.5,
                            fontWeight: FontWeight.w600,
                            color: AppColors.darkCharcoal,
                          ),
                        ),
                      ),
                    ],
                  ),
                  const SizedBox(height: 10),

                  // Sender profile
                  Row(
                    children: <Widget>[
                      const Icon(
                        Icons.person_outline_rounded,
                        size: 18,
                        color: AppColors.darkCharcoal,
                      ),
                      const SizedBox(width: 8),
                      Flexible(
                        child: Text(
                          parcel.senderName,
                          style: const TextStyle(
                            fontSize: 13.5,
                            fontWeight: FontWeight.w700,
                            color: AppColors.darkCharcoal,
                          ),
                          overflow: TextOverflow.ellipsis,
                        ),
                      ),
                      const SizedBox(width: 4),
                      const Icon(
                        Icons.check_circle,
                        size: 14,
                        color: Color(0xFF74A727),
                      ),
                      const SizedBox(width: 6),
                      const Text(
                        '· Verified Sender',
                        style: TextStyle(
                          fontSize: 12.5,
                          color: Color(0xFF6E786B),
                        ),
                      ),
                    ],
                  ),

                  // Offered fee
                  const SizedBox(height: 12),
                  const Divider(color: Color(0xFFEAE7DC), height: 1),
                  const SizedBox(height: 10),
                  Row(
                    mainAxisAlignment: MainAxisAlignment.spaceBetween,
                    children: <Widget>[
                      const Expanded(
                        child: Text(
                          'Sender\'s Proposed Reward:',
                          style: TextStyle(
                            fontSize: 13,
                            fontWeight: FontWeight.w600,
                            color: Color(0xFF6E786B),
                          ),
                        ),
                      ),
                      const SizedBox(width: 8),
                      Text(
                        '৳${parcel.offeredPrice.toInt()}',
                        style: const TextStyle(
                          fontSize: 22,
                          fontWeight: FontWeight.w900,
                          color: AppColors.darkCharcoal,
                          letterSpacing: -0.5,
                        ),
                      ),
                    ],
                  ),
                ],
              ),
            ),
            const SizedBox(height: 20),

            // Action Buttons
            Row(
              children: <Widget>[
                // Chat button
                OutlinedButton.icon(
                  onPressed: () {
                    final me = ref.read(currentUserProvider)?.id;
                    if (me == null || me.isEmpty || me == parcel.senderId) {
                      return;
                    }
                    final router = GoRouter.maybeOf(context);
                    Navigator.of(context).pop();
                    router?.push(
                      '${AppRoutes.chats}/${ChatIds.direct(me, parcel.senderId)}',
                      extra: parcel.senderName,
                    );
                  },
                  icon: const Icon(Icons.chat_bubble_outline_rounded, size: 18),
                  label: const Text('Message'),
                  style: OutlinedButton.styleFrom(
                    foregroundColor: AppColors.darkCharcoal,
                    side: const BorderSide(color: AppColors.cardBorder),
                    minimumSize: const Size(0, 48),
                    shape: RoundedRectangleBorder(
                      borderRadius: BorderRadius.circular(24),
                    ),
                  ),
                ),
                const SizedBox(width: 10),

                // Offer to carry with my trip
                Expanded(
                  child: FilledButton(
                    key: const Key('offerToCarryButton'),
                    onPressed: _isProcessingOffer ? null : _handleOfferToCarry,
                    style: FilledButton.styleFrom(
                      backgroundColor: AppColors.darkCharcoal,
                      foregroundColor: Colors.white,
                      minimumSize: const Size(0, 48),
                      shape: RoundedRectangleBorder(
                        borderRadius: BorderRadius.circular(24),
                      ),
                      elevation: 0,
                    ),
                    child: _isProcessingOffer
                        ? const SizedBox(
                            width: 20,
                            height: 20,
                            child: CircularProgressIndicator(
                              strokeWidth: 2,
                              color: Colors.white,
                            ),
                          )
                        : const Text(
                            'Offer to carry',
                            style: TextStyle(
                              fontSize: 14,
                              fontWeight: FontWeight.w800,
                            ),
                          ),
                  ),
                ),
              ],
            ),
          ],
        ),
      ),
    );
  }
}
