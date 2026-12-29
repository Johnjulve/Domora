import 'dart:convert';

import 'package:flutter/services.dart';
import 'package:flutter_local_notifications/flutter_local_notifications.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:timezone/data/latest_all.dart' as tz;
import 'package:timezone/timezone.dart' as tz;

/// Signature for scheduling a timezone-aware notification via the platform plugin.
typedef ZonedScheduleInvoker = Future<void> Function({
  required int id,
  required String title,
  required String body,
  required tz.TZDateTime scheduledDate,
  required NotificationDetails notificationDetails,
  required AndroidScheduleMode androidScheduleMode,
  DateTimeComponents? matchDateTimeComponents,
});

/// In-memory representation of a notification dispatched or scheduled.
class ScheduledNotification {
  final int id;
  final String title;
  final String body;
  final int? hour;
  final int? minute;
  final DateTime? scheduledDate;

  const ScheduledNotification({
    required this.id,
    required this.title,
    required this.body,
    this.hour,
    this.minute,
    this.scheduledDate,
  });
}

/// Abstract contract for Domora on-device notification management.
abstract class NotificationService {
  /// Notification ID reserved for the daily household digest.
  static const int dailyDigestNotificationId = 1001;

  /// Stable positive 31-bit notification ID derived from a task record ID
  /// via FNV-1a (never `1001`, which is reserved for the daily digest).
  static int taskReminderNotificationId(String taskRecordId) {
    const int fnvOffsetBasis = 0x811c9dc5;
    const int fnvPrime = 0x01000193;
    var hash = fnvOffsetBasis;
    for (final byte in utf8.encode(taskRecordId)) {
      hash ^= byte;
      final low = (hash & 0xffff) * fnvPrime;
      final high = (((hash >> 16) * fnvPrime) & 0xffff) << 16;
      hash = (low + high) & 0xffffffff;
    }
    final positiveId = hash & 0x7fffffff;
    if (positiveId == 0 || positiveId == dailyDigestNotificationId) {
      return 1002;
    }
    return positiveId;
  }

  Future<void> initialize();

  Future<bool> requestPermissions();

  Future<void> scheduleDailyHouseholdDigest({
    required int hour,
    required int minute,
    required String title,
    required String body,
  });

  Future<void> scheduleTaskDueReminder({
    required int id,
    required String title,
    required String body,
    required DateTime scheduledDate,
  });

  Future<void> cancel(int id);

  Future<void> cancelAll();

  Future<void> showImmediateNotice({
    required int id,
    required String title,
    required String body,
  });
}

/// Robust cross-platform implementation wrapping [FlutterLocalNotificationsPlugin].
class LocalNotificationService implements NotificationService {
  static bool _timeZonesInitialized = false;

  final FlutterLocalNotificationsPlugin _plugin;
  final Future<bool?> Function()? _requestAndroidNotificationPermissionOverride;
  final Future<bool?> Function()? _canScheduleExactAlarmsOverride;
  final ZonedScheduleInvoker? _zonedScheduleInvokerOverride;
  bool _isInitialized = false;
  bool _hasRequestedPermissions = false;
  Future<bool>? _pendingPermissionRequest;
  AndroidScheduleMode? _lastUsedScheduleMode;

  final Map<int, ScheduledNotification> _scheduledDigests = {};
  final Map<int, ScheduledNotification> _scheduledTasks = {};
  final Map<int, ScheduledNotification> _immediateNotices = {};

  LocalNotificationService([FlutterLocalNotificationsPlugin? plugin])
      : _plugin = plugin ?? FlutterLocalNotificationsPlugin(),
        _requestAndroidNotificationPermissionOverride = null,
        _canScheduleExactAlarmsOverride = null,
        _zonedScheduleInvokerOverride = null;

  LocalNotificationService.withCallbacks({
    FlutterLocalNotificationsPlugin? plugin,
    Future<bool?> Function()? requestAndroidNotificationPermission,
    Future<bool?> Function()? canScheduleExactAlarms,
    ZonedScheduleInvoker? zonedScheduleInvoker,
  })  : _plugin = plugin ?? FlutterLocalNotificationsPlugin(),
        _requestAndroidNotificationPermissionOverride =
            requestAndroidNotificationPermission,
        _canScheduleExactAlarmsOverride = canScheduleExactAlarms,
        _zonedScheduleInvokerOverride = zonedScheduleInvoker;

