import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../../../core/services/pin_lock_service.dart';
import '../../../../core/theme/app_colors.dart';
import '../../../../core/theme/app_theme.dart';
import '../../../../core/theme/app_typography.dart';

/// Displays the Sanctuary Archival dialog for setting or changing the 6-digit
/// Fallback PIN. Returns `true` if a new PIN was saved, or `false`/`null` if
/// cancelled.
Future<bool?> showPinSetupDialog(
  BuildContext context,
  WidgetRef ref, {
  bool isChangingExisting = false,
}) {
  final pinLockService = ref.read(pinLockServiceProvider);
  return showDialog<bool>(
    context: context,
    barrierDismissible: false,
    builder: (dialogContext) => _PinSetupDialog(
      pinLockService: pinLockService,
      isChangingExisting: isChangingExisting,
    ),
  );
}

class _PinSetupDialog extends StatefulWidget {
  final PinLockService pinLockService;
  final bool isChangingExisting;

  const _PinSetupDialog({
    required this.pinLockService,
    required this.isChangingExisting,
  });

  @override
  State<_PinSetupDialog> createState() => _PinSetupDialogState();
}

class _PinSetupDialogState extends State<_PinSetupDialog> {
  final TextEditingController _currentPinController = TextEditingController();
  final TextEditingController _newPinController = TextEditingController();
  final TextEditingController _confirmPinController = TextEditingController();

  bool _isSaving = false;
  String? _errorMessage;

  @override
  void dispose() {
    _currentPinController.dispose();
    _newPinController.dispose();
    _confirmPinController.dispose();
    super.dispose();
  }

  void _clearErrorOnChange(String _) {
    if (_errorMessage != null) {
      setState(() {
        _errorMessage = null;
      });
    }
  }

  int _ceilSeconds(Duration? duration) {
    if (duration == null) return PinLockService.lockoutDuration.inSeconds;
    final secs = (duration.inMilliseconds / 1000).ceil();
    return secs < 1 ? 1 : secs;
  }

  Future<void> _handleSave() async {
    if (_isSaving) return;

    final currentPin = _currentPinController.text.trim();
    final newPin = _newPinController.text.trim();
    final confirmPin = _confirmPinController.text.trim();

    if (widget.isChangingExisting) {
      final activeLockout = widget.pinLockService.lockoutRemaining;
      if (activeLockout != null) {
        setState(() {
          _errorMessage =
              'Too many failed attempts. Try again in ${_ceilSeconds(activeLockout)}s.';
        });
        return;
      }

      if (!PinLockService.isValidPinFormat(currentPin)) {
        setState(() {
          _errorMessage = 'Please enter your current 6-digit PIN.';
        });
        return;
      }
    }

    if (!PinLockService.isValidPinFormat(newPin)) {
      setState(() {
        _errorMessage = 'PIN must be exactly 6 digits.';
      });
      return;
    }

    if (confirmPin != newPin) {
      setState(() {
        _errorMessage = 'PINs do not match. Please re-enter to confirm.';
      });
      return;
    }

    setState(() {
      _isSaving = true;
      _errorMessage = null;
    });

    try {
      if (widget.isChangingExisting) {
        final verification = await widget.pinLockService.verifyPin(currentPin);
        if (!mounted) return;

        switch (verification.status) {
          case PinVerificationStatus.success:
            break;
          case PinVerificationStatus.invalidPin:
            final remaining = verification.remainingAttempts;
            setState(() {
              _isSaving = false;
              _errorMessage =
                  'Current PIN is incorrect. $remaining ${remaining == 1 ? 'attempt' : 'attempts'} remaining.';
            });
            return;
          case PinVerificationStatus.lockedOut:
            setState(() {
              _isSaving = false;
              _errorMessage =
                  'Too many failed attempts. Try again in ${_ceilSeconds(verification.lockoutRemaining)}s.';
            });
            return;
          case PinVerificationStatus.notConfigured:
            setState(() {
              _isSaving = false;
              _errorMessage = 'No existing PIN found. Please set a new PIN.';
            });
            return;
        }
      }

      await widget.pinLockService.setPin(newPin);
      if (!mounted) return;
      Navigator.of(context).pop(true);
    } catch (_) {
      if (!mounted) return;
      setState(() {
        _isSaving = false;
        _errorMessage = 'Could not save PIN right now. Please try again.';
      });
    }
  }

