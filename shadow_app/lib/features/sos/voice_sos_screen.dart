import 'package:flutter/material.dart';

import 'voiceprint/voiceprint_service.dart';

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
      appBar: AppBar(title: const Text('Voice SOS')),
      body: ListView(
        padding: const EdgeInsets.all(16),
        children: [
          _ConceptCard(theme: theme),
          const SizedBox(height: 16),
          if (!service.enrolled) _EnrollCard(service, _safeWordController)
          else ...[
            _EnrolledCard(service),
            const SizedBox(height: 16),
            _SensitivityCard(service),
            const SizedBox(height: 16),
            _ListenCard(service),
            const SizedBox(height: 16),
            _DangerZoneCard(service),
          ],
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
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Row(
              children: [
                Icon(Icons.record_voice_over, color: theme.colorScheme.primary),
                const SizedBox(width: 8),
                const Text(
                  'Only your voice, only your safe word',
                  style: TextStyle(fontWeight: FontWeight.bold, fontSize: 16),
                ),
              ],
            ),
            const SizedBox(height: 8),
            const Text(
              'First, record yourself saying a safe word (a phrase only you '
              'would use). The app learns the sound of your voice for that '
              'phrase. After that, when you speak it, Voice SOS fires — other '
              'people or other words will not trigger it. Everything stays on '
              'this device.',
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
              '1. Set your safe word',
              style: TextStyle(fontWeight: FontWeight.bold),
            ),
            const SizedBox(height: 8),
            TextField(
              controller: controller,
              decoration: const InputDecoration(
                labelText: 'Safe word / phrase',
                hintText: 'e.g. "activate shadow"',
                border: OutlineInputBorder(),
              ),
            ),
            const SizedBox(height: 12),
            const Text(
              '2. Record yourself saying it once, clearly, in a quiet place.',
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
                onPressed: () =>
                    service.enroll(controller.text.trim()),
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

class _EnrolledCard extends StatelessWidget {
  const _EnrolledCard(this.service);

  final VoiceprintService service;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    return Card(
      color: theme.colorScheme.primaryContainer.withValues(alpha: 0.4),
      child: Padding(
        padding: const EdgeInsets.all(16),
        child: Row(
          children: [
            const Icon(Icons.check_circle, color: Colors.green),
            const SizedBox(width: 12),
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  const Text(
                    'Voiceprint enrolled',
                    style: TextStyle(fontWeight: FontWeight.bold),
                  ),
                  const SizedBox(height: 4),
                  Text(
                    'Safe word: "${service.safeWord}" — say it TWICE to '
                    'trigger SOS while listening is on.',
                    style: const TextStyle(fontSize: 13),
                  ),
                ],
              ),
            ),
          ],
        ),
      ),
    );
  }
}

class _SensitivityCard extends StatelessWidget {
  const _SensitivityCard(this.service);

  final VoiceprintService service;

  @override
  Widget build(BuildContext context) {
    return Card(
      child: Padding(
        padding: const EdgeInsets.all(16),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            const Text(
              'Match strictness',
              style: TextStyle(fontWeight: FontWeight.bold),
            ),
            const SizedBox(height: 4),
            const Text(
              'Strict = only a very close voice match fires. Loose = more '
              'forgiving if the phone is in a pocket or noisy room.',
              style: TextStyle(fontSize: 12),
            ),
            Row(
              children: [
                const Text('Loose'),
                Expanded(
                  child: Slider(
                    value: service.sensitivity,
                    onChanged: service.setSensitivity,
                  ),
                ),
                const Text('Strict'),
              ],
            ),
          ],
        ),
      ),
    );
  }
}

class _ListenCard extends StatelessWidget {
  const _ListenCard(this.service);

  final VoiceprintService service;

  @override
  Widget build(BuildContext context) {
    return Card(
      child: Padding(
        padding: const EdgeInsets.all(16),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            SwitchListTile(
              contentPadding: EdgeInsets.zero,
              title: const Text('Voice-activated SOS'),
              subtitle: Text(
                service.listening
                    ? 'Listening for "${service.safeWord}" — say it twice…'
                    : 'Only your enrolled voice can trigger it.',
              ),
              value: service.listening,
              onChanged: (v) => service.setListening(v),
            ),
            if (service.listening || service.testing) ...[
              const SizedBox(height: 12),
              Row(
                mainAxisAlignment: MainAxisAlignment.center,
                children: [
                  const Icon(Icons.graphic_eq, color: Colors.red),
                  const SizedBox(width: 8),
                  Text(
                    service.testing
                        ? 'Testing one utterance…'
                        : 'Listening… run while Screen is open',
                    style: const TextStyle(fontWeight: FontWeight.bold),
                  ),
                ],
              ),
            ],
            const SizedBox(height: 12),
            if (service.testing)
              const Center(
                child: SizedBox(
                  width: 20,
                  height: 20,
                  child: CircularProgressIndicator(strokeWidth: 2),
                ),
              )
            else
              OutlinedButton.icon(
                onPressed: service.enrolled
                    ? () => service.testMatch()
                    : null,
                icon: const Icon(Icons.science),
                label: const Text('Test match (without triggering)'),
              ),
            if (service.lastScore != null) ...[
              const SizedBox(height: 8),
              Text(
                'Last test score: ${service.lastScore!.toStringAsFixed(2)} '
                '(threshold ${service.threshold.toStringAsFixed(2)}) — '
                '${service.lastMatched ? "matched" : "no match"}',
                style: const TextStyle(fontSize: 12),
              ),
            ],
          ],
        ),
      ),
    );
  }
}

class _DangerZoneCard extends StatelessWidget {
  const _DangerZoneCard(this.service);

  final VoiceprintService service;

  @override
  Widget build(BuildContext context) {
    return Card(
      child: Padding(
        padding: const EdgeInsets.all(16),
        child: Row(
          children: [
            Expanded(
              child: OutlinedButton.icon(
                onPressed: () async {
                  if (service.listening) await service.setListening(false);
                  await service.reEnroll();
                },
                icon: const Icon(Icons.replay),
                label: const Text('Re-record safe word'),
              ),
            ),
            const SizedBox(width: 8),
            Expanded(
              child: TextButton.icon(
                onPressed: () async {
                  if (service.listening) await service.setListening(false);
                  await service.removeEnrollment();
                },
                icon: const Icon(Icons.delete_forever),
                label: const Text('Remove'),
              ),
            ),
          ],
        ),
      ),
    );
  }
}