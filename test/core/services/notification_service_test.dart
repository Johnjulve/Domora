import 'dart:async';

import 'package:domora/core/services/notification_service.dart';
import 'package:flutter/services.dart';
import 'package:flutter_local_notifications/flutter_local_notifications.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:timezone/timezone.dart' as tz;

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  late LocalNotificationService service;

  setUp(() {
    service = LocalNotificationService();
  });

  group('NotificationService Contract & In-Memory Harness Tests', () {
    test('Initialization runs safely and marks service as initialized', () async {
      expect(service.isInitialized, false);

      await service.initialize();

      expect(service.isInitialized, true);
    });

    test('scheduleDailyHouseholdDigest schedules digest with ID 1001 and tracks payload',
        () async {
      await service.initialize();

      await service.scheduleDailyHouseholdDigest(
        hour: 8,
        minute: 30,
        title: 'Good morning from Domora',
        body: 'Your household digest and daily sanctuary focus are ready.',
      );

      expect(service.scheduledDigests.containsKey(1001), true);
      final digest = service.scheduledDigests[1001]!;
      expect(digest.id, 1001);
      expect(digest.hour, 8);
      expect(digest.minute, 30);
      expect(digest.title, 'Good morning from Domora');
      expect(digest.body, 'Your household digest and daily sanctuary focus are ready.');

      // Rescheduling updates the payload
      await service.scheduleDailyHouseholdDigest(
        hour: 9,
        minute: 15,
        title: 'Morning Sanctuary Digest',
        body: 'Updated reminder time.',
      );

      final updated = service.scheduledDigests[1001]!;
      expect(updated.hour, 9);
      expect(updated.minute, 15);
      expect(updated.title, 'Morning Sanctuary Digest');
    });

    test('scheduleTaskDueReminder records scheduled task reminder with date and payload',
        () async {
      await service.initialize();
      final due = DateTime(2026, 11, 20, 14, 0);

      await service.scheduleTaskDueReminder(
        id: 101,
        title: 'Inspect Water Heater Anode Rod',
        body: 'Annual preventive maintenance due today.',
        scheduledDate: due,
      );

      expect(service.scheduledTasks.containsKey(101), true);
      final taskReminder = service.scheduledTasks[101]!;
      expect(taskReminder.id, 101);
      expect(taskReminder.title, 'Inspect Water Heater Anode Rod');
      expect(taskReminder.body, 'Annual preventive maintenance due today.');
      expect(taskReminder.scheduledDate, due);
    });

    test('showImmediateNotice tracks immediate on-device notice safely', () async {
      await service.initialize();

      await service.showImmediateNotice(
        id: 201,
        title: 'Backup Archive Generated',
        body: 'Encrypted snapshot exported with SHA-256 integrity fingerprint.',
      );

      expect(service.immediateNotices.containsKey(201), true);
      final notice = service.immediateNotices[201]!;
      expect(notice.id, 201);
      expect(notice.title, 'Backup Archive Generated');
      expect(notice.body, 'Encrypted snapshot exported with SHA-256 integrity fingerprint.');
    });

    test('cancel removes specific notification from active tracking', () async {
      await service.initialize();

      await service.scheduleDailyHouseholdDigest(
        hour: 7,
        minute: 0,
        title: 'Digest',
        body: 'Body',
      );
      await service.scheduleTaskDueReminder(
        id: 50,
        title: 'Task Due',
        body: 'Body',
        scheduledDate: DateTime.now().add(const Duration(hours: 2)),
      );
      await service.showImmediateNotice(
        id: 99,
        title: 'Immediate',
        body: 'Body',
      );

      expect(service.scheduledDigests.containsKey(1001), true);
      expect(service.scheduledTasks.containsKey(50), true);
      expect(service.immediateNotices.containsKey(99), true);

      // Cancel task 50
      await service.cancel(50);
      expect(service.scheduledTasks.containsKey(50), false);
      expect(service.scheduledDigests.containsKey(1001), true);

      // Cancel digest 1001
      await service.cancel(1001);
      expect(service.scheduledDigests.containsKey(1001), false);

      // Cancel immediate 99
      await service.cancel(99);
      expect(service.immediateNotices.containsKey(99), false);
    });

    test('cancelAll clears all scheduled digests, tasks, and immediate notices', () async {
      await service.initialize();

      await service.scheduleDailyHouseholdDigest(
        hour: 8,
        minute: 0,
        title: 'Digest',
        body: 'Body',
      );
      await service.scheduleTaskDueReminder(
        id: 60,
        title: 'Task A',
        body: 'Body A',
        scheduledDate: DateTime.now().add(const Duration(days: 1)),
      );
      await service.scheduleTaskDueReminder(
        id: 61,
        title: 'Task B',
        body: 'Body B',
        scheduledDate: DateTime.now().add(const Duration(days: 2)),
      );
      await service.showImmediateNotice(
        id: 70,
        title: 'Immediate notice',
        body: 'Notice',
      );

      expect(service.scheduledDigests.length, 1);
      expect(service.scheduledTasks.length, 2);
      expect(service.immediateNotices.length, 1);

      await service.cancelAll();

      expect(service.scheduledDigests.isEmpty, true);
      expect(service.scheduledTasks.isEmpty, true);
      expect(service.immediateNotices.isEmpty, true);
    });

    test('All methods operate safely without throwing on unsupported platform or error state',
        () async {
      // Create fresh uninitialized service to verify resilience
      final rawService = LocalNotificationService();

      expect(
        () async => await rawService.scheduleDailyHouseholdDigest(
          hour: 6,
          minute: 30,
          title: 'Morning',
          body: 'Digest',
        ),
        returnsNormally,
      );

      expect(
        () async => await rawService.scheduleTaskDueReminder(
          id: 999,
          title: 'Task',
          body: 'Desc',
          scheduledDate: DateTime.now(),
        ),
        returnsNormally,
      );

      expect(
        () async => await rawService.showImmediateNotice(
          id: 888,
          title: 'Notice',
          body: 'Immediate',
        ),
        returnsNormally,
      );

      expect(
        () async => await rawService.cancel(999),
        returnsNormally,
      );

      expect(
        () async => await rawService.cancelAll(),
        returnsNormally,
      );
    });
  });

  group('Android 12-16 Permission Lifecycle & Exact Alarm Fallback', () {
    test('positional FlutterLocalNotificationsPlugin constructor remains compatible', () {
      final customPluginService =
          LocalNotificationService(FlutterLocalNotificationsPlugin());
      expect(customPluginService.isInitialized, false);
      expect(customPluginService.hasRequestedPermissions, false);
      expect(customPluginService.lastUsedScheduleMode, isNull);
    });

    test('initialize() does NOT invoke requestAndroidNotificationPermission', () async {
      var permissionPromptCount = 0;
      final hardenedService = LocalNotificationService.withCallbacks(
        requestAndroidNotificationPermission: () async {
          permissionPromptCount++;
          return true;
        },
      );

      await hardenedService.initialize();

      expect(hardenedService.isInitialized, true);
      expect(permissionPromptCount, 0);
      expect(hardenedService.hasRequestedPermissions, false);
    });

    test('requestPermissions() returns true when granted or null, false when denied or throwing',
        () async {
      final grantedService = LocalNotificationService.withCallbacks(
        requestAndroidNotificationPermission: () async => true,
      );
      expect(await grantedService.requestPermissions(), true);
      expect(grantedService.hasRequestedPermissions, true);

      final nonAndroidService = LocalNotificationService.withCallbacks(
        requestAndroidNotificationPermission: () async => null,
      );
      expect(await nonAndroidService.requestPermissions(), true);
      expect(nonAndroidService.hasRequestedPermissions, true);

      final deniedService = LocalNotificationService.withCallbacks(
        requestAndroidNotificationPermission: () async => false,
      );
      expect(await deniedService.requestPermissions(), false);
      expect(deniedService.hasRequestedPermissions, true);

      var shouldThrow = true;
      final throwingService = LocalNotificationService.withCallbacks(
        requestAndroidNotificationPermission: () async {
          if (shouldThrow) {
            throw PlatformException(code: 'no_activity');
          }
          return true;
        },
      );
      expect(await throwingService.requestPermissions(), false);
      expect(throwingService.hasRequestedPermissions, false);

      // Transient no-Activity error does not latch; retry succeeds once Activity is attached
      shouldThrow = false;
      expect(await throwingService.requestPermissions(), true);
      expect(throwingService.hasRequestedPermissions, true);
    });

    test('concurrent requestPermissions and schedule calls deduplicate into a single in-flight prompt',
        () async {
      final completer = Completer<bool?>();
      var permissionCalls = 0;
      final scheduledIds = <int>[];

      final hardenedService = LocalNotificationService.withCallbacks(
        requestAndroidNotificationPermission: () {
          permissionCalls++;
          return completer.future;
        },
        canScheduleExactAlarms: () async => true,
        zonedScheduleInvoker: ({
          required id,
          required title,
          required body,
          required scheduledDate,
          required notificationDetails,
          required androidScheduleMode,
          matchDateTimeComponents,
        }) async {
          scheduledIds.add(id);
        },
      );

      final digestFuture = hardenedService.scheduleDailyHouseholdDigest(
        hour: 8,
        minute: 0,
        title: 'Digest',
        body: 'Concurrent test',
      );
      final taskFuture = hardenedService.scheduleTaskDueReminder(
        id: 501,
        title: 'Task',
        body: 'Concurrent test',
        scheduledDate: DateTime(2026, 12, 18, 9, 0),
      );
      final explicitPermissionFuture = hardenedService.requestPermissions();

      // Let microtasks run while permission dialog is still in flight
      await Future<void>.delayed(Duration.zero);
      expect(permissionCalls, 1);
      expect(hardenedService.hasRequestedPermissions, false);
      expect(scheduledIds, isEmpty);

      completer.complete(true);
      await Future.wait([digestFuture, taskFuture, explicitPermissionFuture]);

      expect(await explicitPermissionFuture, true);
      expect(permissionCalls, 1);
      expect(hardenedService.hasRequestedPermissions, true);
      expect(scheduledIds, unorderedEquals([1001, 501]));
    });

    test('scheduleDailyHouseholdDigest computes next occurrence in device local time', () async {
      tz.TZDateTime? capturedDate;
      final hardenedService = LocalNotificationService.withCallbacks(
        requestAndroidNotificationPermission: () async => true,
        canScheduleExactAlarms: () async => true,
        zonedScheduleInvoker: ({
          required id,
          required title,
          required body,
          required scheduledDate,
          required notificationDetails,
          required androidScheduleMode,
          matchDateTimeComponents,
        }) async {
          capturedDate = scheduledDate;
        },
      );

      final target = DateTime.now().add(const Duration(hours: 2));
      final expectedLocal = DateTime(
        target.year,
        target.month,
        target.day,
        target.hour,
        target.minute,
      );

      await hardenedService.scheduleDailyHouseholdDigest(
        hour: target.hour,
        minute: target.minute,
        title: 'Local Time Digest',
        body: 'Should fire at local time',
      );

      expect(capturedDate, isNotNull);
      expect(
        capturedDate!.millisecondsSinceEpoch,
        expectedLocal.millisecondsSinceEpoch,
      );
      final localInstant =
          DateTime.fromMillisecondsSinceEpoch(capturedDate!.millisecondsSinceEpoch);
      expect(localInstant.hour, target.hour);
      expect(localInstant.minute, target.minute);

      // Current minute is not strictly after nowLocal, so it rolls to the next day
      final beforeRollover = DateTime.now();
      await hardenedService.scheduleDailyHouseholdDigest(
        hour: beforeRollover.hour,
        minute: beforeRollover.minute,
        title: 'Tomorrow Digest',
        body: 'Rolls over when not strictly in the future',
      );

      final rolloverLocal =
          DateTime.fromMillisecondsSinceEpoch(capturedDate!.millisecondsSinceEpoch);
      expect(rolloverLocal.isAfter(beforeRollover), true);
      expect(rolloverLocal.hour, beforeRollover.hour);
      expect(rolloverLocal.minute, beforeRollover.minute);
    });

    test('showImmediateNotice lazily requests permissions once per session', () async {
      var permissionCalls = 0;
      final hardenedService = LocalNotificationService.withCallbacks(
        requestAndroidNotificationPermission: () async {
          permissionCalls++;
          return true;
        },
      );

      await hardenedService.showImmediateNotice(
        id: 601,
        title: 'Backup Ready',
        body: 'First immediate notice',
      );
      await hardenedService.showImmediateNotice(
        id: 602,
        title: 'Backup Verified',
        body: 'Second immediate notice',
      );

      expect(permissionCalls, 1);
      expect(hardenedService.hasRequestedPermissions, true);
      expect(hardenedService.immediateNotices.containsKey(601), true);
      expect(hardenedService.immediateNotices.containsKey(602), true);
    });

    test(
        'first scheduleDailyHouseholdDigest lazily requests permissions once and does not re-prompt',
        () async {
      var permissionCalls = 0;
      final modes = <AndroidScheduleMode>[];
      final hardenedService = LocalNotificationService.withCallbacks(
        requestAndroidNotificationPermission: () async {
          permissionCalls++;
          return true;
        },
        canScheduleExactAlarms: () async => true,
        zonedScheduleInvoker: ({
          required id,
          required title,
          required body,
          required scheduledDate,
          required notificationDetails,
          required androidScheduleMode,
          matchDateTimeComponents,
        }) async {
          modes.add(androidScheduleMode);
        },
      );

      await hardenedService.initialize();
      expect(permissionCalls, 0);

      await hardenedService.scheduleDailyHouseholdDigest(
        hour: 8,
        minute: 0,
        title: 'Digest 1',
        body: 'Body 1',
      );
      await hardenedService.scheduleDailyHouseholdDigest(
        hour: 9,
        minute: 0,
        title: 'Digest 2',
        body: 'Body 2',
      );
      await hardenedService.scheduleTaskDueReminder(
        id: 201,
        title: 'Task',
        body: 'Due soon',
        scheduledDate: DateTime(2026, 12, 10, 10, 0),
      );

      expect(permissionCalls, 1);
      expect(hardenedService.hasRequestedPermissions, true);
      expect(modes, [
        AndroidScheduleMode.exactAllowWhileIdle,
        AndroidScheduleMode.exactAllowWhileIdle,
        AndroidScheduleMode.exactAllowWhileIdle,
      ]);
      expect(
        hardenedService.lastUsedScheduleMode,
        AndroidScheduleMode.exactAllowWhileIdle,
      );
    });

    test('first scheduleTaskDueReminder lazily requests permissions once', () async {
      var permissionCalls = 0;
      final hardenedService = LocalNotificationService.withCallbacks(
        requestAndroidNotificationPermission: () async {
          permissionCalls++;
          return true;
        },
        canScheduleExactAlarms: () async => true,
        zonedScheduleInvoker: ({
          required id,
          required title,
          required body,
          required scheduledDate,
          required notificationDetails,
          required androidScheduleMode,
          matchDateTimeComponents,
        }) async {},
      );

      await hardenedService.scheduleTaskDueReminder(
        id: 301,
        title: 'Task 1',
        body: 'Body 1',
        scheduledDate: DateTime(2026, 12, 11, 15, 30),
      );
      await hardenedService.scheduleTaskDueReminder(
        id: 302,
        title: 'Task 2',
        body: 'Body 2',
        scheduledDate: DateTime(2026, 12, 12, 15, 30),
      );

      expect(permissionCalls, 1);
      expect(hardenedService.hasRequestedPermissions, true);
      expect(
        hardenedService.lastUsedScheduleMode,
        AndroidScheduleMode.exactAllowWhileIdle,
      );
    });

    test('uses inexactAllowWhileIdle directly in a single call when canScheduleExactAlarms is false',
        () async {
      final modes = <AndroidScheduleMode>[];
      final hardenedService = LocalNotificationService.withCallbacks(
        requestAndroidNotificationPermission: () async => true,
        canScheduleExactAlarms: () async => false,
        zonedScheduleInvoker: ({
          required id,
          required title,
          required body,
          required scheduledDate,
          required notificationDetails,
          required androidScheduleMode,
          matchDateTimeComponents,
        }) async {
          modes.add(androidScheduleMode);
        },
      );

      await hardenedService.scheduleDailyHouseholdDigest(
        hour: 7,
        minute: 45,
        title: 'Morning Digest',
        body: 'Sanctuary summary',
      );

      expect(modes, [AndroidScheduleMode.inexactAllowWhileIdle]);
      expect(
        hardenedService.lastUsedScheduleMode,
        AndroidScheduleMode.inexactAllowWhileIdle,
      );
    });

    test(
        'retries daily digest with inexactAllowWhileIdle when exactAllowWhileIdle throws exact_alarms_not_permitted',
        () async {
      final attempts = <AndroidScheduleMode>[];
      DateTimeComponents? capturedMatchComponents;
      final hardenedService = LocalNotificationService.withCallbacks(
        requestAndroidNotificationPermission: () async => true,
        canScheduleExactAlarms: () async => true,
        zonedScheduleInvoker: ({
          required id,
          required title,
          required body,
          required scheduledDate,
          required notificationDetails,
          required androidScheduleMode,
          matchDateTimeComponents,
        }) async {
          attempts.add(androidScheduleMode);
          capturedMatchComponents = matchDateTimeComponents;
          if (androidScheduleMode == AndroidScheduleMode.exactAllowWhileIdle) {
            throw PlatformException(
              code: 'exact_alarms_not_permitted',
              message: 'Exact alarms are not permitted',
            );
          }
        },
      );

      await hardenedService.scheduleDailyHouseholdDigest(
        hour: 8,
        minute: 15,
        title: 'Daily Digest',
        body: 'Fallback check',
      );

      expect(attempts, [
        AndroidScheduleMode.exactAllowWhileIdle,
        AndroidScheduleMode.inexactAllowWhileIdle,
      ]);
      expect(capturedMatchComponents, DateTimeComponents.time);
      expect(
        hardenedService.lastUsedScheduleMode,
        AndroidScheduleMode.inexactAllowWhileIdle,
      );
      expect(hardenedService.scheduledDigests.containsKey(1001), true);
    });

    test(
        'retries task reminder with inexactAllowWhileIdle when exactAllowWhileIdle throws exact_alarms_not_permitted',
        () async {
      final attempts = <AndroidScheduleMode>[];
      final hardenedService = LocalNotificationService.withCallbacks(
        requestAndroidNotificationPermission: () async => true,
        canScheduleExactAlarms: () async => throw Exception('probe failed'),
        zonedScheduleInvoker: ({
          required id,
          required title,
          required body,
          required scheduledDate,
          required notificationDetails,
          required androidScheduleMode,
          matchDateTimeComponents,
        }) async {
          attempts.add(androidScheduleMode);
          if (androidScheduleMode == AndroidScheduleMode.exactAllowWhileIdle) {
            throw PlatformException(
              code: 'alarm_error',
              message: 'Failure: exact_alarms_not_permitted on Android 14+',
            );
          }
        },
      );

      final due = DateTime(2026, 12, 15, 9, 0);
      await hardenedService.scheduleTaskDueReminder(
        id: 404,
        title: 'Replace HVAC Filter',
        body: 'Due today',
        scheduledDate: due,
      );

      expect(attempts, [
        AndroidScheduleMode.exactAllowWhileIdle,
        AndroidScheduleMode.inexactAllowWhileIdle,
      ]);
      expect(
        hardenedService.lastUsedScheduleMode,
        AndroidScheduleMode.inexactAllowWhileIdle,
      );
      expect(hardenedService.scheduledTasks[404]?.scheduledDate, due);
    });

    test('does not crash when both exact and inexact scheduling attempts throw', () async {
      final attempts = <AndroidScheduleMode>[];
      final hardenedService = LocalNotificationService.withCallbacks(
        requestAndroidNotificationPermission: () async => true,
        canScheduleExactAlarms: () async => true,
        zonedScheduleInvoker: ({
          required id,
          required title,
          required body,
          required scheduledDate,
          required notificationDetails,
          required androidScheduleMode,
          matchDateTimeComponents,
        }) async {
          attempts.add(androidScheduleMode);
          if (androidScheduleMode == AndroidScheduleMode.exactAllowWhileIdle) {
            throw PlatformException(code: 'exact_alarms_not_permitted');
          }
          throw PlatformException(code: 'inexact_failed', message: 'OS rejected alarm');
        },
      );

      await expectLater(
        hardenedService.scheduleDailyHouseholdDigest(
          hour: 6,
          minute: 30,
          title: 'Digest',
          body: 'Both fail',
        ),
        completes,
      );

      expect(attempts, [
        AndroidScheduleMode.exactAllowWhileIdle,
        AndroidScheduleMode.inexactAllowWhileIdle,
      ]);
      expect(hardenedService.lastUsedScheduleMode, isNull);
      expect(hardenedService.scheduledDigests.containsKey(1001), true);
    });

    test('does not retry inexactAllowWhileIdle on non-exact-alarm PlatformException', () async {
      final attempts = <AndroidScheduleMode>[];
      final hardenedService = LocalNotificationService.withCallbacks(
        requestAndroidNotificationPermission: () async => true,
        canScheduleExactAlarms: () async => true,
        zonedScheduleInvoker: ({
          required id,
          required title,
          required body,
          required scheduledDate,
          required notificationDetails,
          required androidScheduleMode,
          matchDateTimeComponents,
        }) async {
          attempts.add(androidScheduleMode);
          throw PlatformException(
            code: 'invalid_icon',
            message: 'Notification icon resource could not be resolved',
          );
        },
      );

      await expectLater(
        hardenedService.scheduleTaskDueReminder(
          id: 707,
          title: 'Check Smoke Detector',
          body: 'Non-exact-alarm error test',
          scheduledDate: DateTime(2026, 12, 20, 12, 0),
        ),
        completes,
      );

      expect(attempts, [AndroidScheduleMode.exactAllowWhileIdle]);
      expect(hardenedService.lastUsedScheduleMode, isNull);
      expect(hardenedService.scheduledTasks.containsKey(707), true);
    });
  });

  group('taskReminderNotificationId', () {
    test('returns deterministic FNV-1a 31-bit positive IDs across calls', () {
      // Standard 32-bit FNV-1a masked to 31 bits
      expect(NotificationService.taskReminderNotificationId(''), 0x011c9dc5);
      expect(NotificationService.taskReminderNotificationId('a'), 0x640c292c);
      expect(NotificationService.taskReminderNotificationId('foobar'), 0x3f9cf968);

      const taskId = '550e8400-e29b-41d4-a716-446655440000';
      final first = NotificationService.taskReminderNotificationId(taskId);
      final second = NotificationService.taskReminderNotificationId(taskId);
      expect(first, equals(second));
      expect(first, greaterThan(0));
      expect(first, lessThanOrEqualTo(0x7fffffff));
      expect(first, isNot(NotificationService.dailyDigestNotificationId));
    });

    test('never returns 0 or reserved daily digest ID 1001 across varied inputs', () {
      final seen = <int>{};
      final samples = <String>[
        '',
        'task-1',
        'task-2',
        'unicode-🏠-メンテナンス',
        for (var i = 0; i < 2000; i++) 'task-record-$i',
      ];
      for (final sample in samples) {
        final id = NotificationService.taskReminderNotificationId(sample);
        expect(id, greaterThan(0));
        expect(id, lessThanOrEqualTo(0x7fffffff));
        expect(id, isNot(1001));
        seen.add(id);
      }
      expect(seen.length, greaterThan(1990));
    });

    test('integrates with scheduleTaskDueReminder and cancel without affecting daily digest', () async {
      await service.initialize();
      await service.scheduleDailyHouseholdDigest(
        hour: 8,
        minute: 0,
        title: 'Digest',
        body: 'Morning digest',
      );

      const taskId = 'task-pms-reminder-42';
      final reminderId = NotificationService.taskReminderNotificationId(taskId);
      await service.scheduleTaskDueReminder(
        id: reminderId,
        title: 'Next PMS',
        body: 'Vehicle service due',
        scheduledDate: DateTime(2026, 12, 25, 9, 0),
      );
      expect(service.scheduledTasks.containsKey(reminderId), isTrue);

      await service.cancel(NotificationService.taskReminderNotificationId(taskId));
      expect(service.scheduledTasks.containsKey(reminderId), isFalse);
      expect(
        service.scheduledDigests.containsKey(NotificationService.dailyDigestNotificationId),
        isTrue,
      );
    });
  });
}
