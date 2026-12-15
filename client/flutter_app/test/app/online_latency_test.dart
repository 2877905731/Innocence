import 'dart:async';
import 'dart:io';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:innocence_flutter/core/platform/focus_notice_bridge.dart';
import 'package:innocence_flutter/features/focus/domain/models/pomodoro_timer.dart';
import 'package:innocence_flutter/core/local/summary_preview.dart';
import 'package:innocence_flutter/features/home/presentation/pages/summary_page.dart';
import 'package:innocence_flutter/features/plans/domain/models/plan_completion.dart';
import 'package:innocence_flutter/features/plans/domain/models/today_plan.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:sqflite_common_ffi/sqflite_ffi.dart';
import 'package:innocence_flutter/app/app_language.dart';
import 'package:innocence_flutter/app/session_controller.dart';
import 'package:innocence_flutter/core/local/offline_store.dart';
import 'package:innocence_flutter/core/network/api_client.dart';
import 'package:innocence_flutter/core/network/api_exception.dart';
import 'package:innocence_flutter/features/auth/data/auth_api.dart';
import 'package:innocence_flutter/features/auth/data/auth_local_storage.dart';
import 'package:innocence_flutter/features/auth/domain/models/app_session.dart';
import 'package:innocence_flutter/features/checkin/data/check_in_api.dart';
import 'package:innocence_flutter/features/focus/data/focus_session_api.dart';
import 'package:innocence_flutter/features/friends/data/friend_api.dart';
import 'package:innocence_flutter/features/memos/data/memo_api.dart';
import 'package:innocence_flutter/features/notifications/data/notification_api.dart';
import 'package:innocence_flutter/features/plans/data/study_plan_api.dart';
import 'package:innocence_flutter/features/settings/data/settings_api.dart';
import 'package:innocence_flutter/features/stats/data/stats_api.dart';
import 'package:innocence_flutter/features/sync/data/offline_sync_api.dart';
import 'package:innocence_flutter/features/team/data/team_api.dart';

const _completion = 'PUT plans/today/items/1/completion';

/// Gates allow deterministic reordering without timing assertions or external traffic.
class _LiveControls extends FocusNoticeBridge {
  Future<void> Function(MethodCall)? dispatch;

  @override
  void setTimerControlHandler(Future<void> Function(MethodCall)? handler) {
    dispatch = handler;
  }
}

class _Api extends ApiClient {
  _Api({super.baseUrl}) : super(offlineOnly: true);
  bool active = false, paused = false;
  final commands = <String, Map<String, dynamic>?>{};
  final calls = <String>[];
  final gates = <String, Completer<void>>{};
  final failures = <String, int>{};
  int owner = 7;
  int previewOwner = 7;
  bool inTeam = true;
  bool missingStats = false;
  List<Map<String, dynamic>> archives = [];
  bool missing = false, checked = false, second = false, conflict = false;
  int revision = 0;
  final writes = <Map<String, dynamic>>[];

  Completer<void> hold(String key) => gates[key] = Completer<void>();
  Future<void> _begin(String key) async {
    calls.add(key);
    await gates[key]?.future;
    if (failures[key] case final status?) {
      throw ApiException('rejected',
          statusCode: status, code: status == 404 ? 4004 : null);
    }
  }

  Map<String, dynamic> plan(bool done) => {
        'planDate': '2026-12-13',
        'dayRevision': revision,
        'items': [
          {'id': 1, 'title': 'sample', 'completed': done, 'plannedMinutes': 15},
          {'id': 2, 'title': 'other', 'completed': second, 'plannedMinutes': 10}
        ]
      };

  @override
  Future<dynamic> get(String path,
      {Map<String, String> headers = const {}}) async {
    final id = owner;
    final done = checked;
    final snapshot = plan(done);
    await _begin(path);
    switch (path) {
      case 'settings/profile':
        return {
          'accountSetting': {'userId': id}
        };
      case 'account/profile':
        return {'userId': id};
      case 'plans/today':
        return snapshot;
      case 'focus/session/current':
        return {
          'active': active,
          'paused': paused,
          'sessionId': active ? 17 : 0,
          'remainingSeconds': active ? 1200 : 0
        };
      case 'plans/today?date=2026-12-13':
        return {
          'planDate': '2026-12-13',
          'dayRevision': 2,
          'items': [
            {
              'id': 3,
              'title': 'sample',
              'completed': false,
              'plannedMinutes': 15
            }
          ]
        };
      case 'plans/day-templates':
        return archives;
      case 'team/current':
        return inTeam
            ? {
                'teamId': 4,
                'inTeam': true,
                'members': [
                  {'userId': id}
                ],
                'memberLimit': 5,
                'inviteCode': 'private'
              }
            : {'inTeam': false};
      case 'team/chat?limit=50':
        return {'teamId': 4};
      case 'memos/widget-summary':
        return {
          'totalCount': 4,
          'list': [
            {'memoId': 1, 'title': 'private'}
          ]
        };
      case 'memos?pageNo=1&pageSize=20':
        return [
          {'memoId': 2, 'title': 'fresh'}
        ];
      case 'check-in/today':
        return {'canCheckInToday': done};
      case 'stats/overview?days=7':
        return {
          'rangeDays': 7,
          'activePlanDays': id,
          if (!missingStats) 'totalStudyDurationMinutes': 48,
          'totalPomodoroCompleted': 1
        };
      case 'stats/overview?days=30':
        return {
          'rangeDays': 30,
          'activePlanDays': 19,
          'totalStudyDurationMinutes': 180,
          'totalPomodoroCompleted': 3
        };
      case 'stats/overview?days=0':
        return {
          'rangeDays': 0,
          'activePlanDays': 39,
          'totalStudyDurationMinutes': 780,
          'totalPomodoroCompleted': 15,
          'totalCheckInDays': 8,
          'totalFailedCheckInAttempts': 0,
          'planCompletionRate': 50,
          'checkInSuccessRate': 21,
          if (!missingStats) 'trend': [],
          'failures': [],
          'teammates': [],
        };
      default:
        return <String, dynamic>{};
    }
  }