  bool get isInitialized => _isInitialized;
  bool get hasRequestedPermissions => _hasRequestedPermissions;
  AndroidScheduleMode? get lastUsedScheduleMode => _lastUsedScheduleMode;
  Map<int, ScheduledNotification> get scheduledDigests => Map.unmodifiable(_scheduledDigests);
  Map<int, ScheduledNotification> get scheduledTasks => Map.unmodifiable(_scheduledTasks);
  Map<int, ScheduledNotification> get immediateNotices => Map.unmodifiable(_immediateNotices);

  void _ensureTimeZonesInitialized() {
    if (_timeZonesInitialized) return;
    try {
      tz.initializeTimeZones();
      _timeZonesInitialized = true;
    } catch (_) {}
  }

  @override
  Future<void> initialize() async {
    _ensureTimeZonesInitialized();

    try {
      const androidSettings = AndroidInitializationSettings('@mipmap/ic_launcher');
      const darwinSettings = DarwinInitializationSettings(
        requestAlertPermission: true,
        requestBadgePermission: true,
        requestSoundPermission: true,
      );
      const linuxSettings = LinuxInitializationSettings(defaultActionName: 'Open notification');

      const settings = InitializationSettings(
        android: androidSettings,
        iOS: darwinSettings,
        macOS: darwinSettings,
        linux: linuxSettings,
      );

      await _plugin.initialize(settings);
      _isInitialized = true;
    } catch (_) {
      // In-memory fallback for test harnesses and platforms without native channel bindings
      _isInitialized = true;
    }
  }

  @override
  Future<bool> requestPermissions() {
    final inFlight = _pendingPermissionRequest;
    if (inFlight != null) return inFlight;

    late final Future<bool> request;
    request = _performPermissionRequest().whenComplete(() {
      if (identical(_pendingPermissionRequest, request)) {
        _pendingPermissionRequest = null;
      }
    });
    _pendingPermissionRequest = request;
    return request;
  }

  Future<bool> _performPermissionRequest() async {
    try {
      final Future<bool?>? requestFuture =
          _requestAndroidNotificationPermissionOverride != null
              ? _requestAndroidNotificationPermissionOverride()
              : _plugin
                  .resolvePlatformSpecificImplementation<
                      AndroidFlutterLocalNotificationsPlugin>()
                  ?.requestNotificationsPermission();
      final granted = requestFuture == null ? null : await requestFuture;
      _hasRequestedPermissions = true;
      return granted ?? true;
    } catch (_) {
      return false;
    }
  }

  Future<void> _ensurePermissionsRequested() async {
    if (_hasRequestedPermissions) return;
    await requestPermissions();
  }

  Future<bool?> _checkCanScheduleExactAlarms() async {
    try {
      if (_canScheduleExactAlarmsOverride != null) {
        return await _canScheduleExactAlarmsOverride();
      }
      return await _plugin
          .resolvePlatformSpecificImplementation<
              AndroidFlutterLocalNotificationsPlugin>()
          ?.canScheduleExactNotifications();
    } catch (_) {
      return null;
    }
  }

  Future<void> _invokeZonedSchedule({
    required int id,
    required String title,
    required String body,
    required tz.TZDateTime scheduledDate,
    required NotificationDetails notificationDetails,
    required AndroidScheduleMode androidScheduleMode,
    DateTimeComponents? matchDateTimeComponents,
  }) {
    if (_zonedScheduleInvokerOverride != null) {
      return _zonedScheduleInvokerOverride(
        id: id,
        title: title,
        body: body,
        scheduledDate: scheduledDate,
        notificationDetails: notificationDetails,
        androidScheduleMode: androidScheduleMode,
        matchDateTimeComponents: matchDateTimeComponents,
      );
    }
    return _plugin.zonedSchedule(
      id,
      title,
      body,
      scheduledDate,
      notificationDetails,
      androidScheduleMode: androidScheduleMode,
      uiLocalNotificationDateInterpretation:
          UILocalNotificationDateInterpretation.absoluteTime,
      matchDateTimeComponents: matchDateTimeComponents,
    );
  }

  bool _isExactAlarmPermissionError(PlatformException error) {
    final code = error.code.toLowerCase();
    final message = (error.message ?? '').toLowerCase();
    return code == 'exact_alarms_not_permitted' ||
        message.contains('exact_alarms_not_permitted');
  }

