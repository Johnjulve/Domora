import 'package:flutter/material.dart';

import '../theme/app_colors.dart';
import '../theme/app_theme.dart';
import '../theme/app_typography.dart';

/// Reusable Sanctuary Archival confirmation dialog with full-pill action buttons.
class SanctuaryConfirmDialog extends StatelessWidget {
  final String title;
  final String? message;
  final String? highlightedSubject;
  final Widget? content;
  final String cancelLabel;
  final String confirmLabel;
  final bool isDestructive;
  final VoidCallback? onCancel;
  final VoidCallback? onConfirm;

  const SanctuaryConfirmDialog({
    super.key,
    required this.title,
    this.message,
    this.highlightedSubject,
    this.content,
    this.cancelLabel = 'Cancel',
    this.confirmLabel = 'Move to Trash',
    this.isDestructive = true,
    this.onCancel,
    this.onConfirm,
  });

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final isDark = theme.brightness == Brightness.dark;
    final colorScheme = theme.colorScheme;

    final confirmBg = isDestructive
        ? (isDark ? const Color(0xFFC62828) : AppColors.statusDangerText)
        : colorScheme.primary;
    final confirmFg = isDestructive ? Colors.white : colorScheme.onPrimary;

    return Dialog(
      backgroundColor: context.surfaceCard,
      surfaceTintColor: Colors.transparent,
      insetPadding: const EdgeInsets.symmetric(horizontal: 24),
      shape: RoundedRectangleBorder(
        borderRadius: BorderRadius.circular(20),
        side: BorderSide(color: context.borderSubtle),
      ),
      child: Padding(
        padding: const EdgeInsets.all(24),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Text(
              title,
              style: AppTypography.sectionTitle.copyWith(
                fontSize: 20,
                fontWeight: FontWeight.w700,
                color: context.textPrimary,
              ),
            ),
            if (content != null || message != null) ...[
              const SizedBox(height: 12),
              if (content != null)
                content!
              else
                _buildMessageText(context),
            ],
            const SizedBox(height: 24),
            Row(
              children: [
                Expanded(
                  child: SizedBox(
                    height: 46,
                    child: OutlinedButton(
                      onPressed: onCancel,
                      style: OutlinedButton.styleFrom(
                        minimumSize: const Size(0, 46),
                        padding: const EdgeInsets.symmetric(horizontal: 12),
                        foregroundColor: context.textPrimary,
                        side: BorderSide(color: context.borderSubtle),
                        shape: RoundedRectangleBorder(
                          borderRadius: BorderRadius.circular(999),
                        ),
                        textStyle: const TextStyle(
                          fontSize: 15,
                          fontWeight: FontWeight.w600,
                        ),
                      ),
                      child: FittedBox(
                        fit: BoxFit.scaleDown,
                        child: Text(
                          cancelLabel,
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                        ),
                      ),
                    ),
                  ),
                ),
                const SizedBox(width: 12),
                Expanded(
                  child: SizedBox(
                    height: 46,
                    child: ElevatedButton(
                      onPressed: onConfirm,
                      style: ElevatedButton.styleFrom(
                        minimumSize: const Size(0, 46),
                        padding: const EdgeInsets.symmetric(horizontal: 12),
                        elevation: 0,
                        shadowColor: Colors.transparent,
                        backgroundColor: confirmBg,
                        foregroundColor: confirmFg,
                        shape: RoundedRectangleBorder(
                          borderRadius: BorderRadius.circular(999),
                        ),
                        textStyle: const TextStyle(
                          fontSize: 15,
                          fontWeight: FontWeight.w700,
                        ),
                      ),
                      child: FittedBox(
                        fit: BoxFit.scaleDown,
                        child: Text(
                          confirmLabel,
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                        ),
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

  Widget _buildMessageText(BuildContext context) {
    final baseStyle = AppTypography.bodyPrimary.copyWith(
      color: context.textSecondary,
    );
    if (highlightedSubject != null && highlightedSubject!.isNotEmpty) {
      return Text.rich(
        TextSpan(
          style: baseStyle,
          children: [
            TextSpan(
              text: highlightedSubject,
              style: baseStyle.copyWith(
                fontWeight: FontWeight.w700,
                color: context.textPrimary,
              ),
            ),
            if (message != null && message!.isNotEmpty) TextSpan(text: message),
          ],
        ),
      );
    }
    return Text(message ?? '', style: baseStyle);
  }
}

/// Shows a [SanctuaryConfirmDialog] and resolves to `true` if confirmed,
/// `false` if cancelled, or `null` if dismissed.
Future<bool?> showSanctuaryConfirmDialog({
  required BuildContext context,
  required String title,
  String? message,
  String? highlightedSubject,
  Widget? content,
  String cancelLabel = 'Cancel',
  String confirmLabel = 'Move to Trash',
  bool isDestructive = true,
}) {
  return showDialog<bool>(
    context: context,
    builder: (ctx) => SanctuaryConfirmDialog(
      title: title,
      message: message,
      highlightedSubject: highlightedSubject,
      content: content,
      cancelLabel: cancelLabel,
      confirmLabel: confirmLabel,
      isDestructive: isDestructive,
      onCancel: () => Navigator.of(ctx).pop(false),
      onConfirm: () => Navigator.of(ctx).pop(true),
    ),
  );
}
