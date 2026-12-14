import 'dart:convert';
import 'package:innocence_flutter/features/focus/domain/models/pomodoro_timer.dart';
import 'package:innocence_flutter/features/focus/domain/models/pomodoro_study_record.dart';
import 'dart:io';
import 'dart:math';

import 'package:path_provider/path_provider.dart';
import 'package:sqflite/sqflite.dart' as mobile_sqlite;
import 'package:sqflite_common_ffi/sqflite_ffi.dart';

import '../../features/focus/domain/models/focus_session.dart';
import '../../features/memos/domain/models/memo_overview.dart';
import '../../features/plans/domain/models/annual_plan_overview.dart';
import '../../features/plans/domain/models/month_plan_overview.dart';
import '../../features/plans/domain/models/today_plan.dart';
import '../../features/plans/domain/models/plan_completion.dart';
import '../../features/plans/domain/models/plan_order.dart';
import '../../features/plans/domain/models/weekly_plan_template.dart';
import '../../features/settings/domain/models/widget_setting.dart';
import '../../features/stats/domain/models/stats_overview.dart';
import 'local_profile.dart';
import 'summary_preview.dart';
import 'offline_sync_models.dart';
import '../../features/assistant/domain/assistant_models.dart';

part 'offline_assistant_store.dart';
part 'offline_plan_order_store.dart';

typedef OfflineDatabasePathProvider = Future<String> Function();

class OfflineStore {
  OfflineStore({
    DatabaseFactory? databaseFactory,
    OfflineDatabasePathProvider? databasePathProvider,
  })  : _databaseFactory = databaseFactory,
        _databasePathProvider = databasePathProvider;

  final DatabaseFactory? _databaseFactory;
  final OfflineDatabasePathProvider? _databasePathProvider;
  Database? _database;
  Future<void>? _opening;

  Future<Map<String, dynamic>?> loadAssistantRecovery(String owner) =>
      _loadAssistantRecovery(owner);
  Future<void> saveAssistantRecovery(String owner, Map<String, dynamic> data) =>
      _saveAssistantRecovery(owner, data);
  Future<void> saveAssistantProposal(
          String owner, AssistantProposal proposal) =>
      _saveAssistantProposal(owner, proposal);
  Future<AssistantValidation> validateAssistant(
          String owner, String id, int revision, String candidateId,
          {List<AssistantTask>? edited}) =>
      _validateAssistant(owner, id, revision, candidateId, edited: edited);
  Future<AssistantExecution?> assistantExecution(String owner, String id) =>
      _assistantExecution(owner, id);
  Future<AssistantExecution> applyAssistant(
          String owner,
          String proposalId,
          int revision,
          String candidateId,
          String validationId,
          String operationId) =>
      _applyAssistant(
          owner, proposalId, revision, candidateId, validationId, operationId);
  Future<AssistantExecution> undoAssistant(String owner, String originalId,
          int afterRevision, String operationId) =>
      _undoAssistant(owner, originalId, afterRevision, operationId);
  Future<void> clearAssistantOwner(String owner) async {
    await (await _readyDatabase()).delete('local_assistant_document',
        where: 'owner_scope=?', whereArgs: [owner]);
  }

  Future<void> initialize() async {
    if (_database != null) return;
    // Startup, the preview and the completion queue can reach SQLite together.
    await (_opening ??= _openDatabase().whenComplete(() => _opening = null));
  }

  Future<void> _openDatabase() async {
    final factory = _databaseFactory ?? _defaultDatabaseFactory();
    final path = _databasePathProvider == null
        ? await _defaultDatabasePath()
        : await _databasePathProvider();
    _database = await factory.openDatabase(
      path,
      options: OpenDatabaseOptions(
        version: 12,
        onConfigure: (database) async {
          await database.execute('PRAGMA foreign_keys = ON');
        },
        onCreate: (database, version) => _createSchema(database),
        onUpgrade: (database, oldVersion, newVersion) async {
          if (oldVersion < 12) await _createSummaryTable(database);
          if (oldVersion < 11) await _createOnlinePlans(database);
          if (oldVersion < 10) await _createOnlineCompletionTable(database);
          if (oldVersion < 9) await _createPomodoroStudyTable(database);
          if (oldVersion < 8) await _createPomodoroTable(database);
          if (oldVersion < 7) {
            await database.execute(
                'ALTER TABLE local_focus_session ADD COLUMN pomodoro_elapsed_offset_seconds INTEGER NOT NULL DEFAULT 0');
            await database.execute(
                'ALTER TABLE local_focus_session ADD COLUMN pomodoro_completed_base_count INTEGER NOT NULL DEFAULT 0');
          }
          if (oldVersion < 6) await _createAssistantTables(database);
          if (oldVersion < 2) {
            await _createLocalWidgetSettingTable(database);
          }
          if (oldVersion < 3) {
            await database.execute(
              'ALTER TABLE local_focus_session '
              'ADD COLUMN paused INTEGER NOT NULL DEFAULT 0',
            );
            await database.execute(
              'ALTER TABLE local_focus_session '
              'ADD COLUMN elapsed_seconds INTEGER NOT NULL DEFAULT 0',
            );
            await database.execute(
              'ALTER TABLE local_focus_session '
              'ADD COLUMN remaining_seconds INTEGER NOT NULL DEFAULT 0',
            );
            await database.execute(
              '''UPDATE local_focus_session
              SET elapsed_seconds = MIN(
                    planned_minutes * 60,
                    MAX(
                      0,
                      CAST(strftime('%s', CASE
                        WHEN actual_end_time <> '' THEN actual_end_time
                        ELSE updated_at
                      END) AS INTEGER) -
                      CAST(strftime('%s', start_time) AS INTEGER)
                    )
                  ),
                  remaining_seconds = CASE
                    WHEN active = 1 THEN MIN(
                      planned_minutes * 60,
                      MAX(
                        0,
                        CAST(strftime('%s', planned_end_time) AS INTEGER) -
                        CAST(strftime('%s', 'now') AS INTEGER)
                      )
                    )
                    ELSE 0
                  END''',
            );
          }
          if (oldVersion < 4) {
            await _createLocalAnnualSegmentTable(database);
            await _createLocalAnnualSubtaskTable(database);
          }
          if (oldVersion < 5) {
            await _createLocalAnnualSegmentTable(database);
            final columns = await database.rawQuery(
              'PRAGMA table_info(local_annual_segment)',
            );
            if (!columns
                .any((column) => column['name'] == 'progress_percent')) {
              await database.execute(
                'ALTER TABLE local_annual_segment '
                'ADD COLUMN progress_percent INTEGER NOT NULL DEFAULT 0',
              );
            }
          }
        },
      ),
    );
  }

  Future<void> close() async {
    await _opening;
    final database = _database;
    _database = null;
    await database?.close();
  }

  Future<LocalProfile> getOrCreateLocalProfile() async {
    final database = await _readyDatabase();
    final rows = await database.query('local_profile', limit: 1);
    if (rows.isNotEmpty) {
      return _profileFromRow(rows.first);
    }

    final now = DateTime.now().toUtc();
    final profile = LocalProfile(
      localProfileId: _uuidV4(),
      nickname: '本地用户',
      timezone: DateTime.now().timeZoneName,
      createdAt: now,
      updatedAt: now,
    );
    await database.insert('local_profile', {
      'local_profile_id': profile.localProfileId,
      'nickname': profile.nickname,
      'timezone': profile.timezone,
      'created_at': now.toIso8601String(),
      'updated_at': now.toIso8601String(),
    });
    return profile;
  }

  Future<LocalProfile?> readLocalProfile() async {
    final database = await _readyDatabase();
    final rows = await database.query('local_profile', limit: 1);
    return rows.isEmpty ? null : _profileFromRow(rows.first);
  }

  Future<WidgetSetting> loadLocalWidgetSetting(String ownerScope) async {
    final database = await _readyDatabase();
    final rows = await database.query(
      'local_widget_setting',
      where: 'owner_scope = ?',
      whereArgs: [ownerScope],
      limit: 1,
    );
    if (rows.isEmpty) {
      return WidgetSetting.empty();
    }
    final row = rows.first;
    return WidgetSetting(
      autoStart: row['auto_start'] == 1,
      alwaysOnTop: row['always_on_top'] == 1,
      showPlan: row['show_plan'] == 1,
      showTimer: row['show_timer'] == 1,
      showMemo: row['show_memo'] == 1,
    );
  }

  Future<WidgetSetting> saveLocalWidgetSetting(
    String ownerScope,
    WidgetSetting setting,
  ) async {
    final database = await _readyDatabase();
    await database.insert(
      'local_widget_setting',
      {
        'owner_scope': ownerScope,
        'auto_start': setting.autoStart ? 1 : 0,
        'always_on_top': setting.alwaysOnTop ? 1 : 0,
        'show_plan': setting.showPlan ? 1 : 0,
        'show_timer': setting.showTimer ? 1 : 0,
        'show_memo': setting.showMemo ? 1 : 0,
        'updated_at': DateTime.now().toUtc().toIso8601String(),
      },
      conflictAlgorithm: ConflictAlgorithm.replace,
    );
    return loadLocalWidgetSetting(ownerScope);
  }

  Future<OfflineImportManifest> buildImportManifest(
    String ownerScope,
    String localProfileId,
  ) async {
    final database = await _readyDatabase();
    final countRows = await database.rawQuery(
      '''SELECT aggregate_type, COUNT(*) AS operation_count
      FROM sync_outbox
      WHERE owner_scope = ? AND status = 'pending'
      GROUP BY aggregate_type''',
      [ownerScope],
    );
    final operationCounts = <String, int>{};
    var total = 0;
    for (final row in countRows) {
      final count = row['operation_count'] as int? ?? 0;
      operationCounts['${row['aggregate_type']}'] = count;
      total += count;
    }
    final dateRows = await database.rawQuery(
      '''SELECT DISTINCT aggregate_id
      FROM sync_outbox
      WHERE owner_scope = ?
        AND status = 'pending'
        AND aggregate_type = 'daily_plan'
      ORDER BY aggregate_id''',
      [ownerScope],
    );
    return OfflineImportManifest(
      localProfileId: localProfileId,
      pendingOperationCount: total,
      dailyPlanDates: dateRows.map((row) => '${row['aggregate_id']}').toList(),
      operationCounts: operationCounts,
    );
  }