  Future<void> _scheduleZonedWithFallback({
    required int id,
    required String title,
    required String body,
    required tz.TZDateTime scheduledDate,
    required NotificationDetails notificationDetails,
    DateTimeComponents? matchDateTimeComponents,
  }) async {
    Future<void> scheduleWith(AndroidScheduleMode mode) async {
      await _invokeZonedSchedule(
        id: id,
        title: title,
        body: body,
        scheduledDate: scheduledDate,
        notificationDetails: notificationDetails,
        androidScheduleMode: mode,
        matchDateTimeComponents: matchDateTimeComponents,
      );
      _lastUsedScheduleMode = mode;
    }

    final exactAllowed = await _checkCanScheduleExactAlarms();
    if (exactAllowed == false) {
      await scheduleWith(AndroidScheduleMode.inexactAllowWhileIdle);
      return;
    }

    try {
      await scheduleWith(AndroidScheduleMode.exactAllowWhileIdle);
    } on PlatformException catch (error) {
      if (!_isExactAlarmPermissionError(error)) rethrow;
      await scheduleWith(AndroidScheduleMode.inexactAllowWhileIdle);
    }
  }

  NotificationDetails _buildNotificationDetails() {
    const androidDetails = AndroidNotificationDetails(
      'domora_household_channel',
      'Household Notifications',
      channelDescription: 'Sanctuary household alerts and morning digests',
      importance: Importance.high,
      priority: Priority.high,
      showWhen: true,
    );
    const darwinDetails = DarwinNotificationDetails(
      presentAlert: true,
      presentBadge: true,
      presentSound: true,
    );
    const linuxDetails = LinuxNotificationDetails();

    return const NotificationDetails(
      android: androidDetails,
      iOS: darwinDetails,
      macOS: darwinDetails,
      linux: linuxDetails,
    );
  }

  @override
  Future<void> scheduleDailyHouseholdDigest({
    required int hour,
    required int minute,
    required String title,
    required String body,
  }) async {
    const int digestId = NotificationService.dailyDigestNotificationId;
    _scheduledDigests[digestId] = ScheduledNotification(
      id: digestId,
      title: title,
      body: body,
      hour: hour,
      minute: minute,
    );

    await _ensurePermissionsRequested();

    try {
      _ensureTimeZonesInitialized();
      final nowLocal = DateTime.now();
      var scheduledLocal = DateTime(
        nowLocal.year,
        nowLocal.month,
        nowLocal.day,
        hour,
        minute,
      );
      if (!scheduledLocal.isAfter(nowLocal)) {
        scheduledLocal = scheduledLocal.add(const Duration(days: 1));
      }
      final scheduledDate = tz.TZDateTime.from(scheduledLocal, tz.local);

      await _scheduleZonedWithFallback(
        id: digestId,
        title: title,
        body: body,
        scheduledDate: scheduledDate,
        notificationDetails: _buildNotificationDetails(),
        matchDateTimeComponents: DateTimeComponents.time,
      );
    } catch (_) {}
  }

  @override
  Future<void> scheduleTaskDueReminder({
    required int id,
    required String title,
    required String body,
    required DateTime scheduledDate,
  }) async {
    _scheduledTasks[id] = ScheduledNotification(
      id: id,
      title: title,
      body: body,
      scheduledDate: scheduledDate,
    );

    await _ensurePermissionsRequested();

    try {
      _ensureTimeZonesInitialized();
      final tzDate = tz.TZDateTime.from(scheduledDate, tz.local);
      await _scheduleZonedWithFallback(
        id: id,
        title: title,
        body: body,
        scheduledDate: tzDate,
        notificationDetails: _buildNotificationDetails(),
      );
    } catch (_) {}
  }

  @override
  Future<void> cancel(int id) async {
    _scheduledDigests.remove(id);
    _scheduledTasks.remove(id);
    _immediateNotices.remove(id);

    try {
      await _plugin.cancel(id);
    } catch (_) {}
  }

  @override
  Future<void> cancelAll() async {
    _scheduledDigests.clear();
    _scheduledTasks.clear();
    _immediateNotices.clear();

    try {
      await _plugin.cancelAll();
    } catch (_) {}
  }

  @override
  Future<void> showImmediateNotice({
    required int id,
    required String title,
    required String body,
  }) async {
    _immediateNotices[id] = ScheduledNotification(
      id: id,
      title: title,
      body: body,
    );

    await _ensurePermissionsRequested();

    try {
      await _plugin.show(
        id,
        title,
        body,
        _buildNotificationDetails(),
      );
    } catch (_) {}
  }
}

/// Provider exposing singleton [NotificationService].
final notificationServiceProvider = Provider<NotificationService>((ref) {
  return LocalNotificationService();
});
