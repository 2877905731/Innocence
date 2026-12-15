import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:flutter_localizations/flutter_localizations.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:innocence_flutter/app/app.dart';
import 'package:innocence_flutter/app/app_language.dart';
import 'package:innocence_flutter/app/app_visual_theme.dart';
import 'package:innocence_flutter/app/session_controller.dart';
import 'package:innocence_flutter/core/config/app_config.dart';
import 'package:innocence_flutter/core/local/offline_store.dart';
import 'package:innocence_flutter/features/auth/data/auth_api.dart';
import 'package:innocence_flutter/features/auth/data/auth_local_storage.dart';
import 'package:innocence_flutter/features/plans/domain/models/today_plan.dart';
import 'package:innocence_flutter/features/plans/domain/models/weekly_plan_template.dart';
import 'package:innocence_flutter/features/plans/presentation/widgets/today_plan_editor_dialog.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:sqflite_common_ffi/sqflite_ffi.dart';

final _source = TodayPlan.fromJson(const {
  'planDate': '2025-01-01',
  'planName': '早间计划',
  'items': [
    {
      'id': 31,
      'title': '阅读',
      'plannedMinutes': 20,
      'completed': true,
      'actualMinutes': 9
    },
    {
      'id': 32,
      'title': '练琴',
      'startSlot': 16,
      'endSlot': 18,
      'plannedMinutes': 60,
      'completed': true,
      'actualMinutes': 53
    },
    {'id': 33, 'title': '整理笔记', 'plannedMinutes': 15}
  ]
});
final _archive = WeeklyPlanTemplate(
    id: 7,
    templateName: '工作日',
    sourcePlanName: _source.planName,
    itemCount: 3,
    totalPlannedMinutes: 95,
    items: _source.items);
Finder _key(String key) => find.byKey(ValueKey(key));

Future<void> _tap(WidgetTester tester, Finder target) async {
  await tester.ensureVisible(target);
  await tester.pumpAndSettle();
  await tester.tap(target);
  await tester.pumpAndSettle();
}

