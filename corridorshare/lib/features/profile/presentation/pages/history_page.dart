import 'package:corridorshare/core/router/app_router.dart';
import 'package:corridorshare/core/theme/app_colors.dart';
import 'package:corridorshare/features/my_posts/domain/post_history_utils.dart';
import 'package:corridorshare/features/parcels/domain/entities/parcel.dart';
import 'package:corridorshare/features/parcels/domain/entities/parcel_status.dart';
import 'package:corridorshare/features/parcels/presentation/providers/parcel_providers.dart';
import 'package:corridorshare/features/trips/domain/entities/trip.dart';
import 'package:corridorshare/features/trips/domain/entities/trip_medium.dart';
import 'package:corridorshare/features/trips/domain/entities/trip_status.dart';
import 'package:corridorshare/features/trips/presentation/providers/trip_providers.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';
import 'package:intl/intl.dart';

class HistoryPage extends ConsumerStatefulWidget {
  const HistoryPage({super.key});

  @override
  ConsumerState<HistoryPage> createState() => _HistoryPageState();
}

class _HistoryPageState extends ConsumerState<HistoryPage>
    with SingleTickerProviderStateMixin {
  late final TabController _tabController;

  @override
  void initState() {
    super.initState();
    _tabController = TabController(length: 2, vsync: this);
    _tabController.addListener(() {
      if (!_tabController.indexIsChanging) {
        setState(() {});
      }
    });
  }

  @override
  void dispose() {
    _tabController.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      backgroundColor: AppColors.warmIvory,
      appBar: AppBar(
        backgroundColor: AppColors.warmIvory,
        elevation: 0,
        scrolledUnderElevation: 0,
        leading: IconButton(
          icon: const Icon(Icons.arrow_back, color: AppColors.darkCharcoal),
          onPressed: () => Navigator.of(context).maybePop(),
        ),
        title: const Text(
          'History',
          style: TextStyle(
            fontSize: 22,
            fontWeight: FontWeight.w900,
            color: AppColors.darkCharcoal,
            letterSpacing: -0.5,
          ),
        ),
      ),
      body: Column(
        children: <Widget>[
          // Segmented Pill Selector (Past Parcels | Past Trips)
          Container(
            height: 52,
            margin: const EdgeInsets.fromLTRB(16, 6, 16, 10),
            padding: const EdgeInsets.all(4),
            decoration: BoxDecoration(
              color: const Color(0xFFEBE8DC),
              borderRadius: BorderRadius.circular(26),
            ),
            child: Row(
              children: <Widget>[
                Expanded(
                  child: GestureDetector(
                    key: const Key('historyTabParcels'),
                    onTap: () {
                      _tabController.animateTo(0);
                      setState(() {});
                    },
                    behavior: HitTestBehavior.opaque,
                    child: AnimatedContainer(
                      duration: const Duration(milliseconds: 180),
                      decoration: BoxDecoration(
                        color: _tabController.index == 0
                            ? AppColors.limeAccent
                            : Colors.transparent,
                        borderRadius: BorderRadius.circular(22),
                      ),
                      alignment: Alignment.center,
                      child: Text(
                        'Past parcels',
                        style: TextStyle(
                          fontSize: 14.5,
                          fontWeight: _tabController.index == 0
                              ? FontWeight.w800
                              : FontWeight.w700,
                          color: _tabController.index == 0
                              ? AppColors.darkCharcoal
                              : AppColors.ticketMutedText,
                        ),
                      ),
                    ),
                  ),
                ),
                Expanded(
                  child: GestureDetector(
                    key: const Key('historyTabTrips'),
                    onTap: () {
                      _tabController.animateTo(1);
                      setState(() {});
                    },
                    behavior: HitTestBehavior.opaque,
                    child: AnimatedContainer(
                      duration: const Duration(milliseconds: 180),
                      decoration: BoxDecoration(
                        color: _tabController.index == 1
                            ? AppColors.limeAccent
                            : Colors.transparent,
                        borderRadius: BorderRadius.circular(22),
                      ),
                      alignment: Alignment.center,
                      child: Text(
                        'Past trips',
                        style: TextStyle(
                          fontSize: 14.5,
                          fontWeight: _tabController.index == 1
                              ? FontWeight.w800
                              : FontWeight.w700,
                          color: _tabController.index == 1
                              ? AppColors.darkCharcoal
                              : AppColors.ticketMutedText,
                        ),
                      ),
                    ),
                  ),
                ),
              ],
            ),
          ),

          Expanded(
            child: TabBarView(
              controller: _tabController,
              children: const <Widget>[
                _PastParcelsTab(),
                _PastTripsTab(),
              ],
            ),
          ),
        ],
      ),
    );
  }
}

