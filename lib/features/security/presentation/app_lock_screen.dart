import 'dart:convert';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../../core/services/biometric_service.dart';
import '../../../core/services/pin_lock_service.dart';
import '../../../core/services/recovery_key_service.dart';
import '../../../core/theme/app_colors.dart';
import '../../../core/theme/app_theme.dart';
import '../../../core/theme/app_typography.dart';

enum _LockUnlockMode {
  biometric,
  pin,
  recoveryKey,
}

/// Screen 4: Sanctuary App Lock Screen.
/// Protects the user's private records and vault with biometric authentication,
/// an optional PBKDF2-verified 6-digit Fallback PIN, and emergency 12-word
/// Recovery Key verification.
class AppLockScreen extends StatelessWidget {
  final VoidCallback onUnlocked;
  final bool autoPrompt;

  const AppLockScreen({
    super.key,
    required this.onUnlocked,
    this.autoPrompt = true,
  });

  @override
  Widget build(BuildContext context) {
    final content = _AppLockScreenContent(
      onUnlocked: onUnlocked,
      autoPrompt: autoPrompt,
    );
    if (Overlay.maybeOf(context) != null) {
      return content;
    }
    return _LocalOverlayHost(child: content);
  }
}

/// Provides a local [Overlay] when [AppLockScreen] is mounted above the app's
/// [Navigator] (e.g. inside [MaterialApp.builder]) so [TextField] selection
/// overlays and [Tooltip] widgets work without requiring an extra [Navigator].
class _LocalOverlayHost extends StatefulWidget {
  final Widget child;

  const _LocalOverlayHost({required this.child});

  @override
  State<_LocalOverlayHost> createState() => _LocalOverlayHostState();
}

class _LocalOverlayHostState extends State<_LocalOverlayHost> {
  late final OverlayEntry _entry = OverlayEntry(
    builder: (_) => widget.child,
  );

  @override
  void didUpdateWidget(covariant _LocalOverlayHost oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.child != widget.child) {
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (mounted) {
          _entry.markNeedsBuild();
        }
      });
    }
  }

  @override
  Widget build(BuildContext context) {
    return Overlay(initialEntries: [_entry]);
  }
}

class _AppLockScreenContent extends ConsumerStatefulWidget {
  final VoidCallback onUnlocked;
  final bool autoPrompt;

  const _AppLockScreenContent({
    required this.onUnlocked,
    this.autoPrompt = true,
  });

  @override
  ConsumerState<_AppLockScreenContent> createState() => _AppLockScreenState();
}

class _AppLockScreenState extends ConsumerState<_AppLockScreenContent> {
  final TextEditingController _pinController = TextEditingController();
  final TextEditingController _recoveryKeyController = TextEditingController();

  bool _isAuthenticating = false;
  bool _isVerifyingPin = false;
  bool _isVerifyingRecoveryKey = false;
  bool _hasPin = false;
  bool _hasRecoveryKey = false;
  bool _securityStateLoaded = false;
  _LockUnlockMode _activeMode = _LockUnlockMode.biometric;
  String? _errorMessage;

