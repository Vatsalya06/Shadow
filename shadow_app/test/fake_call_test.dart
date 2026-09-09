import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:sqflite_common_ffi/sqflite_ffi.dart';

import 'package:shadow_safety/data/database/database_helper.dart';
import 'package:shadow_safety/features/fake_call/fake_call_schedule.dart';
import 'package:shadow_safety/features/fake_call/fake_call_scheduler.dart';
import 'package:shadow_safety/features/fake_call/sound_player.dart';

class _RecordingSoundPlayer implements SoundPlayer {
  final List<String> calls = [];

  @override
  Future<void> playRingtone() async => calls.add('ringtone');

  @override
  Future<void> playSiren() async => calls.add('siren');

  @override
  Future<void> stopAll() async => calls.add('stop');
}

class _RecordingBackend implements FakeCallBackend {
  final List<String> log = [];

  @override
  Future<void> schedule({
    required int id,
    required String callerName,
    required DateTime fireAt,
    bool repeatDaily = false,
  }) async {
    log.add(
      'sched id=$id name=$callerName at=${fireAt.toIso8601String()}'
      '${repeatDaily ? ' daily' : ''}',
    );
  }

  @override
  Future<void> cancel(int id) async => log.add('cancel $id');

  @override
  Future<void> cancelAll() async => log.add('cancelAll');
}

