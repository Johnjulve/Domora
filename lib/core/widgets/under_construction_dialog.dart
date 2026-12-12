import 'package:flutter/material.dart';

import '../theme/app_colors.dart';
import '../theme/app_theme.dart';
import '../theme/app_typography.dart';

/// Displays an explicit notice for workflows that are actively under construction,
/// ensuring zero silent or inert UI actions.
void showUnderConstructionNotice(
  BuildContext context, {
  required String featureName,
  required String scheduledPhase,
}) {
  showDialog<void>(
    context: context,
    builder: (ctx) => AlertDialog(
      backgroundColor: ctx.surfaceCard,
      surfaceTintColor: Colors.transparent,
      shape: RoundedRectangleBorder(
        borderRadius: BorderRadius.circular(20),
        side: BorderSide(color: ctx.borderSubtle),
      ),
      icon: Container(
        padding: const EdgeInsets.all(12),
        decoration: BoxDecoration(
          color: ctx.isDarkMode
              ? AppTheme.darkBrandSecondary.withValues(alpha: 0.16)
              : AppColors.brandAccentSage,
          borderRadius: BorderRadius.circular(50),
        ),
        child: Icon(
          Icons.construction_rounded,
          color: ctx.brandAccent,
          size: 28,
        ),
      ),
      title: Text(
        'Feature Under Construction',
        style: AppTypography.cardTitle.copyWith(
          fontSize: 18,
          color: ctx.textPrimary,
        ),
        textAlign: TextAlign.center,
      ),
      content: Text(
        '$featureName is currently scheduled for implementation in $scheduledPhase.',
        style: AppTypography.bodyPrimary.copyWith(
          color: ctx.textSecondary,
        ),
        textAlign: TextAlign.center,
      ),
      actionsAlignment: MainAxisAlignment.center,
      actions: [
        ElevatedButton(
          style: ElevatedButton.styleFrom(
            backgroundColor: Theme.of(ctx).colorScheme.primary,
            foregroundColor: Theme.of(ctx).colorScheme.onPrimary,
            minimumSize: const Size(120, 44),
          ),
          onPressed: () => Navigator.of(ctx).pop(),
          child: const Text('Understood'),
        ),
      ],
    ),
  );
}
