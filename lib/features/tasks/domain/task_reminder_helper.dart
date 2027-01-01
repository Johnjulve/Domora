import 'package:flutter/foundation.dart';

import '../../../core/services/notification_service.dart';

const int _defaultReminderHour = 8;
const int _defaultReminderMinute = 30;

final RegExp _reminderTimePattern = RegExp(
  r'^(\d{1,2}):(\d{2})(?:[\s\u00A0\u202F]*(am|pm))?$',
  caseSensitive: false,
);

/// Parses a user-configured reminder time string in 12-hour (`'8:30 AM'`,
/// `'12:00 AM'`, `'7:45 PM'`) or 24-hour (`'08:30'`, `'21:15'`) format.
///
/// Falls back to `(hour: 8, minute: 30)` on malformed or out-of-range input.
({int hour, int minute}) parseReminderTimeOfDay(String raw) {
  final trimmed = raw.trim();
  final match = _reminderTimePattern.firstMatch(trimmed);
  if (match == null) {
    return (hour: _defaultReminderHour, minute: _defaultReminderMinute);
  }

  final parsedHour = int.tryParse(match.group(1)!);
  final parsedMinute = int.tryParse(match.group(2)!);
  final meridiem = match.group(3)?.toLowerCase();

  if (parsedHour == null ||
      parsedMinute == null ||
      parsedMinute < 0 ||
      parsedMinute > 59) {
    return (hour: _defaultReminderHour, minute: _defaultReminderMinute);
  }

  if (meridiem != null) {
    if (parsedHour < 1 || parsedHour > 12) {
      return (hour: _defaultReminderHour, minute: _defaultReminderMinute);
    }
    final hour24 = meridiem == 'am'
        ? (parsedHour == 12 ? 0 : parsedHour)
        : (parsedHour == 12 ? 12 : parsedHour + 12);
    return (hour: hour24, minute: parsedMinute);
  }

  if (parsedHour < 0 || parsedHour > 23) {
    return (hour: _defaultReminderHour, minute: _defaultReminderMinute);
  }
  return (hour: parsedHour, minute: parsedMinute);
}

/// Computes the local [DateTime] when a task due reminder should fire.
///
/// Returns `null` when [dueDate] is `null` or the computed reminder instant is
/// not strictly after [now] (defaults to `DateTime.now()`).
DateTime? computeTaskReminderScheduleDate(
  DateTime? dueDate, {
  required String reminderTime,
  DateTime? now,
}) {
  if (dueDate == null) return null;
  final localDue = dueDate.toLocal();
  final time = parseReminderTimeOfDay(reminderTime);
  final scheduled = DateTime(
    localDue.year,
    localDue.month,
    localDue.day,
    time.hour,
    time.minute,
  );
  if (!scheduled.isAfter(now ?? DateTime.now())) {
    return null;
  }
  return scheduled;
}

/// Schedules or cancels the deterministic on-device reminder for [taskRecordId].
///
/// Best-effort: errors are logged via [debugPrint] and never propagated.
Future<void> syncTaskDueReminder({
  required NotificationService notifications,
  required String taskRecordId,
  required String title,
  required DateTime? dueDate,
  required String reminderTime,
  bool isActivePending = true,
  DateTime? now,
}) async {
  final id = NotificationService.taskReminderNotificationId(taskRecordId);
  try {
    if (!isActivePending) {
      await notifications.cancel(id);
      return;
    }

    final scheduled = computeTaskReminderScheduleDate(
      dueDate,
      reminderTime: reminderTime,
      now: now,
    );
    if (scheduled == null) {
      await notifications.cancel(id);
      return;
    }

    await notifications.scheduleTaskDueReminder(
      id: id,
      title: 'Task Due: $title',
      body: 'Scheduled reminder for "$title".',
      scheduledDate: scheduled,
    );
  } catch (e) {
    debugPrint('Failed to sync task reminder for $taskRecordId: $e');
  }
}

/// Best-effort cancels deterministic reminders for every task in [taskRecordIds].
///
/// Errors on individual IDs are logged via [debugPrint] so remaining reminders
/// are still cancelled.
Future<void> cancelTaskDueReminders({
  required NotificationService notifications,
  required Iterable<String> taskRecordIds,
}) async {
  for (final taskRecordId in taskRecordIds) {
    final id = NotificationService.taskReminderNotificationId(taskRecordId);
    try {
      await notifications.cancel(id);
    } catch (e) {
      debugPrint('Failed to cancel task reminder for $taskRecordId: $e');
    }
  }
}
