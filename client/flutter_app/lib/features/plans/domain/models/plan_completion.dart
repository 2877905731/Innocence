import 'package:innocence_flutter/core/utils/request_id.dart';
import 'today_plan.dart';

/// A desired state, never a toggle command. Retries reuse the exact same body.
class PlanCompletion {
  const PlanCompletion({
    required this.id,
    required this.date,
    required this.itemId,
    required this.completed,
    required this.baseRevision,
    required this.clientTime,
    this.previousId,
  });

  final String id, date, clientTime;
  final int itemId, baseRevision;
  final bool completed;
  final String? previousId;

  factory PlanCompletion.create(
          TodayPlan plan, int itemId, bool completed, String? previousId) =>
      PlanCompletion(
          id: newRequestId(),
          date: plan.planDate,
          itemId: itemId,
          completed: completed,
          baseRevision: plan.dayRevision,
          previousId: previousId,
          clientTime: DateTime.now().toUtc().toIso8601String());

  Map<String, dynamic> toJson() => {
        'operationId': id,
        'planDate': date,
        'clientEntityId': itemId.toString(),
        'completed': completed,
        'baseRevision': baseRevision,
        'clientTime': clientTime,
        'clientVersion': 1,
        if (previousId != null) 'previousOperationId': previousId,
      };

  factory PlanCompletion.fromJson(Map<String, dynamic> value) => PlanCompletion(
      id: value['operationId'] as String,
      date: value['planDate'] as String,
      itemId: int.parse(value['clientEntityId'] as String),
      completed: value['completed'] as bool,
      baseRevision: value['baseRevision'] as int,
      clientTime: value['clientTime'] as String,
      previousId: value['previousOperationId'] as String?);
}

class CompletionResult {
  const CompletionResult(this.plan, this.conflict);
  final TodayPlan plan;
  final bool conflict;

  factory CompletionResult.parse(dynamic data, PlanCompletion operation) {
    if (data is! Map<String, dynamic> ||
        data['operationId'] != operation.id ||
        !const {'applied', 'unchanged', 'conflict'}.contains(data['outcome']) ||
        data['appliedRevision'] is! int ||
        data['plan'] is! Map<String, dynamic>) {
      throw const FormatException('Invalid completion receipt');
    }
    final raw = data['plan'] as Map<String, dynamic>;
    final items = raw['items'];
    if (raw['planDate'] != operation.date ||
        raw['dayRevision'] is! int ||
        (raw['dayRevision'] as int) < (data['appliedRevision'] as int) ||
        items is! List ||
        items.any((v) =>
            v is! Map<String, dynamic> ||
            v['id'] is! int ||
            (v['id'] as int) <= 0 ||
            !const {true, false, 0, 1}.contains(v['completed']))) {
      throw const FormatException('Invalid completion snapshot');
    }
    final plan = TodayPlan.fromJson(raw);
    final target =
        plan.items.where((i) => i.id == operation.itemId).firstOrNull;
    if (plan.items.map((i) => i.id).toSet().length != items.length ||
        (data['outcome'] != 'conflict' &&
            plan.dayRevision == data['appliedRevision'] &&
            target?.completed != operation.completed)) {
      throw const FormatException('Inconsistent completion snapshot');
    }
    return CompletionResult(plan, data['outcome'] == 'conflict');
  }
}