  Future<List<OfflineSyncOperation>> loadPendingSyncOperations(
    String ownerScope,
  ) async {
    final database = await _readyDatabase();
    final rows = await database.rawQuery(
      '''SELECT * FROM sync_outbox
      WHERE owner_scope = ? AND status = 'pending'
      ORDER BY CASE aggregate_type
        WHEN 'day_template' THEN 1
        WHEN 'daily_plan' THEN 2
        WHEN 'annual_segment' THEN 3
        WHEN 'focus_session' THEN 4
        WHEN 'pomodoro_study' THEN 4
        WHEN 'memo' THEN 5
        WHEN 'checkin_intent' THEN 6
        ELSE 99 END,
        created_at,
        client_version,
        operation_id''',
      [ownerScope],
    );
    return rows.map((row) {
      final decoded = jsonDecode('${row['payload_json']}');
      if (decoded is! Map<String, dynamic>) {
        throw const FormatException('Invalid offline outbox payload.');
      }
      return OfflineSyncOperation(
        operationId: '${row['operation_id']}',
        aggregateType: '${row['aggregate_type']}',
        aggregateId: '${row['aggregate_id']}',
        operationType: '${row['operation_type']}',
        payload: decoded,
        clientVersion: row['client_version'] as int? ?? 1,
        createdAt: '${row['created_at']}',
        idempotencyKey: '${row['idempotency_key']}',
      );
    }).toList();
  }

  Future<void> applyImportResult(
    String ownerScope, {
    required String localProfileId,
    required int serverUserId,
    required OfflineImportResult result,
  }) async {
    final database = await _readyDatabase();
    final syncedAt = DateTime.now().toUtc().toIso8601String();
    await database.transaction((transaction) async {
      for (final item in result.items) {
        if (item.accepted) {
          await transaction.update(
            'sync_outbox',
            {'status': 'synced', 'last_error': ''},
            where: 'owner_scope = ? AND operation_id = ?',
            whereArgs: [ownerScope, item.operationId],
          );
          if (item.serverAggregateId.isNotEmpty) {
            await transaction.insert(
              'sync_binding',
              {
                'local_profile_id': localProfileId,
                'server_user_id': serverUserId,
                'aggregate_type': item.aggregateType,
                'local_aggregate_id': item.aggregateId,
                'server_aggregate_id': item.serverAggregateId,
                'synced_at': syncedAt,
              },
              conflictAlgorithm: ConflictAlgorithm.replace,
            );
          }
          await _clearDirtyWhenFullySynced(
            transaction,
            ownerScope,
            item.aggregateType,
            item.aggregateId,
          );
        } else {
          await transaction.rawUpdate(
            '''UPDATE sync_outbox
            SET retry_count = retry_count + 1, last_error = ?
            WHERE owner_scope = ? AND operation_id = ?''',
            [item.message, ownerScope, item.operationId],
          );
        }
      }
    });
  }

  Future<TodayPlan> loadDailyPlan(
    String ownerScope,
    String planDate,
  ) async {
    final database = await _readyDatabase();
    return _assistantPlan(database, ownerScope, planDate);
  }

  Future<TodayPlan> saveDailyPlan(
    String ownerScope,
    TodayPlan plan, {
    bool addToOutbox = true,
  }) async {
    final database = await _readyDatabase();
    final now = DateTime.now().toUtc().toIso8601String();
    await database.transaction((transaction) async {
      await _assistantAdvance(transaction, ownerScope, plan.planDate);
      final retainedIds =
          plan.items.where((i) => i.id > 0).map((i) => i.id).toSet();
      if (retainedIds.length != plan.items.where((i) => i.id > 0).length) {
        throw const FormatException('任务标识重复 / Duplicate task identifiers.');
      }
      var nextItemId = retainedIds.fold(0, max);
      await transaction.insert(
        'local_daily_plan',
        {
          'owner_scope': ownerScope,
          'plan_date': plan.planDate,
          'plan_name': plan.planName,
          'updated_at': now,
          'dirty': addToOutbox ? 1 : 0,
          'template_applied': 0,
        },
        conflictAlgorithm: ConflictAlgorithm.replace,
      );
      await transaction.delete(
        'local_daily_plan_item',
        where: 'owner_scope = ? AND plan_date = ?',
        whereArgs: [ownerScope, plan.planDate],
      );
      for (var index = 0; index < plan.items.length; index += 1) {
        final item = plan.items[index];
        await transaction.insert('local_daily_plan_item', {
          'owner_scope': ownerScope,
          'plan_date': plan.planDate,
          'item_id': item.id > 0 ? item.id : ++nextItemId,
          'title': item.title,
          'completed': item.completed ? 1 : 0,
          'planned_minutes': item.plannedMinutes,
          'actual_minutes': item.actualMinutes,
          'start_slot': item.startSlot,
          'end_slot': item.endSlot,
          'sort_order': index,
        });
      }
      if (addToOutbox) {
        await _enqueue(
          transaction,
          ownerScope: ownerScope,
          aggregateType: 'daily_plan',
          aggregateId: plan.planDate,
          operationType: 'upsert',
          payload: plan.toSaveJson(),
          createdAt: now,
        );
      }
    });
    return loadDailyPlan(ownerScope, plan.planDate);
  }

  Future<MemoOverview> loadMemoOverview(String ownerScope) async {
    final database = await _readyDatabase();
    final rows = await database.query(
      'local_memo',
      where: 'owner_scope = ?',
      whereArgs: [ownerScope],
      orderBy: 'updated_at DESC, memo_id DESC',
    );
    final memos = <MemoCardModel>[];
    for (final row in rows) {
      memos.add(await _loadMemoFromRow(database, ownerScope, row));
    }
    return MemoOverview(totalCount: memos.length, items: memos);
  }

  Future<StatsOverview> loadStatsOverview(
    String ownerScope, {
    int days = 7,
  }) async {
    final database = await _readyDatabase();
    if (!StatsOverview.ranges.contains(days)) {
      throw ArgumentError.value(days, 'days');
    }
    final allTime = days == StatsOverview.allTime;
    final today = DateTime.now();
    String dateAt(int offset) =>
        _formatDate(DateTime(today.year, today.month, today.day + offset));
    // All three local sources use ISO date keys. Filter before decoding
    // snapshots so short ranges never aggregate the owner's entire history.
    final bounds = [ownerScope, allTime ? '' : dateAt(1 - days), dateAt(1)];
    final planRows = await database.rawQuery(
      '''SELECT p.plan_date,
        COUNT(i.item_id) AS total_count,
        COALESCE(SUM(CASE WHEN i.completed = 1 THEN 1 ELSE 0 END), 0)
          AS completed_count
      FROM local_daily_plan p
      INNER JOIN local_daily_plan_item i
        ON p.owner_scope = i.owner_scope AND p.plan_date = i.plan_date
      WHERE p.owner_scope = ? AND p.plan_date >= ? AND p.plan_date < ?
      GROUP BY p.plan_date
      ORDER BY p.plan_date''',
      bounds,
    );
    final planByDate = <String, Map<String, Object?>>{
      for (final row in planRows) '${row['plan_date']}': row,
    };
    final focusRows = await database.query(
      'local_focus_session',
      where: 'owner_scope = ? AND start_time >= ? AND start_time < ?',
      whereArgs: bounds,
    );
    final studyMinutesByDate = <String, int>{};
    final pomodoroByDate = <String, int>{};
    for (final row in focusRows) {
      final startTime = DateTime.tryParse('${row['start_time']}');
      if (startTime == null) {
        continue;
      }
      final durationMinutes = _localFocusDurationMinutes(row, today);
      final pomodoroCount = _localPomodoroCount(row, durationMinutes);
      final date = _formatDate(startTime);
      studyMinutesByDate.update(
        date,
        (value) => value + durationMinutes,
        ifAbsent: () => durationMinutes,
      );
      pomodoroByDate.update(
        date,
        (value) => value + pomodoroCount,
        ifAbsent: () => pomodoroCount,
      );
    }

    final studyRecords = await database.query('local_pomodoro_study',
        columns: ['snapshot'],
        where: 'owner_scope = ? AND substr(record_key, -10) >= ? '
            'AND substr(record_key, -10) < ?',
        whereArgs: bounds);
    final extraMs = <String, int>{};
    for (final row in studyRecords) {
      final record = PomodoroStudyRecord.fromJson(
          jsonDecode(row['snapshot'] as String) as Map<String, dynamic>);
      extraMs.update(record.date, (v) => v + record.creditedMs,
          ifAbsent: () => record.creditedMs);
      pomodoroByDate.update(record.date, (v) => v + record.completedRounds,
          ifAbsent: () => record.completedRounds);
    }
    for (final entry in extraMs.entries) {
      final minutes = entry.value ~/ 60000;
      studyMinutesByDate.update(entry.key, (v) => v + minutes,
          ifAbsent: () => minutes);
    }

    final trend = <StatsTrendPoint>[];
    var completedTaskCount = 0;
    var totalTaskCount = 0;
    final dates = allTime
        ? ({...planByDate.keys, ...studyMinutesByDate.keys, ...pomodoroByDate.keys}
            .toList()..sort())
        : List.generate(days, (index) => dateAt(index + 1 - days));
    for (final dateText in dates) {
      final date = DateTime.parse(dateText);
      final plan = planByDate[dateText];
      final dayCompleted = plan?['completed_count'] as int? ?? 0;
      final dayTotal = plan?['total_count'] as int? ?? 0;
      completedTaskCount += dayCompleted;
      totalTaskCount += dayTotal;
      trend.add(
        StatsTrendPoint(
          date: dateText,
          label: allTime ? dateText : '${date.month}/${date.day}',
          hasPlan: dayTotal > 0,
          studyDurationMinutes: studyMinutesByDate[dateText] ?? 0,
          pomodoroCompletedCount: pomodoroByDate[dateText] ?? 0,
          checkInSuccessCount: 0,
          failedCheckInAttempts: 0,
          planCompletedCount: dayCompleted,
          planTotalCount: dayTotal,
          planCompletionRate:
              dayTotal <= 0 ? 0 : ((dayCompleted * 100) / dayTotal).round(),
          checkInSuccessRate: 0,
        ),
      );
    }
    return StatsOverview(
      rangeDays: days,
      activePlanDays: planRows.length,
      totalStudyDurationMinutes:
          trend.fold<int>(0, (sum, day) => sum + day.studyDurationMinutes),
      totalPomodoroCompleted:
          trend.fold<int>(0, (sum, day) => sum + day.pomodoroCompletedCount),
      totalCheckInDays: 0,
      totalFailedCheckInAttempts: 0,
      planCompletionRate: totalTaskCount <= 0
          ? 0
          : ((completedTaskCount * 100) / totalTaskCount).round(),
      checkInSuccessRate: 0,
      trend: trend,
      failures: const [],
      teammates: const [],
    );
  }

