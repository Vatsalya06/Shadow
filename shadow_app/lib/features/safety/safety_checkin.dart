import 'dart:async';

import 'package:flutter/material.dart';

import '../../core/widgets/shell_app_bar.dart';
import 'anomaly/anomaly_engine.dart';
import 'anomaly/anomaly_models.dart';
import 'anomaly/anomaly_service.dart';
import 'safety_service.dart';

class SafetyCheckinScreen extends StatefulWidget {
  const SafetyCheckinScreen({super.key});

  @override
  State<SafetyCheckinScreen> createState() => _SafetyCheckinScreenState();
}

class _SafetyCheckinScreenState extends State<SafetyCheckinScreen> {
  Timer? _ticker;

  @override
  void initState() {
    super.initState();
    SafetyService.instance.addListener(_onServiceChange);
    _ticker = Timer.periodic(const Duration(seconds: 1), (_) {
      if (mounted) setState(() {});
    });
  }

  @override
  void dispose() {
    SafetyService.instance.removeListener(_onServiceChange);
    _ticker?.cancel();
    super.dispose();
  }

  void _onServiceChange() {
    if (mounted) setState(() {});
  }

  String _formatDuration(Duration d) {
    final total = d.inSeconds.clamp(0, 9999);
    final m = total ~/ 60;
    final s = total % 60;
    return '${m.toString().padLeft(2, '0')}:${s.toString().padLeft(2, '0')}';
  }

  String _remainingLabel() {
    final service = SafetyService.instance;
    return switch (service.phase) {
      CheckinPhase.waiting => _formatDuration(
          service.checkInDueAt!.difference(DateTime.now())),
      CheckinPhase.checking => 'Prompt sent — verify now',
      CheckinPhase.graceExpired ||
      CheckinPhase.autoSosTriggered =>
        'AUTO SOS',
      CheckinPhase.idle => '—',
    };
  }

  @override
  Widget build(BuildContext context) {
    final service = SafetyService.instance;
    final theme = Theme.of(context);

    return Scaffold(
      appBar: const ShellAppBar(
        title: 'Safety Check-in',
        subtitle: 'Journey monitoring and timed check-ins',
      ),
      body: ListView(
        padding: const EdgeInsets.all(16),
        children: [
          Card(
            child: SwitchListTile(
              title: const Text('Traveling Mode'),
              subtitle: const Text(
                'Starts periodic safety check-ins. Enable before a journey.',
              ),
              value: service.travelingMode,
              onChanged: (on) {
                setState(() {});
                if (on) {
                  service.startTravelingMode();
                } else {
                  service.stopTravelingMode();
                }
              },
            ),
          ),
          const SizedBox(height: 16),
          _StatusCard(
            phase: service.phase,
            travelingMode: service.travelingMode,
            remainingLabel: _remainingLabel(),
            interval: service.interval,
            gracePeriod: service.gracePeriod,
          ),
          const SizedBox(height: 16),
          _SettingsCard(
            interval: service.interval,
            gracePeriod: service.gracePeriod,
            enabled: !service.travelingMode || service.phase == CheckinPhase.idle,
            onChanged: (interval, grace) {
              service.updateSettings(
                interval: interval,
                gracePeriod: grace,
              );
            },
          ),
          const SizedBox(height: 24),
          const _AnomalySection(),
        ],
      ),
      bottomNavigationBar: service.travelingMode &&
              (service.phase == CheckinPhase.checking ||
                  service.phase == CheckinPhase.graceExpired)
          ? Padding(
              padding: const EdgeInsets.all(16),
              child: FilledButton.icon(
                style: FilledButton.styleFrom(
                  backgroundColor: theme.colorScheme.primary,
                  padding: const EdgeInsets.symmetric(vertical: 14),
                ),
                onPressed: () => service.markSafe(),
                icon: const Icon(Icons.verified_user),
                label: const Text(
                  "I'm Safe",
                  style: TextStyle(fontSize: 18, fontWeight: FontWeight.bold),
                ),
              ),
            )
          : null,
    );
  }
}

class _StatusCard extends StatelessWidget {
  const _StatusCard({
    required this.phase,
    required this.travelingMode,
    required this.remainingLabel,
    required this.interval,
    required this.gracePeriod,
  });

