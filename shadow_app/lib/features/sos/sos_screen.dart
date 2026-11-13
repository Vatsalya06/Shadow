import 'package:camera/camera.dart';
import 'package:flutter/material.dart';

import '../../core/widgets/shell_app_bar.dart';
import '../../data/models/sos_log.dart';
import 'destination_picker.dart';
import 'guardian_alert_service.dart';
import 'low_battery_alert.dart';
import '../../data/models/recording_segment.dart';
import 'recording_delivery_service.dart';
import 'recording_service.dart';
import 'sos_service.dart';

class SosScreen extends StatefulWidget {
  const SosScreen({super.key});

  @override
  State<SosScreen> createState() => _SosScreenState();
}

class _SosScreenState extends State<SosScreen> {
  final _messageController = TextEditingController();

  @override
  void initState() {
    super.initState();
    SosService.instance.addListener(_onServiceChange);
  }

  @override
  void dispose() {
    SosService.instance.removeListener(_onServiceChange);
    _messageController.dispose();
    super.dispose();
  }

  void _onServiceChange() {
    if (mounted) setState(() {});
  }

  Future<void> _activateSos() async {
    final text = _messageController.text.trim();
    await SosService.instance.activateSOS(message: text.isEmpty ? null : text);
  }

  Future<void> _completeSos() async {
    await SosService.instance.completeSOS();
  }

  Future<void> _cancelSos() async {
    await SosService.instance.cancelSOS();
  }

  @override
  Widget build(BuildContext context) {
    final service = SosService.instance;
    final phase = service.phase;
    final theme = Theme.of(context);

    return Scaffold(
      appBar: const ShellAppBar(
        title: 'SOS',
        subtitle: 'Emergency help and live evidence',
      ),
      body: SingleChildScrollView(
        padding: const EdgeInsets.all(24),
        child: Column(
          mainAxisAlignment: MainAxisAlignment.center,
          children: [
            _StatusBanner(phase: phase),
            const SizedBox(height: 32),
            if (phase == SosPhase.activated)
              _ActiveSosPanel(
                activeLog: service.activeLog,
                onComplete: _completeSos,
              )
            else
              _IdleSosPanel(
                messageController: _messageController,
                onActivate: _activateSos,
              ),
            const SizedBox(height: 24),
            const _DestinationCard(),
            const SizedBox(height: 8),
            if (phase == SosPhase.activated) ...[
              OutlinedButton.icon(
                onPressed: _cancelSos,
                icon: const Icon(Icons.close),
                label: const Text('Cancel SOS'),
                style: OutlinedButton.styleFrom(
                  foregroundColor: theme.colorScheme.onSurfaceVariant,
                ),
              ),
              const SizedBox(height: 8),
            ],
          ],
        ),
      ),
    );
  }
}

class _StatusBanner extends StatelessWidget {
  const _StatusBanner({required this.phase});

  final SosPhase phase;

  @override
  Widget build(BuildContext context) {
    final (label, color, icon) = switch (phase) {
      SosPhase.inactive => (
        'SOS Inactive',
        Colors.grey,
        Icons.health_and_safety,
      ),
      SosPhase.activated => ('SOS Activated', Colors.red, Icons.sos),
      SosPhase.completed => ('SOS Resolved', Colors.green, Icons.check_circle),
    };

    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 20, vertical: 12),
      decoration: BoxDecoration(
        color: color.withValues(alpha: 0.12),
        borderRadius: BorderRadius.circular(12),
        border: Border.all(color: color.withValues(alpha: 0.5)),
      ),
      child: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          Icon(icon, color: color),
          const SizedBox(width: 12),
          Text(
            label,
            style: TextStyle(
              color: color,
              fontWeight: FontWeight.bold,
              fontSize: 18,
            ),
          ),
        ],
      ),
    );
  }
}

class _IdleSosPanel extends StatelessWidget {
  const _IdleSosPanel({
    required this.messageController,
    required this.onActivate,
  });

  final TextEditingController messageController;
  final VoidCallback onActivate;