class _PastParcelsTab extends ConsumerWidget {
  const _PastParcelsTab();

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final myParcelsAsync = ref.watch(myParcelsProvider);

    return myParcelsAsync.when(
      data: (parcels) {
        final now = DateTime.now();
        final pastParcels = parcels
            .where((p) => isParcelPast(p, now: now))
            .toList()
          ..sort((a, b) => b.deadline.compareTo(a.deadline));

        if (pastParcels.isEmpty) {
          return const _EmptyHistoryState(
            icon: Icons.inventory_2_outlined,
            title: 'No past parcels yet',
            subtitle:
                'Delivered, cancelled, or expired parcels will appear here.',
          );
        }

        return ListView.builder(
          padding: const EdgeInsets.only(top: 4, bottom: 32),
          itemCount: pastParcels.length,
          itemBuilder: (context, index) => _PastParcelCard(
            parcel: pastParcels[index],
            now: now,
          ),
        );
      },
      loading: () => const Center(child: CircularProgressIndicator()),
      error: (err, stack) => Center(child: Text(err.toString())),
    );
  }
}

class _PastTripsTab extends ConsumerWidget {
  const _PastTripsTab();

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final myTripsAsync = ref.watch(myTripsProvider);

    return myTripsAsync.when(
      data: (trips) {
        final now = DateTime.now();
        final pastTrips = trips
            .where((t) => isTripPast(t, now: now))
            .toList()
          ..sort((a, b) => b.departureDate.compareTo(a.departureDate));

        if (pastTrips.isEmpty) {
          return const _EmptyHistoryState(
            icon: Icons.history_rounded,
            title: 'No past trips yet',
            subtitle:
                'Completed, cancelled, or past-date trips will appear here.',
          );
        }

        return ListView.builder(
          padding: const EdgeInsets.only(top: 4, bottom: 32),
          itemCount: pastTrips.length,
          itemBuilder: (context, index) => _PastTripCard(
            trip: pastTrips[index],
            now: now,
          ),
        );
      },
      loading: () => const Center(child: CircularProgressIndicator()),
      error: (err, stack) => Center(child: Text(err.toString())),
    );
  }
}

class _PastParcelCard extends StatelessWidget {
  const _PastParcelCard({
    required this.parcel,
    required this.now,
  });

  final Parcel parcel;
  final DateTime now;

