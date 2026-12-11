import 'dart:async';

import 'package:flutter/material.dart';

import '../../core/widgets/shell_app_bar.dart';
import '../../data/database/database_helper.dart';
import '../../data/models/activity_log.dart';
import '../safety/notification_service.dart';
import '../sos/sos_screen.dart';
import '../sos/sos_service.dart';
import 'fake_call_schedule.dart';
import 'fake_call_scheduler.dart';
import 'sound_player.dart';

enum _FakeCallStage { setup, ringing, redialing, active, ended }

class FakeCallScreen extends StatefulWidget {
  const FakeCallScreen({super.key, this.autostart = false});

  /// When true (e.g. launched by a scheduled-call notification), instantly
  /// starts a ringing incoming call with the scheduled caller.
  final bool autostart;

  @override
  State<FakeCallScreen> createState() => _FakeCallScreenState();
}

class _FakeCallScreenState extends State<FakeCallScreen> {
  final _contactController = TextEditingController();
  _FakeCallStage _stage = _FakeCallStage.setup;
  int _ringSeconds = 0;
  int _callSeconds = 0;
  bool _muted = false;
  String _caller = 'Mom';
  Timer? _ticker;
  Timer? _redialTimer;

  // Escalation policy: an attempt rings 5 times (one ringtone loop each,
  // 3.2 s measured from assets/sounds/ringtone.wav), then calls back up to
  // 3 more times. Declining 3 times also escalates. Answering resets all.
  static const int ringsPerAttempt = 5;
  static const Duration ringLoopDuration = Duration(milliseconds: 3200);
  static const int maxRingOutAttempts = 4; // 1 initial + 3 callbacks
  static const int maxDeclines = 3;
  static const Duration redialGap = Duration(seconds: 2);

  int _attempt = 1;
  int _ringOuts = 0;
  int _declines = 0;
  DateTime? _ringStartedAt;
  bool _escalated = false;

  static const List<String> _suggestedLines = [
    '“I’m just around the corner — give me five minutes.”',
    '“I have to take this. Sorry, can you hold on a second?”',
    '“Yes, I got it. I’ll call you right back.”',
    '“Let me step outside, it’s loud here.”',
    '“Sure, I can make it. I’ll confirm in ten.”',
  ];

  static const List<String> _callTips = [
    'Keep the phone to your ear and walk away while talking.',
    'The longer you stay “in the call”, the more believable it looks.',
    'Pause and nod sometimes — real calls aren’t constant talking.',
    'Mute before you actually need to say something nearby.',
  ];