  @override
  Widget build(BuildContext context) {
    return Column(
      children: [
        TextField(
          controller: messageController,
          decoration: const InputDecoration(
            labelText: 'Message (optional)',
            hintText: 'e.g. I feel unsafe, coming home late',
            border: OutlineInputBorder(),
          ),
        ),
        const SizedBox(height: 24),
        SizedBox(
          height: 140,
          width: 140,
          child: FilledButton(
            onPressed: onActivate,
            style: FilledButton.styleFrom(
              shape: const CircleBorder(),
              backgroundColor: Colors.red,
            ),
            child: const Column(
              mainAxisAlignment: MainAxisAlignment.center,
              children: [
                Icon(Icons.sos, size: 48),
                SizedBox(height: 8),
                Text(
                  'ACTIVATE',
                  style: TextStyle(fontSize: 16, fontWeight: FontWeight.bold),
                ),
              ],
            ),
          ),
        ),
        const SizedBox(height: 16),
        const Text(
          'Works without internet. Location, timestamp and details are saved locally on this device.',
          textAlign: TextAlign.center,
          style: TextStyle(color: Colors.grey),
        ),
      ],
    );
  }
}

class _ActiveSosPanel extends StatefulWidget {
  const _ActiveSosPanel({required this.activeLog, required this.onComplete});

  final SosLog? activeLog;
  final VoidCallback onComplete;

  @override
  State<_ActiveSosPanel> createState() => _ActiveSosPanelState();
}

class _ActiveSosPanelState extends State<_ActiveSosPanel> {
  @override
  Widget build(BuildContext context) {
    final log = widget.activeLog;
    return Column(
      children: [
        const Icon(Icons.sos, color: Colors.red, size: 72),
        const SizedBox(height: 16),
        Card(
          child: Padding(
            padding: const EdgeInsets.all(16),
            child: Column(
              children: [
                _InfoRow(
                  label: 'Activated',
                  value: log == null ? '—' : _twoLineTimestamp(log.timestamp),
                ),
                const Divider(),
                _InfoRow(
                  label: 'Location',
                  value:
                      (log != null &&
                          log.latitude != null &&
                          log.longitude != null)
                      ? '${log.latitude!.toStringAsFixed(5)}, '
                            '${log.longitude!.toStringAsFixed(5)}'
                      : 'Unavailable',
                ),
                const Divider(),
                _InfoRow(
                  label: 'Message',
                  value: (log?.message?.isNotEmpty ?? false)
                      ? log!.message!
                      : 'None',
                ),
                const Divider(),
                _InfoRow(
                  label: 'Recording',
                  value: (log?.recordingPath?.isNotEmpty ?? false)
                      ? 'Saved ✓'
                      : 'Not started',
                ),
              ],
            ),
          ),
        ),
        const SizedBox(height: 24),
        FilledButton.icon(
          onPressed: widget.onComplete,
          icon: const Icon(Icons.push_pin),
          label: const Text('Complete SOS'),
        ),
        const SizedBox(height: 12),
        _SosRecordingPanel(onComplete: widget.onComplete),
        const SizedBox(height: 12),
        const _EvidenceDeliveryCard(),
        const SizedBox(height: 16),
        _GuardianAlertCard(log: log),
      ],
    );
  }

  String _twoLineTimestamp(DateTime ts) {
    final local = ts.toLocal();
    return '${local.day}/${local.month}/${local.year}\n'
        '${local.hour.toString().padLeft(2, '0')}:'
        '${local.minute.toString().padLeft(2, '0')}';
  }
}

class _InfoRow extends StatelessWidget {
  const _InfoRow({required this.label, required this.value});

  final String label;
  final String value;

  @override
  Widget build(BuildContext context) {
    return Padding(
      padding: const EdgeInsets.symmetric(vertical: 6),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          SizedBox(
            width: 100,
            child: Text(
              label,
              style: const TextStyle(fontWeight: FontWeight.bold),
            ),
          ),
          Expanded(
            child: Text(
              value,
              textAlign: TextAlign.right,
              style: const TextStyle(fontFamily: 'monospace'),
            ),
          ),
        ],
      ),
    );
  }
}

class _SosRecordingPanel extends StatefulWidget {
  const _SosRecordingPanel({required this.onComplete});

  final VoidCallback onComplete;

