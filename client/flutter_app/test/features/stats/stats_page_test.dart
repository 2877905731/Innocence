import 'package:flutter/material.dart';
import 'package:flutter_localizations/flutter_localizations.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:innocence_flutter/app/app_visual_theme.dart';
import 'package:innocence_flutter/features/account/domain/models/user_profile.dart';
import 'package:innocence_flutter/features/stats/domain/models/stats_overview.dart';
import 'package:innocence_flutter/features/stats/presentation/pages/stats_page.dart';

StatsOverview _overview(int days) {
  final n = days == 0 ? 400 : days;
  final trend = List.generate(n, (i) {
    final date = DateTime(2026, 12, 14 - n + 1 + i);
    final iso = date.toIso8601String().substring(0, 10);
    return {
      'date': iso,
      'label': days == 0 ? iso : '${date.month}/${date.day}',
      'studyDurationMinutes': 12,
      'pomodoroCompletedCount': 1,
      'hasPlan': true,
      'planCompletionRate': 50,
      'planCompletedCount': 1,
      'planTotalCount': 2,
    };
  });
  return StatsOverview.fromJson({
    'rangeDays': days,
    'trend': trend,
    'activePlanDays': n,
    'totalPomodoroCompleted': n,
    'totalStudyDurationMinutes': n * 12,
    'planCompletionRate': 50,
  });
}

Widget _host({
  required Future<StatsOverview?> Function(int days) load,
  AppVisualTheme theme = AppVisualTheme.minimalism,
  bool english = false,
  double scale = 1,
}) =>
    MaterialApp(
        locale: english ? const Locale('en') : const Locale('zh', 'CN'),
        supportedLocales: const [Locale('zh', 'CN'), Locale('en')],
        localizationsDelegates: GlobalMaterialLocalizations.delegates,
        theme: AppVisualTokens.of(theme).toThemeData(theme),
        builder: (context, child) => MediaQuery(
              data: MediaQuery.of(context).copyWith(
                  textScaler: TextScaler.linear(scale),
                  disableAnimations: true),
              child: child!,
            ),
        home: StatsPage(
          profile: UserProfile.local(
              localProfileId: 'demo',
              nickname: 'Demo',
              timezone: 'Asia/Shanghai'),
          initialOverview: _overview(7),
          onLoadStatsOverview: ({int days = 7}) => load(days),
          onDeleteFailureRecord: (_) async => true,
          onRemindTeammate: (_) async => true,
        ));

final _toggle = find.byKey(const ValueKey('stats-daily-toggle'));
Finder _range(int days) => find.byKey(ValueKey('stats-range-$days'));
Finder _row(String date) => find.byKey(ValueKey('stats-day-$date'));

Future<void> _reveal(WidgetTester tester, Finder item,
    {bool up = false}) async {
  final list = find
      .byWidgetPredicate(
          (w) => w is Scrollable && w.axisDirection == AxisDirection.down)
      .first;
  await tester.scrollUntilVisible(item, up ? -350 : 350,
      scrollable: list, maxScrolls: 48);
  await tester.pumpAndSettle();
}

void main() {
  testWidgets(
      'Chinese phone pairs all-time totals and starts each range closed',
      (tester) async {
    tester.view.physicalSize = const Size(390, 844);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);
    await tester.pumpWidget(_host(load: (days) async => _overview(days)));
    await tester.pumpAndSettle();
    await tester.tap(find.text('总统计'));
    await tester.pumpAndSettle();
    final study = tester.getTopLeft(find.text('累计学习时长'));
    final pomodoros = tester.getTopLeft(find.text('完成番茄次数'));
    expect(pomodoros.dy, study.dy);
    expect(pomodoros.dx, greaterThan(study.dx));
    expect(find.text('80 小时'), findsOneWidget);
    await _reveal(tester, _toggle);
    expect(find.text('展开'), findsOneWidget);
    await tester.tap(_toggle);
    await tester.pumpAndSettle();
    expect(_row('2026-12-14'), findsOneWidget);
    await _reveal(tester, _range(7), up: true);
    await tester.tap(_range(7));
    await tester.pumpAndSettle();
    await _reveal(tester, _toggle);
    expect(find.text('展开'), findsOneWidget);
    expect(_row('2026-12-14'), findsNothing);
    expect(tester.takeException(), isNull);
  });

  testWidgets('all time uses all dates and daily rows are opt-in and paged',
      (tester) async {
    tester.view.physicalSize = const Size(1120, 900);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);
    final requests = <int>[];
    await tester.pumpWidget(_host(load: (days) async {
      requests.add(days);
      return _overview(days);
    }));
    await tester.pumpAndSettle();
    await tester.tap(_range(0));
    await tester.pumpAndSettle();
    expect(tester.widget<ChoiceChip>(_range(0)).selected, isTrue);
    expect(find.text('400'), findsWidgets);
    await _reveal(tester, _toggle);
    expect(find.text('展开'), findsOneWidget);
    expect(_row('2026-12-14'), findsNothing);
    await tester.tap(_toggle);
    await tester.pumpAndSettle();
    expect(_row('2026-12-14'), findsOneWidget);
    expect(_row('2026-12-08'), findsOneWidget);
    expect(_row('2026-12-07'), findsNothing);
    await tester.tap(find.byTooltip('下一页').first);
    await tester.pumpAndSettle();
    expect(_row('2026-12-07'), findsOneWidget);
    expect(_row('2026-12-14'), findsNothing);
    await tester.tap(_toggle);
    await tester.pumpAndSettle();
    expect(_row('2026-12-07'), findsNothing);
    await tester.tap(_toggle);
    await tester.pumpAndSettle();
    await _reveal(tester, _range(30), up: true);
    await tester.tap(_range(30));
    await tester.pumpAndSettle();
    await _reveal(tester, _toggle);
    expect(find.text('展开'), findsOneWidget);
    expect(_row('2026-12-14'), findsNothing);
    expect(requests, [0, 30]);
    expect(tester.takeException(), isNull);
  });

  testWidgets(
      'compact glass, large text, empty history and failed range change',
      (tester) async {
    tester.view.physicalSize = const Size(360, 844);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);
    await tester.pumpWidget(_host(
        english: true,
        scale: 1.4,
        theme: AppVisualTheme.glass,
        load: (days) async => days == 0 ? StatsOverview.empty(0) : null));
    await tester.pumpAndSettle();
    await _reveal(tester, _range(0));
    expect(find.text('All time'), findsOneWidget);
    await tester.tap(_range(0));
    await tester.pumpAndSettle();
    await _reveal(tester, _range(30), up: true);
    await tester.tap(_range(30));
    await tester.pumpAndSettle();
    expect(tester.widget<ChoiceChip>(_range(0)).selected, isTrue);
    await tester.pump(const Duration(seconds: 5));
    await tester.pumpAndSettle();
    await _reveal(tester, _toggle);
    expect(find.text('No daily data yet'), findsNothing);
    await tester.tap(_toggle);
    await tester.pumpAndSettle();
    expect(find.text('No daily data yet'), findsOneWidget);
    expect(find.text('Collapse'), findsOneWidget);
    expect(tester.takeException(), isNull);
  });
}