  @override
  void initState() {
    super.initState();
    FakeCallScheduler.instance.addListener(_onSchedulesChange);
    _ticker = Timer.periodic(const Duration(seconds: 1), (_) {
      if (!mounted) return;
      if (_stage == _FakeCallStage.ringing && _ringStartedAt != null) {
        // Wall-clock based: survives ticker pauses (background/screen-off).
        final elapsed = DateTime.now().difference(_ringStartedAt!);
        _ringSeconds = elapsed.inSeconds;
        final ringOutAt = ringLoopDuration * ringsPerAttempt;
        if (elapsed >= ringOutAt) {
          _handleRingOut();
          return;
        }
      }
      setState(() {
        if (_stage == _FakeCallStage.ringing) {
          // _ringSeconds already updated from wall clock above.
        } else if (_stage == _FakeCallStage.active) {
          _callSeconds++;
        }
      });
    });
    if (widget.autostart) {
      final caller = FakeCallScheduler.instance.takePendingCaller();
      _caller = caller?.isNotEmpty == true ? caller! : 'Mom';
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (mounted) _startCall();
      });
    }
  }

  void _onSchedulesChange() {
    if (mounted) setState(() {});
  }

  @override
  void dispose() {
    FakeCallScheduler.instance.removeListener(_onSchedulesChange);
    _ticker?.cancel();
    _redialTimer?.cancel();
    _contactController.dispose();
    SoundPlayer.instance.stopAll(); // never leave a ringtone running
    super.dispose();
  }

  void _startCall() {
    _attempt = 1;
    _ringOuts = 0;
    _declines = 0;
    _escalated = false;
    _beginAttempt();
  }

  void _beginAttempt() {
    setState(() {
      _stage = _FakeCallStage.ringing;
      _ringSeconds = 0;
      _ringStartedAt = DateTime.now();
      _callSeconds = 0;
      _muted = false;
    });
    SoundPlayer.instance.playRingtone();
  }

  void _answer() {
    _redialTimer?.cancel();
    setState(() => _stage = _FakeCallStage.active);
    SoundPlayer.instance.stopAll();
  }

  void _decline() {
    if (_stage != _FakeCallStage.ringing || _escalated) return;
    _declines++;
    SoundPlayer.instance.stopAll();
    _log('Fake call declined ($_declines/$maxDeclines) from $_caller');
    if (_declines >= maxDeclines) {
      _escalate('declined $maxDeclines times');
      return;
    }
    _scheduleRedial();
  }

  void _handleRingOut() {
    if (_stage != _FakeCallStage.ringing || _escalated) return;
    _ringOuts++;
    SoundPlayer.instance.stopAll();
    _log('Fake call rang out unanswered to the 5th ring '
        '($_ringOuts/$maxRingOutAttempts) from $_caller');
    if (_ringOuts >= maxRingOutAttempts) {
      _escalate('unanswered after $maxRingOutAttempts attempts');
      return;
    }
    _scheduleRedial();
  }

  void _scheduleRedial() {
    setState(() => _stage = _FakeCallStage.redialing);
    _redialTimer?.cancel();
    _redialTimer = Timer(redialGap, () {
      if (!mounted || _escalated) return;
      if (_stage != _FakeCallStage.redialing) return;
      _attempt++;
      _beginAttempt();
    });
  }

  Future<void> _escalate(String reason) async {
    if (_escalated) return;
    _escalated = true;
    _redialTimer?.cancel();
    SoundPlayer.instance.stopAll();
    await _log('Fake call $reason — activating full SOS');
    await SosService.instance.activateSOS(
      message: 'Fake call from $_caller was $reason',
      quickEvidence: true,
    );
    if (!mounted) return;
    Navigator.of(context).pushReplacement(
      MaterialPageRoute(builder: (_) => const SosScreen()),
    );
  }

  Future<void> _log(String detail) async {
    try {
      await DatabaseHelper.instance.insertActivityLog(
        ActivityLog(type: 'fake_call', detail: detail),
      );
    } catch (_) {}
  }

  void _endCall() {
    setState(() {
      _stage = _FakeCallStage.ended;
      _callSeconds = 0;
    });
    SoundPlayer.instance.stopAll();
  }

  void _showSuggestions() {
    showModalBottomSheet<void>(
      context: context,
      backgroundColor: const Color(0xFF10261C),
      builder: (context) => SafeArea(
        child: Padding(
          padding: const EdgeInsets.all(20),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              const Text(
                'What to say in the call',
                style: TextStyle(
                  color: Colors.white,
                  fontSize: 18,
                  fontWeight: FontWeight.bold,
                ),
              ),
              const SizedBox(height: 12),
              for (final line in _suggestedLines)
                Padding(
                  padding: const EdgeInsets.only(bottom: 10),
                  child: Text(
                    line,
                    style: TextStyle(color: Colors.grey[300], fontSize: 15),
                  ),
                ),
              const Divider(color: Colors.white24),
              for (final tip in _callTips)
                Padding(
                  padding: const EdgeInsets.only(bottom: 8),
                  child: Row(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      const Padding(
                        padding: EdgeInsets.only(top: 1),
                        child: Icon(Icons.tips_and_updates,
                            size: 16, color: Colors.amber),
                      ),
                      const SizedBox(width: 8),
                      Expanded(
                        child: Text(
                          tip,
                          style: TextStyle(
                            color: Colors.grey[400],
                            fontSize: 14,
                          ),
                        ),
                      ),
                    ],
                  ),
                ),
            ],
          ),
        ),
      ),
    );
  }

  String _format(int totalSeconds) {
    final m = totalSeconds ~/ 60;
    final s = totalSeconds % 60;
    return '${m.toString().padLeft(2, '0')}:${s.toString().padLeft(2, '0')}';
  }

  @override
  Widget build(BuildContext context) {
    return switch (_stage) {
      _FakeCallStage.setup => _buildSetup(context),
      _FakeCallStage.ringing => _buildRinging(context),
      _FakeCallStage.redialing => _buildRedialing(context),
      _FakeCallStage.active => _buildActive(context),
      _FakeCallStage.ended => _buildEnded(context),
    };
  }

  Widget _buildSetup(BuildContext context) {
    return Scaffold(
      appBar: const ShellAppBar(
        title: 'Fake Call',
        subtitle: 'Schedule a believable escape call',
      ),
      body: ListView(
        padding: const EdgeInsets.all(24),
        children: [
          const Icon(Icons.phone_in_talk, size: 72, color: Colors.green),
          const SizedBox(height: 16),
          const Text(
            'Trigger a SIMULATED incoming call to politely escape an '
            'uncomfortable situation. It looks and rings like a real call '
            'on your screen.',
            textAlign: TextAlign.center,
            style: TextStyle(color: Colors.grey),
          ),
          const SizedBox(height: 24),
          TextField(
            controller: _contactController,
            decoration: const InputDecoration(
              labelText: 'Caller name (e.g. Mom)',
              hintText: 'Mom',
              border: OutlineInputBorder(),
            ),
          ),
          const SizedBox(height: 24),
          SizedBox(
            width: double.infinity,
            height: 56,
            child: FilledButton.icon(
              style: FilledButton.styleFrom(
                backgroundColor: Colors.green,
                shape: RoundedRectangleBorder(
                  borderRadius: BorderRadius.circular(28),
                ),
              ),
              onPressed: () {
                final name = _contactController.text.trim();
                _caller = name.isEmpty ? 'Mom' : name;
                _startCall();
              },
              icon: const Icon(Icons.call),
              label: const Text(
                'Start fake call',
                style: TextStyle(fontSize: 16, fontWeight: FontWeight.bold),
              ),
            ),
          ),
          const SizedBox(height: 16),
          Card(
            color: Colors.amber.shade50,
            child: Padding(
              padding: const EdgeInsets.all(16),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: const [
                  Row(
                    children: [
                      Icon(Icons.lightbulb_outline,
                          color: Color(0xFFB26A00), size: 18),
                      SizedBox(width: 8),
                      Text(
                        'Suggested things to say',
                        style: TextStyle(fontWeight: FontWeight.bold),
                      ),
                    ],
                  ),
                  SizedBox(height: 8),
                  Text('“I’m almost there — give me five minutes.”'),
                  SizedBox(height: 4),
                  Text('“I have to take this, sorry. Can you hold?"'),
                  SizedBox(height: 4),
                  Text('“Yes, got it. I’ll call you right back.”'),
                ],
              ),
            ),
          ),
          const SizedBox(height: 32),
          const Align(
            alignment: Alignment.centerLeft,
            child: Text(
              'Scheduled fake calls',
              style: TextStyle(fontWeight: FontWeight.bold, fontSize: 16),
            ),
          ),
          const SizedBox(height: 8),
          _ScheduledCallsList(onAdd: _showAddScheduleDialog),
        ],
      ),
    );
  }

  Future<void> _showAddScheduleDialog() async {
    final controller = TextEditingController();
    var mode = FakeCallMode.once;
    var hour = DateTime.now().hour;
    var minute = DateTime.now().minute + 1;
    var interval = 30;
    if (minute >= 60) {
      minute = 0;
      hour = (hour + 1) % 24;
    }
    final saved = await showDialog<bool>(
      context: context,
      builder: (context) => StatefulBuilder(
        builder: (context, setDialogState) {
          return AlertDialog(
            title: const Text('Schedule a fake call'),
            content: SingleChildScrollView(
              child: Column(
                mainAxisSize: MainAxisSize.min,
                children: [
                  TextField(
                    controller: controller,
                    autofocus: true,
                    decoration: const InputDecoration(
                      labelText: 'Caller name',
                      hintText: 'e.g. Mom, Boss, Brother',
                      border: OutlineInputBorder(),
                    ),
                  ),
                  const SizedBox(height: 12),
                  DropdownButtonFormField<FakeCallMode>(
                    initialValue: mode,
                    decoration: const InputDecoration(
                      labelText: 'Repeat',
                      border: OutlineInputBorder(),
                    ),
                    items: const [
                      DropdownMenuItem(
                        value: FakeCallMode.once,
                        child: Text('Once'),
                      ),
                      DropdownMenuItem(
                        value: FakeCallMode.daily,
                        child: Text('Daily'),
                      ),
                      DropdownMenuItem(
                        value: FakeCallMode.interval,
                        child: Text('Every N minutes'),
                      ),
                    ],
                    onChanged: (value) =>
                        setDialogState(() => mode = value ?? mode),
                  ),
                  const SizedBox(height: 12),
                  if (mode != FakeCallMode.interval)
                    Row(
                      children: [
                        Expanded(
                          child: TextFormField(
                            keyboardType: TextInputType.number,
                            decoration: const InputDecoration(
                              labelText: 'Hour (0-23)',
                              border: OutlineInputBorder(),
                            ),
                            initialValue: '$hour'.padLeft(2, '0'),
                            onChanged: (v) => hour = int.tryParse(v) ?? hour,
                          ),
                        ),
                        const SizedBox(width: 8),
                        Expanded(
                          child: TextFormField(
                            keyboardType: TextInputType.number,
                            decoration: const InputDecoration(
                              labelText: 'Minute',
                              border: OutlineInputBorder(),
                            ),
                            initialValue: '$minute'.padLeft(2, '0'),
                            onChanged: (v) =>
                                minute = int.tryParse(v) ?? minute,
                          ),
                        ),
                      ],
                    ),
                  if (mode == FakeCallMode.interval)
                    DropdownButtonFormField<int>(
                      initialValue: interval,
                      decoration: const InputDecoration(
                        labelText: 'Interval',
                        border: OutlineInputBorder(),
                      ),
                      items: const [
                        DropdownMenuItem(value: 10, child: Text('10 minutes')),
                        DropdownMenuItem(value: 15, child: Text('15 minutes')),
                        DropdownMenuItem(value: 20, child: Text('20 minutes')),
                        DropdownMenuItem(value: 30, child: Text('30 minutes')),
                        DropdownMenuItem(value: 60, child: Text('1 hour')),
                      ],
                      onChanged: (value) =>
                          setDialogState(() => interval = value ?? interval),
                    ),
                ],
              ),
            ),
            actions: [
              TextButton(
                onPressed: () => Navigator.of(context).pop(false),
                child: const Text('Cancel'),
              ),
              FilledButton(
                onPressed: () {
                  final name = controller.text.trim();
                  Navigator.of(context).pop(name.isNotEmpty);
                },
                child: const Text('Schedule'),
              ),
            ],
          );
        },
      ),
    );

    if (saved != true) return;
    final name = controller.text.trim().isEmpty
        ? 'Mom'
        : controller.text.trim();
    await FakeCallScheduler.instance.addSchedule(
      FakeCallSchedule(
        callerName: name,
        mode: mode,
        hour: mode == FakeCallMode.interval ? 0 : hour,
        minute: mode == FakeCallMode.interval ? 0 : minute,
        intervalMinutes: interval,
        enabled: true,
        createdAt: DateTime.now(),
      ),
    );
    // Exact alarms need a user grant on Android 13+; without it scheduled
    // calls can fire minutes late under Doze.
    if (mounted && !await NotificationService.instance.canScheduleExact()) {
      await NotificationService.instance.requestExactAlarms();
    }
  }

  Widget _buildRedialing(BuildContext context) {
    return Scaffold(
      backgroundColor: const Color(0xFF0B1E0B),
      body: Center(
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            const CircularProgressIndicator(color: Colors.greenAccent),
            const SizedBox(height: 20),
            Text(
              'Calling $_caller back…',
              style: const TextStyle(color: Colors.white, fontSize: 20),
            ),
            const SizedBox(height: 8),
            Text(
              'Attempt ${_attempt + 1}/$maxRingOutAttempts',
              style: const TextStyle(color: Colors.grey),
            ),
          ],
        ),
      ),
    );
  }

  Widget _buildRinging(BuildContext context) {
    return Scaffold(
      backgroundColor: const Color(0xFF0B1E0B),
      body: SafeArea(
        child: SizedBox(
          width: double.infinity,
          child: Column(
            mainAxisAlignment: MainAxisAlignment.spaceBetween,
            children: [
              const SizedBox(height: 24),
              Column(
                children: [
                  Icon(Icons.phone_in_talk, size: 64, color: Colors.green[300]),
                  const SizedBox(height: 16),
                  Text(
                    _caller,
                    style: const TextStyle(
                      color: Colors.white,
                      fontSize: 28,
                      fontWeight: FontWeight.bold,
                    ),
                  ),
                  const SizedBox(height: 8),
                  Text(
                    'Incoming call…',
                    style: TextStyle(color: Colors.grey[400]),
                  ),
                  if (_attempt > 1)
                    Text(
                      'Calling back — attempt $_attempt/$maxRingOutAttempts',
                      style: const TextStyle(color: Colors.amber),
                    ),
                ],
              ),
              Text(
                _ringSeconds < 15
                    ? 'Ringing…'
                    : 'Keep the phone to your ear and walk away.',
                style: const TextStyle(color: Colors.greenAccent),
              ),
              Padding(
                padding: const EdgeInsets.all(32),
                child: Row(
                  mainAxisAlignment: MainAxisAlignment.spaceEvenly,
                  children: [
                    _CallButton(
                      icon: Icons.call_end,
                      color: Colors.red,
                      label: 'Decline',
                      onTap: _decline,
                    ),
                    _CallButton(
                      icon: Icons.call,
                      color: Colors.green,
                      label: 'Answer',
                      onTap: _answer,
                    ),
                  ],
                ),
              ),
              const SizedBox(height: 8),
            ],
          ),
        ),
      ),
    );
  }

  Widget _buildActive(BuildContext context) {
    return Scaffold(
      backgroundColor: const Color(0xFF07140E),
      appBar: AppBar(
        backgroundColor: Colors.transparent,
        elevation: 0,
        title: Text(_caller, style: const TextStyle(color: Colors.white)),
        leading: IconButton(
          icon: const Icon(Icons.settings_phone, color: Colors.white),
          onPressed: null,
        ),
      ),
      body: SafeArea(
        child: Column(
          mainAxisAlignment: MainAxisAlignment.center,
          children: [
            const Spacer(),
            Icon(Icons.phone_in_talk, size: 72, color: Colors.green.shade300),
            const SizedBox(height: 24),
            Text(
              _format(_callSeconds),
              style: const TextStyle(
                color: Colors.white,
                fontSize: 56,
                fontWeight: FontWeight.bold,
                fontFamily: 'monospace',
              ),
            ),
            const SizedBox(height: 8),
            Text(
              _muted ? 'Muted' : 'In a call…',
              style: TextStyle(color: Colors.grey[500]),
            ),
            const Spacer(),
            Row(
              mainAxisAlignment: MainAxisAlignment.spaceEvenly,
              children: [
                _CallButton(
                  icon: _muted ? Icons.mic_off : Icons.mic,
                  color: _muted ? Colors.white : Colors.grey.shade700,
                  label: _muted ? 'Unmute' : 'Mute',
                  onTap: () => setState(() => _muted = !_muted),
                ),
                _CallButton(
                  icon: Icons.lightbulb_outline,
                  color: Colors.amber.shade700,
                  label: 'Suggestions',
                  onTap: _showSuggestions,
                ),
                _CallButton(
                  icon: Icons.call_end,
                  color: Colors.red,
                  label: 'End',
                  onTap: _endCall,
                ),
              ],
            ),
            const SizedBox(height: 32),
          ],
        ),
      ),
    );
  }

  Widget _buildEnded(BuildContext context) {
    return Scaffold(
      appBar: const ShellAppBar(title: 'Fake Call'),
      body: Center(
        child: Padding(
          padding: const EdgeInsets.all(24),
          child: Column(
            mainAxisAlignment: MainAxisAlignment.center,
            children: [
              const Icon(Icons.check_circle, size: 72, color: Colors.green),
              const SizedBox(height: 16),
              const Text(
                'Call ended',
                style: TextStyle(fontSize: 22, fontWeight: FontWeight.bold),
              ),
              const SizedBox(height: 24),
              FilledButton.icon(
                onPressed: () {
                  setState(() {
                    _stage = _FakeCallStage.setup;
                    _contactController.clear();
                  });
                },
                icon: const Icon(Icons.refresh),
                label: const Text('Trigger another call'),
              ),
            ],
          ),
        ),
      ),
    );
  }
}

