import 'dart:convert';
import 'package:crypto/crypto.dart';
import 'package:innocence_flutter/features/plans/domain/models/plan_completion.dart';
import 'package:innocence_flutter/core/network/api_client.dart';
import 'package:innocence_flutter/core/network/api_exception.dart';
import 'package:innocence_flutter/features/auth/domain/models/app_session.dart';
import 'package:innocence_flutter/features/plans/domain/models/today_plan.dart';
import 'package:innocence_flutter/features/plans/domain/models/plan_order.dart';
import 'package:innocence_flutter/features/plans/domain/models/month_plan_overview.dart';
import 'package:innocence_flutter/features/plans/domain/models/annual_plan_overview.dart';
import 'package:innocence_flutter/features/plans/domain/models/week_plan_overview.dart';
import 'package:innocence_flutter/features/plans/domain/models/weekly_plan_template.dart';

class StudyPlanApi {
  StudyPlanApi({ApiClient? apiClient}) : _apiClient = apiClient ?? ApiClient();

  final ApiClient _apiClient;

  Uri get homeSocketUri {
    final base = Uri.parse(_apiClient.endpointScope);
    return base
        .resolve('/ws/app')
        .replace(scheme: base.scheme == 'https' ? 'wss' : 'ws');
  }

  String completionOwner(AppSession session) =>
      'user:${session.userId}:${sha256.convert(utf8.encode(_apiClient.endpointScope))}';

  Future<CompletionResult> completeItem(
      AppSession session, PlanCompletion operation) async {
    final result = await _apiClient.put(
        'plans/today/items/${operation.itemId}/completion',
        body: operation.toJson(),
        headers: session.authHeaders);
    return CompletionResult.parse(result, operation);
  }

  Future<void> reorderPlans(AppSession session, PlanOrder order) async {
    final result = await _apiClient.put('plans/reorder',
        body: order.toJson(), headers: session.authHeaders);
    if (result != true) throw const ApiException('Failed to save task order.');
  }

  Future<TodayPlan> getTodayPlan(
    AppSession session, {
    String? planDate,
    bool validate = false,
  }) async {
    final data = await _apiClient.get(
      _withQuery(
        'plans/today',
        {'date': planDate},
      ),
      headers: session.authHeaders,
    );
    if (data is! Map<String, dynamic> ||
        (validate &&
            (data['dayRevision'] is! int ||
                data['planDate'] is! String ||
                data['items'] is! List ||
                (data['items'] as List).any((item) =>
                    item is! Map ||
                    item['id'] is! int ||
                    item['title'] is! String ||
                    !const {0, 1, true, false}.contains(item['completed']))))) {
      throw const ApiException('Failed to load the today plan.');
    }
    return TodayPlan.fromJson(data);
  }

  Future<TodayPlan> saveTodayPlan(
    AppSession session,
    TodayPlan plan, {
    bool checkRevision = false,
  }) async {
    final data = await _apiClient.put(
      'plans/today',
      body: {
        ...plan.toSaveJson(),
        if (checkRevision) 'baseRevision': plan.dayRevision
      },
      headers: session.authHeaders,
    );
    if (data is! Map<String, dynamic> ||
        data['planDate'] != plan.planDate ||
        (checkRevision && data['dayRevision'] != plan.dayRevision + 1) ||
        data['items'] is! List ||
        (data['items'] as List).length != plan.items.length) {
      throw const ApiException('Failed to save the today plan.');
    }
    return TodayPlan.fromJson(data);
  }

  Future<WeekPlanOverview> getWeekPlanOverview(
    AppSession session, {
    String? anchorDate,
  }) async {
    final data = await _apiClient.get(
      _withQuery(
        'plans/week',
        {'anchorDate': anchorDate},
      ),
      headers: session.authHeaders,
    );
    if (data is! Map<String, dynamic>) {
      throw const ApiException('Failed to load the week plan overview.');
    }
    return WeekPlanOverview.fromJson(data);
  }

  Future<MonthPlanOverview> getMonthPlanOverview(
    AppSession session, {
    required String month,
  }) async {
    final data = await _apiClient.get(
      _withQuery('plans/month', {'month': month}),
      headers: session.authHeaders,
    );
    if (data is! Map<String, dynamic>) {
      throw const ApiException('Failed to load the month plan overview.');
    }
    return MonthPlanOverview.fromJson(data);
  }

  Future<AnnualPlanOverview> getAnnualPlanOverview(
    AppSession session, {
    required int year,
  }) async {
    final data = await _apiClient.get(
      _withQuery('plans/year', {'year': '$year'}),
      headers: session.authHeaders,
    );
    if (data is! Map<String, dynamic>) {
      throw const ApiException('Failed to load the annual plan overview.');
    }
    return AnnualPlanOverview.fromJson(data);
  }

  Future<List<WeeklyPlanTemplate>> getDayTemplates(AppSession session) async {
    final data = await _apiClient.get(
      'plans/day-templates',
      headers: session.authHeaders,
    );
    if (data is! List) {
      throw const ApiException('Failed to load day plan templates.');
    }
    return data
        .whereType<Map<String, dynamic>>()
        .map(WeeklyPlanTemplate.fromJson)
        .toList();
  }