  Future<MonthPlanOverview> loadMonthOverview(
    String ownerScope,
    String month,
  ) async {
    final database = await _readyDatabase();
    final start = DateTime.tryParse('$month-01');
    if (start == null) {
      throw ArgumentError.value(month, 'month', 'Expected YYYY-MM.');
    }
    final next = DateTime(start.year, start.month + 1);
    final rows = await database.rawQuery(
      '''SELECT p.plan_date, p.plan_name, p.template_applied,
        COUNT(i.item_id) AS total_count,
        COALESCE(SUM(CASE WHEN i.completed = 1 THEN 1 ELSE 0 END), 0)
          AS completed_count,
        COALESCE(SUM(i.planned_minutes), 0) AS total_planned_minutes
      FROM local_daily_plan p
      LEFT JOIN local_daily_plan_item i
        ON p.owner_scope = i.owner_scope AND p.plan_date = i.plan_date
      WHERE p.owner_scope = ? AND p.plan_date >= ? AND p.plan_date < ?
      GROUP BY p.plan_date, p.plan_name, p.template_applied
      ORDER BY p.plan_date''',
      [ownerScope, _formatDate(start), _formatDate(next)],
    );
    return MonthPlanOverview.fromJson({
      'month': month,
      'days': rows
          .map(
            (row) => {
              'planDate': row['plan_date'],
              'hasPlan': (row['total_count'] as int? ?? 0) > 0,
              'planName': row['plan_name'],
              'completedCount': row['completed_count'],
              'totalCount': row['total_count'],
              'totalPlannedMinutes': row['total_planned_minutes'],
              'templateApplied': row['template_applied'],
            },
          )
          .toList(),
    });
  }

  Future<List<WeeklyPlanTemplate>> loadDayTemplates(String ownerScope) async {
    final database = await _readyDatabase();
    final rows = await database.query(
      'local_day_template',
      where: 'owner_scope = ?',
      whereArgs: [ownerScope],
      orderBy: 'updated_at DESC',
    );
    final templates = <WeeklyPlanTemplate>[];
    for (final row in rows) {
      final templateId = int.tryParse('${row['template_id']}') ?? 0;
      final itemRows = await database.query(
        'local_day_template_item',
        where: 'owner_scope = ? AND template_id = ?',
        whereArgs: [ownerScope, '$templateId'],
        orderBy: 'sort_order ASC, item_id ASC',
      );
      templates.add(
        WeeklyPlanTemplate.fromJson({
          'id': templateId,
          'templateName': row['template_name'],
          'sourcePlanName': row['source_plan_name'],
          'items': itemRows
              .map(
                (item) => {
                  'id': item['item_id'],
                  'title': item['title'],
                  'completed': false,
                  'plannedMinutes': item['planned_minutes'],
                  'actualMinutes': 0,
                  'startSlot': item['start_slot'],
                  'endSlot': item['end_slot'],
                  'sortOrder': item['sort_order'],
                },
              )
              .toList(),
        }),
      );
    }
    return templates;
  }

  Future<List<WeeklyPlanTemplate>> saveDayTemplate(
    String ownerScope, {
    required String templateName,
    required TodayPlan sourcePlan,
  }) async {
    final database = await _readyDatabase();
    final existingRows = await database.query(
      'local_day_template',
      columns: ['template_id', 'created_at'],
      where: 'owner_scope = ? AND template_name = ?',
      whereArgs: [ownerScope, templateName],
      limit: 1,
    );
    final templateId = existingRows.isEmpty
        ? await _nextDayTemplateId(database, ownerScope)
        : int.parse('${existingRows.first['template_id']}');
    final now = DateTime.now().toUtc().toIso8601String();
    await database.transaction((transaction) async {
      if (existingRows.isEmpty) {
        await transaction.insert('local_day_template', {
          'owner_scope': ownerScope,
          'template_id': '$templateId',
          'template_name': templateName,
          'source_plan_name': sourcePlan.planName,
          'created_at': now,
          'updated_at': now,
          'dirty': 1,
        });
      } else {
        await transaction.update(
          'local_day_template',
          {
            'source_plan_name': sourcePlan.planName,
            'updated_at': now,
            'dirty': 1,
          },
          where: 'owner_scope = ? AND template_id = ?',
          whereArgs: [ownerScope, '$templateId'],
        );
        await transaction.delete(
          'local_day_template_item',
          where: 'owner_scope = ? AND template_id = ?',
          whereArgs: [ownerScope, '$templateId'],
        );
      }
      for (var index = 0; index < sourcePlan.items.length; index += 1) {
        final item = sourcePlan.items[index];
        await transaction.insert('local_day_template_item', {
          'owner_scope': ownerScope,
          'template_id': '$templateId',
          'item_id': index + 1,
          'title': item.title,
          'planned_minutes': item.plannedMinutes,
          'start_slot': item.startSlot,
          'end_slot': item.endSlot,
          'sort_order': index,
        });
      }
      await _enqueue(
        transaction,
        ownerScope: ownerScope,
        aggregateType: 'day_template',
        aggregateId: '$templateId',
        operationType: existingRows.isEmpty ? 'create' : 'update',
        payload: {
          'templateName': templateName,
          'sourcePlanName': sourcePlan.planName,
          'items': sourcePlan.items.map((item) => item.toSaveJson()).toList(),
        },
        createdAt: now,
      );
    });
    return loadDayTemplates(ownerScope);
  }

  Future<List<WeeklyPlanTemplate>> deleteDayTemplate(
    String ownerScope,
    int templateId,
  ) async {
    final database = await _readyDatabase();
    final now = DateTime.now().toUtc().toIso8601String();
    await database.transaction((transaction) async {
      await transaction.delete(
        'local_day_template',
        where: 'owner_scope = ? AND template_id = ?',
        whereArgs: [ownerScope, '$templateId'],
      );
      await _enqueue(
        transaction,
        ownerScope: ownerScope,
        aggregateType: 'day_template',
        aggregateId: '$templateId',
        operationType: 'delete',
        payload: const {},
        createdAt: now,
      );
    });
    return loadDayTemplates(ownerScope);
  }

  Future<TodayPlan> applyDayTemplate(
    String ownerScope, {
    required int templateId,
    required String planDate,
    required PlanApplyStrategy strategy,
  }) async {
    final existing = await loadDailyPlan(ownerScope, planDate);
    if (existing.hasItems && strategy == PlanApplyStrategy.skip) {
      return existing;
    }
    final templates = await loadDayTemplates(ownerScope);
    final template = templates.firstWhere(
      (item) => item.id == templateId,
      orElse: () => throw StateError('Day template not found.'),
    );
    final plan = TodayPlan.empty(planDate).copyWith(
      planName: template.sourcePlanName,
      items: template.items
          .asMap()
          .entries
          .map(
            (entry) => entry.value.copyWith(
              completed: false,
              actualMinutes: 0,
              sortOrder: entry.key,
            ),
          )
          .toList(),
    );
    final saved = await saveDailyPlan(ownerScope, plan);
    await (await _readyDatabase()).update(
      'local_daily_plan',
      {'template_applied': 1},
      where: 'owner_scope = ? AND plan_date = ?',
      whereArgs: [ownerScope, planDate],
    );
    return saved;
  }

  Future<AnnualPlanOverview> loadAnnualOverview(
    String ownerScope,
    int year,
  ) async {
    final database = await _readyDatabase();
    final planRows = await database.rawQuery(
      '''SELECT CAST(SUBSTR(p.plan_date, 6, 2) AS INTEGER) AS month,
        COUNT(DISTINCT p.plan_date) AS planned_day_count,
        COUNT(i.item_id) AS total_task_count,
        COALESCE(SUM(CASE WHEN i.completed = 1 THEN 1 ELSE 0 END), 0)
          AS completed_task_count,
        COALESCE(SUM(i.planned_minutes), 0) AS total_planned_minutes
      FROM local_daily_plan p
      LEFT JOIN local_daily_plan_item i
        ON p.owner_scope = i.owner_scope AND p.plan_date = i.plan_date
      WHERE p.owner_scope = ? AND p.plan_date >= ? AND p.plan_date < ?
      GROUP BY SUBSTR(p.plan_date, 6, 2)
      ORDER BY month''',
      [ownerScope, '$year-01-01', '${year + 1}-01-01'],
    );
    final segmentRows = await database.query(
      'local_annual_segment',
      where: 'owner_scope = ? AND year = ?',
      whereArgs: [ownerScope, year],
      orderBy: 'sort_order ASC, updated_at ASC',
    );
    final segments = <Map<String, dynamic>>[];
    for (final row in segmentRows) {
      final segmentId = '${row['segment_id']}';
      final subtaskRows = await database.query(
        'local_annual_segment_subtask',
        where: 'owner_scope = ? AND segment_id = ?',
        whereArgs: [ownerScope, segmentId],
        orderBy: 'sort_order ASC, subtask_id ASC',
      );
      segments.add({
        'id': segmentId,
        'clientEntityId': row['client_entity_id'],
        'year': row['year'],
        'title': row['title'],
        'startMonth': row['start_month'],
        'endMonth': row['end_month'],
        'colorKey': row['color_key'],
        'sortOrder': row['sort_order'],
        'note': row['note'],
        'progressPercent': row['progress_percent'],
        'revision': row['revision'],
        'updateTime': row['updated_at'],
        'subtasks': subtaskRows
            .map(
              (subtask) => {
                'id': subtask['subtask_id'],
                'title': subtask['title'],
                'detail': subtask['detail'],
                'completed': subtask['completed'],
                'sortOrder': subtask['sort_order'],
              },
            )
            .toList(),
      });
    }
    return AnnualPlanOverview.fromJson({
      'year': year,
      'months': planRows
          .map(
            (row) => {
              'month': row['month'],
              'plannedDayCount': row['planned_day_count'],
              'completedTaskCount': row['completed_task_count'],
              'totalTaskCount': row['total_task_count'],
              'totalPlannedMinutes': row['total_planned_minutes'],
            },
          )
          .toList(),
      'segments': segments,
    });
  }