  final CheckinPhase phase;
  final bool travelingMode;
  final String remainingLabel;
  final Duration interval;
  final Duration gracePeriod;

  @override
  Widget build(BuildContext context) {
    final (title, color, icon) = switch (phase) {
      CheckinPhase.idle => travelingMode
          ? ('Starting…', Colors.orange, Icons.timer_outlined)
          : ('Idle — traveling mode off', Colors.grey, Icons.pause_circle),
      CheckinPhase.waiting => (
          'Waiting for next check-in',
          Colors.green,
          Icons.schedule
        ),
      CheckinPhase.checking => (
          'Check-in due — respond now',
          Colors.orange,
          Icons.notifications_active
        ),
      CheckinPhase.graceExpired => (
          'No response — warning',
          Colors.red,
          Icons.warning_amber
        ),
      CheckinPhase.autoSosTriggered => (
          'AUTO SOS triggered',
          Colors.red,
          Icons.sos
        ),
    };

    return Card(
      child: Padding(
        padding: const EdgeInsets.all(16),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Row(
              children: [
                Icon(icon, color: color),
                const SizedBox(width: 8),
                Expanded(
                  child: Text(
                    title,
                    style: TextStyle(
                      color: color,
                      fontWeight: FontWeight.bold,
                      fontSize: 16,
                    ),
                  ),
                ),
              ],
            ),
            const SizedBox(height: 16),
            Center(
              child: Text(
                remainingLabel,
                style: TextStyle(
                  fontSize: 40,
                  fontWeight: FontWeight.bold,
                  fontFamily: 'monospace',
                  color: phase == CheckinPhase.checking ||
                          phase == CheckinPhase.graceExpired ||
                          phase == CheckinPhase.autoSosTriggered
                      ? color
                      : null,
                ),
              ),
            ),
            const SizedBox(height: 16),
            Row(
              mainAxisAlignment: MainAxisAlignment.spaceBetween,
              children: [
                Text('Check-in every ${interval.inSeconds}s'),
                Text('Grace ${gracePeriod.inSeconds}s'),
              ],
            ),
          ],
        ),
      ),
    );
  }
}

class _SettingsCard extends StatelessWidget {
  const _SettingsCard({
    required this.interval,
    required this.gracePeriod,
    required this.enabled,
    required this.onChanged,
  });

  final Duration interval;
  final Duration gracePeriod;
  final bool enabled;
  final void Function(Duration interval, Duration grace) onChanged;

  @override
  Widget build(BuildContext context) {
    return Card(
      child: Padding(
        padding: const EdgeInsets.all(16),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            const Text(
              'Demo timing (configurable)',
              style: TextStyle(fontWeight: FontWeight.bold, fontSize: 15),
            ),
            const SizedBox(height: 12),
            DropdownButtonFormField<int>(
              initialValue: interval.inSeconds,
              decoration: const InputDecoration(
                labelText: 'Check-in interval',
                border: OutlineInputBorder(),
              ),
              items: const [
                DropdownMenuItem(value: 10, child: Text('10 seconds')),
                DropdownMenuItem(value: 20, child: Text('20 seconds')),
                DropdownMenuItem(value: 30, child: Text('30 seconds')),
                DropdownMenuItem(value: 60, child: Text('1 minute')),
                DropdownMenuItem(value: 120, child: Text('2 minutes')),
              ],
              onChanged: enabled
                  ? (value) =>
                      onChanged(Duration(seconds: value!), gracePeriod)
                  : null,
            ),
            const SizedBox(height: 12),
            DropdownButtonFormField<int>(
              initialValue: gracePeriod.inSeconds,
              decoration: const InputDecoration(
                labelText: 'Grace period before auto-SOS',
                border: OutlineInputBorder(),
              ),
              items: const [
                DropdownMenuItem(value: 5, child: Text('5 seconds')),
                DropdownMenuItem(value: 10, child: Text('10 seconds')),
                DropdownMenuItem(value: 15, child: Text('15 seconds')),
                DropdownMenuItem(value: 30, child: Text('30 seconds')),
              ],
              onChanged: enabled
                  ? (value) =>
                      onChanged(interval, Duration(seconds: value!))
                  : null,
            ),
            const SizedBox(height: 8),
            Text(
              enabled
                  ? 'Stop traveling mode to change timing.'
                  : 'Timing changes apply at the next check-in.',
              style: const TextStyle(fontSize: 12, color: Colors.grey),
            ),
          ],
        ),
      ),
    );
  }
}