  Future<List<WeeklyPlanTemplate>> saveDayTemplate(
    AppSession session, {
    required String templateName,
    required TodayPlan sourcePlan,
  }) async {
    await _apiClient.post(
      'plans/day-templates',
      body: {
        'templateName': templateName,
        'sourcePlanName': sourcePlan.planName,
        'items': sourcePlan.items.map((item) => item.toSaveJson()).toList(),
      },
      headers: session.authHeaders,
    );
    return getDayTemplates(session);
  }

  Future<List<TodayPlan>> applyDayTemplateBatch(
    AppSession session, {
    required int templateId,
    required List<String> planDates,
    required PlanApplyStrategy strategy,
  }) async {
    final data = await _apiClient.post(
      'plans/day-templates/$templateId/apply-batch',
      body: {
        'planDates': planDates,
        'strategy': strategy.name,
      },
      headers: session.authHeaders,
    );
    final rawPlans = data is Map<String, dynamic>
        ? data['plans'] as List<dynamic>? ?? const []
        : data is List<dynamic>
            ? data
            : const <dynamic>[];
    return rawPlans
        .whereType<Map<String, dynamic>>()
        .map(TodayPlan.fromJson)
        .toList();
  }

  Future<List<WeeklyPlanTemplate>> deleteDayTemplate(
    AppSession session, {
    required int templateId,
  }) async {
    await _apiClient.delete(
      'plans/day-templates/$templateId',
      headers: session.authHeaders,
    );
    return getDayTemplates(session);
  }

  Future<AnnualPlanOverview> saveAnnualSegment(
      AppSession session, AnnualPlanSegment segment,
      {String? requestId}) async {
    final creating = segment.id.trim().isEmpty;
    final data = creating
        ? await _apiClient.post(
            'plans/annual-segments',
            body: segment.toSaveJson(),
            headers: {
              ...session.authHeaders,
              if (requestId != null) 'X-Request-ID': requestId,
              'X-Client-Entity-ID': segment.clientEntityId
            },
          )
        : await _apiClient.put(
            'plans/annual-segments/${segment.id}',
            body: segment.toSaveJson(),
            headers: {
              ...session.authHeaders,
              if (requestId != null) 'X-Request-ID': requestId,
              'X-Client-Entity-ID': segment.clientEntityId
            },
          );
    if (data is Map<String, dynamic> && data.containsKey('year')) {
      return AnnualPlanOverview.fromJson(data);
    }
    return getAnnualPlanOverview(session, year: segment.year);
  }

  Future<AnnualPlanOverview> deleteAnnualSegment(
      AppSession session, AnnualPlanSegment segment,
      {String? requestId}) async {
    await _apiClient.delete(
      'plans/annual-segments/${segment.id}',
      headers: {
        ...session.authHeaders,
        if (requestId != null) 'X-Request-ID': requestId,
        'X-Client-Entity-ID': segment.clientEntityId
      },
    );
    return getAnnualPlanOverview(session, year: segment.year);
  }

  Future<List<WeeklyPlanTemplate>> getWeeklyTemplates(
      AppSession session) async {
    final data = await _apiClient.get(
      'plans/weekly-templates',
      headers: session.authHeaders,
    );
    if (data is! List) {
      throw const ApiException('Failed to load weekly templates.');
    }
    return data
        .whereType<Map<String, dynamic>>()
        .map(WeeklyPlanTemplate.fromJson)
        .toList();
  }

  Future<List<WeeklyPlanTemplate>> saveWeeklyTemplate(
    AppSession session, {
    required String templateName,
    required TodayPlan sourcePlan,
  }) async {
    await _apiClient.put(
      'plans/weekly-templates',
      body: {
        'templateName': templateName,
        'sourcePlanName': sourcePlan.planName,
        'items': sourcePlan.items.map((item) => item.toSaveJson()).toList(),
      },
      headers: session.authHeaders,
    );
    return getWeeklyTemplates(session);
  }

  Future<List<WeeklyPlanTemplate>> deleteWeeklyTemplate(
    AppSession session, {
    required int templateId,
  }) async {
    await _apiClient.delete(
      'plans/weekly-templates/$templateId',
      headers: session.authHeaders,
    );
    return getWeeklyTemplates(session);
  }

  Future<TodayPlan> applyWeeklyTemplate(
    AppSession session, {
    required int templateId,
    String? planDate,
  }) async {
    final data = await _apiClient.post(
      'plans/weekly-templates/$templateId/apply',
      body: {
        if (planDate != null && planDate.isNotEmpty) 'planDate': planDate,
      },
      headers: session.authHeaders,
    );
    if (data is! Map<String, dynamic>) {
      throw const ApiException('Failed to apply weekly template.');
    }
    return TodayPlan.fromJson(data);
  }

  String _withQuery(String path, Map<String, String?> query) {
    final entries = query.entries
        .where((entry) => entry.value != null && entry.value!.isNotEmpty)
        .map(
          (entry) => '${Uri.encodeQueryComponent(entry.key)}='
              '${Uri.encodeQueryComponent(entry.value!)}',
        )
        .toList();
    if (entries.isEmpty) {
      return path;
    }
    return '$path?${entries.join('&')}';
  }
}