  @override
  Widget build(BuildContext context) {
    final dateFormatted = DateFormat('EEE d MMM').format(parcel.deadline);
    final notMatched = isParcelNotMatched(parcel, now: now);

    final Color bgColor;
    final Color textColor;
    final String label;

    if (notMatched) {
      bgColor = const Color(0xFFF3E7D6);
      textColor = const Color(0xFF8C5A1B);
      label = 'Not matched';
    } else if (parcel.status == ParcelStatus.delivered) {
      bgColor = const Color(0xFFC8EA3B);
      textColor = AppColors.darkCharcoal;
      label = 'Delivered';
    } else {
      bgColor = const Color(0xFFEBE8DC);
      textColor = AppColors.ticketMutedText;
      label = 'Cancelled';
    }

    return Container(
      margin: const EdgeInsets.symmetric(horizontal: 16, vertical: 8),
      padding: const EdgeInsets.all(18),
      decoration: BoxDecoration(
        color: Colors.white,
        borderRadius: BorderRadius.circular(22),
        border: Border.all(color: AppColors.cardBorder, width: 1.2),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: <Widget>[
          Row(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: <Widget>[
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: <Widget>[
                    Text(
                      '${parcel.title} · ${parcel.weightKg.toStringAsFixed(1)} kg',
                      style: const TextStyle(
                        fontSize: 16,
                        fontWeight: FontWeight.w900,
                        color: AppColors.darkCharcoal,
                        letterSpacing: -0.2,
                      ),
                    ),
                    const SizedBox(height: 3),
                    Text(
                      '${parcel.fromDistrict} → ${parcel.toDistrict} · $dateFormatted',
                      style: const TextStyle(
                        fontSize: 13,
                        fontWeight: FontWeight.w500,
                        color: AppColors.ticketMutedText,
                      ),
                    ),
                  ],
                ),
              ),
              const SizedBox(width: 12),
              Column(
                crossAxisAlignment: CrossAxisAlignment.end,
                children: <Widget>[
                  Container(
                    padding: const EdgeInsets.symmetric(
                      horizontal: 10,
                      vertical: 4,
                    ),
                    decoration: BoxDecoration(
                      color: bgColor,
                      borderRadius: BorderRadius.circular(12),
                    ),
                    child: Text(
                      label,
                      style: TextStyle(
                        fontSize: 12,
                        fontWeight: FontWeight.w800,
                        color: textColor,
                      ),
                    ),
                  ),
                  const SizedBox(height: 6),
                  Text(
                    '৳${parcel.offeredPrice.toInt()}',
                    style: const TextStyle(
                      fontSize: 18,
                      fontWeight: FontWeight.w900,
                      color: AppColors.darkCharcoal,
                    ),
                  ),
                ],
              ),
            ],
          ),
          if (!notMatched && parcel.status == ParcelStatus.delivered) ...<Widget>[
            const SizedBox(height: 12),
            SizedBox(
              width: double.infinity,
              height: 40,
              child: FilledButton(
                style: FilledButton.styleFrom(
                  backgroundColor: const Color(0xFFEFEEDA),
                  foregroundColor: AppColors.darkCharcoal,
                  elevation: 0,
                  shape: RoundedRectangleBorder(
                    borderRadius: BorderRadius.circular(20),
                  ),
                ),
                onPressed: () {
                  context.push('${AppRoutes.deals}/${parcel.id}?role=sender');
                },
                child: const Text(
                  'Open deal',
                  style: TextStyle(fontSize: 13.5, fontWeight: FontWeight.w800),
                ),
              ),
            ),
          ],
        ],
      ),
    );
  }
}

class _PastTripCard extends StatelessWidget {
  const _PastTripCard({
    required this.trip,
    required this.now,
  });

  final Trip trip;
  final DateTime now;