  Future<AnnualPlanOverview> saveAnnualSegment(
    String ownerScope,
    AnnualPlanSegment draft,
  ) async {
    if (draft.startMonth < 1 ||
        draft.endMonth > 12 ||
        draft.startMonth > draft.endMonth) {
      throw ArgumentError('Annual segment months must be within 1...12.');
    }
    if (draft.progressPercent < 0 || draft.progressPercent > 100) {
      throw ArgumentError('Annual task progress must be within 0...100.');
    }
    final database = await _readyDatabase();
    final segmentId = draft.id.trim().isEmpty ? _uuidV4() : draft.id;
    final clientEntityId =
        draft.clientEntityId.trim().isEmpty ? segmentId : draft.clientEntityId;
    final existing = await database.query(
      'local_annual_segment',
      columns: ['segment_id'],
      where: 'owner_scope = ? AND segment_id = ?',
      whereArgs: [ownerScope, segmentId],
      limit: 1,
    );
    final now = DateTime.now().toUtc().toIso8601String();
    await database.transaction((transaction) async {
      await transaction.insert(
        'local_annual_segment',
        {
          'owner_scope': ownerScope,
          'segment_id': segmentId,
          'client_entity_id': clientEntityId,
          'year': draft.year,
          'start_month': draft.startMonth,
          'end_month': draft.endMonth,
          'title': draft.title,
          'color_key': draft.colorKey,
          'sort_order': draft.sortOrder,
          'note': draft.note,
          'progress_percent': draft.progressPercent,
          'revision': draft.revision + 1,
          'updated_at': now,
          'dirty': 1,
        },
        conflictAlgorithm: ConflictAlgorithm.replace,
      );
      await transaction.delete(
        'local_annual_segment_subtask',
        where: 'owner_scope = ? AND segment_id = ?',
        whereArgs: [ownerScope, segmentId],
      );
      for (var index = 0; index < draft.subtasks.length; index += 1) {
        final subtask = draft.subtasks[index];
        await transaction.insert('local_annual_segment_subtask', {
          'owner_scope': ownerScope,
          'segment_id': segmentId,
          'subtask_id': subtask.id.trim().isEmpty ? _uuidV4() : subtask.id,
          'title': subtask.title,
          'detail': subtask.detail,
          'completed': subtask.completed ? 1 : 0,
          'sort_order': index,
        });
      }
      await _enqueue(
        transaction,
        ownerScope: ownerScope,
        aggregateType: 'annual_segment',
        aggregateId: segmentId,
        operationType: existing.isEmpty ? 'create' : 'update',
        payload: draft
            .copyWith(id: segmentId, clientEntityId: clientEntityId)
            .toSaveJson(),
        createdAt: now,
      );
    });
    return loadAnnualOverview(ownerScope, draft.year);
  }

  Future<AnnualPlanOverview> deleteAnnualSegment(
    String ownerScope,
    AnnualPlanSegment segment,
  ) async {
    final database = await _readyDatabase();
    final now = DateTime.now().toUtc().toIso8601String();
    await database.transaction((transaction) async {
      await transaction.delete(
        'local_annual_segment_subtask',
        where: 'owner_scope = ? AND segment_id = ?',
        whereArgs: [ownerScope, segment.id],
      );
      await transaction.delete(
        'local_annual_segment',
        where: 'owner_scope = ? AND segment_id = ?',
        whereArgs: [ownerScope, segment.id],
      );
      await _enqueue(
        transaction,
        ownerScope: ownerScope,
        aggregateType: 'annual_segment',
        aggregateId: segment.id,
        operationType: 'delete',
        payload: {
          'clientEntityId': segment.clientEntityId,
          'year': segment.year,
          'revision': segment.revision,
        },
        createdAt: now,
      );
    });
    return loadAnnualOverview(ownerScope, segment.year);
  }

  Future<MemoCardModel?> loadMemo(String ownerScope, int memoId) async {
    final database = await _readyDatabase();
    final rows = await database.query(
      'local_memo',
      where: 'owner_scope = ? AND memo_id = ?',
      whereArgs: [ownerScope, memoId],
      limit: 1,
    );
    if (rows.isEmpty) {
      return null;
    }
    return _loadMemoFromRow(database, ownerScope, rows.first);
  }

  Future<MemoOverview> saveMemo(
    String ownerScope,
    MemoCardModel draft, {
    int? memoId,
  }) async {
    final database = await _readyDatabase();
    final resolvedMemoId = memoId ?? await _nextMemoId(database, ownerScope);
    final now = DateTime.now().toUtc().toIso8601String();
    await database.transaction((transaction) async {
      await transaction.insert(
        'local_memo',
        {
          'owner_scope': ownerScope,
          'memo_id': resolvedMemoId,
          'title': draft.title,
          'content': draft.content,
          'updated_at': now,
          'dirty': 1,
        },
        conflictAlgorithm: ConflictAlgorithm.replace,
      );
      await transaction.delete(
        'local_memo_item',
        where: 'owner_scope = ? AND memo_id = ?',
        whereArgs: [ownerScope, resolvedMemoId],
      );
      for (var index = 0; index < draft.checkItems.length; index += 1) {
        final item = draft.checkItems[index];
        await transaction.insert('local_memo_item', {
          'owner_scope': ownerScope,
          'memo_id': resolvedMemoId,
          'item_id': item.id > 0 ? item.id : index + 1,
          'item_text': item.itemText,
          'checked': item.checked ? 1 : 0,
          'sort_no': index,
        });
      }
      await _enqueue(
        transaction,
        ownerScope: ownerScope,
        aggregateType: 'memo',
        aggregateId: '$resolvedMemoId',
        operationType: memoId == null ? 'create' : 'update',
        payload: draft.toSaveJson(),
        createdAt: now,
      );
    });
    return loadMemoOverview(ownerScope);
  }

  Future<MemoOverview> deleteMemo(String ownerScope, int memoId) async {
    final database = await _readyDatabase();
    final now = DateTime.now().toUtc().toIso8601String();
    await database.transaction((transaction) async {
      await transaction.delete(
        'local_memo_item',
        where: 'owner_scope = ? AND memo_id = ?',
        whereArgs: [ownerScope, memoId],
      );
      await transaction.delete(
        'local_memo',
        where: 'owner_scope = ? AND memo_id = ?',
        whereArgs: [ownerScope, memoId],
      );
      await _enqueue(
        transaction,
        ownerScope: ownerScope,
        aggregateType: 'memo',
        aggregateId: '$memoId',
        operationType: 'delete',
        payload: {'memoId': memoId},
        createdAt: now,
      );
    });
    return loadMemoOverview(ownerScope);
  }

  Future<FocusSession> loadActiveFocusSession(String ownerScope) async {
    final database = await _readyDatabase();
    final rows = await database.query(
      'local_focus_session',
      where: 'owner_scope = ? AND active = 1',
      whereArgs: [ownerScope],
      orderBy: 'session_id DESC',
      limit: 1,
    );
    if (rows.isEmpty) {
      return FocusSession.empty();
    }
    final row = rows.first;
    final now = DateTime.now();
    final progress = _resolveLocalFocusProgress(row, now);
    if (!progress.paused && progress.remainingSeconds <= 0) {
      await finishFocusSession(ownerScope, row['session_id'] as int);
      return FocusSession.empty();
    }
    return _localFocusSessionFromRow(row, progress,
        plannedEndTime: '${row['planned_end_time']}');
  }

  Future<FocusSession> configureFocusPomodoro(
    String ownerScope,
    int sessionId, {
    required bool bindPomodoro,
    required int pomodoroStudyMinutes,
    required int pomodoroBreakMinutes,
  }) async {
    if (bindPomodoro &&
        (pomodoroStudyMinutes < 1 ||
            pomodoroStudyMinutes > 1440 ||
            pomodoroBreakMinutes < 0 ||
            pomodoroBreakMinutes > 1440)) {
      throw ArgumentError('Invalid pomodoro duration');
    }
    final database = await _readyDatabase();
    return database.transaction((transaction) async {
      final rows = await transaction.query('local_focus_session',
          where: 'owner_scope = ? AND session_id = ? AND active = 1',
          whereArgs: [ownerScope, sessionId],
          limit: 1);
      if (rows.isEmpty) throw StateError('No matching active focus session');
      final row = rows.first;
      if (row['bind_pomodoro'] == 2) {
        throw StateError('End this session before changing its mode');
      }
      final now = DateTime.now();
      final progress = _resolveLocalFocusProgress(row, now);
      if (progress.remainingSeconds <= 0) {
        throw StateError('Focus session expired');
      }
      final current = _localFocusSessionFromRow(row, progress,
          plannedEndTime: '${row['planned_end_time']}');
      final study = bindPomodoro ? pomodoroStudyMinutes : 0;
      final rest = bindPomodoro ? pomodoroBreakMinutes : 0;
      if (current.bindPomodoro == bindPomodoro &&
          current.pomodoroStudyMinutes == study &&
          current.pomodoroBreakMinutes == rest) {
        return current;
      }
      final values = <String, Object?>{
        'bind_pomodoro': bindPomodoro ? 1 : 0,
        'pomodoro_study_minutes': study,
        'pomodoro_break_minutes': rest,
        'pomodoro_elapsed_offset_seconds': progress.elapsedSeconds,
        'pomodoro_completed_base_count': current.completedPomodoroCount,
        'completed_pomodoro_count': current.completedPomodoroCount,
        'elapsed_seconds': progress.elapsedSeconds,
        'remaining_seconds': progress.remainingSeconds,
        'updated_at': now.toIso8601String(),
        'dirty': 1,
      };
      await transaction.update('local_focus_session', values,
          where: 'owner_scope = ? AND session_id = ? AND active = 1',
          whereArgs: [ownerScope, sessionId]);
      await _enqueue(transaction,
          ownerScope: ownerScope,
          aggregateType: 'focus_session',
          aggregateId: '$sessionId',
          operationType: 'pomodoro',
          createdAt: now.toUtc().toIso8601String(),
          payload: {
            'bindPomodoro': bindPomodoro,
            'pomodoroStudyMinutes': study,
            'pomodoroBreakMinutes': rest,
            'pomodoroElapsedOffsetSeconds': progress.elapsedSeconds,
            'pomodoroCompletedBaseCount': current.completedPomodoroCount,
          });
      return _localFocusSessionFromRow({...row, ...values}, progress,
          plannedEndTime: '${row['planned_end_time']}');
    });
  }