void main() {
  late Directory tempDir;
  final clock = DateTime(2026, 9, 9, 12, 0); // fixed "now"

  FakeCallSchedule schedule({
    int? id,
    String caller = 'Mom',
    FakeCallMode mode = FakeCallMode.once,
    int hour = 14,
    int minute = 30,
    int intervalMinutes = 15,
    bool enabled = true,
    DateTime? lastTriggeredAt,
  }) {
    return FakeCallSchedule(
      id: id,
      callerName: caller,
      mode: mode,
      hour: hour,
      minute: minute,
      intervalMinutes: intervalMinutes,
      enabled: enabled,
      createdAt: clock,
      lastTriggeredAt: lastTriggeredAt,
    );
  }

  group('FakeCallSchedule.nextFireTime', () {
    test('once in the future fires the same day', () {
      final next = FakeCallSchedule.nextFireTime(
        schedule: schedule(hour: 15, minute: 0),
        now: clock,
      );
      expect(next, DateTime(2026, 9, 9, 15, 0));
    });

    test('once already passed rolls to tomorrow', () {
      final next = FakeCallSchedule.nextFireTime(
        schedule: schedule(hour: 10, minute: 0),
        now: clock,
      );
      expect(next, DateTime(2026, 9, 10, 10, 0));
    });

    test('a fired "once" is never re-armed', () {
      final next = FakeCallSchedule.nextFireTime(
        schedule: schedule(
          hour: 15,
          minute: 0,
          lastTriggeredAt: DateTime(2026, 9, 9, 15, 1),
        ),
        now: DateTime(2026, 9, 9, 16, 0),
      );
      expect(next, isNull);
    });

    test('daily fires today at HH:mm else tomorrow', () {
      final today = FakeCallSchedule.nextFireTime(
        schedule: schedule(mode: FakeCallMode.daily, hour: 13, minute: 0),
        now: clock,
      );
      expect(today, DateTime(2026, 9, 9, 13, 0));
      final tomorrow = FakeCallSchedule.nextFireTime(
        schedule: schedule(mode: FakeCallMode.daily, hour: 11, minute: 0),
        now: clock,
      );
      expect(tomorrow, DateTime(2026, 9, 10, 11, 0));
    });

    test('interval schedules a first occurrence and then steps forward', () {
      final first = FakeCallSchedule.nextFireTime(
        schedule: schedule(mode: FakeCallMode.interval),
        now: clock,
      );
      expect(first, clock.add(const Duration(minutes: 15)));

      final after = FakeCallSchedule.nextFireTime(
        schedule: schedule(
          mode: FakeCallMode.interval,
          intervalMinutes: 10,
          lastTriggeredAt: DateTime(2026, 9, 9, 11, 30),
        ),
        now: DateTime(2026, 9, 9, 12, 2),
      );
      expect(after, DateTime(2026, 9, 9, 12, 10));
    });
  });

  group('SoundPlayer', () {
    test('debug instance records ringtone/siren/stop calls', () async {
      final fake = _RecordingSoundPlayer();
      SoundPlayer.debugSetInstance(fake);
      // Restore with another recording fake (building the real audioplayers
      // player touches platform channels unavailable in tests).
      addTearDown(() => SoundPlayer.debugSetInstance(_RecordingSoundPlayer()));

      await SoundPlayer.instance.playRingtone();
      await SoundPlayer.instance.playSiren();
      await SoundPlayer.instance.stopAll();
      expect(fake.calls, ['ringtone', 'siren', 'stop']);
    });
  });

  group('FakeCallScheduler + DB', () {
    setUpAll(() {
      sqfliteFfiInit();
      databaseFactory = databaseFactoryFfi;
      tempDir = Directory.systemTemp.createTempSync('shadow_fakecall_test');
      DatabaseHelper.databasePathOverride = tempDir.path;
    });

    setUp(() async {
      await DatabaseHelper.instance.deleteDatabase();
      FakeCallScheduler.instance.backend = _RecordingBackend()..log.clear();
      FakeCallScheduler.instance.resetForTest();
      await FakeCallScheduler.instance.initialize();
    });

    tearDown(() async {
      await DatabaseHelper.instance.deleteDatabase();
    });

    test('DB round-trip persists schedules', () async {
      final db = DatabaseHelper.instance;
      final id = await db.insertFakeCallSchedule(
        schedule(caller: 'Boss', mode: FakeCallMode.daily),
      );
      final all = await db.getAllFakeCallSchedules();
      expect(all.length, 1);
      expect(all.first.id, id);
      expect(all.first.callerName, 'Boss');
      expect(all.first.mode, FakeCallMode.daily);
      expect(all.first.hour, 14);
      expect(all.first.minute, 30);

      final updated = all.first.copyWith(enabled: false);
      await db.updateFakeCallSchedule(updated);
      expect((await db.getAllFakeCallSchedules()).first.enabled, isFalse);

      await db.deleteFakeCallSchedule(id);
      expect(await db.getAllFakeCallSchedules(), isEmpty);
    });

    test('adding a daily schedule arms an OS notification', () async {
      await FakeCallScheduler.instance.addSchedule(
        schedule(caller: 'Boss', mode: FakeCallMode.daily),
      );
      final backend = FakeCallScheduler.instance.backend as _RecordingBackend;
      expect(backend.log, contains('cancelAll'));
      final armed = backend.log.where((l) => l.startsWith('sched ')).toList();
      expect(armed.length, 1);
      expect(armed.single, contains('name=Boss'));
      expect(armed.single, contains('daily'));
    });

    test('toggling a schedule off un-arms it', () async {
      await FakeCallScheduler.instance.addSchedule(
        schedule(caller: 'Police', mode: FakeCallMode.interval),
      );
      final backend = FakeCallScheduler.instance.backend as _RecordingBackend;
      backend.log.clear();
      final sched = FakeCallScheduler.instance.schedules.single;
      await FakeCallScheduler.instance.toggleSchedule(sched, false);
      expect(FakeCallScheduler.instance.schedules.single.enabled, isFalse);
      // No schedule remains armed after re-arm with an empty enabled set.
      expect(backend.log.where((l) => l.startsWith('sched ')), isEmpty);
    });

    test(
      'notification payload marks a once-call delivered and opens it',
      () async {
        var launched = false;
        FakeCallScheduler.instance.onLaunchRequested = () => launched = true;
        await FakeCallScheduler.instance.addSchedule(
          schedule(caller: 'Dad', mode: FakeCallMode.once),
        );
        final backend = FakeCallScheduler.instance.backend as _RecordingBackend;
        backend.log.clear();

        // Payload as the notification tap would deliver it.
        await FakeCallScheduler.instance.handleNotificationPayload(
          'fake_call:${FakeCallScheduler.baseId + 1}:Dad',
        );

        expect(launched, isTrue, reason: 'launch callback for the call UI');
        expect(FakeCallScheduler.instance.takePendingCaller(), 'Dad');
        expect(
          FakeCallScheduler.instance.schedules.single.enabled,
          isFalse,
          reason: 'a delivered once-call must not re-arm',
        );
        expect(
          backend.log.where((l) => l.startsWith('sched ')),
          isEmpty,
          reason: 'nothing re-armed after the once-call fired',
        );
      },
    );

    test(
      'interval schedules re-arm the next occurrence after firing',
      () async {
        await FakeCallScheduler.instance.addSchedule(
          schedule(caller: 'Boss', mode: FakeCallMode.interval),
        );
        final backend = FakeCallScheduler.instance.backend as _RecordingBackend;
        backend.log.clear();
        await FakeCallScheduler.instance.handleNotificationPayload(
          'fake_call:${FakeCallScheduler.baseId + 1}:Boss',
        );
        final armed = backend.log.where((l) => l.startsWith('sched ')).toList();
        expect(armed.length, 1, reason: 'next interval occurrence armed');
        expect(
          FakeCallScheduler.instance.schedules.single.enabled,
          isTrue,
          reason: 'intervals keep running after a fire',
        );
      },
    );

    test('unknown payloads are ignored safely', () async {
      await FakeCallScheduler.instance.handleNotificationPayload('other:x');
      expect(FakeCallScheduler.instance.takePendingCaller(), isNull);
    });
  });
}