  @override
  Future<dynamic> put(String path,
      {Map<String, dynamic>? body,
      Map<String, String> headers = const {}}) async {
    writes.add(body!);
    await _begin('PUT $path');
    if (missing) return <String, dynamic>{};
    if (path == 'plans/today') {
      if (body['baseRevision'] != revision) {
        throw const ApiException('Stale plan', code: 4101, statusCode: 400);
      }
      return {
        ...body,
        'dayRevision': ++revision,
        'items': [
          for (final item in (body['items'] as List).indexed)
            {...(item.$2 as Map<String, dynamic>), 'id': item.$1 + 1}
        ]
      };
    }
    if (!conflict) {
      if (body['clientEntityId'] == '1') {
        checked = body['completed'] as bool;
      } else {
        second = body['completed'] as bool;
      }
    }
    return {
      'operationId': body['operationId'],
      'outcome': conflict ? 'conflict' : 'applied',
      'appliedRevision': ++revision,
      'plan': plan(checked)
    };
  }

  @override
  Future<dynamic> post(String path,
      {Map<String, dynamic>? body,
      Map<String, String> headers = const {}}) async {
    if (path.startsWith('focus/')) commands[path] = body;
    await _begin('POST $path');
    if (path == 'sync/import-preview') {
      return {
        'targetUserId': previewOwner,
        'targetUserNo': 'fixture',
        'pendingOperationCount': 1,
      };
    }
    if (path == 'auth/login/password') {
      return {
        'accessToken': 'fixture',
        'userInfo': {'userId': owner},
        'deviceType': 'android',
        'deviceSlot': 'mobile',
        'deviceId': 'fixture'
      };
    }
    if (path == 'check-in/submit') {
      return {
        'success': true,
        'message': 'confirmed',
        'status': {'checkedInToday': true}
      };
    }
    if (missing) return <String, dynamic>{};
    active = path != 'focus/session/finish';
    paused = path == 'focus/session/pause';
    return {
      'active': active,
      'paused': paused,
      'sessionId': 17,
      'remainingSeconds': 1200
    };
  }
}

class _AwaitableStore extends OfflineStore {
  Completer<void>? pomodoroLoad;
  @override
  Future<PomodoroTimer> loadPomodoro(String owner) async {
    if (pomodoroLoad != null) await pomodoroLoad!.future;
    return super.loadPomodoro(owner);
  }

  bool failInsert = false;
  @override
  Future<void> enqueueCompletion(String owner, PlanCompletion operation) async {
    if (failInsert) throw StateError('disk unavailable');
    await super.enqueueCompletion(owner, operation);
  }

  _AwaitableStore([String path = inMemoryDatabasePath])
      : super(
            databaseFactory: databaseFactoryFfi,
            databasePathProvider: () async => path);
  Future<void>? _closing;
  @override
  Future<void> close() => _closing ??= super.close();
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  setUpAll(sqfliteFfiInit);
  late SessionController session;
  late _AwaitableStore store;
  late _Api api;
  late SharedPreferences prefs;
  late AuthLocalStorage local;
  late String scope;
  late _LiveControls controls;
  SessionController createSession({bool realtime = false}) => SessionController(
      focusNoticeBridge: controls = _LiveControls(),
      enableHomeSync: realtime,
      authApi: AuthApi(apiClient: api),
      localStorage: local,
      languageController: AppLanguageController(prefs),
      offlineStore: store,
      offlineSyncApi: OfflineSyncApi(apiClient: api),
      studyPlanApi: StudyPlanApi(apiClient: api),
      focusSessionApi: FocusSessionApi(apiClient: api),
      checkInApi: CheckInApi(apiClient: api),
      statsApi: StatsApi(apiClient: api),
      teamApi: TeamApi(apiClient: api),
      friendApi: FriendApi(apiClient: api),
      memoApi: MemoApi(apiClient: api),
      notificationApi: NotificationApi(apiClient: api),
      settingsApi: SettingsApi(apiClient: api),
      restoreOfflineOnStartup: false,
      offlineOnlyBuild: false);
  setUp(() async {
    api = _Api();
    store = _AwaitableStore();
    await store.initialize();
    SharedPreferences.setMockInitialValues({});
    prefs = await SharedPreferences.getInstance();
    local = AuthLocalStorage(prefs);
    await local.saveSession(const AppSession(
        accessToken: 'isolated-fixture-token',
        tokenType: 'Bearer',
        userId: 7,
        deviceType: 'harmonyos',
        deviceSlot: 'tablet',
        deviceId: 'isolated-fixture'));

    scope = StudyPlanApi(apiClient: api).completionOwner(local.readSession()!);
    session = createSession();
  });