class _ScheduledCallsList extends StatelessWidget {
  const _ScheduledCallsList({required this.onAdd});

  final VoidCallback onAdd;

  @override
  Widget build(BuildContext context) {
    final scheduler = FakeCallScheduler.instance;
    final schedules = scheduler.schedules;
    if (schedules.isEmpty) {
      return Card(
        child: ListTile(
          leading: const Icon(Icons.schedule),
          title: const Text('No fake calls scheduled'),
          subtitle: const Text('Add one to ring at a time or on repeat.'),
          trailing: IconButton(
            tooltip: 'Add schedule',
            icon: const Icon(Icons.add),
            onPressed: onAdd,
          ),
        ),
      );
    }
    return Card(
      child: Column(
        children: [
          for (final schedule in schedules) _scheduleTile(schedule),
          ListTile(
            leading: const Icon(Icons.add),
            title: const Text('Add schedule'),
            onTap: onAdd,
          ),
        ],
      ),
    );
  }

  Widget _scheduleTile(FakeCallSchedule schedule) {
    final logic = schedule;
    return ListTile(
      title: Text(logic.describe, maxLines: 1, overflow: TextOverflow.ellipsis),
      subtitle: Text(
        logic.enabled ? 'On' : 'Off',
        style: TextStyle(
          color: logic.enabled ? Colors.green : Colors.grey,
          fontSize: 12,
        ),
      ),
      trailing: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          Switch(
            value: logic.enabled,
            onChanged: (on) =>
                FakeCallScheduler.instance.toggleSchedule(logic, on),
          ),
          IconButton(
            tooltip: 'Delete',
            icon: const Icon(Icons.delete_outline),
            onPressed: () =>
                FakeCallScheduler.instance.removeSchedule(logic.id!),
          ),
        ],
      ),
    );
  }
}

class _CallButton extends StatelessWidget {
  const _CallButton({
    required this.icon,
    required this.color,
    required this.label,
    required this.onTap,
  });

  final IconData icon;
  final Color color;
  final String label;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    return Column(
      children: [
        InkWell(
          onTap: onTap,
          customBorder: const CircleBorder(),
          child: Container(
            width: 60,
            height: 60,
            decoration: BoxDecoration(color: color, shape: BoxShape.circle),
            child: Icon(icon, color: Colors.white, size: 28),
          ),
        ),
        const SizedBox(height: 8),
        Text(label, style: const TextStyle(color: Colors.white)),
      ],
    );
  }
}
