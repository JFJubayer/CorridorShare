import 'package:corridorshare/core/theme/app_colors.dart';
import 'package:corridorshare/core/utils/format_bdt.dart';
import 'package:corridorshare/features/offers/domain/entities/offer.dart';
import 'package:flutter/material.dart';

/// Terms Summary Dialog (Part 1.4):
/// "You agree to: ..."
/// Locks the terms snapshot before an offer is agreed or submitted.
class TermsSummaryDialog extends StatelessWidget {
  const TermsSummaryDialog({
    required this.offer,
    required this.isProposer,
    this.receiverName,
    this.receiverPhone,
    super.key,
  });

  final Offer offer;
  final bool isProposer;
  final String? receiverName;
  final String? receiverPhone;

  static Future<bool?> show(
    BuildContext context, {
    required Offer offer,
    required bool isProposer,
    String? receiverName,
    String? receiverPhone,
  }) {
    return showDialog<bool>(
      context: context,
      barrierDismissible: false,
      builder: (ctx) => TermsSummaryDialog(
        offer: offer,
        isProposer: isProposer,
        receiverName: receiverName,
        receiverPhone: receiverPhone,
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    const bgWarmIvory = Color(0xFFF6F4EB);
    const darkCharcoal = Color(0xFF16211A);
    const cardBorderColor = Color(0xFFE8E6DB);
    const limeAccent = Color(0xFFCFE02C);

    final agreedTerms = offer.terms;
    final rName = receiverName ?? agreedTerms?.receiverName ?? 'Recipient';
    final rPhone = receiverPhone ?? agreedTerms?.receiverPhone;

    return Dialog(
      backgroundColor: bgWarmIvory,
      shape: RoundedRectangleBorder(
        borderRadius: BorderRadius.circular(24),
        side: const BorderSide(color: cardBorderColor, width: 1.2),
      ),
      insetPadding: const EdgeInsets.symmetric(horizontal: 20, vertical: 24),
      child: ConstrainedBox(
        constraints: const BoxConstraints(maxWidth: 440),
        child: SingleChildScrollView(
          padding: const EdgeInsets.all(24),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.start,
            children: <Widget>[
              // Header
              Row(
                children: <Widget>[
                  Container(
                    padding: const EdgeInsets.all(10),
                    decoration: BoxDecoration(
                      color: darkCharcoal,
                      borderRadius: BorderRadius.circular(14),
                    ),
                    child: const Icon(
                      Icons.handshake_outlined,
                      color: limeAccent,
                      size: 22,
                    ),
                  ),
                  const SizedBox(width: 14),
                  const Expanded(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: <Widget>[
                        Text(
                          'Terms Agreement',
                          style: TextStyle(
                            fontSize: 18,
                            fontWeight: FontWeight.w800,
                            color: darkCharcoal,
                            letterSpacing: -0.3,
                          ),
                        ),
                        SizedBox(height: 2),
                        Text(
                          'Review agreed terms before proceeding',
                          style: TextStyle(
                            fontSize: 12.5,
                            fontWeight: FontWeight.w500,
                            color: Color(0xFF6B7280),
                          ),
                        ),
                      ],
                    ),
                  ),
                ],
              ),
              const SizedBox(height: 20),

              // Title "You agree to:"
              const Text(
                'You agree to:',
                style: TextStyle(
                  fontSize: 14,
                  fontWeight: FontWeight.w700,
                  color: darkCharcoal,
                ),
              ),
              const SizedBox(height: 12),

              // Terms list
              Container(
                decoration: BoxDecoration(
                  color: Colors.white,
                  borderRadius: BorderRadius.circular(16),
                  border: Border.all(color: cardBorderColor),
                ),
                padding: const EdgeInsets.all(16),
                child: Column(
                  children: <Widget>[
                    _TermRow(
                      icon: Icons.payments_outlined,
                      title: 'Proposed price',
                      description: '${formatBdt(offer.price)} in demo credit only',
                      highlightColor: darkCharcoal,
                    ),
                    const Divider(height: 18, color: cardBorderColor),
                    _TermRow(
                      icon: Icons.route_outlined,
                      title: 'Route',
                      description: '${offer.fromDistrict} → ${offer.toDistrict}',
                    ),
                    const Divider(height: 18, color: cardBorderColor),
                    _TermRow(
                      icon: Icons.person_pin_circle_outlined,
                      title: 'Receiver Details',
                      description: rPhone == null || rPhone.isEmpty
                          ? rName
                          : '$rName ($rPhone)',
                    ),
                    const Divider(height: 18, color: cardBorderColor),
                    const _TermRow(
                      icon: Icons.schedule_outlined,
                      title: 'Demo wallet',
                      description: 'No real money is held or transferred.',
                    ),
                    const Divider(height: 18, color: cardBorderColor),
                    const _TermRow(
                      icon: Icons.security_outlined,
                      title: 'After both people accept',
                      description: 'You cannot cancel in the app. Report a problem from Deals if needed.',
                    ),
                  ],
                ),
              ),
              const SizedBox(height: 24),

              // Action buttons
              Row(
                children: <Widget>[
                  Expanded(
                    child: OutlinedButton(
                      style: OutlinedButton.styleFrom(
                        padding: const EdgeInsets.symmetric(vertical: 14),
                        shape: RoundedRectangleBorder(
                          borderRadius: BorderRadius.circular(14),
                        ),
                        side: const BorderSide(color: cardBorderColor),
                      ),
                      onPressed: () => Navigator.of(context).pop(false),
                      child: const Text(
                        'Cancel',
                        style: TextStyle(
                          color: Color(0xFF4B5563),
                          fontWeight: FontWeight.w600,
                        ),
                      ),
                    ),
                  ),
                  const SizedBox(width: 12),
                  Expanded(
                    flex: 2,
                    child: ElevatedButton(
                      key: const Key('confirmTermsButton'),
                      style: ElevatedButton.styleFrom(
                        backgroundColor: darkCharcoal,
                        foregroundColor: limeAccent,
                        padding: const EdgeInsets.symmetric(vertical: 14),
                        elevation: 0,
                        shape: RoundedRectangleBorder(
                          borderRadius: BorderRadius.circular(14),
                        ),
                      ),
                      onPressed: () => Navigator.of(context).pop(true),
                      child: Text(
                        isProposer ? 'Confirm & Propose' : 'I Agree & Accept',
                        style: const TextStyle(
                          fontWeight: FontWeight.w700,
                          fontSize: 14.5,
                        ),
                      ),
                    ),
                  ),
                ],
              ),
            ],
          ),
        ),
      ),
    );
  }
}

class _TermRow extends StatelessWidget {
  const _TermRow({
    required this.icon,
    required this.title,
    required this.description,
    this.highlightColor,
  });

  final IconData icon;
  final String title;
  final String description;
  final Color? highlightColor;

  @override
  Widget build(BuildContext context) {
    return Row(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: <Widget>[
        Icon(icon, size: 18, color: highlightColor ?? const Color(0xFF6B7280)),
        const SizedBox(width: 12),
        Expanded(
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: <Widget>[
              Text(
                title,
                style: TextStyle(
                  fontSize: 12.5,
                  fontWeight: FontWeight.w700,
                  color: highlightColor ?? AppColors.darkCharcoal,
                ),
              ),
              const SizedBox(height: 2),
              Text(
                description,
                style: const TextStyle(
                  fontSize: 12,
                  fontWeight: FontWeight.w500,
                  color: Color(0xFF4B5563),
                  height: 1.25,
                ),
              ),
            ],
          ),
        ),
      ],
    );
  }
}