  @override
  Widget build(BuildContext context) {
    final formattedDate =
        DateFormat('EEE d MMM, h:mm a').format(trip.departureDate);
    final notMatched = isTripNotMatched(trip, now: now);

    final Color bgColor;
    final Color textColor;
    final String label;

    if (notMatched) {
      bgColor = const Color(0xFFF3E7D6);
      textColor = const Color(0xFF8C5A1B);
      label = 'Not matched';
    } else if (trip.status == TripStatus.cancelled) {
      bgColor = const Color(0xFFEBE8DC);
      textColor = AppColors.ticketMutedText;
      label = 'Cancelled';
    } else {
      bgColor = const Color(0xFFC8EA3B);
      textColor = AppColors.darkCharcoal;
      label = 'Completed';
    }

    final bookedText = trip.bookedKg.truncateToDouble() == trip.bookedKg
        ? trip.bookedKg.toInt().toString()
        : trip.bookedKg.toStringAsFixed(1);
    final capacityText = trip.capacityKg.truncateToDouble() == trip.capacityKg
        ? trip.capacityKg.toInt().toString()
        : trip.capacityKg.toStringAsFixed(1);

    final IconData mediumIcon = switch (trip.medium) {
      TripMedium.bus => Icons.directions_bus,
      TripMedium.train => Icons.train,
      TripMedium.plane => Icons.flight,
    };

    return Container(
      margin: const EdgeInsets.symmetric(horizontal: 16, vertical: 8),
      padding: const EdgeInsets.all(18),
      decoration: BoxDecoration(
        color: Colors.white,
        borderRadius: BorderRadius.circular(22),
        border: Border.all(color: AppColors.cardBorder, width: 1.2),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: <Widget>[
          Row(
            children: <Widget>[
              Expanded(
                child: Text(
                  '${trip.fromDistrict} → ${trip.toDistrict}',
                  style: const TextStyle(
                    fontSize: 16.5,
                    fontWeight: FontWeight.w800,
                    color: AppColors.darkCharcoal,
                    letterSpacing: -0.2,
                  ),
                ),
              ),
              const SizedBox(width: 8),
              Container(
                padding: const EdgeInsets.symmetric(
                  horizontal: 12,
                  vertical: 4,
                ),
                decoration: BoxDecoration(
                  color: bgColor,
                  borderRadius: BorderRadius.circular(14),
                ),
                child: Text(
                  label,
                  style: TextStyle(
                    fontSize: 12,
                    fontWeight: FontWeight.w800,
                    color: textColor,
                  ),
                ),
              ),
            ],
          ),
          if (trip.fromArea.isNotEmpty || trip.toArea.isNotEmpty) ...<Widget>[
            const SizedBox(height: 3),
            Text(
              '${trip.fromArea.isNotEmpty ? trip.fromArea : trip.fromDistrict} → ${trip.toArea.isNotEmpty ? trip.toArea : trip.toDistrict}',
              style: const TextStyle(
                fontSize: 13,
                fontWeight: FontWeight.w600,
                color: AppColors.darkCharcoal,
              ),
            ),
          ],
          const SizedBox(height: 4),
          Row(
            children: <Widget>[
              Icon(mediumIcon, size: 15, color: AppColors.ticketMutedText),
              const SizedBox(width: 5),
              Text(
                '${trip.medium.displayName} · $formattedDate',
                style: const TextStyle(
                  fontSize: 13,
                  fontWeight: FontWeight.w500,
                  color: AppColors.ticketMutedText,
                ),
              ),
            ],
          ),
          const SizedBox(height: 8),
          Text(
            '$bookedText of $capacityText kg carried',
            style: const TextStyle(
              fontSize: 13,
              fontWeight: FontWeight.w700,
              color: AppColors.darkCharcoal,
            ),
          ),
        ],
      ),
    );
  }
}

class _EmptyHistoryState extends StatelessWidget {
  const _EmptyHistoryState({
    required this.icon,
    required this.title,
    required this.subtitle,
  });

  final IconData icon;
  final String title;
  final String subtitle;

  @override
  Widget build(BuildContext context) {
    return Center(
      child: Padding(
        padding: const EdgeInsets.symmetric(horizontal: 24),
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
              child: Icon(
                icon,
                size: 38,
                color: AppColors.darkCharcoal,
              ),
            ),
            const SizedBox(height: 20),
            Text(
              title,
              style: const TextStyle(
                fontSize: 18,
                fontWeight: FontWeight.w800,
                color: AppColors.darkCharcoal,
              ),
            ),
            const SizedBox(height: 8),
            Text(
              subtitle,
              textAlign: TextAlign.center,
              style: const TextStyle(
                fontSize: 13.5,
                fontWeight: FontWeight.w500,
                height: 1.4,
                color: AppColors.ticketMutedText,
              ),
            ),
          ],
        ),
      ),
    );
  }
}

