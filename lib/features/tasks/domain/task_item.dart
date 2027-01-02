import '../../records/domain/record.dart';

/// Priority levels for Tasks in Domora.
enum TaskPriority {
  low,
  medium,
  high,
  urgent;

  static TaskPriority fromString(String? val) {
    switch (val?.toLowerCase()) {
      case 'urgent':
        return TaskPriority.urgent;
      case 'high':
        return TaskPriority.high;
      case 'low':
        return TaskPriority.low;
      case 'medium':
      default:
        return TaskPriority.medium;
    }
  }

  String get label {
    switch (this) {
      case TaskPriority.urgent:
        return 'Urgent';
      case TaskPriority.high:
        return 'High';
      case TaskPriority.medium:
        return 'Medium';
      case TaskPriority.low:
        return 'Low';
    }
  }
}

/// Status lifecycle for Tasks in Domora.
enum TaskStatus {
  pending,
  inProgress,
  completed,
  cancelled;

  static TaskStatus fromString(String? val) {
    switch (val?.toLowerCase()) {
      case 'in_progress':
        return TaskStatus.inProgress;
      case 'completed':
        return TaskStatus.completed;
      case 'cancelled':
        return TaskStatus.cancelled;
      case 'pending':
      default:
        return TaskStatus.pending;
    }
  }

  String get value {
    switch (this) {
      case TaskStatus.inProgress:
        return 'in_progress';
      case TaskStatus.completed:
        return 'completed';
      case TaskStatus.cancelled:
        return 'cancelled';
      case TaskStatus.pending:
        return 'pending';
    }
  }
}

/// Pure domain entity representing specialized Task & Responsibility metadata.
class TaskItem {
  static const String pmsKind = 'pms';
  static const String billDueKind = 'bill_due';

  /// Advances [anchor] by one recurrence period according to [recurrenceRule].
  ///
  /// Supports `'daily'`, `'weekly'`, `'monthly'`, `'quarterly'`,
  /// `'semi_annual'`, and `'yearly'` (case-insensitive, whitespace-trimmed).
  /// Clamps end-of-month dates (e.g. Jan 31 -> Feb 28/29; Aug 31 -> Feb 28/29;
  /// Feb 29 -> Feb 28) and preserves [anchor.isUtc] and time-of-day components.
  /// Returns `null` for `null`, empty, `'none'`, or unsupported rules.
  static DateTime? advanceRecurrenceDate(DateTime anchor, String? recurrenceRule) {
    final normalized = recurrenceRule?.trim().toLowerCase();
    if (normalized == null || normalized.isEmpty || normalized == 'none') {
      return null;
    }

    switch (normalized) {
      case 'daily':
        return _buildDate(
          anchor.isUtc,
          anchor.year,
          anchor.month,
          anchor.day + 1,
          anchor,
        );
      case 'weekly':
        return _buildDate(
          anchor.isUtc,
          anchor.year,
          anchor.month,
          anchor.day + 7,
          anchor,
        );
      case 'monthly':
        return _addMonthsClamped(anchor, 1);
      case 'quarterly':
        return _addMonthsClamped(anchor, 3);
      case 'semi_annual':
        return _addMonthsClamped(anchor, 6);
      case 'yearly':
        return _addMonthsClamped(anchor, 12);
      default:
        return null;
    }
  }

  static DateTime _addMonthsClamped(DateTime anchor, int months) {
    final zeroBasedMonth = (anchor.month - 1) + months;
    final targetYear = anchor.year + (zeroBasedMonth ~/ 12);
    final targetMonth = (zeroBasedMonth % 12) + 1;
    final maxDays = DateTime.utc(targetYear, targetMonth + 1, 0).day;
    final targetDay = anchor.day > maxDays ? maxDays : anchor.day;
    return _buildDate(anchor.isUtc, targetYear, targetMonth, targetDay, anchor);
  }