  @override
  State<_SosRecordingPanel> createState() => _SosRecordingPanelState();
}

class _SosRecordingPanelState extends State<_SosRecordingPanel> {
  @override
  void initState() {
    super.initState();
    RecordingService.instance.addListener(_onChange);
  }

  @override
  void dispose() {
    RecordingService.instance.removeListener(_onChange);
    super.dispose();
  }

  void _onChange() {
    if (mounted) setState(() {});
  }

  Future<void> _toggleRecording() async {
    final service = RecordingService.instance;
    if (service.isRecording) {
      await service.stopRecording();
    } else {
      await service.startRecording();
    }
  }

  @override
  Widget build(BuildContext context) {
    final service = RecordingService.instance;

    if (service.isStarting) {
      return const Padding(
        padding: EdgeInsets.all(8),
        child: Center(
          child: Row(
            mainAxisSize: MainAxisSize.min,
            children: [
              SizedBox(
                width: 20,
                height: 20,
                child: CircularProgressIndicator(strokeWidth: 2),
              ),
              SizedBox(width: 12),
              Text('Starting recording…'),
            ],
          ),
        ),
      );
    }

    if (service.isRecording && service.medium == RecordingMedium.video) {
      return Column(
        children: [
          ClipRRect(
            borderRadius: BorderRadius.circular(12),
            child: AspectRatio(
              aspectRatio: 3 / 4,
              child: CameraPreview(service.videoController!),
            ),
          ),
          const SizedBox(height: 12),
          _recordingIndicator(context),
          const SizedBox(height: 8),
          Row(
            mainAxisAlignment: MainAxisAlignment.center,
            children: [
              _stopButton(context),
              const SizedBox(width: 8),
              _flipButton(context),
            ],
          ),
        ],
      );
    }

    if (service.isRecording && service.medium == RecordingMedium.audio) {
      return Column(
        children: [
          const Icon(Icons.graphic_eq, color: Colors.red, size: 64),
          const SizedBox(height: 8),
          _recordingIndicator(context),
          const SizedBox(height: 8),
          _stopButton(context),
        ],
      );
    }

    final path = service.recordingPath;
    if (path != null && path.isNotEmpty) {
      return Column(
        children: [
          const Icon(Icons.video_library, color: Colors.green, size: 48),
          const SizedBox(height: 8),
          const Text('Recording saved locally'),
          const SizedBox(height: 4),
          SelectableText(
            path,
            textAlign: TextAlign.center,
            style: const TextStyle(fontSize: 11, color: Colors.grey),
          ),
        ],
      );
    }

    return Column(
      children: [
        if (service.lastError != null) ...[
          Text(
            service.lastError!,
            textAlign: TextAlign.center,
            style: const TextStyle(color: Colors.red, fontSize: 12),
          ),
          const SizedBox(height: 8),
        ],
        OutlinedButton.icon(
          onPressed: _toggleRecording,
          icon: const Icon(Icons.fiber_manual_record, color: Colors.red),
          label: const Text('Start recording'),
        ),
        const SizedBox(height: 8),
        _flipButton(context),
        const SizedBox(height: 4),
        const Text(
          'Video with audio (front camera) — audio-only fallback if no camera.',
          textAlign: TextAlign.center,
          style: TextStyle(fontSize: 11, color: Colors.grey),
        ),
      ],
    );
  }

Widget _recordingIndicator(BuildContext context) {
    final segment = RecordingService.instance.segmentNumber;
    return Row(
      mainAxisSize: MainAxisSize.min,
      children: [
        const Icon(Icons.fiber_manual_record, color: Colors.red, size: 16),
        const SizedBox(width: 6),
        Text(
          segment > 1 ? 'Recording · segment $segment' : 'Recording',
          style: const TextStyle(
            color: Colors.red,
            fontSize: 13,
            fontWeight: FontWeight.w600,
          ),
        ),
      ],
    );
  }

  Widget _stopButton(BuildContext context) {
    return FilledButton.icon(
      onPressed: _toggleRecording,
      icon: const Icon(Icons.stop),
      label: const Text('Stop & save'),
      style: FilledButton.styleFrom(backgroundColor: Colors.red),
    );
  }