  @override
  void initState() {
    super.initState();
    _loadSecurityCapabilities();
    if (widget.autoPrompt) {
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (!mounted) return;
        _triggerBiometricAuth();
      });
    }
  }

  @override
  void dispose() {
    _pinController.dispose();
    _recoveryKeyController.dispose();
    super.dispose();
  }

  Future<void> _loadSecurityCapabilities() async {
    final pinService = ref.read(pinLockServiceProvider);
    final recoveryService = ref.read(recoveryKeyServiceProvider);

    try {
      final results = await Future.wait<dynamic>([
        pinService.hasPin(),
        recoveryService.getRecoveryKey(),
        pinService.getLockoutRemaining(),
      ]);

      if (!mounted) return;

      final hasPin = results[0] as bool;
      final storedRecoveryKey = results[1] as List<String>?;

      setState(() {
        _hasPin = hasPin;
        _hasRecoveryKey = storedRecoveryKey != null && storedRecoveryKey.isNotEmpty;
      });
    } catch (_) {
      if (!mounted) return;
      setState(() {
        _errorMessage = 'Unable to access secure device storage. Please try again.';
      });
    } finally {
      if (mounted) {
        setState(() {
          _securityStateLoaded = true;
        });
      }
    }
  }

  int _ceilSeconds(Duration? duration) {
    if (duration == null) return PinLockService.lockoutDuration.inSeconds;
    final secs = (duration.inMilliseconds / 1000).ceil();
    return secs < 1 ? 1 : secs;
  }

  Future<void> _triggerBiometricAuth() async {
    if (!mounted || _isAuthenticating) return;

    setState(() {
      _isAuthenticating = true;
      _errorMessage = null;
    });

    final biometricService = ref.read(biometricServiceProvider);
    final success = await biometricService.authenticate(
      localizedReason: 'Scan fingerprint or face to unlock Domora',
      biometricOnly: false,
    );

    if (!mounted) return;

    setState(() {
      _isAuthenticating = false;
    });

    if (success) {
      widget.onUnlocked();
    } else {
      setState(() {
        if (_hasPin) {
          _errorMessage =
              'Authentication could not be completed. Try again or unlock with your PIN.';
        } else if (_hasRecoveryKey) {
          _errorMessage =
              'Authentication could not be completed. Try again or unlock with your Recovery Key.';
        } else {
          _errorMessage =
              'Authentication could not be completed. Try again using device biometrics or system passcode.';
        }
      });
    }
  }

  void _openPinMode() {
    final activeLockout = ref.read(pinLockServiceProvider).lockoutRemaining;
    setState(() {
      _activeMode = _activeMode == _LockUnlockMode.pin
          ? _LockUnlockMode.biometric
          : _LockUnlockMode.pin;
      _errorMessage = activeLockout != null && _activeMode == _LockUnlockMode.pin
          ? 'Too many failed attempts. Try again in ${_ceilSeconds(activeLockout)}s.'
          : null;
    });
  }

  void _openRecoveryKeyMode() {
    setState(() {
      _activeMode = _LockUnlockMode.recoveryKey;
      _errorMessage = null;
    });
  }

  void _returnToBiometricMode() {
    setState(() {
      _activeMode = _LockUnlockMode.biometric;
      _errorMessage = null;
    });
  }

  Future<void> _verifyPin() async {
    if (!mounted || _isVerifyingPin) return;

    final pinLockService = ref.read(pinLockServiceProvider);
    final activeLockout = pinLockService.lockoutRemaining;
    if (activeLockout != null) {
      setState(() {
        _errorMessage =
            'Too many failed attempts. Try again in ${_ceilSeconds(activeLockout)}s.';
      });
      return;
    }

    final pin = _pinController.text.trim();
    if (!PinLockService.isValidPinFormat(pin)) {
      setState(() {
        _errorMessage = 'Please enter your 6-digit PIN.';
      });
      return;
    }

    setState(() {
      _isVerifyingPin = true;
      _errorMessage = null;
    });

    try {
      final result = await pinLockService.verifyPin(pin);
      if (!mounted) return;

      switch (result.status) {
        case PinVerificationStatus.success:
          _pinController.clear();
          widget.onUnlocked();
          return;
        case PinVerificationStatus.invalidPin:
          _pinController.clear();
          final remaining = result.remainingAttempts;
          setState(() {
            _errorMessage =
                'Incorrect PIN. $remaining ${remaining == 1 ? 'attempt' : 'attempts'} remaining.';
          });
          return;
        case PinVerificationStatus.lockedOut:
          _pinController.clear();
          setState(() {
            _errorMessage =
                'Too many failed attempts. Try again in ${_ceilSeconds(result.lockoutRemaining)}s.';
          });
          return;
        case PinVerificationStatus.notConfigured:
          _pinController.clear();
          setState(() {
            _hasPin = false;
            _activeMode = _LockUnlockMode.biometric;
            _errorMessage = 'No Fallback PIN is configured on this device.';
          });
          return;
      }
    } catch (_) {
      if (!mounted) return;
      setState(() {
        _errorMessage = 'Unable to verify PIN right now. Please try again.';
      });
    } finally {
      if (mounted) {
        setState(() {
          _isVerifyingPin = false;
        });
      }
    }
  }

  Future<void> _verifyRecoveryKey() async {
    if (!mounted || _isVerifyingRecoveryKey) return;

    setState(() {
      _isVerifyingRecoveryKey = true;
      _errorMessage = null;
    });

    try {
      final recoveryService = ref.read(recoveryKeyServiceProvider);
      final storedWords = await recoveryService.getRecoveryKey();
      if (!mounted) return;

      if (storedWords == null || storedWords.isEmpty) {
        setState(() {
          _hasRecoveryKey = false;
          _errorMessage =
              'No Recovery Key is stored on this device. Unlock using your device biometrics or system passcode.';
        });
        return;
      }

      final enteredWords = recoveryService.normalizeWords(_recoveryKeyController.text);
      final isMatch = _constantTimeWordListEquals(enteredWords, storedWords);

      if (isMatch) {
        _recoveryKeyController.clear();
        widget.onUnlocked();
      } else {
        setState(() {
          _errorMessage =
              'Recovery Key does not match. Verify all 12 words and try again.';
        });
      }
    } catch (_) {
      if (!mounted) return;
      setState(() {
        _errorMessage = 'Unable to verify Recovery Key right now. Please try again.';
      });
    } finally {
      if (mounted) {
        setState(() {
          _isVerifyingRecoveryKey = false;
        });
      }
    }
  }

  /// Constant-time comparison of two normalized word lists without short-circuiting
  /// on mismatched words or character positions.
  bool _constantTimeWordListEquals(List<String> a, List<String> b) {
    if (a.length != b.length) return false;
    var diff = 0;
    for (var i = 0; i < a.length; i++) {
      final bytesA = utf8.encode(a[i]);
      final bytesB = utf8.encode(b[i]);
      diff |= bytesA.length ^ bytesB.length;
      final maxLen = bytesA.length > bytesB.length ? bytesA.length : bytesB.length;
      for (var j = 0; j < maxLen; j++) {
        final byteA = j < bytesA.length ? bytesA[j] : 0;
        final byteB = j < bytesB.length ? bytesB[j] : 0;
        diff |= byteA ^ byteB;
      }
    }
    return diff == 0;
  }

  Widget _buildSanctuaryEmblem(BuildContext context, {required bool compact}) {
    final outerSize = compact ? 104.0 : 170.0;
    final middleSize = compact ? 80.0 : 130.0;
    final innerSize = compact ? 56.0 : 90.0;
    final iconSize = compact ? 28.0 : 44.0;

    final outerColor = context.isDarkMode
        ? context.brandAccent.withValues(alpha: 0.10)
        : AppColors.brandAccentSage.withValues(alpha: 0.6);
    final middleColor = context.isDarkMode
        ? context.brandAccent.withValues(alpha: 0.18)
        : AppColors.brandAccentSage;

    return Center(
      child: Container(
        width: outerSize,
        height: outerSize,
        decoration: BoxDecoration(
          shape: BoxShape.circle,
          color: outerColor,
        ),
        child: Center(
          child: Container(
            width: middleSize,
            height: middleSize,
            decoration: BoxDecoration(
              shape: BoxShape.circle,
              color: middleColor,
            ),
            child: Center(
              child: Container(
                width: innerSize,
                height: innerSize,
                decoration: BoxDecoration(
                  shape: BoxShape.circle,
                  color: context.surfaceCard,
                  border: Border.all(color: context.borderSubtle, width: 1),
                  boxShadow: [
                    BoxShadow(
                      color: Colors.black.withValues(
                        alpha: context.isDarkMode ? 0.3 : 0.08,
                      ),
                      blurRadius: 10,
                      offset: const Offset(0, 4),
                    ),
                  ],
                ),
                child: Icon(
                  Icons.fingerprint,
                  size: iconSize,
                  color: context.brandAccent,
                ),
              ),
            ),
          ),
        ),
      ),
    );
  }

  Widget _buildPinEntryCard(BuildContext context) {
    return Container(
      padding: const EdgeInsets.all(20),
      decoration: BoxDecoration(
        color: context.surfaceCard,
        borderRadius: BorderRadius.circular(AppTheme.cardRadius),
        border: Border.all(color: context.borderSubtle, width: 1),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Row(
            children: [
              Icon(Icons.pin_outlined, size: 20, color: context.brandAccent),
              const SizedBox(width: 8),
              Expanded(
                child: Text(
                  'Enter 6-digit Fallback PIN',
                  style: AppTypography.cardTitle.copyWith(
                    color: context.textPrimary,
                  ),
                ),
              ),
              IconButton(
                onPressed: _isVerifyingPin ? null : _returnToBiometricMode,
                icon: Icon(Icons.close, size: 20, color: context.textSecondary),
                tooltip: 'Close PIN entry',
                visualDensity: VisualDensity.compact,
              ),
            ],
          ),
          const SizedBox(height: 12),
          TextField(
            key: const Key('lock_pin_input'),
            controller: _pinController,
            enabled: !_isVerifyingPin,
            obscureText: true,
            keyboardType: TextInputType.number,
            textInputAction: TextInputAction.done,
            maxLength: PinLockService.pinLength,
            inputFormatters: [
              FilteringTextInputFormatter.digitsOnly,
              LengthLimitingTextInputFormatter(PinLockService.pinLength),
            ],
            onSubmitted: (_) => _verifyPin(),
            style: AppTypography.bodyPrimary.copyWith(
              color: context.textPrimary,
              letterSpacing: 6,
              fontWeight: FontWeight.w600,
            ),
            textAlign: TextAlign.center,
            decoration: InputDecoration(
              hintText: '6-digit PIN',
              hintStyle: AppTypography.bodySecondary.copyWith(
                color: context.textSecondary,
                letterSpacing: 0,
              ),
              counterText: '',
              filled: true,
              fillColor: context.surfaceContainerLow,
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
          const SizedBox(height: 14),
          SizedBox(
            width: double.infinity,
            child: ElevatedButton(
              key: const Key('submit_pin_button'),
              onPressed: _isVerifyingPin ? null : _verifyPin,
              child: _isVerifyingPin
                  ? const SizedBox(
                      width: 18,
                      height: 18,
                      child: CircularProgressIndicator(
                        strokeWidth: 2,
                        color: AppColors.brandOnPrimary,
                      ),
                    )
                  : const Text('Verify PIN'),
            ),
          ),
        ],
      ),
    );
  }

  Widget _buildRecoveryKeyCard(BuildContext context) {
    final showMissingNotice = _securityStateLoaded && !_hasRecoveryKey;

    return Container(
      padding: const EdgeInsets.all(20),
      decoration: BoxDecoration(
        color: context.surfaceCard,
        borderRadius: BorderRadius.circular(AppTheme.cardRadius),
        border: Border.all(color: context.borderSubtle, width: 1),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Row(
            children: [
              Icon(Icons.vpn_key_outlined, size: 20, color: context.brandAccent),
              const SizedBox(width: 8),
              Expanded(
                child: Text(
                  'Emergency Recovery Key',
                  style: AppTypography.cardTitle.copyWith(
                    color: context.textPrimary,
                  ),
                ),
              ),
              IconButton(
                onPressed: _isVerifyingRecoveryKey ? null : _returnToBiometricMode,
                icon: Icon(Icons.close, size: 20, color: context.textSecondary),
                tooltip: 'Close Recovery Key entry',
                visualDensity: VisualDensity.compact,
              ),
            ],
          ),
          const SizedBox(height: 10),
          if (showMissingNotice)
            Container(
              key: const Key('recovery_key_missing_notice'),
              padding: const EdgeInsets.all(14),
              decoration: BoxDecoration(
                color: context.surfaceContainerLow,
                borderRadius: BorderRadius.circular(12),
                border: Border.all(color: context.borderSubtle),
              ),
              child: Text(
                'No Recovery Key is stored on this device. Unlock using your device biometrics or system passcode, then back up your Recovery Key in Settings.',
                style: AppTypography.bodySecondary.copyWith(
                  color: context.textSecondary,
                ),
              ),
            )
          else ...[
            Text(
              'Enter all 12 words of your household Recovery Key separated by spaces.',
              style: AppTypography.bodySecondary.copyWith(
                color: context.textSecondary,
              ),
            ),
            const SizedBox(height: 12),
            TextField(
              key: const Key('recovery_unlock_input'),
              controller: _recoveryKeyController,
              enabled: !_isVerifyingRecoveryKey,
              minLines: 2,
              maxLines: 3,
              autocorrect: false,
              enableSuggestions: false,
              textInputAction: TextInputAction.done,
              onSubmitted: (_) => _verifyRecoveryKey(),
              style: AppTypography.bodyPrimary.copyWith(
                color: context.textPrimary,
              ),
              decoration: InputDecoration(
                hintText: 'word1 word2 word3 ... word12',
                hintStyle: AppTypography.bodySecondary.copyWith(
                  color: context.textSecondary,
                ),
                filled: true,
                fillColor: context.surfaceContainerLow,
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
            const SizedBox(height: 14),
            SizedBox(
              width: double.infinity,
              child: ElevatedButton(
                key: const Key('submit_recovery_unlock_button'),
                onPressed: _isVerifyingRecoveryKey ? null : _verifyRecoveryKey,
                child: _isVerifyingRecoveryKey
                    ? const SizedBox(
                        width: 18,
                        height: 18,
                        child: CircularProgressIndicator(
                          strokeWidth: 2,
                          color: AppColors.brandOnPrimary,
                        ),
                      )
                    : const Text('Unlock with Recovery Key'),
              ),
            ),
          ],
        ],
      ),
    );
  }

  Widget _buildActionSection(BuildContext context) {
    final biometricPrimaryButton = SizedBox(
      width: double.infinity,
      child: ElevatedButton.icon(
        key: const Key('unlock_biometrics_button'),
        onPressed: _isAuthenticating ? null : _triggerBiometricAuth,
        icon: _isAuthenticating
            ? const SizedBox(
                width: 18,
                height: 18,
                child: CircularProgressIndicator(
                  strokeWidth: 2,
                  color: AppColors.brandOnPrimary,
                ),
              )
            : const Icon(Icons.fingerprint),
        label: Text(
          _isAuthenticating ? 'Authenticating...' : 'Unlock with Biometrics',
        ),
      ),
    );

    final biometricSecondaryButton = SizedBox(
      width: double.infinity,
      child: OutlinedButton.icon(
        key: const Key('unlock_biometrics_button'),
        onPressed: _isAuthenticating ? null : _triggerBiometricAuth,
        style: OutlinedButton.styleFrom(
          foregroundColor: context.textPrimary,
          side: BorderSide(color: context.borderSubtle, width: 1.5),
        ),
        icon: Icon(Icons.fingerprint, color: context.brandAccent),
        label: Text(
          _isAuthenticating ? 'Authenticating...' : 'Unlock with Biometrics',
        ),
      ),
    );

    switch (_activeMode) {
      case _LockUnlockMode.biometric:
        return Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            biometricPrimaryButton,
            const SizedBox(height: 12),
            if (_hasPin) ...[
              SizedBox(
                width: double.infinity,
                child: OutlinedButton.icon(
                  key: const Key('unlock_with_pin_button'),
                  onPressed: _openPinMode,
                  style: OutlinedButton.styleFrom(
                    foregroundColor: context.textPrimary,
                    side: BorderSide(color: context.borderSubtle, width: 1.5),
                  ),
                  icon: Icon(Icons.pin_outlined, color: context.brandAccent),
                  label: const Text('Unlock with PIN'),
                ),
              ),
              const SizedBox(height: 8),
              Center(
                child: TextButton(
                  key: const Key('unlock_with_recovery_key_button'),
                  onPressed: _openRecoveryKeyMode,
                  child: Text(
                    'Unlock with Recovery Key',
                    style: AppTypography.bodySecondary.copyWith(
                      color: context.textSecondary,
                      fontWeight: FontWeight.w600,
                    ),
                  ),
                ),
              ),
            ] else
              SizedBox(
                width: double.infinity,
                child: OutlinedButton.icon(
                  key: const Key('unlock_with_recovery_key_button'),
                  onPressed: _openRecoveryKeyMode,
                  style: OutlinedButton.styleFrom(
                    foregroundColor: context.textPrimary,
                    side: BorderSide(color: context.borderSubtle, width: 1.5),
                  ),
                  icon: Icon(Icons.vpn_key_outlined, color: context.brandAccent),
                  label: const Text('Unlock with Recovery Key'),
                ),
              ),
          ],
        );

      case _LockUnlockMode.pin:
        return Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            _buildPinEntryCard(context),
            const SizedBox(height: 12),
            biometricSecondaryButton,
            const SizedBox(height: 8),
            Center(
              child: TextButton(
                key: const Key('unlock_with_recovery_key_button'),
                onPressed: _openRecoveryKeyMode,
                child: Text(
                  'Forgot PIN? Unlock with Recovery Key',
                  style: AppTypography.bodySecondary.copyWith(
                    color: context.textSecondary,
                    fontWeight: FontWeight.w600,
                  ),
                ),
              ),
            ),
          ],
        );

      case _LockUnlockMode.recoveryKey:
        return Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            _buildRecoveryKeyCard(context),
            const SizedBox(height: 12),
            biometricSecondaryButton,
            if (_hasPin) ...[
              const SizedBox(height: 8),
              Center(
                child: TextButton(
                  key: const Key('unlock_with_pin_button'),
                  onPressed: _openPinMode,
                  child: Text(
                    'Use Fallback PIN instead',
                    style: AppTypography.bodySecondary.copyWith(
                      color: context.textSecondary,
                      fontWeight: FontWeight.w600,
                    ),
                  ),
                ),
              ),
            ],
          ],
        );
    }
  }

  @override
  Widget build(BuildContext context) {
    final compactHeader = _activeMode != _LockUnlockMode.biometric;

    return Scaffold(
      backgroundColor: context.surfaceCanvas,
      body: SafeArea(
        child: LayoutBuilder(
          builder: (context, constraints) {
            return SingleChildScrollView(
              padding: const EdgeInsets.symmetric(
                horizontal: 24.0,
                vertical: 28.0,
              ),
              child: ConstrainedBox(
                constraints: BoxConstraints(
                  minHeight: (constraints.maxHeight - 56.0).clamp(0.0, double.infinity),
                ),
                child: Column(
                  mainAxisAlignment: MainAxisAlignment.spaceBetween,
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: [
                    Padding(
                      padding: EdgeInsets.only(top: compactHeader ? 8.0 : 36.0),
                      child: Column(
                        children: [
                          _buildSanctuaryEmblem(context, compact: compactHeader),
                          SizedBox(height: compactHeader ? 16 : 32),
                          Text(
                            'Domora is Locked',
                            style: AppTypography.pageHeader.copyWith(
                              color: context.textPrimary,
                            ),
                            textAlign: TextAlign.center,
                          ),
                          const SizedBox(height: 8),
                          Text(
                            'Scan your fingerprint or face to access your private sanctuary vault',
                            style: AppTypography.bodySecondary.copyWith(
                              color: context.textSecondary,
                            ),
                            textAlign: TextAlign.center,
                          ),
                          if (_errorMessage != null) ...[
                            const SizedBox(height: 16),
                            Container(
                              padding: const EdgeInsets.symmetric(
                                horizontal: 14,
                                vertical: 10,
                              ),
                              decoration: BoxDecoration(
                                color: AppColors.statusDangerFill.withValues(
                                  alpha: context.isDarkMode ? 0.15 : 1.0,
                                ),
                                borderRadius: BorderRadius.circular(12),
                                border: Border.all(
                                  color: AppColors.statusDangerStroke.withValues(
                                    alpha: 0.6,
                                  ),
                                ),
                              ),
                              child: Text(
                                _errorMessage!,
                                key: const Key('lock_error_message'),
                                style: AppTypography.caption.copyWith(
                                  color: context.isDarkMode
                                      ? AppColors.statusDangerStroke
                                      : AppColors.statusDangerText,
                                ),
                                textAlign: TextAlign.center,
                              ),
                            ),
                          ],
                        ],
                      ),
                    ),
                    const SizedBox(height: 24),
                    _buildActionSection(context),
                  ],
                ),
              ),
            );
          },
        ),
      ),
    );
  }
}