  Future<void> until(bool Function() ready) async {
    for (int i = 0; i < 400 && !ready(); i++) {
      await Future<void>.delayed(const Duration(milliseconds: 5));
    }
    expect(ready(), isTrue, reason: api.calls.join(', '));
  }

  tearDown(() async {
    await session.chat.flushDraft();
    await until(() => !session.pomodoro.busy);
    session.dispose();
    await store.close();
  });

  test('today archive view shares pending reads and drops results on logout',
      () async {
    const path = 'plans/day-templates';
    final gate = api.hold(path);
    api.archives = [
      {'id': 1, 'templateName': 'Weekday', 'items': api.plan(true)['items']}
    ];
    await session.initialize();
    await until(() => api.calls.contains(path));
    final read = session.loadTodayArchives;
    final pending = read();
    gate.complete();
    final archive = (await pending).single;
    expect(api.calls.where((key) => key == path), hasLength(1));
    expect(archive.draftFor(session.todayPlan)!.completedCount, 0);
    expect(api.writes, isEmpty);
    final stale = api.hold(path);
    final lateRead = read();
    await session.logout();
    stale.complete();
    await expectLater(lateRead, throwsStateError);
    await expectLater(read(), throwsStateError);
    expect(session.weeklyTemplates, isEmpty);
    expect(api.writes, isEmpty);
  });

  for (final status in [401, 403]) {
    test('today archive read denied with $status does not write the day',
        () async {
      const path = 'plans/day-templates';
      await session.initialize();
      await until(() => api.calls.contains(path));
      api.failures[path] = status;
      final day = session.todayPlan;
      await expectLater(
          session.loadTodayArchives(),
          throwsA(isA<ApiException>()
              .having((e) => e.statusCode, 'status', status)));
      expect(session.todayPlan, same(day));
      expect(api.writes, isEmpty);
    });
  }

  for (final outcome in ['ready', 'logout', 'other account', 'failure']) {
    test('home is usable while offline import preview is pending: $outcome',
        () async {
      final profile = await store.getOrCreateLocalProfile();
      await store.saveDailyPlan(profile.ownerScope, TodayPlan.empty());
      const key = 'POST sync/import-preview';
      final gate = api.hold(key);
      if (outcome == 'other account') api.previewOwner = 8;
      if (outcome == 'failure') api.failures[key] = 503;
      await session.initialize().timeout(const Duration(seconds: 3));
      await until(() => api.calls.contains(key));
      expect(session.status, SessionStatus.authenticated);
      expect(session.todayPlan.hasItems, isTrue);
      expect(session.offlineImportPreview, isNull);
      if (outcome == 'logout') await session.logout();
      gate.complete();
      await Future<void>.delayed(Duration.zero);
      if (outcome == 'ready') {
        expect(session.offlineImportPreview?.targetUserId, 7);
      } else {
        expect(session.offlineImportPreview, isNull);
        if (outcome == 'logout') {
          expect(session.status, SessionStatus.unauthenticated);
          expect(session.bannerMessage, isNull);
        } else {
          expect(session.bannerMessage, isNotNull);
        }
      }
      expect(await store.pendingOutboxCount(profile.ownerScope), 1);
      expect(api.calls, isNot(contains('POST sync/import')));
    });
  }

  test('verified previews are isolated by endpoint, account and stats range',
      () async {
    final now = DateTime.now();
    await store.writeSummary(
        scope, SummaryPreview(SummaryKind.stats7, 32, 1, now));
    await store.writeSummary(
        scope, SummaryPreview(SummaryKind.team, 2, 5, now));
    await store.writeSummary(
        scope, SummaryPreview(SummaryKind.memos, 9, 1, now));
    final otherApi =
        StudyPlanApi(apiClient: ApiClient(baseUrl: 'http://localhost:9099/'));
    expect(
        await store.readSummary(
            otherApi.completionOwner(local.readSession()!), SummaryKind.stats7),
        isNull);
    expect(
        await store.readSummary(
            scope.replaceFirst('user:7:', 'user:8:'), SummaryKind.team),
        isNull);
    final identity = api.hold('settings/profile');
    final stats = api.hold('stats/overview?days=7');
    final team = api.hold('team/current');
    final memos = api.hold('memos/widget-summary');
    final restore = session.initialize();
    await until(() => api.calls.contains('settings/profile'));
    expect(session.previews, isNull);
    identity.complete();
    await restore;
    final preview = session.previews!;
    expect((await preview.read(SummaryKind.stats7))?.count, 32);
    expect(await preview.read(SummaryKind.stats30), isNull);
    expect((await preview.read(SummaryKind.team))?.count, 2);
    expect((await preview.read(SummaryKind.memos))?.count, 9);
    expect(session.teamOverview.inTeam, false);
    expect(session.memoOverview.items, isEmpty);
    await until(() => api.calls.contains('stats/overview?days=7'));
    final foreground = session.loadStatsOverview();
    stats.complete();
    team.complete();
    memos.complete();
    expect((await foreground)?.totalStudyDurationMinutes, 48);
    await until(() =>
        session.teamOverview.inTeam && session.memoOverview.totalCount == 4);
    expect(api.calls.where((p) => p == 'stats/overview?days=7'), hasLength(1));
    expect((await preview.read(SummaryKind.stats7))?.count, 48);
    expect((await preview.read(SummaryKind.team))?.count, 1);
    expect((await preview.read(SummaryKind.memos))?.count, 4);
    await session.loadStatsOverview(days: 30);
    expect((await preview.read(SummaryKind.stats30))?.count, 180);
    expect(await preview.read(SummaryKind.statsAll), isNull);
    api.missingStats = true;
    expect(await session.loadStatsOverview(days: 0), isNull);
    expect(session.statsOverview.rangeDays, 30);
    expect(await preview.read(SummaryKind.statsAll), isNull);
    api.missingStats = false;
    expect((await session.loadStatsOverview(days: 0))?.rangeDays, 0);
    expect((await preview.read(SummaryKind.statsAll))?.count, 780);
    expect((await preview.read(SummaryKind.stats30))?.count, 180);
    expect((await preview.read(SummaryKind.stats7))?.count, 48);
    await session.logout();
    expect(preview.active, false);
    for (final kind in SummaryKind.values) {
      expect(await preview.read(kind), isNull);
      expect(await store.readSummary(scope, kind), isNull);
    }
  });

