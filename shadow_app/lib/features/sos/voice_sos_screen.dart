import 'package:flutter/material.dart';

import '../../core/widgets/shell_app_bar.dart';
import 'sos_service.dart';
import 'voiceprint/voiceprint_service.dart';

/// Voice SOS, simplified: record your safe word (twice, so the match can be
/// tuned to your voice), flip the switch, and say it three times when you
/// need help.
class VoiceSosScreen extends StatefulWidget {
  const VoiceSosScreen({super.key});

  @override
  State<VoiceSosScreen> createState() => _VoiceSosScreenState();
}

class _VoiceSosScreenState extends State<VoiceSosScreen> {
  final _safeWordController =
      TextEditingController(text: 'activate shadow');

  @override
  void initState() {
    super.initState();
    VoiceprintService.instance.addListener(_onChange);
    VoiceprintService.instance.initialize();
  }

  @override
  void dispose() {
    VoiceprintService.instance.removeListener(_onChange);
    _safeWordController.dispose();
    super.dispose();
  }

  void _onChange() {
    if (mounted) setState(() {});
  }

  Future<void> _setListening(bool enabled) async {
    if (enabled) {
      var locationReady = false;
      try {
        locationReady = await SosService.instance.requestLocationAccess();
      } catch (error) {
        debugPrint('Could not check location access for voice SOS: $error');
      }
      await VoiceprintService.instance.setListening(true);
      if (!mounted || locationReady) return;
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(
          content: Text(
            'Voice SOS is on, but location is unavailable. Enable location '
            'services and grant location permission to include it in alerts.',
          ),
        ),
      );
      return;
    }
    await VoiceprintService.instance.setListening(false);
  }

  @override
  Widget build(BuildContext context) {
    final service = VoiceprintService.instance;
    final theme = Theme.of(context);

    return Scaffold(
      appBar: const ShellAppBar(
        title: 'Voice SOS',
        subtitle: 'Hands-free help with your safe word',
      ),
      body: ListView(
        padding: const EdgeInsets.all(16),
        children: [
          _ConceptCard(theme: theme),
          const SizedBox(height: 16),
          if (!service.enrolled)
            _EnrollCard(service, _safeWordController)
          else
            _ReadyCard(service, onListeningChanged: _setListening),
          if (service.error.isNotEmpty) ...[
            const SizedBox(height: 16),
            Card(
              color: theme.colorScheme.errorContainer,
              child: Padding(
                padding: const EdgeInsets.all(12),
                child: Text(
                  service.error,
                  style: TextStyle(color: theme.colorScheme.onErrorContainer),
                ),
              ),
            ),
          ],
        ],
      ),
    );
  }
}

class _ConceptCard extends StatelessWidget {
  const _ConceptCard({required this.theme});

  final ThemeData theme;

  @override
  Widget build(BuildContext context) {
    return Card(
      child: Padding(
        padding: const EdgeInsets.all(16),
        child: Row(
          children: [
            Icon(Icons.record_voice_over, color: theme.colorScheme.primary),
            const SizedBox(width: 12),
            const Expanded(
              child: Text(
                'Record a safe word once. When you need help, say it three '
                'times within 10 seconds — even in a whisper — and Shadow '
                'fires the SOS automatically, even in the background.',
              ),
            ),
          ],
        ),
      ),
    );
  }
}

class _EnrollCard extends StatelessWidget {
  const _EnrollCard(this.service, this.controller);

  final VoiceprintService service;
  final TextEditingController controller;

  @override
  Widget build(BuildContext context) {
    return Card(
      child: Padding(
        padding: const EdgeInsets.all(16),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            const Text(
              'Set up',
              style: TextStyle(fontWeight: FontWeight.bold, fontSize: 16),
            ),
            const SizedBox(height: 8),
            TextField(
              controller: controller,
              decoration: const InputDecoration(
                labelText: 'Safe word / phrase',
                hintText: 'e.g. "help" or "activate shadow"',
                border: OutlineInputBorder(),
              ),
            ),
            const SizedBox(height: 12),
            const Text(
              'Tap the button, then say the word clearly in a quiet place. '
              'You will be asked to repeat it once so the match can be tuned '
              'to your voice.',
              style: TextStyle(fontSize: 13),
            ),
            const SizedBox(height: 12),
            if (service.enrolling) ...[
              const Row(
                mainAxisAlignment: MainAxisAlignment.center,
                children: [
                  SizedBox(
                    width: 20,
                    height: 20,
                    child: CircularProgressIndicator(strokeWidth: 2),
                  ),
                  SizedBox(width: 12),
                  Text('Listening for your voice…'),
                ],
              ),
            ] else
              FilledButton.icon(
                onPressed: () => service.enroll(controller.text.trim()),
                icon: const Icon(Icons.mic),
                label: const Text('Record my safe word'),
              ),
            if (service.statusMessage.isNotEmpty) ...[
              const SizedBox(height: 12),
              Text(service.statusMessage, style: const TextStyle(fontSize: 13)),
            ],
          ],
        ),
      ),
    );
  }
}

