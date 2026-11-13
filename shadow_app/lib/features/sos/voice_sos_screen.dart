import 'package:flutter/material.dart';

import '../../core/widgets/shell_app_bar.dart';
import 'voiceprint/voiceprint_service.dart';

/// Voice SOS, simplified: record your safe word once, flip the switch, and
/// say it when you need help. One clear utterance fires the SOS.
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
            _ReadyCard(service),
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
                'Record a safe word once. Say it out loud when you need help '
                'and Shadow fires the SOS automatically.',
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
              'Tap the button, then say the word once, clearly, in a quiet '
              'place.',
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
  const _ReadyCard(this.service);

  final VoiceprintService service;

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
                        'Say "${service.safeWord}" once to trigger SOS.',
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
                    ? 'Listening for "${service.safeWord}"…'
                    : 'Flip this on, then say your safe word when you need '
                        'help.',
              ),
              value: service.listening,
              activeTrackColor: theme.colorScheme.error,
              onChanged: (v) => service.setListening(v),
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
                      'Listening…',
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
            const SizedBox(height: 8),
            Divider(height: 24, color: theme.colorScheme.outlineVariant),
            Row(
              mainAxisAlignment: MainAxisAlignment.end,
              children: [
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