  Widget _flipButton(BuildContext context) {
    final lens = RecordingService.instance.preferredLens;
    final isFront = lens == CameraLensDirection.front;
    return OutlinedButton.icon(
      onPressed: () => RecordingService.instance.flipCamera(),
      icon: Icon(isFront ? Icons.camera_front : Icons.camera_rear),
      label: Text(isFront ? 'Front camera' : 'Back camera'),
    );
  }
}

class _EvidenceDeliveryCard extends StatefulWidget {
  const _EvidenceDeliveryCard();

  @override
  State<_EvidenceDeliveryCard> createState() => _EvidenceDeliveryCardState();
}

class _EvidenceDeliveryCardState extends State<_EvidenceDeliveryCard> {
  @override
  void initState() {
    super.initState();
    RecordingDeliveryService.instance.addListener(_onChange);
  }

  @override
  void dispose() {
    RecordingDeliveryService.instance.removeListener(_onChange);
    super.dispose();
  }

  void _onChange() {
    if (mounted) setState(() {});
  }

  @override
  Widget build(BuildContext context) {
    final service = RecordingDeliveryService.instance;
    final sosLogId = SosService.instance.activeLog?.id;
    final segments = service.recentSegments
        .where((segment) => segment.sosLogId == sosLogId)
        .toList();

    return Card(
      child: Padding(
        padding: const EdgeInsets.all(16),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            const Row(
              children: [
                Icon(Icons.cloud_done_outlined, size: 20),
                SizedBox(width: 8),
                Text(
                  'Evidence delivery',
                  style: TextStyle(fontWeight: FontWeight.bold),
                ),
              ],
            ),
            const SizedBox(height: 8),
            if (segments.isEmpty)
              const Text(
                'Each 10-minute segment is saved to your gallery, uploaded, '
                'then shared with guardians as a secure link.',
                style: TextStyle(fontSize: 12, color: Colors.grey),
              )
            else
              for (final segment in segments) ...[
                _SegmentStatus(segment: segment),
                if (segment != segments.last) const Divider(height: 20),
              ],
          ],
        ),
      ),
    );
  }
}

class _SegmentStatus extends StatelessWidget {
  const _SegmentStatus({required this.segment});

  final RecordingSegment segment;

  @override
  Widget build(BuildContext context) {
    final cloudLabel = switch (segment.uploadStatus) {
      RecordingSegment.uploadDone => 'Cloud uploaded',
      RecordingSegment.uploadFailed => 'Cloud retry queued',
      RecordingSegment.uploadUploading => 'Uploading to cloud…',
      _ => 'Cloud upload pending',
    };
    final guardianLabel = segment.notified
        ? 'Link sent to guardians'
        : 'Guardian link pending';

    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Text(
          'Segment ${segment.segmentNumber}',
          style: const TextStyle(fontWeight: FontWeight.w600, fontSize: 13),
        ),
        const SizedBox(height: 6),
        _StatusLine(
          icon: segment.galleryUri == null
              ? Icons.hourglass_top
              : Icons.photo_library_outlined,
          label: segment.galleryUri == null
              ? 'Gallery publish pending'
              : 'Saved to gallery',
          ok: segment.galleryUri != null,
        ),
        _StatusLine(
          icon: segment.uploaded
              ? Icons.cloud_done_outlined
              : Icons.cloud_upload_outlined,
          label: cloudLabel,
          ok: segment.uploaded,
        ),
        _StatusLine(
          icon: segment.notified ? Icons.sms_outlined : Icons.schedule,
          label: guardianLabel,
          ok: segment.notified,
        ),
        if (segment.lastError?.isNotEmpty == true &&
            !segment.uploaded &&
            segment.uploadStatus == RecordingSegment.uploadFailed)
          Padding(
            padding: const EdgeInsets.only(top: 4),
            child: Text(
              'Cloud upload will retry automatically when configured/online.',
              style: TextStyle(
                fontSize: 11,
                color: Theme.of(context).colorScheme.onSurfaceVariant,
              ),
            ),
          ),
      ],
    );
  }
}

class _StatusLine extends StatelessWidget {
  const _StatusLine({
    required this.icon,
    required this.label,
    required this.ok,
  });