  test('preview limits reject future, expired, cross-day and invalid team data',
      () {
    final start = DateTime(2026, 5, 14, 10);
    final team = SummaryPreview(SummaryKind.team, 1, 5, start);
    expect(team.validAt(start.subtract(const Duration(seconds: 1))), false);
    expect(team.validAt(start.add(const Duration(minutes: 5))), false);
    expect(SummaryPreview(SummaryKind.team, 7, 5, start).validAt(start), false);
    final late = DateTime(2026, 5, 14, 23, 59);
    expect(
        SummaryPreview(SummaryKind.stats30, 7, 5, late)
            .validAt(late.add(const Duration(minutes: 1))),
        false);
    expect(
        SummaryPreview(SummaryKind.memos, 4, 1, start)
            .validAt(start.add(const Duration(minutes: 15))),
        false);
  });

  for (final status in [401, 403]) {
    test(
        'denial $status invalidates cached summaries and earlier in-flight reads',
        () async {
      final memos = api.hold('memos/widget-summary');
      await session.initialize();
      await until(() =>
          session.teamOverview.inTeam &&
          api.calls.contains('memos/widget-summary'));
      final source = session.previews!;
      expect((await source.read(SummaryKind.team))?.count, 1);
      api.failures['stats/overview?days=30'] = status;
      expect(await session.loadStatsOverview(days: 30), isNull);
      memos.complete();
      await Future<void>.delayed(const Duration(milliseconds: 60));
      expect(session.teamOverview.inTeam, false);
      expect(session.memoOverview.totalCount, 0);
      expect(await source.read(SummaryKind.team), isNull);
      expect(await source.read(SummaryKind.memos), isNull);
      expect(await store.readSummary(scope, SummaryKind.team), isNull);
    });
  }

  test('lost membership drops old chat and the team preview', () async {
    final chat = api.hold('team/chat?limit=50');
    await session.initialize();
    await until(() => api.calls.contains('team/chat?limit=50'));
    api.inTeam = false;
    final result = await session.loadTeamWorkspaceSnapshot();
    expect(result?.teamOverview.inTeam, false);
    chat.complete();
    await Future<void>.delayed(const Duration(milliseconds: 30));
    expect(session.teamChatOverview.teamId, 0);
    expect(await session.previews!.read(SummaryKind.team), isNull);
    expect(await store.readSummary(scope, SummaryKind.team), isNull);
  });

  test('a slow friend response cannot resurrect revoked membership', () async {
    await session.initialize();
    await until(() => session.teamChatOverview.teamId == 4);
    final friends = api.hold('friends/overview');
    await session.toggleTodayPlanItem(0, true);
    final pending = session.loadTeamWorkspaceSnapshot();
    await Future<void>.delayed(Duration.zero);
    api.inTeam = false;
    await until(() => !session.teamOverview.inTeam);
    friends.complete();
    expect(await pending, isNull);
    expect(session.teamOverview.inTeam, false);
    expect(session.teamChatOverview.teamId, 0);
    expect(await session.previews!.read(SummaryKind.team), isNull);
  });

  test('malformed stats cannot replace a confirmed preview', () async {
    await session.initialize();
    await until(() => session.statsOverview.totalStudyDurationMinutes == 48);
    api.missingStats = true;
    expect(await session.loadStatsOverview(), isNull);
    expect((await session.previews!.read(SummaryKind.stats7))?.count, 48);
  });

  test('a delayed memo page cannot populate another account', () async {
    await session.initialize();
    final gate = api.hold('memos?pageNo=1&pageSize=20');
    final load = session.loadMemoOverview();
    await until(() => api.calls.contains('memos?pageNo=1&pageSize=20'));
    final source = session.previews!;
    await session.logout();
    api.owner = 11;
    await session.loginWithPassword(email: 'fixture', password: 'fixture');
    gate.complete();
    expect(await load, isNull);
    expect(await source.read(SummaryKind.memos), isNull);
    expect(session.memoOverview.items.any((m) => m.memoId == 2), false);
    expect(session.profile?.userId, 11);
  });