class _AnomalySection extends StatefulWidget {
  const _AnomalySection();

  @override
  State<_AnomalySection> createState() => _AnomalySectionState();
}

class _AnomalySectionState extends State<_AnomalySection> {
  final AnomalyService _service = AnomalyService.instance;
  final TextEditingController _destLat = TextEditingController();
  final TextEditingController _destLng = TextEditingController();

  @override
  void initState() {
    super.initState();
    _service.addListener(_onChange);
  }

  @override
  void dispose() {
    _service.removeListener(_onChange);
    _destLat.dispose();
    _destLng.dispose();
    super.dispose();
  }

  void _onChange() {
    if (mounted) setState(() {});
  }

  Color _levelColor(SafetyLevel level) => switch (level) {
        SafetyLevel.safe => Colors.green,
        SafetyLevel.caution => Colors.orange,
        SafetyLevel.highRisk => Colors.deepOrange,
        SafetyLevel.critical => Colors.red,
      };

  @override
  Widget build(BuildContext context) {
    final engine = _service.engine;
    final assessment = engine.assessment;

    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        const Text(
          'Anomaly Engine',
          style: TextStyle(fontWeight: FontWeight.bold, fontSize: 16),
        ),
        const SizedBox(height: 4),
        const Text(
          'Competing explanations for route deviation, abnormal stops and '
          'missed check-ins. Ranks and eliminates explanations, verifies '
          'before escalating, and never auto-dismisses a danger you could '
          'have been forced to deny.',
          style: TextStyle(fontSize: 12, color: Colors.grey),
        ),
        const SizedBox(height: 12),
        Card(
          child: Column(
            children: [
              SwitchListTile(
                title: const Text('Anomaly Monitoring'),
                subtitle: const Text(
                  'Foreground GPS polling along your expected corridor.',
                ),
                value: _service.monitoring,
                onChanged: (on) {
                  if (on) {
                    _service.startMonitoring(
                      destinationLatitude:
                          double.tryParse(_destLat.text),
                      destinationLongitude:
                          double.tryParse(_destLng.text),
                    );
                  } else {
                    _service.stopMonitoring();
                  }
                },
              ),
              if (_service.monitoring) ..._buildDestinationEditor(),
              const Divider(),
              _buildLevelHeader(),
              if (engine.verifying) _buildVerificationPrompt(engine),
              if (assessment != null) _buildAssessment(engine),
              SwitchListTile(
                title: const Text('Manual override'),
                subtitle: const Text(
                  'Keep observing but mute prompts, verification and '
                  'automatic SOS. Explicit SOS still fires.',
                ),
                value: engine.manualOverride,
                onChanged: (on) => _service.setManualOverride(on),
              ),
            ],
          ),
        ),
      ],
    );
  }

  List<Widget> _buildDestinationEditor() {
    return [
      Padding(
        padding: const EdgeInsets.fromLTRB(16, 0, 16, 8),
        child: Row(
          children: [
            Expanded(
              child: TextField(
                controller: _destLat,
                keyboardType: const TextInputType.numberWithOptions(
                    decimal: true),
                decoration: const InputDecoration(
                  labelText: 'Destination lat',
                  border: OutlineInputBorder(),
                  isDense: true,
                ),
              ),
            ),
            const SizedBox(width: 8),
            Expanded(
              child: TextField(
                controller: _destLng,
                keyboardType: const TextInputType.numberWithOptions(
                    decimal: true),
                decoration: const InputDecoration(
                  labelText: 'Destination lng',
                  border: OutlineInputBorder(),
                  isDense: true,
                ),
              ),
            ),
            const SizedBox(width: 8),
            IconButton(
              tooltip: 'Apply destination (corridor origin is auto-set)',
              onPressed: () {
                _service.setDestination(
                  double.tryParse(_destLat.text),
                  double.tryParse(_destLng.text),
                );
              },
              icon: const Icon(Icons.place),
            ),
          ],
        ),
      ),
    ];
  }

  Widget _buildLevelHeader() {
    final level = _service.engine.level;
    final color = _levelColor(level);
    return Padding(
      padding: const EdgeInsets.all(16),
      child: Row(
        children: [
          Icon(Icons.shield, color: color, size: 32),
          const SizedBox(width: 12),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  level.label,
                  style: TextStyle(
                    color: color,
                    fontWeight: FontWeight.bold,
                    fontSize: 18,
                  ),
                ),
                const SizedBox(height: 4),
                Text(
                  _service.engine.lastEvent,
                  style: const TextStyle(fontSize: 13),
                ),
              ],
            ),
          ),
        ],
      ),
    );
  }

  Widget _buildVerificationPrompt(AnomalyEngine engine) {
    final forLabel = engine.verifyingFor?.label ?? 'concern';
    final targetLabel = engine.verifyingTarget?.label ?? 'higher state';
    return Padding(
      padding: const EdgeInsets.fromLTRB(16, 0, 16, 8),
      child: Card(
        color: Colors.amber.shade50,
        elevation: 0,
        child: Padding(
          padding: const EdgeInsets.all(12),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text(
                'Anomaly "$forLabel" — verify before this goes to '
                '$targetLabel.',
                style: const TextStyle(fontWeight: FontWeight.w600),
              ),
              const SizedBox(height: 12),
              Row(
                children: [
                  Expanded(
                    child: FilledButton.icon(
                      style: FilledButton.styleFrom(
                        backgroundColor: Colors.green,
                      ),
                      onPressed: () => _service.resolveVerification(
                          confirmedSafe: true),
                      icon: const Icon(Icons.verified_user),
                      label: const Text("I'm safe"),
                    ),
                  ),
                  const SizedBox(width: 8),
                  Expanded(
                    child: FilledButton.icon(
                      style: FilledButton.styleFrom(
                        backgroundColor: Colors.red,
                      ),
                      onPressed: () => _service.resolveVerification(
                          confirmedSafe: false),
                      icon: const Icon(Icons.help_outline),
                      label: const Text('I need help'),
                    ),
                  ),
                ],
              ),
            ],
          ),
        ),
      ),
    );
  }

  Widget _buildAssessment(AnomalyEngine engine) {
    final assessment = engine.assessment!;
    final live = engine.explanations.where((e) => !e.eliminated);
    return Padding(
      padding: const EdgeInsets.fromLTRB(16, 0, 16, 8),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text(
            'Leading concern: ${assessment.explanation.label} '
            '(${(assessment.normalizedCredibility * 100).toStringAsFixed(0)}%'
            ' — supported ${assessment.confirmed}x)',
            style: const TextStyle(fontWeight: FontWeight.w600),
          ),
          const SizedBox(height: 8),
          ...live.map((e) {
            final probability = engine.explanations
                    .where((x) => !x.eliminated)
                    .isEmpty
                ? 0.0
                : e.commitment / engine.explanations
                    .where((x) => !x.eliminated)
                    .fold(0.0, (sum, x) => sum + x.commitment);
            final color = e.danger
                ? Colors.red.shade400
                : Colors.green.shade600;
            return Padding(
              padding: const EdgeInsets.symmetric(vertical: 2),
              child: Row(
                children: [
                  SizedBox(
                    width: 130,
                    child: Text(
                      e.label,
                      style: const TextStyle(fontSize: 12),
                      overflow: TextOverflow.ellipsis,
                    ),
                  ),
                  Expanded(
                    child: ClipRRect(
                      borderRadius: BorderRadius.circular(4),
                      child: LinearProgressIndicator(
                        value: probability.clamp(0.0, 1.0),
                        color: color,
                        backgroundColor: color.withValues(alpha: 0.15),
                        minHeight: 6,
                      ),
                    ),
                  ),
                  const SizedBox(width: 8),
                  SizedBox(
                    width: 38,
                    child: Text(
                      '${(probability * 100).toStringAsFixed(0)}%',
                      style: const TextStyle(fontSize: 12),
                      textAlign: TextAlign.right,
                    ),
                  ),
                ],
              ),
            );
          }),
        ],
      ),
    );
  }
}