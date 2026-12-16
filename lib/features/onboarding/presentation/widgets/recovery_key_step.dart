import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../../../core/services/recovery_key_service.dart';
import '../../../../core/theme/app_colors.dart';
import '../../../../core/theme/app_theme.dart';
import '../../../../core/theme/app_typography.dart';
import 'onboarding_shared_widgets.dart';

/// Step 4: Sanctuary Recovery Key generation and confirmation.
class RecoveryKeyStep extends ConsumerStatefulWidget {
  final VoidCallback onFinish;

  const RecoveryKeyStep({super.key, required this.onFinish});

  @override
  ConsumerState<RecoveryKeyStep> createState() => _RecoveryKeyStepState();
}

class _RecoveryKeyStepState extends ConsumerState<RecoveryKeyStep> {
  static const Color _darkWarningFill = Color(0xFF2B2210);
  static const Color _darkWarningStroke = Color(0xFF785212);
  static const Color _darkWarningText = Color(0xFFFCD34D);

  List<String>? _recoveryWords;
  bool _isLoading = true;
  String? _errorMessage;
  bool _hasCopiedKey = false;
  bool _hasConfirmedKey = false;

  @override
  void initState() {
    super.initState();
    _loadRecoveryKey();
  }

  Future<void> _loadRecoveryKey({bool isRetry = false}) async {
    if (isRetry) {
      setState(() {
        _isLoading = true;
        _errorMessage = null;
      });
    }

    try {
      final words = await ref.read(recoveryKeyServiceProvider).getOrCreateRecoveryKey();
      if (!mounted) return;
      setState(() {
        _recoveryWords = words;
        _isLoading = false;
      });
    } catch (_) {
      if (!mounted) return;
      setState(() {
        _errorMessage = 'Unable to generate your recovery key. Please try again.';
        _isLoading = false;
      });
    }
  }

