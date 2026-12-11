import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';

import '../../app/routes.dart';
import '../../app/theme.dart';
import '../../core/auth/auth_controller.dart';
import '../../core/auth/auth_service.dart';
import '../../core/widgets/primary_button.dart';
import '../../core/widgets/shadow_scaffold.dart';
import '../../core/widgets/shell_app_bar.dart';
import '../home/home_screen.dart';

class AppLockSetupScreen extends ConsumerStatefulWidget {
  static const route = AppRoutes.lockSetup;

  const AppLockSetupScreen({super.key});

  @override
  ConsumerState<AppLockSetupScreen> createState() =>
      _AppLockSetupScreenState();
}

class _AppLockSetupScreenState extends ConsumerState<AppLockSetupScreen> {
  final _currentController = TextEditingController();
  final _secretController = TextEditingController();
  final _confirmController = TextEditingController();

  late String _type;
  late bool _biometric;
  bool? _canUseBiometrics;
  bool _busy = false;
  String? _error;
  String? _message;

  bool get _wasEnabled => ref.read(authControllerProvider).enabled;
  bool get _isPin => _type == 'pin';

  @override
  void initState() {
    super.initState();
    final auth = ref.read(authControllerProvider);
    _type = auth.lockType == 'password' ? 'password' : 'pin';
    _biometric = auth.biometricEnabled;
    _checkBiometrics();
  }

  @override
  void dispose() {
    _currentController.dispose();
    _secretController.dispose();
    _confirmController.dispose();
    super.dispose();
  }

  Future<void> _checkBiometrics() async {
    final available = await AuthService.instance.canUseBiometrics();
    if (!mounted) return;
    setState(() {
      _canUseBiometrics = available;
      if (!available) _biometric = false;
    });
  }

  Future<bool> _verifyCurrent() async {
    final current = _currentController.text.trim();
    if (current.isEmpty) {
      setState(() => _error = 'Enter your current PIN or password');
      return false;
    }
    final ok = await AuthService.instance.verify(current);
    if (!ok) {
      setState(() => _error = 'Your current PIN or password did not match');
    }
    return ok;
  }

  Future<void> _save() async {
    setState(() {
      _busy = true;
      _error = null;
      _message = null;
    });

    final wasEnabled = _wasEnabled;
    if (wasEnabled && !await _verifyCurrent()) {
      if (mounted) setState(() => _busy = false);
      return;
    }

    final secret = _secretController.text.trim();
    final confirm = _confirmController.text.trim();

    if (secret.isEmpty && wasEnabled) {
      await ref.read(authControllerProvider.notifier).setBiometric(_biometric);
      if (!mounted) return;
      setState(() {
        _busy = false;
        _message = 'Fingerprint unlock preference saved';
      });
      return;
    }

    final minLength = _isPin ? 4 : 6;
    if (secret.length < minLength) {
      setState(() {
        _busy = false;
        _error = _isPin
            ? 'Use at least 4 digits for your PIN'
            : 'Use at least 6 characters for your password';
      });
      return;
    }
    if (secret != confirm) {
      setState(() {
        _busy = false;
        _error = 'The two entries do not match';
      });
      return;
    }
    if (_biometric && _canUseBiometrics == false) {
      setState(() {
        _busy = false;
        _error = 'Fingerprint unlock is not available on this device';
      });
      return;
    }

    final ok = await ref.read(authControllerProvider.notifier).enable(
          type: _type,
          secret: secret,
          biometric: _biometric,
        );
    if (!mounted) return;
    if (!ok) {
      setState(() {
        _busy = false;
        _error = 'Could not save the app lock. Try again.';
      });
      return;
    }
    _finish('App lock is on');
  }

  Future<void> _disable() async {
    setState(() {
      _busy = true;
      _error = null;
      _message = null;
    });
    if (!await _verifyCurrent()) {
      if (mounted) setState(() => _busy = false);
      return;
    }
    await ref.read(authControllerProvider.notifier).disable();
    if (!mounted) return;
    _finish('App lock turned off');
  }