  Future<FocusSession> startFocusSession(
    String ownerScope, {
    required DateTime endTime,
    String? taskName,
    bool bindPomodoro = false,
    bool manualPomodoro = false,
    int pomodoroStudyMinutes = 0,
    int pomodoroBreakMinutes = 0,
  }) async {
    final database = await _readyDatabase();
    final now = DateTime.now();
    final remainingSeconds = max(1, endTime.difference(now).inSeconds);
    final plannedMinutes = max(1, (remainingSeconds + 59) ~/ 60);
    final sessionId = await _nextFocusSessionId(database, ownerScope);
    final nowText = now.toIso8601String();
    await database.transaction((transaction) async {
      await _assistantAdvance(
          transaction, ownerScope, nowText.substring(0, 10));
      await _assistantInvalidateUndo(transaction, ownerScope);
      await transaction.update(
        'local_focus_session',
        {'active': 0, 'actual_end_time': nowText},
        where: 'owner_scope = ? AND active = 1',
        whereArgs: [ownerScope],
      );
      await transaction.insert('local_focus_session', {
        'owner_scope': ownerScope,
        'session_id': sessionId,
        'active': 1,
        'paused': 0,
        'task_name': taskName?.trim() ?? '',
        'stage_name': 'study',
        'start_time': nowText,
        'planned_end_time': endTime.toIso8601String(),
        'actual_end_time': '',
        'planned_minutes': plannedMinutes,
        'bind_pomodoro': bindPomodoro ? (manualPomodoro ? 2 : 1) : 0,
        'pomodoro_study_minutes': pomodoroStudyMinutes,
        'pomodoro_break_minutes': pomodoroBreakMinutes,
        'current_cycle_no': 1,
        'completed_pomodoro_count': 0,
        'elapsed_seconds': 0,
        'remaining_seconds': remainingSeconds,
        'updated_at': nowText,
        'dirty': 1,
      });
      await _enqueue(
        transaction,
        ownerScope: ownerScope,
        aggregateType: 'focus_session',
        aggregateId: '$sessionId',
        operationType: 'create',
        payload: {
          'endTime': endTime.toIso8601String(),
          'taskName': taskName?.trim() ?? '',
          'bindPomodoro': bindPomodoro,
          'manualPomodoro': manualPomodoro,
          'pomodoroStudyMinutes': pomodoroStudyMinutes,
          'pomodoroBreakMinutes': pomodoroBreakMinutes,
        },
        createdAt: now.toUtc().toIso8601String(),
      );
    });
    return FocusSession.fromJson({
      'sessionId': sessionId,
      'active': true,
      'paused': false,
      'taskName': taskName?.trim() ?? '',
      'stageName': 'study',
      'startTime': nowText,
      'plannedEndTime': endTime.toIso8601String(),
      'actualEndTime': '',
      'plannedMinutes': plannedMinutes,
      'elapsedSeconds': 0,
      'remainingSeconds': remainingSeconds,
      'bindPomodoro': bindPomodoro,
      'manualPomodoro': manualPomodoro,
      'pomodoroStudyMinutes': pomodoroStudyMinutes,
      'pomodoroBreakMinutes': pomodoroBreakMinutes,
      'currentCycleNo': 1,
      'completedPomodoroCount': 0,
      'stageRemainingSeconds': bindPomodoro && pomodoroStudyMinutes > 0
          ? min(remainingSeconds, pomodoroStudyMinutes * 60)
          : remainingSeconds,
    });
  }

  Future<FocusSession> pauseFocusSession(
    String ownerScope,
    int sessionId,
  ) async {
    final database = await _readyDatabase();
    final rows = await database.query(
      'local_focus_session',
      where: 'owner_scope = ? AND session_id = ? AND active = 1',
      whereArgs: [ownerScope, sessionId],
      limit: 1,
    );
    if (rows.isEmpty) {
      return FocusSession.empty();
    }
    final row = rows.first;
    final now = DateTime.now();
    final progress = _resolveLocalFocusProgress(row, now);
    if (progress.remainingSeconds <= 0) {
      return finishFocusSession(ownerScope, sessionId);
    }
    final nowText = now.toIso8601String();
    await database.update(
      'local_focus_session',
      {
        'paused': 1,
        'elapsed_seconds': progress.elapsedSeconds,
        'remaining_seconds': progress.remainingSeconds,
        'updated_at': nowText,
        'dirty': 1,
      },
      where: 'owner_scope = ? AND session_id = ? AND active = 1',
      whereArgs: [ownerScope, sessionId],
    );
    return _localFocusSessionFromRow(
      row,
      progress.copyWith(paused: true),
      plannedEndTime: '${row['planned_end_time']}',
    );
  }

  Future<FocusSession> resumeFocusSession(
    String ownerScope,
    int sessionId,
  ) async {
    final database = await _readyDatabase();
    final rows = await database.query(
      'local_focus_session',
      where: 'owner_scope = ? AND session_id = ? AND active = 1 AND paused = 1',
      whereArgs: [ownerScope, sessionId],
      limit: 1,
    );
    if (rows.isEmpty) {
      return FocusSession.empty();
    }
    final row = rows.first;
    final now = DateTime.now();
    final progress = _resolveLocalFocusProgress(row, now);
    final plannedEnd = now.add(Duration(seconds: progress.remainingSeconds));
    final nowText = now.toIso8601String();
    final plannedEndText = plannedEnd.toIso8601String();
    await database.update(
      'local_focus_session',
      {
        'paused': 0,
        'planned_end_time': plannedEndText,
        'elapsed_seconds': progress.elapsedSeconds,
        'remaining_seconds': progress.remainingSeconds,
        'updated_at': nowText,
        'dirty': 1,
      },
      where: 'owner_scope = ? AND session_id = ? AND active = 1 AND paused = 1',
      whereArgs: [ownerScope, sessionId],
    );
    return _localFocusSessionFromRow(
      row,
      progress.copyWith(paused: false),
      plannedEndTime: plannedEndText,
    );
  }

  Future<FocusSession> finishFocusSession(
    String ownerScope,
    int sessionId,
  ) async {
    final database = await _readyDatabase();
    final now = DateTime.now();
    final nowText = now.toIso8601String();
    final rows = await database.query(
      'local_focus_session',
      where: 'owner_scope = ? AND session_id = ?',
      whereArgs: [ownerScope, sessionId],
      limit: 1,
    );
    if (rows.isEmpty) {
      return FocusSession.empty();
    }
    final row = rows.first;
    final progress = _resolveLocalFocusProgress(row, now);
    final elapsedSeconds = progress.elapsedSeconds;
    final completedCount = _localFocusSessionFromRow(row, progress,
            plannedEndTime: '${row['planned_end_time']}')
        .completedPomodoroCount;
    await database.transaction((transaction) async {
      await transaction.update(
        'local_focus_session',
        {
          'active': 0,
          'paused': 0,
          'stage_name': 'finished',
          'actual_end_time': nowText,
          'elapsed_seconds': elapsedSeconds,
          'completed_pomodoro_count': completedCount,
          'remaining_seconds': 0,
          'updated_at': nowText,
          'dirty': 1,
        },
        where: 'owner_scope = ? AND session_id = ?',
        whereArgs: [ownerScope, sessionId],
      );
      await _enqueue(
        transaction,
        ownerScope: ownerScope,
        aggregateType: 'focus_session',
        aggregateId: '$sessionId',
        operationType: 'finish',
        payload: {
          'actualEndTime': nowText,
          'durationSeconds': row['bind_pomodoro'] == 2 ? 0 : elapsedSeconds,
          'completedPomodoroCount': completedCount,
        },
        createdAt: now.toUtc().toIso8601String(),
      );
    });
    return FocusSession.fromJson({
      'sessionId': sessionId,
      'active': false,
      'paused': false,
      'taskName': row['task_name'],
      'stageName': 'finished',
      'startTime': row['start_time'],
      'plannedEndTime': row['planned_end_time'],
      'actualEndTime': nowText,
      'plannedMinutes': row['planned_minutes'],
      'elapsedSeconds': elapsedSeconds,
      'remainingSeconds': 0,
      'bindPomodoro': row['bind_pomodoro'] != 0,
      'manualPomodoro': row['bind_pomodoro'] == 2,
      'pomodoroStudyMinutes': row['pomodoro_study_minutes'],
      'pomodoroBreakMinutes': row['pomodoro_break_minutes'],
      'currentCycleNo': row['current_cycle_no'],
      'completedPomodoroCount': completedCount,
      'stageRemainingSeconds': 0,
    });
  }

  _LocalFocusProgress _resolveLocalFocusProgress(
    Map<String, Object?> row,
    DateTime now,
  ) {
    final plannedSeconds = max(0, (row['planned_minutes'] as int? ?? 0) * 60);
    final paused = row['paused'] == 1;
    var elapsedSeconds = row['elapsed_seconds'] as int? ?? 0;
    var remainingSeconds = row['remaining_seconds'] as int? ?? 0;
    final updatedAt = DateTime.tryParse('${row['updated_at']}');

    // Version 2 rows do not contain a persisted progress snapshot. Rebuild it
    // once from the original timestamps before applying the version 3 rules.
    if (elapsedSeconds <= 0 && remainingSeconds <= 0) {
      final start = DateTime.tryParse('${row['start_time']}');
      final plannedEnd = DateTime.tryParse('${row['planned_end_time']}');
      elapsedSeconds = start == null
          ? 0
          : now.difference(start).inSeconds.clamp(0, plannedSeconds);
      remainingSeconds = plannedEnd == null
          ? max(0, plannedSeconds - elapsedSeconds)
          : plannedEnd.difference(now).inSeconds.clamp(0, plannedSeconds);
    } else if (!paused && updatedAt != null && now.isAfter(updatedAt)) {
      final delta = now.difference(updatedAt).inSeconds.clamp(
            0,
            remainingSeconds,
          );
      elapsedSeconds += delta;
      remainingSeconds -= delta;
    }

    return _LocalFocusProgress(
      paused: paused,
      elapsedSeconds: elapsedSeconds.clamp(0, plannedSeconds),
      remainingSeconds: remainingSeconds.clamp(0, plannedSeconds),
    );
  }

  FocusSession _localFocusSessionFromRow(
    Map<String, Object?> row,
    _LocalFocusProgress progress, {
    required String plannedEndTime,
  }) {
    return FocusSession.fromJson({
      'sessionId': row['session_id'],
      'active': true,
      'paused': progress.paused,
      'taskName': row['task_name'],
      'stageName': row['stage_name'],
      'startTime': row['start_time'],
      'plannedEndTime': plannedEndTime,
      'actualEndTime': row['actual_end_time'],
      'plannedMinutes': row['planned_minutes'],
      'elapsedSeconds': progress.elapsedSeconds,
      'remainingSeconds': progress.remainingSeconds,
      'bindPomodoro': row['bind_pomodoro'] != 0,
      'manualPomodoro': row['bind_pomodoro'] == 2,
      'pomodoroStudyMinutes': row['pomodoro_study_minutes'],
      'pomodoroBreakMinutes': row['pomodoro_break_minutes'],
      'currentCycleNo': row['current_cycle_no'],
      'completedPomodoroCount': row['completed_pomodoro_count'],
      'stageRemainingSeconds': progress.remainingSeconds,
      'pomodoroElapsedOffsetSeconds':
          row['pomodoro_elapsed_offset_seconds'] ?? 0,
      'pomodoroCompletedBaseCount': row['pomodoro_completed_base_count'] ?? 0,
    });
  }

  Future<bool> hasCheckInIntent(String ownerScope, String planDate) async {
    final database = await _readyDatabase();
    final rows = await database.query(
      'local_checkin_intent',
      columns: ['intent_id'],
      where: 'owner_scope = ? AND plan_date = ?',
      whereArgs: [ownerScope, planDate],
      limit: 1,
    );
    return rows.isNotEmpty;
  }