  Widget _buildPinField({
    required Key fieldKey,
    required TextEditingController controller,
    required String label,
    required String hint,
    required TextInputAction textInputAction,
    ValueChanged<String>? onSubmitted,
  }) {
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Text(
          label,
          style: AppTypography.caption.copyWith(
            color: context.textSecondary,
            fontWeight: FontWeight.w600,
          ),
        ),
        const SizedBox(height: 6),
        TextField(
          key: fieldKey,
          controller: controller,
          enabled: !_isSaving,
          obscureText: true,
          keyboardType: TextInputType.number,
          textInputAction: textInputAction,
          maxLength: PinLockService.pinLength,
          inputFormatters: [
            FilteringTextInputFormatter.digitsOnly,
            LengthLimitingTextInputFormatter(PinLockService.pinLength),
          ],
          onChanged: _clearErrorOnChange,
          onSubmitted: onSubmitted,
          style: AppTypography.bodyPrimary.copyWith(
            color: context.textPrimary,
            letterSpacing: 4,
            fontWeight: FontWeight.w600,
          ),
          decoration: InputDecoration(
            hintText: hint,
            hintStyle: AppTypography.bodySecondary.copyWith(
              color: context.textSecondary,
              letterSpacing: 0,
            ),
            counterText: '',
            filled: true,
            fillColor: context.surfaceContainerLow,
            contentPadding: const EdgeInsets.symmetric(
              horizontal: 16,
              vertical: 14,
            ),
            border: OutlineInputBorder(
              borderRadius: BorderRadius.circular(AppTheme.inputRadius),
              borderSide: BorderSide(color: context.borderSubtle),
            ),
            enabledBorder: OutlineInputBorder(
              borderRadius: BorderRadius.circular(AppTheme.inputRadius),
              borderSide: BorderSide(color: context.borderSubtle),
            ),
            focusedBorder: OutlineInputBorder(
              borderRadius: BorderRadius.circular(AppTheme.inputRadius),
              borderSide: BorderSide(color: context.brandAccent, width: 1.5),
            ),
          ),
        ),
      ],
    );
  }

  @override
  Widget build(BuildContext context) {
    final title = widget.isChangingExisting
        ? 'Change Fallback PIN'
        : 'Set Fallback PIN';
    final subtitle = widget.isChangingExisting
        ? 'Verify your current PIN, then enter and confirm a new 6-digit PIN.'
        : 'Create a 6-digit PIN to unlock Domora whenever biometrics are unavailable.';

    return PopScope(
      canPop: !_isSaving,
      child: Dialog(
        key: const Key('pin_setup_dialog'),
      backgroundColor: context.surfaceCard,
      surfaceTintColor: Colors.transparent,
      shape: RoundedRectangleBorder(
        borderRadius: BorderRadius.circular(AppTheme.cardRadius),
        side: BorderSide(color: context.borderSubtle, width: 1),
      ),
      child: ConstrainedBox(
        constraints: const BoxConstraints(maxWidth: 420),
        child: SingleChildScrollView(
          padding: const EdgeInsets.all(24),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              Row(
                children: [
                  Container(
                    width: 40,
                    height: 40,
                    decoration: BoxDecoration(
                      color: context.brandAccent.withValues(alpha: 0.12),
                      borderRadius: BorderRadius.circular(12),
                    ),
                    child: Icon(
                      Icons.pin_outlined,
                      color: context.brandAccent,
                      size: 22,
                    ),
                  ),
                  const SizedBox(width: 12),
                  Expanded(
                    child: Text(
                      title,
                      style: AppTypography.sectionTitle.copyWith(
                        color: context.textPrimary,
                        fontSize: 18,
                      ),
                    ),
                  ),
                ],
              ),
              const SizedBox(height: 10),
              Text(
                subtitle,
                style: AppTypography.bodySecondary.copyWith(
                  color: context.textSecondary,
                ),
              ),
              const SizedBox(height: 20),
              if (widget.isChangingExisting) ...[
                _buildPinField(
                  fieldKey: const Key('current_pin_field'),
                  controller: _currentPinController,
                  label: 'Current PIN',
                  hint: 'Enter current 6-digit PIN',
                  textInputAction: TextInputAction.next,
                ),
                const SizedBox(height: 14),
              ],
              _buildPinField(
                fieldKey: const Key('new_pin_field'),
                controller: _newPinController,
                label: 'New 6-digit PIN',
                hint: 'Enter 6 digits',
                textInputAction: TextInputAction.next,
              ),
              const SizedBox(height: 14),
              _buildPinField(
                fieldKey: const Key('confirm_pin_field'),
                controller: _confirmPinController,
                label: 'Confirm 6-digit PIN',
                hint: 'Re-enter 6 digits',
                textInputAction: TextInputAction.done,
                onSubmitted: (_) => _handleSave(),
              ),
              if (_errorMessage != null) ...[
                const SizedBox(height: 14),
                Container(
                  padding: const EdgeInsets.symmetric(
                    horizontal: 12,
                    vertical: 10,
                  ),
                  decoration: BoxDecoration(
                    color: AppColors.statusDangerFill.withValues(
                      alpha: context.isDarkMode ? 0.15 : 1.0,
                    ),
                    borderRadius: BorderRadius.circular(10),
                    border: Border.all(
                      color: AppColors.statusDangerStroke.withValues(alpha: 0.6),
                    ),
                  ),
                  child: Text(
                    _errorMessage!,
                    key: const Key('pin_setup_error'),
                    style: AppTypography.caption.copyWith(
                      color: context.isDarkMode
                          ? AppColors.statusDangerStroke
                          : AppColors.statusDangerText,
                    ),
                  ),
                ),
              ],
              const SizedBox(height: 22),
              Row(
                children: [
                  Expanded(
                    child: OutlinedButton(
                      onPressed: _isSaving
                          ? null
                          : () => Navigator.of(context).pop(false),
                      style: OutlinedButton.styleFrom(
                        minimumSize: const Size(0, 48),
                        foregroundColor: context.textPrimary,
                        side: BorderSide(color: context.borderSubtle, width: 1.2),
                      ),
                      child: const Text('Cancel'),
                    ),
                  ),
                  const SizedBox(width: 12),
                  Expanded(
                    child: ElevatedButton(
                      key: const Key('save_pin_button'),
                      onPressed: _isSaving ? null : _handleSave,
                      style: ElevatedButton.styleFrom(
                        minimumSize: const Size(0, 48),
                      ),
                      child: _isSaving
                          ? const SizedBox(
                              width: 18,
                              height: 18,
                              child: CircularProgressIndicator(
                                strokeWidth: 2,
                                color: AppColors.brandOnPrimary,
                              ),
                            )
                          : Text(widget.isChangingExisting ? 'Update PIN' : 'Save PIN'),
                    ),
                  ),
                ],
              ),
            ],
          ),
        ),
      ),
      ),
    );
  }
}