  void _finish(String message) {
    if (context.canPop()) {
      ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text(message)));
      context.pop();
      return;
    }
    context.go(HomeScreen.route);
  }

  void _skip() => context.go(HomeScreen.route);

  @override
  Widget build(BuildContext context) {
    final auth = ref.watch(authControllerProvider);
    final scheme = Theme.of(context).colorScheme;
    final firstTime = !auth.enabled;

    return ShadowScaffold(
      padding: const EdgeInsets.all(AppSpacing.md),
      appBar: ShellAppBar(
        title: firstTime ? 'Secure SHADOW' : 'App lock',
        subtitle: firstTime
            ? 'Set a PIN or password for this phone'
            : 'Change your PIN, password or fingerprint',
      ),
      body: ListView(
        children: [
          Card(
            child: Padding(
              padding: const EdgeInsets.all(AppSpacing.md),
              child: Row(
                children: [
                  Container(
                    width: 52,
                    height: 52,
                    decoration: BoxDecoration(
                      color: scheme.primaryContainer,
                      borderRadius: BorderRadius.circular(AppRadius.md),
                    ),
                    child: Icon(Icons.lock_rounded, color: scheme.primary),
                  ),
                  const SizedBox(width: AppSpacing.md),
                  Expanded(
                    child: Text(
                      firstTime
                          ? 'Your PIN and fingerprint stay on this phone and '
                              'are never uploaded. The app asks for them every '
                              'time it starts.'
                          : 'Enter your current PIN or password before '
                              'changing or turning off the lock.',
                      style: AppTypography.bodySmall.copyWith(
                        color: scheme.onSurfaceVariant,
                      ),
                    ),
                  ),
                ],
              ),
            ),
          ),
          const SizedBox(height: AppSpacing.md),
          if (!firstTime) ...[
            TextField(
              controller: _currentController,
              obscureText: true,
              enabled: !_busy,
              keyboardType: _isPin ? TextInputType.number : TextInputType.text,
              decoration: const InputDecoration(
                labelText: 'Current PIN or password',
                prefixIcon: Icon(Icons.lock_outline),
              ),
            ),
            const SizedBox(height: AppSpacing.md),
          ],
          SegmentedButton<String>(
            segments: const [
              ButtonSegment(
                value: 'pin',
                label: Text('PIN'),
                icon: Icon(Icons.pin_outlined),
              ),
              ButtonSegment(
                value: 'password',
                label: Text('Password'),
                icon: Icon(Icons.key_outlined),
              ),
            ],
            selected: {_type},
            onSelectionChanged: _busy
                ? null
                : (values) => setState(() => _type = values.first),
          ),
          const SizedBox(height: AppSpacing.md),
          TextField(
            controller: _secretController,
            obscureText: true,
            enabled: !_busy,
            keyboardType: _isPin ? TextInputType.number : TextInputType.text,
            inputFormatters: _isPin
                ? [
                    FilteringTextInputFormatter.digitsOnly,
                    LengthLimitingTextInputFormatter(6),
                  ]
                : null,
            decoration: InputDecoration(
              labelText: firstTime
                  ? (_isPin ? 'Choose a PIN' : 'Choose a password')
                  : (_isPin ? 'New PIN' : 'New password'),
              prefixIcon: Icon(_isPin ? Icons.pin_outlined : Icons.key_outlined),
              helperText: _isPin
                  ? '4 to 6 digits'
                  : 'At least 6 characters',
            ),
          ),
          const SizedBox(height: AppSpacing.sm),
          TextField(
            controller: _confirmController,
            obscureText: true,
            enabled: !_busy,
            keyboardType: _isPin ? TextInputType.number : TextInputType.text,
            inputFormatters: _isPin
                ? [
                    FilteringTextInputFormatter.digitsOnly,
                    LengthLimitingTextInputFormatter(6),
                  ]
                : null,
            decoration: InputDecoration(
              labelText: firstTime ? 'Confirm' : 'Confirm new entry',
              prefixIcon: const Icon(Icons.check_circle_outline),
            ),
          ),
          const SizedBox(height: AppSpacing.md),
          Card(
            child: SwitchListTile(
              value: _biometric,
              onChanged: _canUseBiometrics == true && !_busy
                  ? (value) => setState(() => _biometric = value)
                  : null,
              secondary: const Icon(Icons.fingerprint),
              title: Text('Fingerprint unlock', style: AppTypography.titleSmall),
              subtitle: Text(
                _canUseBiometrics == false
                    ? 'No enrolled fingerprint found on this device'
                    : 'Unlock with your enrolled fingerprint',
                style: AppTypography.bodySmall,
              ),
            ),
          ),
          if (_error != null) ...[
            const SizedBox(height: AppSpacing.sm),
            Text(
              _error!,
              style: AppTypography.bodySmall.copyWith(color: scheme.error),
            ),
          ],
          if (_message != null) ...[
            const SizedBox(height: AppSpacing.sm),
            Text(
              _message!,
              style: AppTypography.bodySmall.copyWith(color: scheme.primary),
            ),
          ],
          const SizedBox(height: AppSpacing.lg),
          PrimaryButton(
            label: firstTime ? 'Turn on app lock' : 'Save changes',
            icon: Icons.lock_rounded,
            loading: _busy,
            onPressed: _save,
          ),
          if (firstTime) ...[
            const SizedBox(height: AppSpacing.sm),
            PrimaryButton(
              label: 'Set up later',
              variant: PrimaryButtonVariant.text,
              onPressed: _busy ? null : _skip,
            ),
          ] else ...[
            const SizedBox(height: AppSpacing.sm),
            PrimaryButton(
              label: 'Turn off app lock',
              variant: PrimaryButtonVariant.text,
              onPressed: _busy ? null : _disable,
            ),
          ],
        ],
      ),
    );
  }
}