  testWidgets(
      'route opens read-only on slow network and then shows fresh details',
      (tester) async {
    await tester.runAsync(() async {
      await session.initialize();
      await until(() => session.memoOverview.totalCount == 4);
    });
    final gate = Completer<int?>();
    await tester.pumpWidget(MaterialApp(
        home: SummaryPage<int>(
            title: 'Memos',
            kind: SummaryKind.memos,
            previews: session.previews!,
            load: () => gate.future,
            content: (n) => Text('Fresh $n'))));
    await tester.pump();
    expect(find.text('4 memos in total'), findsOneWidget);
    expect(find.text('Last synced · Read only'), findsOneWidget);
    expect(find.text('Fresh 3'), findsNothing);
    gate.complete(3);
    await tester.pump();
    expect(find.text('Fresh 3'), findsOneWidget);
    expect(find.text('4 memos in total'), findsNothing);
    await tester.runAsync(session.logout);
    await tester.pump();
    expect(find.text('Fresh 3'), findsNothing);
    await tester.pumpWidget(const SizedBox.shrink());
  });

  test(
      'live card tolerates slow replies and rejects stale or duplicate actions',
      () async {
    final loading = store.pomodoroLoad = Completer<void>();
    await session.initialize();
    await session.startFocusSession(
        endTime: DateTime.now().add(const Duration(minutes: 20)));
    Future<void> tap(bool paused,
            {String? key = 'user:7/17', String command = 'togglePause'}) =>
        controls.dispatch!(MethodCall('timerControl', {
          'command': command,
          'key': key,
          'paused': paused,
          'independent': false,
          'stage': '',
          'cycle': 0,
        }));
    await tap(false, key: null);
    await tap(false, key: 'user:8/17');
    await tap(false, key: 'user:7/16');
    await tap(false, command: 'finish');
    expect(api.calls, isNot(contains('POST focus/session/pause')));
    expect(api.calls, isNot(contains('POST focus/session/finish')));
    expect(session.focusSession.sessionId, 17);
    expect(session.focusSession.active, true);
    expect(session.isBusy, false);
    expect(session.status, SessionStatus.authenticated);
    expect(session.pomodoro.busy, true);
    for (final paused in [false, true]) {
      final action = paused ? 'resume' : 'pause';
      final key = 'POST focus/session/$action';
      final gate = api.hold(key);
      final pending = tap(paused);
      expect(session.focusSession.paused, !paused);
      await tap(paused);
      expect(api.paused, paused);
      gate.complete();
      await pending;
      await tap(paused);
      expect(api.paused, !paused);
      expect(api.calls.where((e) => e == key), hasLength(1));
    }
    api.failures['POST focus/session/pause'] = 403;
    await tap(false);
    loading.complete();
    expect(session.focusSession.paused, false);
    expect(session.lastOperationError?.statusCode, 403);
  });

  test(
      'timer changes are visible before acknowledgement, serialized and scoped to the original id',
      () async {
    await session.initialize();
    final startGate = api.hold('POST focus/session/start');
    final end = DateTime.now().add(const Duration(minutes: 20));
    final start = session.startFocusSession(endTime: end);
    expect(session.focusSession.active, true);
    expect(session.isSyncingFocus, true);
    expect(session.isBusy, false);
    await session.startFocusSession(endTime: end);
    await session.toggleTodayPlanItem(0, true);
    expect(session.todayPlan.completedCount, 1);
    expect(
        api.calls.where((e) => e == 'POST focus/session/start'), hasLength(1));
    startGate.complete();
    await start;
    expect(session.focusSession.sessionId, 17);
    for (final action in ['pause', 'resume', 'finish']) {
      final key = 'focus/session/$action';
      final gate = api.hold('POST $key');
      final saving = action == 'finish'
          ? session.finishFocusSession()
          : session.toggleFocusPause();
      expect(session.isBusy, false);
      expect(session.isSyncingFocus, true);
      expect(session.focusSession.active, action != 'finish');
      expect(session.focusSession.paused, action == 'pause');
      gate.complete();
      await saving;
      expect(api.commands[key]?['sessionId'], 17);
      expect(session.isSyncingFocus, false);
      expect(session.focusSession.active, api.active);
      expect(session.focusSession.paused, api.paused);
    }
  });

  test(
      'rejected timer commands restore confirmed state, missing response never repeats a start',
      () async {
    await session.initialize();
    api.missing = true;
    await session.startFocusSession(
        endTime: DateTime.now().add(const Duration(minutes: 15)));
    expect(session.focusSession.active, false);
    expect(session.bannerMessage, isNotNull);
    expect(
        api.calls.where((c) => c == 'POST focus/session/start'), hasLength(1));
    api.missing = false;
    await session.startFocusSession(
        endTime: DateTime.now().add(const Duration(minutes: 15)));
    api.failures['POST focus/session/pause'] = 403;
    final pause = session.toggleFocusPause();
    expect(session.focusSession.paused, true);
    await pause;
    expect(session.focusSession.paused, false);
    expect(session.lastOperationError?.statusCode, 403);
    api.failures['POST focus/session/finish'] = 500;
    await session.finishFocusSession();
    expect(session.focusSession.active, true);
    expect(session.isSyncingFocus, false);
  });

  test('delayed timer response cannot restart focus after logout', () async {
    await session.initialize();
    final gate = api.hold('POST focus/session/start');
    final start = session.startFocusSession(
        endTime: DateTime.now().add(const Duration(minutes: 15)));
    await until(() => api.calls.contains('POST focus/session/start'));
    await session.logout();
    gate.complete();
    await start;
    expect(session.isSyncingFocus, false);
    expect(session.focusSession.active, false);
  });