  @override
  Widget build(BuildContext context) {
    final messenger = ScaffoldMessenger.of(context);
    final isDark = context.isDarkMode;
    final warningFill = isDark ? _darkWarningFill : AppColors.statusWarningFill;
    final warningStroke = isDark ? _darkWarningStroke : AppColors.statusWarningStroke;
    final warningText = isDark ? _darkWarningText : AppColors.statusWarningText;
    final words = _recoveryWords;
    final hasLoadedWords = !_isLoading && words != null && words.length == 12;

    return SingleChildScrollView(
      padding: const EdgeInsets.symmetric(horizontal: 24, vertical: 12),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          const OnboardingProgressIndicator(activeStep: 4),
          const SizedBox(height: 16),
          const OnboardingCategoryPill(
            icon: Icons.verified_user_outlined,
            label: 'Zero-Knowledge Vault',
          ),
          const SizedBox(height: 10),
          Text(
            'Save your recovery key',
            style: AppTypography.pageHeader.copyWith(color: context.textPrimary),
          ),
          const SizedBox(height: 4),
          Text(
            'Keep these 12 sanctuary words somewhere safe. They are your sole master key.',
            style: AppTypography.bodySecondary.copyWith(color: context.textSecondary),
          ),
          const SizedBox(height: 16),

          // Important Warning Banner
          Container(
            padding: const EdgeInsets.all(14),
            decoration: BoxDecoration(
              color: warningFill,
              borderRadius: BorderRadius.circular(16),
              border: Border.all(color: warningStroke),
            ),
            child: Row(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Icon(Icons.shield, color: warningText, size: 22),
                const SizedBox(width: 10),
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(
                        'Important Security Notice',
                        style: AppTypography.cardTitle.copyWith(
                          fontSize: 13,
                          color: warningText,
                        ),
                      ),
                      const SizedBox(height: 3),
                      Text(
                        "You'll need this to restore your data on a new phone. Because your records are privately encrypted on-device, we cannot recover it for you.",
                        style: AppTypography.caption.copyWith(color: warningText),
                      ),
                    ],
                  ),
                ),
              ],
            ),
          ),
          const SizedBox(height: 16),

          // 12-Word Passphrase Card
          Card(
            child: Padding(
              padding: const EdgeInsets.all(16.0),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  Row(
                    mainAxisAlignment: MainAxisAlignment.spaceBetween,
                    children: [
                      Row(
                        children: [
                          Icon(Icons.key, size: 16, color: context.brandAccent),
                          const SizedBox(width: 6),
                          Text(
                            '12-Word Passphrase',
                            style: AppTypography.cardTitle.copyWith(color: context.textPrimary),
                          ),
                        ],
                      ),
                      Text(
                        'BIP-39 Standard',
                        style: AppTypography.badge.copyWith(color: context.textTertiary),
                      ),
                    ],
                  ),
                  const Divider(height: 20),

                  if (_isLoading)
                    Padding(
                      padding: const EdgeInsets.symmetric(vertical: 28),
                      child: Column(
                        children: [
                          SizedBox(
                            width: 24,
                            height: 24,
                            child: CircularProgressIndicator(
                              strokeWidth: 2.5,
                              color: context.brandAccent,
                            ),
                          ),
                          const SizedBox(height: 12),
                          Text(
                            'Generating your 12-word recovery key...',
                            style: AppTypography.caption.copyWith(color: context.textSecondary),
                          ),
                        ],
                      ),
                    )
                  else if (_errorMessage != null || !hasLoadedWords)
                    Padding(
                      padding: const EdgeInsets.symmetric(vertical: 20),
                      child: Column(
                        children: [
                          const Icon(
                            Icons.error_outline_rounded,
                            color: AppColors.statusDangerStroke,
                            size: 28,
                          ),
                          const SizedBox(height: 8),
                          Text(
                            _errorMessage ?? 'Recovery key unavailable.',
                            style: AppTypography.caption.copyWith(color: context.textSecondary),
                            textAlign: TextAlign.center,
                          ),
                          const SizedBox(height: 10),
                          TextButton.icon(
                            key: const Key('retry_recovery_key_button'),
                            onPressed: () => _loadRecoveryKey(isRetry: true),
                            icon: const Icon(Icons.refresh_rounded, size: 16),
                            label: const Text('Try Again'),
                          ),
                        ],
                      ),
                    )
                  else
                    // 3x4 Words Grid
                    GridView.builder(
                      key: const Key('recovery_key_words_grid'),
                      shrinkWrap: true,
                      physics: const NeverScrollableScrollPhysics(),
                      gridDelegate: const SliverGridDelegateWithFixedCrossAxisCount(
                        crossAxisCount: 3,
                        crossAxisSpacing: 8,
                        mainAxisSpacing: 8,
                        childAspectRatio: 2.2,
                      ),
                      itemCount: words.length,
                      itemBuilder: (ctx, idx) {
                        final numStr = (idx + 1).toString().padLeft(2, '0');
                        final word = words[idx];
                        return Container(
                          key: Key('recovery_word_${idx + 1}'),
                          padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 4),
                          decoration: BoxDecoration(
                            color: context.surfaceContainerLow,
                            borderRadius: BorderRadius.circular(10),
                            border: Border.all(color: context.borderSubtle),
                          ),
                          child: Row(
                            children: [
                              Text(
                                numStr,
                                style: AppTypography.caption.copyWith(
                                  fontSize: 10,
                                  color: context.textTertiary,
                                ),
                              ),
                              const SizedBox(width: 6),
                              Expanded(
                                child: Text(
                                  word,
                                  style: AppTypography.caption.copyWith(
                                    fontWeight: FontWeight.w600,
                                    color: context.textPrimary,
                                  ),
                                  overflow: TextOverflow.ellipsis,
                                ),
                              ),
                            ],
                          ),
                        );
                      },
                    ),
                  const SizedBox(height: 16),

                  // Copy Action Button
                  OutlinedButton.icon(
                    style: OutlinedButton.styleFrom(
                      minimumSize: const Size.fromHeight(42),
                    ),
                    onPressed: hasLoadedWords
                        ? () {
                            Clipboard.setData(ClipboardData(text: words.join(' ')));
                            setState(() => _hasCopiedKey = true);
                            messenger.showSnackBar(
                              SnackBar(
                                content: const Text('Recovery key copied to clipboard!'),
                                backgroundColor:
                                    isDark ? AppTheme.darkBrandPrimary : AppColors.brandPrimary,
                              ),
                            );
                          }
                        : null,
                    icon: Icon(_hasCopiedKey ? Icons.check : Icons.copy, size: 16),
                    label: Text(_hasCopiedKey ? 'Copied to Clipboard' : 'Copy 12 Words'),
                  ),
                ],
              ),
            ),
          ),
          const SizedBox(height: 14),

          // Checkbox confirmation
          InkWell(
            borderRadius: BorderRadius.circular(14),
            onTap: hasLoadedWords
                ? () => setState(() => _hasConfirmedKey = !_hasConfirmedKey)
                : null,
            child: Container(
              padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 12),
              decoration: BoxDecoration(
                color: context.surfaceCard,
                borderRadius: BorderRadius.circular(14),
                border: Border.all(
                  color: _hasConfirmedKey ? context.brandAccent : context.borderSubtle,
                ),
              ),
              child: Row(
                children: [
                  Checkbox(
                    value: _hasConfirmedKey,
                    activeColor: context.brandAccent,
                    onChanged: hasLoadedWords
                        ? (val) => setState(() => _hasConfirmedKey = val ?? false)
                        : null,
                  ),
                  const SizedBox(width: 6),
                  Expanded(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Text(
                          "I've saved my recovery key",
                          style: AppTypography.cardTitle.copyWith(color: context.textPrimary),
                        ),
                        const SizedBox(height: 2),
                        Text(
                          'I understand Domora cannot restore my records without it.',
                          style: AppTypography.caption.copyWith(color: context.textSecondary),
                        ),
                      ],
                    ),
                  ),
                ],
              ),
            ),
          ),
          const SizedBox(height: 24),

          // Primary Finish Button
          ElevatedButton(
            onPressed: (hasLoadedWords && _hasConfirmedKey) ? widget.onFinish : null,
            child: const Row(
              mainAxisAlignment: MainAxisAlignment.center,
              children: [
                Text('Finish & Enter Domora'),
                SizedBox(width: 8),
                Icon(Icons.arrow_forward, size: 18),
              ],
            ),
          ),
          const SizedBox(height: 16),
        ],
      ),
    );
  }
}