  Future<bool> recordCheckInIntent(
    String ownerScope,
    String planDate,
  ) async {
    final database = await _readyDatabase();
    if (await hasCheckInIntent(ownerScope, planDate)) {
      return false;
    }
    final intentId = _uuidV4();
    final now = DateTime.now().toUtc().toIso8601String();
    await database.transaction((transaction) async {
      await transaction.insert('local_checkin_intent', {
        'owner_scope': ownerScope,
        'intent_id': intentId,
        'plan_date': planDate,
        'created_at': now,
        'status': 'pending',
      });
      await _enqueue(
        transaction,
        ownerScope: ownerScope,
        aggregateType: 'checkin_intent',
        aggregateId: planDate,
        operationType: 'create',
        payload: {'planDate': planDate},
        createdAt: now,
      );
    });
    return true;
  }

  Future<int> pendingOutboxCount(String ownerScope) async {
    final database = await _readyDatabase();
    final rows = await database.rawQuery(
      'SELECT COUNT(*) AS count FROM sync_outbox '
      'WHERE owner_scope = ? AND status = ?',
      [ownerScope, 'pending'],
    );
    return (rows.first['count'] as int?) ?? 0;
  }

  Future<Database> _readyDatabase() async {
    await initialize();
    return _database!;
  }

  static Future<void> _createPomodoroTable(DatabaseExecutor database) =>
      database.execute(
          'CREATE TABLE IF NOT EXISTS local_pomodoro_timer (owner_scope TEXT PRIMARY KEY, snapshot TEXT NOT NULL)');

  Future<PomodoroTimer> loadPomodoro(String owner) async {
    if (owner.isEmpty) throw ArgumentError('Owner is required');
    final rows = await (await _readyDatabase()).query('local_pomodoro_timer',
        where: 'owner_scope = ?', whereArgs: [owner], limit: 1);
    return rows.isEmpty
        ? const PomodoroTimer()
        : PomodoroTimer.fromJson(jsonDecode(rows.first['snapshot'] as String)
            as Map<String, dynamic>);
  }

  Future<void> savePomodoro(String owner, PomodoroTimer timer) async {
    if (owner.isEmpty) throw ArgumentError('Owner is required');
    PomodoroTimer.fromJson(timer.toJson());
    await (await _readyDatabase()).transaction((db) async {
      await db.insert('local_pomodoro_timer',
          {'owner_scope': owner, 'snapshot': jsonEncode(timer.toJson())},
          conflictAlgorithm: ConflictAlgorithm.replace);
      for (final record in timer.records) {
        final snapshot = jsonEncode(record.toJson());
        final existing = await db.query('local_pomodoro_study',
            where: 'owner_scope=? AND record_key=?',
            whereArgs: [owner, record.key]);
        if (existing.isNotEmpty && existing.first['snapshot'] == snapshot) {
          continue;
        }
        await db.insert(
            'local_pomodoro_study',
            {
              'owner_scope': owner,
              'record_key': record.key,
              'snapshot': snapshot,
              'uploaded_snapshot':
                  existing.isEmpty ? '' : existing.first['uploaded_snapshot'],
            },
            conflictAlgorithm: ConflictAlgorithm.replace);
        if (owner.startsWith('local:')) {
          await _enqueue(db,
              ownerScope: owner,
              aggregateType: 'pomodoro_study',
              aggregateId: record.key,
              operationType: 'upsert',
              payload: record.request,
              createdAt: DateTime.now().toIso8601String());
        }
      }
    });
  }

  static Future<void> _createPomodoroStudyTable(DatabaseExecutor db) => db.execute(
      'CREATE TABLE IF NOT EXISTS local_pomodoro_study ('
      'owner_scope TEXT NOT NULL, record_key TEXT NOT NULL, snapshot TEXT NOT NULL, '
      "uploaded_snapshot TEXT NOT NULL DEFAULT '', PRIMARY KEY(owner_scope,record_key))");

  Future<List<PomodoroStudyRecord>> pendingPomodoroStudies(String owner) async {
    if (owner.isEmpty) throw ArgumentError('Owner is required');
    final rows = await (await _readyDatabase()).query('local_pomodoro_study',
        where: 'owner_scope=? AND snapshot<>uploaded_snapshot',
        whereArgs: [owner]);
    return rows
        .map((r) => PomodoroStudyRecord.fromJson(
            jsonDecode(r['snapshot'] as String) as Map<String, dynamic>))
        .toList();
  }

  Future<void> acknowledgePomodoroStudy(
      String owner, PomodoroStudyRecord record) async {
    if (owner.isEmpty) throw ArgumentError('Owner is required');
    await (await _readyDatabase()).update('local_pomodoro_study',
        {'uploaded_snapshot': jsonEncode(record.toJson())},
        where: 'owner_scope=? AND record_key=?',
        whereArgs: [owner, record.key]);
  }

  DatabaseFactory _defaultDatabaseFactory() {
    if (Platform.isWindows || Platform.isLinux) {
      sqfliteFfiInit();
      return databaseFactoryFfi;
    }
    if (Platform.isAndroid ||
        Platform.isIOS ||
        Platform.isMacOS ||
        Platform.operatingSystem == 'ohos') {
      return mobile_sqlite.databaseFactory;
    }
    throw UnsupportedError(
        'Offline SQLite is not configured for this platform.');
  }

  Future<String> _defaultDatabasePath() async {
    if (Platform.isWindows || Platform.isLinux) {
      final directory = await getApplicationSupportDirectory();
      await directory.create(recursive: true);
      return '${directory.path}${Platform.pathSeparator}innocence_local.db';
    }
    final directory = await mobile_sqlite.getDatabasesPath();
    return '$directory${Platform.pathSeparator}innocence_local.db';
  }

  static Future<void> _createSummaryTable(DatabaseExecutor db) =>
      db.execute('''CREATE TABLE IF NOT EXISTS online_summary (
        owner_scope TEXT NOT NULL,
        kind TEXT NOT NULL,
        item_count INTEGER NOT NULL,
        secondary INTEGER NOT NULL,
        saved_ms INTEGER NOT NULL,
        PRIMARY KEY(owner_scope, kind)
      )''');

  Future<void> writeSummary(String owner, SummaryPreview preview) async {
    if (owner.isEmpty || !preview.validAt(DateTime.now())) return;
    await (await _readyDatabase()).insert('online_summary', {
      'owner_scope': owner,
      'kind': preview.kind.name,
      'item_count': preview.count,
      'secondary': preview.secondary,
      'saved_ms': preview.savedAt.millisecondsSinceEpoch,
    }, conflictAlgorithm: ConflictAlgorithm.replace);
  }

  Future<SummaryPreview?> readSummary(String owner, SummaryKind kind) async {
    final rows = await (await _readyDatabase()).query('online_summary',
        where: 'owner_scope = ? AND kind = ?', whereArgs: [owner, kind.name]);
    if (rows.isEmpty) return null;
    final row = rows.single;
    if (row['saved_ms'] is! int || row['item_count'] is! int ||
        row['secondary'] is! int) {
      return null;
    }
    final savedMs = row['saved_ms'] as int;
    if (savedMs <= 0 || savedMs > DateTime.now().millisecondsSinceEpoch) return null;
    final preview = SummaryPreview(kind, row['item_count'] as int,
        row['secondary'] as int, DateTime.fromMillisecondsSinceEpoch(savedMs));
    return preview.validAt(DateTime.now()) ? preview : null;
  }

  Future<void> clearSummaries(String owner, [SummaryKind? kind]) async {
    await (await _readyDatabase()).delete('online_summary',
        where: kind == null ? 'owner_scope = ?' : 'owner_scope = ? AND kind = ?',
        whereArgs: [owner, if (kind != null) kind.name]);
  }

  static Future<void> _createOnlinePlans(DatabaseExecutor db) =>
      db.execute('''CREATE TABLE IF NOT EXISTS online_daily_snapshot (
        owner_scope TEXT NOT NULL,
        plan_date TEXT NOT NULL,
        kind TEXT NOT NULL,
        revision INTEGER NOT NULL,
        payload TEXT NOT NULL,
        PRIMARY KEY(owner_scope, plan_date, kind)
      )''');

  Future<void> writeOnlinePlan(String owner, TodayPlan plan,
      {bool draft = false}) async {
    final db = await _readyDatabase();
    final payload = jsonEncode({
      'planDate': plan.planDate,
      'dayRevision': plan.dayRevision,
      'planName': plan.planName,
      'items': [
        for (final item in plan.items)
          {...item.toSaveJson(), 'id': item.id, 'sortOrder': item.sortOrder}
      ]
    });
    await db.transaction((txn) async {
      if (!draft) {
        await txn.delete('online_daily_snapshot',
            where: "owner_scope = ? AND kind = 'cache' AND plan_date < ?",
            whereArgs: [owner, plan.planDate]);
        final rows = await txn.query('online_daily_snapshot',
            columns: ['revision'],
            where: "owner_scope = ? AND kind = 'cache' AND plan_date = ?",
            whereArgs: [owner, plan.planDate]);
        if (rows.isNotEmpty &&
            (rows.first['revision'] as int) > plan.dayRevision) {
          return;
        }
      }
      await txn.insert(
          'online_daily_snapshot',
          {
            'owner_scope': owner,
            'plan_date': plan.planDate,
            'kind': draft ? 'draft' : 'cache',
            'revision': plan.dayRevision,
            'payload': payload
          },
          conflictAlgorithm: ConflictAlgorithm.replace);
    });
  }

  Future<TodayPlan?> readOnlinePlan(String owner, String date,
      {bool draft = false}) async {
    final rows = await (await _readyDatabase()).query('online_daily_snapshot',
        where: 'owner_scope = ? AND plan_date = ? AND kind = ?',
        whereArgs: [owner, date, draft ? 'draft' : 'cache']);
    if (rows.isEmpty) return null;
    final data =
        jsonDecode(rows.first['payload'] as String) as Map<String, dynamic>;
    if (data['planDate'] != date ||
        data['dayRevision'] != rows.first['revision'] ||
        data['items'] is! List) {
      throw const FormatException('Invalid local plan');
    }
    return TodayPlan.fromJson(data);
  }

  Future<void> clearOnlineDraft(String owner, String date) async {
    await (await _readyDatabase()).delete('online_daily_snapshot',
        where: "owner_scope = ? AND plan_date = ? AND kind = 'draft'",
        whereArgs: [owner, date]);
  }

  Future<void> clearOnlinePlans(String owner) async {
    await (await _readyDatabase()).delete('online_daily_snapshot',
        where: 'owner_scope = ?', whereArgs: [owner]);
  }

  static Future<void> _createOnlineCompletionTable(DatabaseExecutor db) =>
      db.execute('''CREATE TABLE IF NOT EXISTS online_plan_completion (
        sequence INTEGER PRIMARY KEY AUTOINCREMENT,
        owner_scope TEXT NOT NULL,
        operation_id TEXT NOT NULL,
        payload TEXT NOT NULL,
        UNIQUE(owner_scope, operation_id)
      )''');