  test('only a verified owner sees today cache while live plan is pending',
      () async {
    final cached = TodayPlan.fromJson({
      ...api.plan(true),
      'planDate': TodayPlan.empty().planDate,
      'dayRevision': 2
    });
    await store.writeOnlinePlan(scope, cached);
    await store.writeOnlinePlan(scope, cached.copyWith(dayRevision: 1));
    final settings = api.hold('settings/profile');
    final plan = api.hold('plans/today');
    final restoring = session.initialize();
    await until(() => api.calls.length >= 4);
    expect(session.startupPreview, isNull);
    settings.complete();
    await until(() => session.startupPreview != null);
    expect(session.startupPreview?.dayRevision, 2);
    expect(session.startupPreview?.items.first.id, 1);
    expect(session.status, SessionStatus.initializing);
    expect(session.todayPlan.items, isEmpty);
    plan.complete();
    await restoring;
    expect(session.startupPreview, isNull);
    expect(session.todayPlan.completedCount, 0);
  });

  test('no cache disclosure on owner mismatch', () async {
    await store.writeOnlinePlan(scope, TodayPlan.empty());
    api.owner = 51;
    var sawPreview = false;
    session.addListener(() {
      sawPreview |= session.startupPreview != null;
    });
    await session.initialize();
    expect(sawPreview, false);
    expect(session.status, SessionStatus.unauthenticated);
  });

  test(
      'draft never auto-uploads, stale saves cannot replace the latest plan, successful save clears draft',
      () async {
    await session.initialize();
    final save = session.saveTodayDraft!;
    final submit = session.saveFromEditor;
    final draft = session.todayPlan.copyWith(planName: 'review draft');
    expect(await save(draft), true);
    expect(api.writes, isEmpty);
    expect((await session.readTodayDraft!())?.planName, 'review draft');
    expect(session.todayPlan.planName, isNot('review draft'));
    api.revision = 1;
    expect(await submit(draft), false);
    expect(session.lastOperationError?.code, 4101);
    expect(await session.readTodayDraft!(), isNotNull);
    expect(await submit(draft.copyWith(dayRevision: 1)), true);
    expect(await session.readTodayDraft!(), isNull);
    expect(session.todayPlan.dayRevision, 2);
    await session.logout();
    expect(await save(draft), false);
    expect(await submit(draft), false);
  });

  test(
      'socket notices coalesce and reconnect catches up without manual refresh',
      () async {
    session.dispose();
    await store.close();
    store = _AwaitableStore();
    await store.initialize();
    final previous = HttpOverrides.current;
    HttpOverrides.global = null;
    final http = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
    final peers = <WebSocket>[];
    http.listen((request) async {
      expect(request.uri.path, '/ws/app');
      expect(request.uri.query, isEmpty);
      expect(request.headers.value('X-Device-Type'), 'harmonyos');
      expect(request.headers.value('Authorization'), isNotNull);
      final ws = await WebSocketTransformer.upgrade(request);
      peers.add(ws);
      ws.listen((_) {});
    });
    addTearDown(() async {
      for (final peer in peers) {
        await peer.close();
      }
      await http.close(force: true);
      HttpOverrides.global = previous;
    });
    api = _Api(baseUrl: 'http://127.0.0.1:${http.port}/api/app/v1/');
    session = createSession(realtime: true);
    await session.initialize();
    await until(() =>
        peers.length == 1 &&
        api.calls.where((e) => e == 'plans/today').length >= 2);
    api.checked = true;
    api.revision = 1;
    peers.first.add('malformed');
    peers.first.add('{"type":"other","bizType":"plan"}');
    for (int i = 0; i < 6; i++) {
      peers.first.add('{"type":"sync.change.notice","bizType":"plan"}');
    }
    await until(() => session.todayPlan.dayRevision == 1);
    expect(session.todayPlan.completedCount, 1);
    expect(api.calls.where((e) => e == 'plans/today'), hasLength(3));
    await peers.first.close();
    api.revision = 2;
    api.checked = false;
    await Future<void>.delayed(const Duration(milliseconds: 2100));
    await until(() => peers.length == 2 && session.todayPlan.dayRevision == 2);
    expect(session.todayPlan.completedCount, 0);
    await session.logout();
    expect(session.todayPlan.items, isEmpty);
  });

  test('restore issues four independent reads and defers team chat', () async {
    final gate = api.hold('settings/profile');
    final init = session.initialize();
    await until(() => api.calls.length >= 4);
    expect(
        api.calls,
        unorderedEquals([
          'settings/profile',
          'focus/session/current',
          'plans/today',
          'check-in/today'
        ]));
    expect(session.status, SessionStatus.initializing);
    gate.complete();
    await init;
    expect(session.status, SessionStatus.authenticated);
    await until(() => api.calls.contains('team/chat?limit=50'));
    expect(api.calls.where((path) => path.startsWith('stats/')), hasLength(1));
  });

  test(
      'pending item publishes immediately without blocking focus and ignores identical targets',
      () async {
    await session.initialize();
    final gate = api.hold(_completion);
    final saving = session.toggleTodayPlanItem(0, true);
    expect(session.isSavingPlan, true);
    expect(session.todayPlan.completedCount, 1);
    expect(session.isBusy, false);
    await session.toggleTodayPlanItem(0, true);
    await until(() => api.writes.isNotEmpty);
    expect(api.calls.where((key) => key.startsWith('PUT')), hasLength(1));
    await session.startFocusSession(
        endTime: DateTime.now().add(const Duration(minutes: 20)));
    expect(session.focusSession.active, true);
    await session.finishFocusSession();
    expect(session.focusSession.active, false);
    gate.complete();
    await saving;
    expect(session.isSavingPlan, false);
    expect(session.todayPlan.completedCount, 1);
    await until(() => session.checkInStatus.canCheckInToday);
    expect(api.calls, isNot(contains(startsWith('plans/year'))));
    expect(api.calls, isNot(contains(startsWith('plans/month'))));
  });