class _ReadyCard extends StatelessWidget {
  const _ReadyCard(
    this.service, {
    required this.onListeningChanged,
  });

  final VoiceprintService service;
  final Future<void> Function(bool enabled) onListeningChanged;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    return Card(
      child: Padding(
        padding: const EdgeInsets.all(16),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Row(
              children: [
                const Icon(Icons.check_circle, color: Colors.green),
                const SizedBox(width: 12),
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      const Text(
                        'Voice SOS is ready',
                        style: TextStyle(fontWeight: FontWeight.bold),
                      ),
                      const SizedBox(height: 4),
                      Text(
                        'Say "${service.safeWord}" three times within 10 '
                        'seconds to trigger SOS.',
                        style: const TextStyle(fontSize: 13),
                      ),
                    ],
                  ),
                ),
              ],
            ),
            const SizedBox(height: 16),
            SwitchListTile(
              contentPadding: EdgeInsets.zero,
              title: const Text('Voice-activated SOS'),
              subtitle: Text(
                service.listening
                    ? 'Listening for "${service.safeWord}"… '
                        '${service.matchStreak}/${service.repetitionsRequired} '
                        'heard.'
                    : 'Flip this on, then say your safe word three times '
                        'within 10 seconds. Listening keeps running in the '
                        'background.',
              ),
              value: service.listening,
              activeTrackColor: theme.colorScheme.error,
              onChanged: onListeningChanged,
            ),
            if (service.listening) ...[
              const SizedBox(height: 8),
              Center(
                child: Row(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    const Icon(Icons.graphic_eq, color: Colors.red),
                    const SizedBox(width: 8),
                    Text(
                      'Listening… ${service.matchStreak}/'
                      '${service.repetitionsRequired}',
                      style: TextStyle(
                        fontWeight: FontWeight.bold,
                        color: theme.colorScheme.error,
                      ),
                    ),
                  ],
                ),
              ),
            ],
            if (service.statusMessage.isNotEmpty) ...[
              const SizedBox(height: 12),
              Text(service.statusMessage, style: const TextStyle(fontSize: 13)),
            ],
            if (service.lastScore != null) ...[
              const SizedBox(height: 4),
              Text(
                'Last keyword score ${service.lastScore!.toStringAsFixed(2)} '
                '(limit ${service.threshold.toStringAsFixed(2)})'
                '${service.lastIdentityScore != null ? '\nVoice identity ${service.lastIdentityScore!.toStringAsFixed(2)} '
                    '(limit ${service.identityThreshold.toStringAsFixed(2)}) — '
                    '${service.lastIdentityMatched ? 'your voice ✓' : 'not your voice ✗'}' : ''}',
                style: const TextStyle(fontSize: 12),
              ),
              if (!service.hasSpeakerProfile)
                const Text(
                  'Re-enroll (Re-record) to enable the voice-identity check '
                  'that rejects other people saying the safe word.',
                  style: TextStyle(fontSize: 12, color: Colors.amber),
                ),
            ],
            const SizedBox(height: 8),
            Divider(height: 24, color: theme.colorScheme.outlineVariant),
            Row(
              mainAxisAlignment: MainAxisAlignment.end,
              children: [
                TextButton.icon(
                  onPressed: service.testing
                      ? null
                      : () => service.testMatch(),
                  icon: const Icon(Icons.graphic_eq, size: 18),
                  label: const Text('Test my voice'),
                ),
                const SizedBox(width: 8),
                TextButton.icon(
                  onPressed: () async {
                    await service.reEnroll();
                  },
                  icon: const Icon(Icons.replay, size: 18),
                  label: const Text('Re-record'),
                ),
                const SizedBox(width: 8),
                TextButton.icon(
                  onPressed: () async {
                    await service.removeEnrollment();
                  },
                  icon: const Icon(Icons.delete_forever, size: 18),
                  label: const Text('Remove'),
                ),
              ],
            ),
          ],
        ),
      ),
    );
  }
}