  Future<void> enqueueCompletion(String owner, PlanCompletion operation) async {
    await (await _readyDatabase()).insert('online_plan_completion', {
      'owner_scope': owner,
      'operation_id': operation.id,
      'payload': jsonEncode(operation.toJson()),
    });
  }

  Future<List<PlanCompletion>> pendingCompletions(String owner) async {
    final rows = await (await _readyDatabase()).query('online_plan_completion',
        columns: ['payload'],
        where: 'owner_scope = ?',
        whereArgs: [owner],
        orderBy: 'sequence');
    return rows
        .map((row) => PlanCompletion.fromJson(
            jsonDecode(row['payload'] as String) as Map<String, dynamic>))
        .toList();
  }

  Future<void> removeCompletion(String owner, String id) async {
    await (await _readyDatabase()).delete('online_plan_completion',
        where: 'owner_scope = ? AND operation_id = ?', whereArgs: [owner, id]);
  }

  Future<void> clearCompletions(String owner) async {
    await (await _readyDatabase()).delete('online_plan_completion',
        where: 'owner_scope = ?', whereArgs: [owner]);
  }

  static Future<void> _createSchema(Database database) async {
    await _createSummaryTable(database);
    await _createOnlinePlans(database);
    await _createOnlineCompletionTable(database);
    await _createPomodoroTable(database);
    await _createPomodoroStudyTable(database);
    await _createAssistantTables(database);
    final statements = <String>[
      '''CREATE TABLE local_profile (
        local_profile_id TEXT PRIMARY KEY,
        nickname TEXT NOT NULL,
        timezone TEXT NOT NULL,
        created_at TEXT NOT NULL,
        updated_at TEXT NOT NULL
      )''',
      '''CREATE TABLE local_daily_plan (
        owner_scope TEXT NOT NULL,
        plan_date TEXT NOT NULL,
        plan_name TEXT NOT NULL,
        updated_at TEXT NOT NULL,
        dirty INTEGER NOT NULL DEFAULT 1,
        template_applied INTEGER NOT NULL DEFAULT 0,
        PRIMARY KEY (owner_scope, plan_date)
      )''',
      '''CREATE TABLE local_daily_plan_item (
        owner_scope TEXT NOT NULL,
        plan_date TEXT NOT NULL,
        item_id INTEGER NOT NULL,
        title TEXT NOT NULL,
        completed INTEGER NOT NULL DEFAULT 0,
        planned_minutes INTEGER NOT NULL DEFAULT 0,
        actual_minutes INTEGER NOT NULL DEFAULT 0,
        start_slot INTEGER,
        end_slot INTEGER,
        sort_order INTEGER NOT NULL DEFAULT 0,
        PRIMARY KEY (owner_scope, plan_date, item_id),
        FOREIGN KEY (owner_scope, plan_date)
          REFERENCES local_daily_plan(owner_scope, plan_date) ON DELETE CASCADE
      )''',
      '''CREATE TABLE local_day_template (
        owner_scope TEXT NOT NULL,
        template_id TEXT NOT NULL,
        template_name TEXT NOT NULL,
        source_plan_name TEXT NOT NULL DEFAULT 'Today',
        created_at TEXT NOT NULL,
        updated_at TEXT NOT NULL,
        dirty INTEGER NOT NULL DEFAULT 1,
        PRIMARY KEY (owner_scope, template_id)
      )''',
      '''CREATE TABLE local_day_template_item (
        owner_scope TEXT NOT NULL,
        template_id TEXT NOT NULL,
        item_id INTEGER NOT NULL,
        title TEXT NOT NULL,
        planned_minutes INTEGER NOT NULL DEFAULT 0,
        start_slot INTEGER,
        end_slot INTEGER,
        sort_order INTEGER NOT NULL DEFAULT 0,
        PRIMARY KEY (owner_scope, template_id, item_id),
        FOREIGN KEY (owner_scope, template_id)
          REFERENCES local_day_template(owner_scope, template_id) ON DELETE CASCADE
      )''',
      '''CREATE TABLE local_annual_segment (
        owner_scope TEXT NOT NULL,
        segment_id TEXT NOT NULL,
        client_entity_id TEXT NOT NULL,
        year INTEGER NOT NULL,
        start_month INTEGER NOT NULL,
        end_month INTEGER NOT NULL,
        title TEXT NOT NULL,
        color_key TEXT NOT NULL DEFAULT 'accent',
        sort_order INTEGER NOT NULL DEFAULT 0,
        note TEXT NOT NULL DEFAULT '',
        progress_percent INTEGER NOT NULL DEFAULT 0,
        revision INTEGER NOT NULL DEFAULT 0,
        updated_at TEXT NOT NULL,
        dirty INTEGER NOT NULL DEFAULT 1,
        PRIMARY KEY (owner_scope, segment_id)
      )''',
      '''CREATE TABLE local_annual_segment_subtask (
        owner_scope TEXT NOT NULL,
        segment_id TEXT NOT NULL,
        subtask_id TEXT NOT NULL,
        title TEXT NOT NULL,
        detail TEXT NOT NULL DEFAULT '',
        completed INTEGER NOT NULL DEFAULT 0,
        sort_order INTEGER NOT NULL DEFAULT 0,
        PRIMARY KEY (owner_scope, segment_id, subtask_id),
        FOREIGN KEY (owner_scope, segment_id)
          REFERENCES local_annual_segment(owner_scope, segment_id) ON DELETE CASCADE
      )''',
      '''CREATE TABLE local_focus_session (
        owner_scope TEXT NOT NULL,
        session_id INTEGER NOT NULL,
        active INTEGER NOT NULL DEFAULT 0,
        paused INTEGER NOT NULL DEFAULT 0,
        task_name TEXT NOT NULL DEFAULT '',
        stage_name TEXT NOT NULL DEFAULT 'idle',
        start_time TEXT NOT NULL,
        planned_end_time TEXT NOT NULL,
        actual_end_time TEXT NOT NULL DEFAULT '',
        planned_minutes INTEGER NOT NULL DEFAULT 0,
        bind_pomodoro INTEGER NOT NULL DEFAULT 0,
        pomodoro_study_minutes INTEGER NOT NULL DEFAULT 0,
        pomodoro_break_minutes INTEGER NOT NULL DEFAULT 0,
        pomodoro_elapsed_offset_seconds INTEGER NOT NULL DEFAULT 0,
        pomodoro_completed_base_count INTEGER NOT NULL DEFAULT 0,
        current_cycle_no INTEGER NOT NULL DEFAULT 0,
        completed_pomodoro_count INTEGER NOT NULL DEFAULT 0,
        elapsed_seconds INTEGER NOT NULL DEFAULT 0,
        remaining_seconds INTEGER NOT NULL DEFAULT 0,
        updated_at TEXT NOT NULL,
        dirty INTEGER NOT NULL DEFAULT 1,
        PRIMARY KEY (owner_scope, session_id)
      )''',
      '''CREATE TABLE local_focus_event (
        owner_scope TEXT NOT NULL,
        event_id TEXT NOT NULL,
        session_id INTEGER NOT NULL,
        event_type TEXT NOT NULL,
        occurred_at TEXT NOT NULL,
        payload_json TEXT NOT NULL DEFAULT '{}',
        PRIMARY KEY (owner_scope, event_id)
      )''',
      '''CREATE TABLE local_memo (
        owner_scope TEXT NOT NULL,
        memo_id INTEGER NOT NULL,
        title TEXT NOT NULL DEFAULT '',
        content TEXT NOT NULL DEFAULT '',
        updated_at TEXT NOT NULL,
        dirty INTEGER NOT NULL DEFAULT 1,
        PRIMARY KEY (owner_scope, memo_id)
      )''',
      '''CREATE TABLE local_memo_item (
        owner_scope TEXT NOT NULL,
        memo_id INTEGER NOT NULL,
        item_id INTEGER NOT NULL,
        item_text TEXT NOT NULL,
        checked INTEGER NOT NULL DEFAULT 0,
        sort_no INTEGER NOT NULL DEFAULT 0,
        PRIMARY KEY (owner_scope, memo_id, item_id),
        FOREIGN KEY (owner_scope, memo_id)
          REFERENCES local_memo(owner_scope, memo_id) ON DELETE CASCADE
      )''',
      '''CREATE TABLE local_checkin_intent (
        owner_scope TEXT NOT NULL,
        intent_id TEXT NOT NULL,
        plan_date TEXT NOT NULL,
        created_at TEXT NOT NULL,
        status TEXT NOT NULL DEFAULT 'pending',
        PRIMARY KEY (owner_scope, intent_id)
      )''',
      '''CREATE UNIQUE INDEX idx_local_checkin_owner_date
        ON local_checkin_intent(owner_scope, plan_date)''',
      '''CREATE TABLE sync_outbox (
        operation_id TEXT PRIMARY KEY,
        owner_scope TEXT NOT NULL,
        aggregate_type TEXT NOT NULL,
        aggregate_id TEXT NOT NULL,
        operation_type TEXT NOT NULL,
        payload_json TEXT NOT NULL,
        client_version INTEGER NOT NULL DEFAULT 1,
        created_at TEXT NOT NULL,
        status TEXT NOT NULL DEFAULT 'pending',
        retry_count INTEGER NOT NULL DEFAULT 0,
        last_error TEXT NOT NULL DEFAULT '',
        idempotency_key TEXT NOT NULL UNIQUE
      )''',
      '''CREATE INDEX idx_sync_outbox_owner_status
        ON sync_outbox(owner_scope, status, created_at)''',
      '''CREATE TABLE sync_binding (
        local_profile_id TEXT NOT NULL,
        server_user_id INTEGER NOT NULL,
        aggregate_type TEXT NOT NULL,
        local_aggregate_id TEXT NOT NULL,
        server_aggregate_id TEXT NOT NULL,
        synced_at TEXT NOT NULL,
        PRIMARY KEY (local_profile_id, aggregate_type, local_aggregate_id)
      )''',
    ];
    // onCreate already runs in a transaction. Submit the ordered DDL in one
    // platform call and let the outer transaction roll back on any error.
    final batch = database.batch();
    for (final statement in statements) {
      batch.execute(statement);
    }
    await batch.commit(noResult: true);
    await _createLocalWidgetSettingTable(database);
  }

  static Future<void> _createLocalWidgetSettingTable(
    DatabaseExecutor database,
  ) {
    return database.execute(
      '''CREATE TABLE IF NOT EXISTS local_widget_setting (
        owner_scope TEXT PRIMARY KEY,
        auto_start INTEGER NOT NULL DEFAULT 0,
        always_on_top INTEGER NOT NULL DEFAULT 0,
        show_plan INTEGER NOT NULL DEFAULT 1,
        show_timer INTEGER NOT NULL DEFAULT 1,
        show_memo INTEGER NOT NULL DEFAULT 1,
        updated_at TEXT NOT NULL
      )''',
    );
  }

