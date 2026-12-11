import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';

import '../../app/theme.dart';
import '../../core/auth/auth_controller.dart';
import '../../core/widgets/primary_button.dart';
import '../../core/widgets/shadow_scaffold.dart';
import '../home/home_screen.dart';

class LockScreen extends ConsumerStatefulWidget {
  static const route = '/lock';

  const LockScreen({super.key});

  @override
  ConsumerState<LockScreen> createState() => _LockScreenState();
}

class _LockScreenState extends ConsumerState<LockScreen> {
  final _controller = TextEditingController();
  String? _error;
  bool _busy = false;
  bool _promptedBiometrics = false;

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addPostFrameCallback((_) => _maybePromptBiometrics());
  }

  @override
  void dispose() {
    _controller.dispose();
    super.dispose();
  }

  Future<void> _maybePromptBiometrics() async {
    if (_promptedBiometrics || !mounted) return;
    final auth = ref.read(authControllerProvider);
    if (!auth.enabled || !auth.biometricEnabled) return;
    _promptedBiometrics = true;
    await _unlockWithBiometrics();
  }

  Future<void> _unlockWithSecret() async {
    final secret = _controller.text.trim();
    if (secret.isEmpty) {
      setState(() => _error = 'Enter your PIN or password');
      return;
    }
    setState(() {
      _busy = true;
      _error = null;
    });
    final ok = await ref.read(authControllerProvider.notifier).unlock(secret);
    if (!mounted) return;
    if (ok) {
      context.go(HomeScreen.route);
    } else {
      setState(() {
        _busy = false;
        _error = 'That PIN or password did not match';
      });
    }
  }

  Future<void> _unlockWithBiometrics() async {
    setState(() {
      _busy = true;
      _error = null;
    });
    final ok =
        await ref.read(authControllerProvider.notifier).unlockWithBiometrics();
    if (!mounted) return;
    if (ok) {
      context.go(HomeScreen.route);
    } else {
      setState(() {
        _busy = false;
        _error = 'Fingerprint unlock was cancelled. Enter your PIN or password.';
      });
    }
  }

  @override
  Widget build(BuildContext context) {
    final auth = ref.watch(authControllerProvider);
    final scheme = Theme.of(context).colorScheme;
    final isPin = auth.lockType == 'pin';

    return ShadowScaffold(
      padding: const EdgeInsets.all(AppSpacing.lg),
      body: Center(
        child: SingleChildScrollView(
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              Container(
                width: 96,
                height: 96,
                decoration: BoxDecoration(
                  color: scheme.primaryContainer,
                  shape: BoxShape.circle,
                ),
                child: Icon(Icons.lock_rounded, size: 46, color: scheme.primary),
              ),
              const SizedBox(height: AppSpacing.lg),
              Text(
                'SHADOW is locked',
                style: AppTypography.headlineSmall,
                textAlign: TextAlign.center,
              ),
              const SizedBox(height: AppSpacing.xs),
              Text(
                isPin
                    ? 'Enter your PIN to continue'
                    : 'Enter your password to continue',
                style: AppTypography.bodyMedium.copyWith(
                  color: scheme.onSurfaceVariant,
                ),
                textAlign: TextAlign.center,
              ),
              const SizedBox(height: AppSpacing.lg),
              TextField(
                controller: _controller,
                obscureText: true,
                autofocus: !auth.biometricEnabled,
                enabled: !_busy,
                keyboardType: isPin ? TextInputType.number : TextInputType.text,
                inputFormatters: isPin
                    ? [
                        FilteringTextInputFormatter.digitsOnly,
                        LengthLimitingTextInputFormatter(6),
                      ]
                    : null,
                textInputAction: TextInputAction.done,
                onSubmitted: (_) => _unlockWithSecret(),
                decoration: InputDecoration(
                  labelText: isPin ? 'PIN' : 'Password',
                  prefixIcon: Icon(isPin ? Icons.pin_outlined : Icons.key_outlined),
                  errorText: _error,
                ),
              ),
              const SizedBox(height: AppSpacing.md),
              PrimaryButton(
                label: 'Unlock',
                icon: Icons.lock_open_rounded,
                loading: _busy,
                onPressed: _unlockWithSecret,
              ),
              if (auth.biometricEnabled) ...[
                const SizedBox(height: AppSpacing.sm),
                TextButton.icon(
                  onPressed: _busy ? null : _unlockWithBiometrics,
                  icon: const Icon(Icons.fingerprint),
                  label: const Text('Unlock with fingerprint'),
                ),
              ],
            ],
          ),
        ),
      ),
    );
  }
}