  test('background failures never reverse a confirmed write or block check-in',
      () async {
    api.failures['stats/overview?days=7'] = 503;
    await session.initialize();
    await session.toggleTodayPlanItem(0, true);
    await until(() => session.bannerMessage != null);
    expect(session.todayPlan.completedCount, 1);
    expect(session.lastOperationError, isNull);
    expect(session.isBusy, false);
    await session.submitTodayCheckIn();
    expect(session.checkInStatus.checkedInToday, true);
    expect(session.bannerMessage, 'confirmed');
  });

  for (final status in [400, 401, 403, 408, 429, 500, 0]) {
    test(
        'permanent rejections roll back, uncertain results persist ($status, 0 = missing receipt)',
        () async {
      await session.initialize();
      api.missing = status == 0;
      if (status != 0) api.failures[_completion] = status;
      await session.toggleTodayPlanItem(0, true);
      final retained = status != 400 && status != 403;
      expect(session.todayPlan.completedCount, retained ? 1 : 0);
      expect(session.isSavingPlan, retained);
      expect(
          await store.pendingCompletions(scope), hasLength(retained ? 1 : 0));
      expect(session.lastOperationError, isNotNull);
      expect(session.bannerMessage, isNotNull);
    });
  }

  test(
      'multiple task states persist while first request stalls and replay in order',
      () async {
    await session.initialize();
    final gate = api.hold(_completion);
    final first = session.toggleTodayPlanItem(0, true);
    await until(() => api.writes.isNotEmpty);
    final second = session.toggleTodayPlanItem(1, true);
    expect(session.todayPlan.completedCount, 2);
    final third = session.toggleTodayPlanItem(0, false);
    expect(session.todayPlan.completedCount, 1);
    expect(session.todayPlan.items.last.completed, true);
    await session.submitTodayCheckIn();
    await session.clearPlanDate(session.todayPlan.planDate);
    expect(api.calls, isNot(contains('POST check-in/submit')));
    expect(api.calls, isNot(contains('PUT plans/today')));
    for (int i = 0;
        i < 100 && (await store.pendingCompletions(scope)).length < 3;
        i++) {
      await Future<void>.delayed(const Duration(milliseconds: 5));
    }
    final saved = await store.pendingCompletions(scope);
    expect(saved.map((e) => e.itemId), [1, 2, 1]);
    expect(saved.last.previousId, saved.first.id);
    expect(saved[1].previousId, isNull);
    expect(api.writes, hasLength(1));
    expect(api.writes.first.containsKey('items'), false);
    gate.complete();
    await Future.wait([first, second, third]);
    expect(api.writes, saved.map((e) => e.toJson()).toList());
    expect(session.isSavingPlan, false);
    expect(session.todayPlan.dayRevision, 3);
    expect(session.todayPlan.items.map((i) => i.completed), [false, true]);
    expect(await store.pendingCompletions(scope), isEmpty);
  });

  test('deleted and recreated tasks do not inherit an old pending selection',
      () async {
    await session.initialize();
    api.failures[_completion] = 404;
    await session.toggleTodayPlanItem(0, true);
    await until(() => session.todayPlan.dayRevision == 2);
    expect(api.writes, hasLength(1));
    expect(session.todayPlan.items.single.id, 3);
    expect(session.todayPlan.completedCount, 0);
    expect(session.isSavingPlan, false);
    expect(await store.pendingCompletions(scope), isEmpty);
  });

  test('disk failure rolls back before network transmission', () async {
    await session.initialize();
    store.failInsert = true;
    await session.toggleTodayPlanItem(0, true);
    expect(api.writes, isEmpty);
    expect(session.todayPlan.completedCount, 0);
    expect(session.isSavingPlan, false);
    expect(session.bannerMessage, isNotNull);
  });

  test('server conflict publishes authoritative snapshot and clears intent',
      () async {
    await session.initialize();
    api.conflict = true;
    await session.toggleTodayPlanItem(0, true);
    expect(session.todayPlan.completedCount, 0);
    expect(session.todayPlan.dayRevision, 1);
    expect(session.bannerMessage, isNotNull);
    expect(await store.pendingCompletions(scope), isEmpty);
  });

  test('automatic retry reuses the operation body without another tap',
      () async {
    await session.initialize();
    api.failures[_completion] = 503;
    await session.toggleTodayPlanItem(0, true);
    api.failures.clear();
    await Future<void>.delayed(const Duration(milliseconds: 2050));
    await until(() => !session.isSavingPlan);
    expect(api.writes, hasLength(2));
    expect(api.writes.last, api.writes.first);
    expect(session.todayPlan.completedCount, 1);
    expect(session.lastOperationError, isNull);
  });

  test('manual refresh retries a missing receipt using the same key', () async {
    await session.initialize();
    api.missing = true;
    await session.toggleTodayPlanItem(0, true);
    api.missing = false;
    await session.refreshProfile();
    expect(api.writes, hasLength(2));
    expect(api.writes.first, api.writes.last);
    expect(session.todayPlan.completedCount, 1);
    expect(session.isSavingPlan, false);
  });