  static Future<void> _createLocalAnnualSubtaskTable(
    DatabaseExecutor database,
  ) {
    return database.execute(
      '''CREATE TABLE IF NOT EXISTS local_annual_segment_subtask (
        owner_scope TEXT NOT NULL,
        segment_id TEXT NOT NULL,
        subtask_id TEXT NOT NULL,
        title TEXT NOT NULL,
        detail TEXT NOT NULL DEFAULT '',
        completed INTEGER NOT NULL DEFAULT 0,
        sort_order INTEGER NOT NULL DEFAULT 0,
        PRIMARY KEY (owner_scope, segment_id, subtask_id),
        FOREIGN KEY (owner_scope, segment_id)
          REFERENCES local_annual_segment(owner_scope, segment_id) ON DELETE CASCADE
      )''',
    );
  }

  static Future<void> _createLocalAnnualSegmentTable(
    DatabaseExecutor database,
  ) {
    return database.execute(
      '''CREATE TABLE IF NOT EXISTS local_annual_segment (
        owner_scope TEXT NOT NULL,
        segment_id TEXT NOT NULL,
        client_entity_id TEXT NOT NULL,
        year INTEGER NOT NULL,
        start_month INTEGER NOT NULL,
        end_month INTEGER NOT NULL,
        title TEXT NOT NULL,
        color_key TEXT NOT NULL DEFAULT 'accent',
        sort_order INTEGER NOT NULL DEFAULT 0,
        note TEXT NOT NULL DEFAULT '',
        progress_percent INTEGER NOT NULL DEFAULT 0,
        revision INTEGER NOT NULL DEFAULT 0,
        updated_at TEXT NOT NULL,
        dirty INTEGER NOT NULL DEFAULT 1,
        PRIMARY KEY (owner_scope, segment_id)
      )''',
    );
  }

  static LocalProfile _profileFromRow(Map<String, Object?> row) {
    return LocalProfile(
      localProfileId: '${row['local_profile_id']}',
      nickname: '${row['nickname']}',
      timezone: '${row['timezone']}',
      createdAt: DateTime.parse('${row['created_at']}'),
      updatedAt: DateTime.parse('${row['updated_at']}'),
    );
  }

  static Future<MemoCardModel> _loadMemoFromRow(
    DatabaseExecutor database,
    String ownerScope,
    Map<String, Object?> row,
  ) async {
    final memoId = row['memo_id'] as int;
    final itemRows = await database.query(
      'local_memo_item',
      where: 'owner_scope = ? AND memo_id = ?',
      whereArgs: [ownerScope, memoId],
      orderBy: 'sort_no ASC, item_id ASC',
    );
    return MemoCardModel.fromJson({
      'memoId': memoId,
      'title': row['title'],
      'content': row['content'],
      'updateTime': row['updated_at'],
      'totalItemCount': itemRows.length,
      'checkedItemCount': itemRows.where((item) => item['checked'] == 1).length,
      'checkItems': itemRows
          .map(
            (item) => {
              'id': item['item_id'],
              'itemText': item['item_text'],
              'checked': item['checked'],
              'sortNo': item['sort_no'],
            },
          )
          .toList(),
    });
  }

  static Future<int> _nextMemoId(
    DatabaseExecutor database,
    String ownerScope,
  ) async {
    final rows = await database.rawQuery(
      'SELECT COALESCE(MAX(memo_id), 0) + 1 AS next_id '
      'FROM local_memo WHERE owner_scope = ?',
      [ownerScope],
    );
    return rows.first['next_id'] as int;
  }

  static Future<int> _nextDayTemplateId(
    DatabaseExecutor database,
    String ownerScope,
  ) async {
    final rows = await database.rawQuery(
      'SELECT COALESCE(MAX(CAST(template_id AS INTEGER)), 0) + 1 AS next_id '
      'FROM local_day_template WHERE owner_scope = ?',
      [ownerScope],
    );
    return rows.first['next_id'] as int;
  }

  static Future<int> _nextFocusSessionId(
    DatabaseExecutor database,
    String ownerScope,
  ) async {
    final rows = await database.rawQuery(
      'SELECT COALESCE(MAX(session_id), 0) + 1 AS next_id '
      'FROM local_focus_session WHERE owner_scope = ?',
      [ownerScope],
    );
    return rows.first['next_id'] as int;
  }

  static Future<void> _enqueue(
    DatabaseExecutor database, {
    required String ownerScope,
    required String aggregateType,
    required String aggregateId,
    required String operationType,
    required Map<String, dynamic> payload,
    required String createdAt,
  }) async {
    final operationId = _uuidV4();
    final previousVersions = aggregateType == 'focus_session'
        ? await database.rawQuery(
            'SELECT COALESCE(MAX(client_version), 0) AS version FROM sync_outbox WHERE owner_scope = ? AND aggregate_type = ? AND aggregate_id = ?',
            [ownerScope, aggregateType, aggregateId])
        : null;
    final version = previousVersions == null
        ? 1
        : (previousVersions.first['version'] as int) + 1;
    await database.insert('sync_outbox', {
      'operation_id': operationId,
      'owner_scope': ownerScope,
      'aggregate_type': aggregateType,
      'aggregate_id': aggregateId,
      'operation_type': operationType,
      'payload_json': jsonEncode(payload),
      'client_version': version,
      'created_at': createdAt,
      'status': 'pending',
      'retry_count': 0,
      'last_error': '',
      'idempotency_key': operationId,
    });
  }

  static Future<void> _clearDirtyWhenFullySynced(
    DatabaseExecutor database,
    String ownerScope,
    String aggregateType,
    String aggregateId,
  ) async {
    final pendingRows = await database.rawQuery(
      '''SELECT COUNT(*) AS count FROM sync_outbox
      WHERE owner_scope = ?
        AND aggregate_type = ?
        AND aggregate_id = ?
        AND status = 'pending' ''',
      [ownerScope, aggregateType, aggregateId],
    );
    if ((pendingRows.first['count'] as int? ?? 0) > 0) {
      return;
    }
    switch (aggregateType) {
      case 'daily_plan':
        await database.update(
          'local_daily_plan',
          {'dirty': 0},
          where: 'owner_scope = ? AND plan_date = ?',
          whereArgs: [ownerScope, aggregateId],
        );
      case 'day_template':
        await database.update(
          'local_day_template',
          {'dirty': 0},
          where: 'owner_scope = ? AND template_id = ?',
          whereArgs: [ownerScope, aggregateId],
        );
      case 'annual_segment':
        await database.update(
          'local_annual_segment',
          {'dirty': 0},
          where: 'owner_scope = ? AND segment_id = ?',
          whereArgs: [ownerScope, aggregateId],
        );
      case 'focus_session':
        await database.update(
          'local_focus_session',
          {'dirty': 0},
          where: 'owner_scope = ? AND session_id = ?',
          whereArgs: [ownerScope, aggregateId],
        );
      case 'memo':
        await database.update(
          'local_memo',
          {'dirty': 0},
          where: 'owner_scope = ? AND memo_id = ?',
          whereArgs: [ownerScope, aggregateId],
        );
      case 'checkin_intent':
        await database.update(
          'local_checkin_intent',
          {'status': 'synced'},
          where: 'owner_scope = ? AND plan_date = ?',
          whereArgs: [ownerScope, aggregateId],
        );
    }
  }

  static int _localFocusDurationMinutes(
    Map<String, Object?> row,
    DateTime now,
  ) {
    if (row['bind_pomodoro'] == 2) return 0;
    final storedElapsed = row['elapsed_seconds'] as int? ?? 0;
    if (row['paused'] == 1 || row['active'] == 0) {
      return storedElapsed ~/ 60;
    }
    final updatedAt = DateTime.tryParse('${row['updated_at']}');
    if (storedElapsed > 0 && updatedAt != null) {
      final remaining = row['remaining_seconds'] as int? ?? 0;
      final delta = now.difference(updatedAt).inSeconds.clamp(0, remaining);
      return (storedElapsed + delta) ~/ 60;
    }
    final start = DateTime.tryParse('${row['start_time']}');
    final plannedEnd = DateTime.tryParse('${row['planned_end_time']}');
    final actualText = '${row['actual_end_time'] ?? ''}';
    final actualEnd = actualText.isEmpty ? null : DateTime.tryParse(actualText);
    if (start == null) {
      return 0;
    }
    var end = actualEnd ?? now;
    if (plannedEnd != null && end.isAfter(plannedEnd)) {
      end = plannedEnd;
    }
    if (!end.isAfter(start)) {
      return 0;
    }
    return end.difference(start).inMinutes;
  }

  static int _localPomodoroCount(
    Map<String, Object?> row,
    int durationMinutes,
  ) {
    final stored = row['completed_pomodoro_count'] as int? ?? 0;
    if (stored > 0 ||
        row['bind_pomodoro'] != 1 ||
        (row['pomodoro_elapsed_offset_seconds'] as int? ?? 0) > 0) {
      return stored;
    }
    final study = row['pomodoro_study_minutes'] as int? ?? 0;
    final rest = row['pomodoro_break_minutes'] as int? ?? 0;
    final cycle = study + rest;
    return cycle <= 0 ? 0 : durationMinutes ~/ cycle;
  }

  static String _uuidV4() {
    final random = Random.secure();
    final bytes = List<int>.generate(16, (_) => random.nextInt(256));
    bytes[6] = (bytes[6] & 0x0f) | 0x40;
    bytes[8] = (bytes[8] & 0x3f) | 0x80;
    final value =
        bytes.map((byte) => byte.toRadixString(16).padLeft(2, '0')).join();
    return '${value.substring(0, 8)}-${value.substring(8, 12)}-'
        '${value.substring(12, 16)}-${value.substring(16, 20)}-'
        '${value.substring(20)}';
  }

  static String _formatDate(DateTime value) {
    final year = value.year.toString().padLeft(4, '0');
    final month = value.month.toString().padLeft(2, '0');
    final day = value.day.toString().padLeft(2, '0');
    return '$year-$month-$day';
  }
}

class _LocalFocusProgress {
  const _LocalFocusProgress({
    required this.paused,
    required this.elapsedSeconds,
    required this.remainingSeconds,
  });

  final bool paused;
  final int elapsedSeconds;
  final int remainingSeconds;

  _LocalFocusProgress copyWith({bool? paused}) {
    return _LocalFocusProgress(
      paused: paused ?? this.paused,
      elapsedSeconds: elapsedSeconds,
      remainingSeconds: remainingSeconds,
    );
  }
}