  final IconData icon;
  final String label;
  final bool ok;

  @override
  Widget build(BuildContext context) {
    return Padding(
      padding: const EdgeInsets.symmetric(vertical: 2),
      child: Row(
        children: [
          Icon(
            icon,
            size: 16,
            color: ok
                ? Colors.green.shade700
                : Theme.of(context).colorScheme.onSurfaceVariant,
          ),
          const SizedBox(width: 8),
          Expanded(
            child: Text(
              label,
              style: TextStyle(
                fontSize: 12,
                color: ok
                    ? Colors.green.shade700
                    : Theme.of(context).colorScheme.onSurfaceVariant,
              ),
            ),
          ),
        ],
      ),
    );
  }
}

class _GuardianAlertCard extends StatefulWidget {
  const _GuardianAlertCard({required this.log});

  final SosLog? log;

  @override
  State<_GuardianAlertCard> createState() => _GuardianAlertCardState();
}

class _GuardianAlertCardState extends State<_GuardianAlertCard> {
  @override
  void initState() {
    super.initState();
    GuardianAlertService.instance.addListener(_onChange);
  }

  @override
  void dispose() {
    GuardianAlertService.instance.removeListener(_onChange);
    super.dispose();
  }

  void _onChange() {
    if (mounted) setState(() {});
  }

  Future<void> _retry() async {
    final log = widget.log;
    await GuardianAlertService.instance.alert(
      message: (log?.message?.isNotEmpty ?? false)
          ? log!.message!
          : 'SOS activated',
      latitude: log?.latitude,
      longitude: log?.longitude,
    );
    await GuardianAlertService.instance.flushOutbox();
  }

  @override
  Widget build(BuildContext context) {
    final service = GuardianAlertService.instance;

    return Card(
      child: Padding(
        padding: const EdgeInsets.all(16),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            const Row(
              children: [
                Icon(Icons.people_outline, size: 20),
                SizedBox(width: 8),
                Text(
                  'Guardian alerts',
                  style: TextStyle(fontWeight: FontWeight.bold),
                ),
              ],
            ),
            const SizedBox(height: 12),
            if (service.alerting)
              const Row(
                children: [
                  SizedBox(
                    width: 16,
                    height: 16,
                    child: CircularProgressIndicator(strokeWidth: 2),
                  ),
                  SizedBox(width: 12),
                  Text('Notifying guardians…'),
                ],
              )
            else if (service.recipients.isEmpty)
              const Text(
                'No guardian alerts sent yet. Add contacts in '
                'Guardian Contacts.',
                style: TextStyle(color: Colors.grey),
              )
            else ...[
              for (final recipient in service.recipients)
                Padding(
                  padding: const EdgeInsets.symmetric(vertical: 2),
                  child: Row(
                    children: [
                      Icon(
                        recipient.sent ? Icons.check_circle : Icons.cancel,
                        size: 18,
                        color: recipient.sent ? Colors.green : Colors.red,
                      ),
                      const SizedBox(width: 8),
                      Expanded(
                        child: Text(
                          '${recipient.name} · ${recipient.phone}',
                          style: const TextStyle(fontSize: 13),
                        ),
                      ),
                    ],
                  ),
                ),
              if (service.anyFailed) ...[
                if (service.lastError != null) ...[
                  const SizedBox(height: 4),
                  Text(
                    service.lastError!,
                    style: const TextStyle(color: Colors.red, fontSize: 12),
                  ),
                ],
                const SizedBox(height: 8),
                OutlinedButton.icon(
                  onPressed: _retry,
                  icon: const Icon(Icons.refresh, size: 18),
                  label: const Text('Retry guardian alerts'),
                ),
              ],
              const SizedBox(height: 8),
              if (service.pendingOutboxCount > 0) ...[
                const SizedBox(height: 8),
                Row(
                  children: [
                    const Icon(
                      Icons.hourglass_top,
                      size: 16,
                      color: Colors.orange,
                    ),
                    const SizedBox(width: 6),
                    Expanded(
                      child: Text(
                        '${service.pendingOutboxCount} message(s) queued — '
                        'auto-sent when signal returns',
                        style: const TextStyle(
                          fontSize: 12,
                          color: Colors.orange,
                        ),
                      ),
                    ),
                  ],
                ),
              ],
              if (service.recordingSending)
                const Row(
                  children: [
                    SizedBox(
                      width: 14,
                      height: 14,
                      child: CircularProgressIndicator(strokeWidth: 2),
                    ),
                    SizedBox(width: 8),
                    Expanded(
                      child: Text(
                        'Sending recording to guardians…',
                        style: TextStyle(fontSize: 12, color: Colors.grey),
                      ),
                    ),
                  ],
                )
              else if (service.lastRecordingNote != null) ...[
                Row(
                  children: [
                    Icon(
                      service.recordingSendFailed
                          ? Icons.video_call
                          : Icons.video_library,
                      size: 16,
                      color: service.recordingSendFailed
                          ? Colors.orange
                          : Colors.green,
                    ),
                    const SizedBox(width: 6),
                    Expanded(
                      child: Text(
                        service.lastRecordingNote!,
                        style: TextStyle(
                          fontSize: 12,
                          color: service.recordingSendFailed
                              ? Colors.orange
                              : Colors.green.shade700,
                        ),
                      ),
                    ),
                  ],
                ),
                if (service.recordingSendFailed) ...[
                  const SizedBox(height: 6),
                  OutlinedButton.icon(
                    onPressed: service.resendLastRecording,
                    icon: const Icon(Icons.refresh, size: 16),
                    label: const Text('Retry video send'),
                  ),
                ],
              ],
            ],
          ],
        ),
      ),
    );
  }
}