  test('401 pauses until same account authenticates again', () async {
    await session.initialize();
    api.failures[_completion] = 401;
    await session.toggleTodayPlanItem(0, true);
    api.failures.clear();
    await session.refreshProfile();
    expect(api.writes, hasLength(1));
    await session.logout();
    api.owner = 8;
    await session.loginWithPassword(email: 'fixture', password: 'fixture');
    expect(session.todayPlan.completedCount, 0);
    expect(session.isSavingPlan, false);
    expect(api.writes, hasLength(1));
    await session.logout();
    api.owner = 7;
    await session.loginWithPassword(email: 'fixture', password: 'fixture');
    await until(() => !session.isSavingPlan);
    expect(api.writes, hasLength(2));
    expect(api.writes.last, api.writes.first);
    expect(session.todayPlan.completedCount, 1);
  });

  test('v9 upgrade and controller restart preserve scoped durable changes',
      () async {
    session.dispose();
    await store.close();
    final path =
        '${Directory.systemTemp.path}/queue-${DateTime.now().microsecondsSinceEpoch}.db';
    addTearDown(() async {
      await store.close();
      await databaseFactoryFfi.deleteDatabase(path);
    });
    final old = await databaseFactoryFfi.openDatabase(path,
        options: OpenDatabaseOptions(
            version: 9,
            onCreate: (db, _) async {
              await db.execute(
                  'CREATE TABLE existing_data (id INTEGER PRIMARY KEY)');
              await db.insert('existing_data', {'id': 7});
            }));
    await old.close();
    store = _AwaitableStore(path);
    await store.initialize();
    final db = await databaseFactoryFfi.openDatabase(path);
    expect(await db.getVersion(), 12);
    expect(await db.query('online_summary'), isEmpty);
    expect((await db.query('existing_data')).single['id'], 7);
    await store.close();
    await databaseFactoryFfi.deleteDatabase(path);
    store = _AwaitableStore(path);
    await store.initialize();
    session = createSession();
    await session.initialize();
    api.failures[_completion] = 503;
    await session.toggleTodayPlanItem(0, true);
    final original = (await store.pendingCompletions(scope)).single;
    final other =
        StudyPlanApi(apiClient: ApiClient(baseUrl: 'http://localhost:9999/'))
            .completionOwner(local.readSession()!);
    expect(await store.pendingCompletions(other), isEmpty);
    await session.chat.flushDraft();
    await until(() => !session.pomodoro.busy);
    session.dispose();
    await store.close();
    store = _AwaitableStore(path);
    await store.initialize();
    api.failures.clear();
    session = createSession();
    await session.initialize();
    await until(() => !session.isSavingPlan);
    expect(api.writes.last, original.toJson());
    expect(api.writes, hasLength(2));
    expect(await store.pendingCompletions(scope), isEmpty);
    expect(session.todayPlan.completedCount, 1);
  });

  for (final mismatch in [false, true]) {
    test(
        'refuse restoration on ${mismatch ? "wrong owner" : "expired credential"}',
        () async {
      if (mismatch) {
        api.owner = 8;
      } else {
        api.failures['settings/profile'] = 401;
      }
      await session.initialize();
      expect(session.status, SessionStatus.unauthenticated);
      expect(session.profile, isNull);
      expect(session.todayPlan.items, isEmpty);
      expect(
          AuthLocalStorage(await SharedPreferences.getInstance()).readSession(),
          isNull);
    });
  }

  test('a foreground range selection survives a late stats response', () async {
    final gate = api.hold('stats/overview?days=7');
    await session.initialize();
    await until(() => api.calls.contains('stats/overview?days=7'));
    await session.loadStatsOverview(days: 30);
    gate.complete();
    await Future<void>.delayed(Duration.zero);
    expect(session.statsOverview.rangeDays, 30);
    expect(session.statsOverview.activePlanDays, 19);
  });

  test(
      'new request supersedes old check-in snapshot and coalesces repeated reads',
      () async {
    await session.initialize();
    final gate = api.hold('check-in/today');
    await session.toggleTodayPlanItem(0, true);
    await until(
        () => api.calls.where((p) => p == 'check-in/today').length == 2);
    await session.toggleTodayPlanItem(0, false);
    final values = <bool>[];
    session
        .addListener(() => values.add(session.checkInStatus.canCheckInToday));
    gate.complete();
    await until(
        () => api.calls.where((p) => p == 'check-in/today').length == 3);
    expect(values, isNot(contains(true)));
    expect(session.checkInStatus.canCheckInToday, false);
  });

  test(
      'logout plus sign-in discards earlier pending saves and delayed summaries',
      () async {
    final stats = api.hold('stats/overview?days=7');
    await session.initialize();
    await until(() => api.calls.contains('stats/overview?days=7'));
    final save = api.hold(_completion);
    final pending = session.toggleTodayPlanItem(0, true);
    await until(() => api.writes.isNotEmpty);
    await session.logout();
    expect(session.isSavingPlan, false);
    expect(session.todayPlan.items, isEmpty);
    api.owner = 11;
    await session.loginWithPassword(email: 'fixture', password: 'fixture');
    expect(session.profile?.userId, 11);
    save.complete();
    await pending;
    stats.complete();
    await until(() => session.statsOverview.activePlanDays == 11);
    expect(session.todayPlan.completedCount, 0);
    expect(session.profile?.userId, 11);
  });
}
