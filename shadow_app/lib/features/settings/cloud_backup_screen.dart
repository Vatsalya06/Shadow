import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:go_router/go_router.dart';

import '../../app/routes.dart';
import '../../app/theme.dart';
import '../../core/widgets/shell_app_bar.dart';
import '../sos/cloud_account_service.dart';
import '../sos/recording_delivery_service.dart';

class CloudBackupScreen extends StatefulWidget {
  static const route = '/cloud-backup';

  const CloudBackupScreen({super.key});

  @override
  State<CloudBackupScreen> createState() => _CloudBackupScreenState();
}

class _CloudBackupScreenState extends State<CloudBackupScreen> {
  final _email = TextEditingController();
  bool _busy = false;
  String? _status;
  bool _statusOk = true;

  @override
  void initState() {
    super.initState();
    final account = CloudAccountService.instance;
    _email.text = account.email;
    account.addListener(_onChange);
    RecordingDeliveryService.instance.addListener(_onChange);
    if (!account.initialized) {
      account.initialize().then((_) {
        if (mounted) _email.text = CloudAccountService.instance.email;
      });
    }
  }

  @override
  void dispose() {
    CloudAccountService.instance.removeListener(_onChange);
    RecordingDeliveryService.instance.removeListener(_onChange);
    _email.dispose();
    super.dispose();
  }

  void _onChange() {
    if (!mounted) return;
    setState(() {});
  }

  void _setStatus(String text, {bool ok = true}) {
    if (!mounted) return;
    setState(() {
      _status = text;
      _statusOk = ok;
    });
  }

  Future<void> _connect() async {
    setState(() => _busy = true);
    _setStatus('Creating/connecting your cloud account...');
    try {
      final ok = await CloudAccountService.instance.connect(_email.text);
      if (!ok) {
        _setStatus(
          CloudAccountService.instance.lastError ?? 'Could not connect cloud account.',
          ok: false,
        );
        return;
      }
      RecordingDeliveryService.instance.applyCloudConfig();
      final result = await RecordingDeliveryService.instance.testCloudConfig();
      if (result.ok) {
        _setStatus(
          'Cloud backup connected for ${CloudAccountService.instance.email}. '
          'SOS recordings will auto-upload and guardians will get a private view-only link (2nd SMS ~5 min after recording starts).',
        );
      } else {
        _setStatus(
          'Account connected, but storage test failed: ${result.error ?? "unknown error"}',
          ok: false,
        );
      }
    } catch (e) {
      _setStatus('Could not connect: $e', ok: false);
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  Future<void> _disconnect() async {
    setState(() => _busy = true);
    try {
      await CloudAccountService.instance.disconnect();
      RecordingDeliveryService.instance.applyCloudConfig();
      _setStatus('Cloud backup disconnected.');
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    final account = CloudAccountService.instance;
    final connected = account.isConnected;

    return Scaffold(
      appBar: const ShellAppBar(
        title: 'Cloud backup',
        subtitle: 'Automatic private backup for SOS recordings',
      ),
      body: ListView(
        padding: const EdgeInsets.all(AppSpacing.md),
        children: [
          Card(
            child: Padding(
              padding: const EdgeInsets.all(AppSpacing.md),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text('How it works', style: AppTypography.titleSmall),
                  const SizedBox(height: AppSpacing.xs),
                  Text(
                    'Enter your email and SHADOW connects cloud backup automatically. '
                    'No project URL, key, or bucket setup is needed. '
                    'Recordings auto-upload to private storage and guardians receive a view-only link by SMS (2nd SMS about 5 minutes after recording starts).',
                    style: AppTypography.bodySmall,
                  ),
                ],
              ),
            ),
          ),
          const SizedBox(height: AppSpacing.lg),
          TextField(
            controller: _email,
            keyboardType: TextInputType.emailAddress,
            autocorrect: false,
            enabled: !_busy,
            decoration: const InputDecoration(
              labelText: 'Email address',
              hintText: 'you@example.com',
              border: OutlineInputBorder(),
              prefixIcon: Icon(Icons.email_outlined),
            ),
          ),
          const SizedBox(height: AppSpacing.sm),
          Text(
            connected
                ? 'Connected as ${account.email}.'
                : 'Your email is used to create/connect your SHADOW cloud account automatically.',
            style: AppTypography.bodySmall,
          ),
          const SizedBox(height: AppSpacing.lg),
          FilledButton.icon(
            onPressed: _busy ? null : _connect,
            icon: Icon(connected ? Icons.sync : Icons.cloud_done_outlined),
            label: Text(connected ? 'Reconnect cloud backup' : 'Connect cloud backup'),
          ),
          const SizedBox(height: AppSpacing.sm),
          if (connected)
            TextButton.icon(
              onPressed: _busy ? null : _disconnect,
              icon: const Icon(Icons.link_off),
              label: const Text('Disconnect'),
            ),
          if (_busy) ...[
            const SizedBox(height: AppSpacing.md),
            const Center(child: CircularProgressIndicator()),
          ],
          if (_status != null) ...[
            const SizedBox(height: AppSpacing.md),
            Card(
              color: _statusOk ? scheme.secondaryContainer : scheme.errorContainer,
              child: Padding(
                padding: const EdgeInsets.all(AppSpacing.md),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      _status!,
                      style: TextStyle(
                        color: _statusOk ? scheme.onSecondaryContainer : scheme.onErrorContainer,
                      ),
                    ),
                    if (!_statusOk)
                      Align(
                        alignment: Alignment.centerLeft,
                        child: TextButton.icon(
                          onPressed: () async {
                            await Clipboard.setData(ClipboardData(text: _status!));
                            if (!context.mounted) return;
                            ScaffoldMessenger.of(context).showSnackBar(
                              const SnackBar(content: Text('Error copied')),
                            );
                          },
                          icon: const Icon(Icons.copy, size: 16),
                          label: const Text('Copy error'),
                        ),
                      ),
                  ],
                ),
              ),
            ),
          ],
          if (RecordingDeliveryService.instance.storageFull) ...[
            const SizedBox(height: AppSpacing.md),
            Card(
              color: scheme.errorContainer,
              clipBehavior: Clip.antiAlias,
              child: InkWell(
                onTap: () => context.push(AppRoutes.cloudRecordings),
                child: Padding(
                  padding: const EdgeInsets.all(AppSpacing.md),
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Row(
                        children: [
                          Icon(Icons.cloud_off_outlined,
                              color: scheme.onErrorContainer),
                          const SizedBox(width: AppSpacing.sm),
                          Text(
                            'Cloud storage full — tap to manage recordings',
                            style: AppTypography.titleSmall
                                .copyWith(color: scheme.onErrorContainer),
                          ),
                        ],
                      ),
                      const SizedBox(height: AppSpacing.xs),
                      Text(
                        RecordingDeliveryService.instance.storageFullMessage ??
                            'Delete old recordings to continue automatic uploads.',
                        style: TextStyle(color: scheme.onErrorContainer),
                      ),
                      const SizedBox(height: AppSpacing.sm),
                      Text(
                        'View stored cloud videos and delete some to restore storage →',
                        style: TextStyle(
                          color: scheme.onErrorContainer,
                          fontWeight: FontWeight.w600,
                        ),
                      ),
                    ],
                  ),
                ),
              ),
            ),
          ],
          const SizedBox(height: AppSpacing.md),
          OutlinedButton.icon(
            onPressed: () => context.push(AppRoutes.cloudRecordings),
            icon: const Icon(Icons.cloud_queue_outlined),
            label: const Text('Manage cloud recordings'),
          ),
        ],
      ),
    );
  }
}