  static DateTime _buildDate(
    bool isUtc,
    int year,
    int month,
    int day,
    DateTime template,
  ) {
    return isUtc
        ? DateTime.utc(
            year,
            month,
            day,
            template.hour,
            template.minute,
            template.second,
            template.millisecond,
            template.microsecond,
          )
        : DateTime(
            year,
            month,
            day,
            template.hour,
            template.minute,
            template.second,
            template.millisecond,
            template.microsecond,
          );
  }

  final String recordId;
  final DateTime? dueDate;
  final String priority; // 'low', 'medium', 'high', 'urgent'
  final String status; // 'pending', 'in_progress', 'completed', 'cancelled'
  final DateTime? completedAt;
  final String? recurrenceRule;
  final String? taskKind;
  final String? assetRecordId;
  final String? linkedBillRecordId;

  const TaskItem({
    required this.recordId,
    this.dueDate,
    this.priority = 'medium',
    this.status = 'pending',
    this.completedAt,
    this.recurrenceRule,
    this.taskKind,
    this.assetRecordId,
    this.linkedBillRecordId,
  });

  bool get isCompleted => status == 'completed';
  bool get isPending => status == 'pending' || status == 'in_progress';
  bool get isPmsTask => taskKind == pmsKind;
  bool get isBillDueTask => taskKind == billDueKind;

  bool isDueToday([DateTime? referenceDate]) {
    if (dueDate == null || isCompleted) return false;
    final now = referenceDate ?? DateTime.now();
    return dueDate!.year == now.year &&
        dueDate!.month == now.month &&
        dueDate!.day == now.day;
  }

  bool isOverdue([DateTime? referenceDate]) {
    if (dueDate == null || isCompleted) return false;
    final now = referenceDate ?? DateTime.now();
    if (isDueToday(now)) return false;
    final todayMidnight = DateTime(now.year, now.month, now.day);
    return dueDate!.isBefore(todayMidnight);
  }

  TaskItem copyWith({
    String? recordId,
    DateTime? dueDate,
    String? priority,
    String? status,
    DateTime? completedAt,
    String? recurrenceRule,
    String? taskKind,
    String? assetRecordId,
    String? linkedBillRecordId,
  }) {
    return TaskItem(
      recordId: recordId ?? this.recordId,
      dueDate: dueDate ?? this.dueDate,
      priority: priority ?? this.priority,
      status: status ?? this.status,
      completedAt: completedAt ?? this.completedAt,
      recurrenceRule: recurrenceRule ?? this.recurrenceRule,
      taskKind: taskKind ?? this.taskKind,
      assetRecordId: assetRecordId ?? this.assetRecordId,
      linkedBillRecordId: linkedBillRecordId ?? this.linkedBillRecordId,
    );
  }

  @override
  bool operator ==(Object other) =>
      identical(this, other) ||
      other is TaskItem &&
          runtimeType == other.runtimeType &&
          recordId == other.recordId &&
          dueDate == other.dueDate &&
          priority == other.priority &&
          status == other.status &&
          completedAt == other.completedAt &&
          recurrenceRule == other.recurrenceRule &&
          taskKind == other.taskKind &&
          assetRecordId == other.assetRecordId &&
          linkedBillRecordId == other.linkedBillRecordId;

  @override
  int get hashCode => Object.hash(
        recordId,
        dueDate,
        priority,
        status,
        completedAt,
        recurrenceRule,
        taskKind,
        assetRecordId,
        linkedBillRecordId,
      );
}

/// Composite domain entity holding a Record and its specialized Task metadata.
class RecordWithTask {
  final Record record;
  final TaskItem task;
  final String? linkedAssetTitle;

  const RecordWithTask({
    required this.record,
    required this.task,
    this.linkedAssetTitle,
  });

  @override
  bool operator ==(Object other) =>
      identical(this, other) ||
      other is RecordWithTask &&
          runtimeType == other.runtimeType &&
          record == other.record &&
          task == other.task &&
          linkedAssetTitle == other.linkedAssetTitle;

  @override
  int get hashCode => Object.hash(record, task, linkedAssetTitle);
}