void main() {
  setUpAll(sqfliteFfiInit);
  final phone = AppConfig.deviceType == 'android';
  test('partial or overlapping time blocks cannot replace a day', () {
    for (final broken in [
      {'title': 'No end', 'startSlot': 14},
      {'title': 'Outside day', 'startSlot': 47, 'endSlot': 49},
      {'title': 'Overlap', 'startSlot': 15, 'endSlot': 17},
      {'title': '  '},
    ]) {
      final archive = WeeklyPlanTemplate.fromJson({
        'items': [
          {'title': 'First', 'startSlot': 16, 'endSlot': 18},
          broken,
        ],
      });
      expect(archive.draftFor(_source), isNull);
    }
  });

  testWidgets(
      'today opens saved archives and imports through the daily editor on ${AppConfig.deviceType}',
      (tester) async {
    tester.view.physicalSize =
        phone ? const Size(390, 844) : const Size(1180, 900);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);

    SharedPreferences.setMockInitialValues(
        {'app.language': 'zh_CN', 'app.language.startup_confirmed': true});
    final prefs = await SharedPreferences.getInstance();
    final store = OfflineStore(
        databaseFactory: databaseFactoryFfi,
        databasePathProvider: () async => inMemoryDatabasePath);
    final language = AppLanguageController(prefs);
    final session = SessionController(
        authApi: AuthApi(),
        localStorage: AuthLocalStorage(prefs),
        languageController: language,
        offlineStore: store,
        offlineOnlyBuild: true);
    await tester.runAsync(() async {
      await session.initialize();
      await session.enterOfflineMode();
      await session.savePlanAsWeeklyTemplate('工作日', _source);
    });
    expect(session.isOffline, isTrue);
    final id = session.weeklyTemplates.single.id;
    final today = session.todayPlan.planDate;
    await tester.pumpWidget(InnocenceApp(
        sessionController: session,
        languageController: language,
        visualThemeController: AppVisualThemeController(prefs)));
    await tester.pumpAndSettle();
    if (phone) {
      await _tap(tester, _key('android-more-navigation'));
      await _tap(
          tester,
          find.descendant(
              of: find.byType(NavigationDrawer), matching: find.text('计划')));
    } else {
      await _tap(tester, find.byIcon(Icons.view_timeline_outlined).first);
    }
    await _tap(tester, _key('today-plan-view-archives'));
    await _tap(tester, find.text('工作日'));
    expect(find.text('阅读'), findsOneWidget);
    expect(find.text('08:00 - 09:00 · 60 分钟'), findsOneWidget);
    expect(find.text('灵活任务 · 20 分钟'), findsOneWidget);
    await _tap(tester, _key('today-archives-close'));
    expect(find.byType(TodayPlanEditorDialog), findsNothing);
    expect(session.todayPlan.hasItems, isFalse);

    await _tap(tester, _key('today-plan-view-archives'));
    await _tap(tester, _key('today-archive-import-$id'));
    expect(find.byType(TodayPlanEditorDialog), findsOneWidget);
    expect(find.text('早间计划'), findsOneWidget);
    expect(session.todayPlan.hasItems, isFalse);
    await tester.enterText(find.byType(TextField).first, '今日调整');
    await tester.pumpAndSettle();
    final save = tester
        .widget<ButtonStyleButton>(_key('today-plan-save'))
        .onPressed! as Future<void> Function();
    final stored = await tester.runAsync(() async {
      await save();
      return store.loadDailyPlan(session.localOwnerScope!, today);
    });
    await tester.pumpAndSettle();
    expect(stored!.planName, '今日调整');
    expect(stored.planDate, today);
    expect(stored.items.map((task) => task.title), ['阅读', '练琴', '整理笔记']);
    expect(stored.items[1].scheduleLabel, '08:00 - 09:00');
    expect(stored.completedCount, 0);
    expect(stored.totalPlannedMinutes, 95);
    expect(session.weeklyTemplates.single.sourcePlanName, '早间计划');
    final read = session.loadTodayArchives;
    await tester.runAsync(() async {
      await session.savePlanAsWeeklyTemplate('新的存档', stored);
    });
    expect((await read()).map((archive) => archive.templateName),
        unorderedEquals(['新的存档', '工作日']));
    await _tap(tester, _key('today-plan-import-archive'));
    expect(find.text('新的存档'), findsOneWidget);
    await _tap(tester, _key('today-archives-close'));
    await tester.pumpWidget(const SizedBox.shrink());
    await tester.runAsync(() async {
      session.dispose();
      await store.close();
    });
    await expectLater(read(), throwsStateError);
  },
      variant: TargetPlatformVariant.only(
          phone ? TargetPlatform.android : TargetPlatform.windows));

  testWidgets(
      'replace only after confirmation, keep mixed order, date and revision, retry a rejected save',
      (tester) async {
    final mobile = defaultTargetPlatform == TargetPlatform.android;
    tester.view.physicalSize =
        mobile ? const Size(360, 800) : const Size(460, 700);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);
    final saved = <TodayPlan>[];
    await tester.pumpWidget(MaterialApp(
        locale: const Locale('zh', 'CN'),
        supportedLocales: const [Locale('zh', 'CN')],
        localizationsDelegates: GlobalMaterialLocalizations.delegates,
        theme: AppVisualTokens.of(AppVisualTheme.minimalism)
            .toThemeData(AppVisualTheme.minimalism),
        home: Scaffold(
            body: TodayPlanEditorDialog(
          initialPlan: _source.copyWith(
              planDate: '2026-12-15', dayRevision: 13, planName: '原安排'),
          loadTodayArchives: () async => [_archive],
          onSaveLocal: (_) async => true,
          onSaveAsArchive: (_, __) async => true,
          onSaveResult: (draft) async {
            saved.add(draft);
            return saved.length > 1;
          },
        ))));
    await tester.pumpAndSettle();
    await tester.enterText(find.byType(TextField).first, '尚未保存');
    await tester.pumpAndSettle();
    await _tap(tester, _key('today-plan-import-archive'));
    await _tap(tester, _key('today-archive-import-7'));
    await _tap(tester, find.text('取消'));
    await _tap(tester, _key('today-archives-close'));
    expect(find.text('尚未保存'), findsOneWidget);
    expect(saved, isEmpty);
    await _tap(tester, _key('today-plan-import-archive'));
    await _tap(tester, _key('today-archive-import-7'));
    await _tap(tester, _key('today-archive-replace'));
    expect(find.text('早间计划'), findsOneWidget);
    expect(saved, isEmpty);
    await _tap(tester, _key('today-plan-save'));
    expect(find.text('计划未保存，草稿已保留，请重试。'), findsOneWidget);
    await _tap(tester, _key('today-plan-save'));
    expect(saved, hasLength(2));
    final day = saved.last;
    expect(day.planDate, '2026-12-15');
    expect(day.dayRevision, 13);
    expect(day.items.map((e) => e.title), ['阅读', '练琴', '整理笔记']);
    expect(day.items.map((e) => e.sortOrder), [0, 1, 2]);
    expect(
        day.items
            .every((e) => e.id == 0 && !e.completed && e.actualMinutes == 0),
        isTrue);
    expect(day.items[1].scheduleLabel, '08:00 - 09:00');
    expect(_archive.items.first.completed, isTrue);
    expect(tester.takeException(), isNull);
  },
      variant: const TargetPlatformVariant(
          {TargetPlatform.android, TargetPlatform.windows}));

  testWidgets('empty and failed loads support retry and never erase a draft',
      (tester) async {
    var calls = 0;
    await tester.pumpWidget(MaterialApp(
        home: Scaffold(
            body: TodayPlanEditorDialog(
      initialPlan: TodayPlan.empty().copyWith(planName: 'Keep me'),
      loadTodayArchives: () async {
        if (++calls == 1) throw StateError('unavailable');
        if (calls == 2) return [];
        return [
          WeeklyPlanTemplate.fromJson(
              {'id': 5, 'templateName': 'Missing tasks'})
        ];
      },
    ))));
    await tester.pumpAndSettle();
    await _tap(tester, _key('today-plan-import-archive'));
    await _tap(tester, find.text('Retry'));
    expect(find.textContaining('No task archives yet'), findsOneWidget);
    await _tap(tester, _key('today-archives-close'));
    await _tap(tester, _key('today-plan-import-archive'));
    await _tap(tester, _key('today-archive-import-5'));
    expect(find.text('Cannot import archive'), findsOneWidget);
    expect(_key('today-archive-replace'), findsNothing);
    await _tap(tester, find.text('Back'));
    await _tap(tester, _key('today-archives-close'));
    expect(find.text('Keep me'), findsOneWidget);
  }, variant: TargetPlatformVariant.only(TargetPlatform.android));
}