/// ETA destination pin + low-battery status card. The pin feeds the
/// "estimated time to reach" line in the low-battery guardian message.
class _DestinationCard extends StatefulWidget {
  const _DestinationCard();

  @override
  State<_DestinationCard> createState() => _DestinationCardState();
}

class _DestinationCardState extends State<_DestinationCard> {
  @override
  void initState() {
    super.initState();
    LowBatteryAlert.instance.addListener(_onChange);
  }

  @override
  void dispose() {
    LowBatteryAlert.instance.removeListener(_onChange);
    super.dispose();
  }

  void _onChange() {
    if (mounted) setState(() {});
  }

  Future<void> _openPicker() async {
    final alert = LowBatteryAlert.instance;
    if (alert.cachedDestination == null) {
      await alert.refreshDestinationCache();
    }
    if (!mounted) return;

    final pin = await Navigator.of(context).push<DestinationPin>(
      MaterialPageRoute(
        builder: (_) =>
            DestinationPickerScreen(initial: alert.cachedDestination),
      ),
    );
    if (pin != null && mounted) {
      await alert.setDestination(pin);
    }
  }

  @override
  Widget build(BuildContext context) {
    final pin = LowBatteryAlert.instance.cachedDestination;
    final etaLabel = (pin?.label == null || pin!.label!.isEmpty)
        ? 'no destination set'
        : pin.label!;
    return Card(
      child: Padding(
        padding: const EdgeInsets.all(16),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            const Row(
              children: [
                Icon(Icons.pin_drop_outlined, size: 20),
                SizedBox(width: 8),
                Text(
                  'Low-battery guardian alert',
                  style: TextStyle(fontWeight: FontWeight.bold),
                ),
              ],
            ),
            const SizedBox(height: 8),
            Text(
              'Destination: $etaLabel (ETA is sent with the battery alert '
              'when set)',
              style: const TextStyle(fontSize: 13),
            ),
            if (pin != null) ...[
              const SizedBox(height: 4),
              Text(
                '${pin.latitude.toStringAsFixed(5)}, '
                '${pin.longitude.toStringAsFixed(5)}',
                style: const TextStyle(
                  fontSize: 11,
                  color: Colors.grey,
                  fontFamily: 'monospace',
                ),
              ),
            ],
            const SizedBox(height: 8),
            Align(
              alignment: Alignment.centerLeft,
              child: OutlinedButton.icon(
                onPressed: _openPicker,
                icon: const Icon(Icons.edit_location_alt, size: 18),
                label: Text(pin == null ? 'Set destination' : 'Edit destination'),
              ),
            ),
          ],
        ),
      ),
    );
  }
}
