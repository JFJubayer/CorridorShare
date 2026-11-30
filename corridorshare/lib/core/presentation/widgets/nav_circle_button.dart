import 'package:corridorshare/core/router/app_router.dart';
import 'package:corridorshare/core/theme/app_colors.dart';
import 'package:corridorshare/l10n/generated/app_localizations.dart';
import 'package:flutter/material.dart';
import 'package:go_router/go_router.dart';

/// Circular icon button used in top navigation bars across the warm-ivory UI.
class NavCircleButton extends StatelessWidget {
  const NavCircleButton({
    required this.icon,
    required this.onPressed,
    this.tooltip,
    super.key,
  });

  final IconData icon;
  final VoidCallback onPressed;
  final String? tooltip;

  @override
  Widget build(BuildContext context) {
    return Container(
      width: 44,
      height: 44,
      decoration: BoxDecoration(
        color: Colors.white,
        shape: BoxShape.circle,
        border: Border.all(
          color: AppColors.cardBorder,
          width: 1.0,
        ),
        boxShadow: const <BoxShadow>[
          BoxShadow(
            color: Color(0x0A000000),
            blurRadius: 8,
            offset: Offset(0, 2),
          ),
        ],
      ),
      child: IconButton(
        tooltip: tooltip,
        padding: EdgeInsets.zero,
        icon: Icon(
          icon,
          size: 20,
          color: AppColors.darkCharcoal,
        ),
        onPressed: onPressed,
      ),
    );
  }
}

/// Top-bar Home navigation button matching the Warm Ivory & Lime design system.
class HomeNavButton extends StatelessWidget {
  const HomeNavButton({super.key, this.onPressed});

  final VoidCallback? onPressed;

  @override
  Widget build(BuildContext context) {
    final l10n = AppLocalizations.of(context);
    return NavCircleButton(
      key: const Key('navHomeButton'),
      icon: Icons.home_rounded,
      tooltip: l10n.tabHome,
      onPressed: onPressed ?? () => context.go(AppRoutes.home),
    );
  }
}

