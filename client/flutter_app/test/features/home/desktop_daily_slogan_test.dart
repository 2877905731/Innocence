import 'package:flutter/material.dart';
import 'package:innocence_flutter/core/widgets/theme_brand_wordmark.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:innocence_flutter/app/app_language.dart';
import 'package:innocence_flutter/app/app_visual_theme.dart';
import 'package:innocence_flutter/features/account/domain/models/user_profile.dart';
import 'package:innocence_flutter/features/checkin/domain/models/check_in_status.dart';
import 'package:innocence_flutter/features/focus/domain/models/focus_session.dart';
import 'package:innocence_flutter/features/friends/domain/models/friend_overview.dart';
import 'package:innocence_flutter/features/home/domain/theme_daily_slogan.dart';
import 'package:innocence_flutter/features/home/presentation/pages/adaptive_desktop_home.dart';
import 'package:innocence_flutter/features/memos/domain/models/memo_overview.dart';
import 'package:innocence_flutter/features/notifications/domain/models/notification_overview.dart';
import 'package:innocence_flutter/features/plans/domain/models/annual_plan_overview.dart';
import 'package:innocence_flutter/features/plans/domain/models/month_plan_overview.dart';
import 'package:innocence_flutter/features/plans/domain/models/today_plan.dart';
import 'package:innocence_flutter/features/stats/domain/models/stats_overview.dart';
import 'package:innocence_flutter/features/team/domain/models/team_chat_overview.dart';
import 'package:innocence_flutter/features/team/domain/models/team_overview.dart';

Widget desktopSloganFixture(AppVisualTheme theme, AppLanguage language,
        {FocusSession? focusSession,
        TodayPlan? todayPlan,
        bool isSavingPlan = false,
        Future<void> Function(int, bool)? onToggle,
        double textScale = 1,
        String? fontFamily}) =>
    MaterialApp(
      debugShowCheckedModeBanner: false,
      theme: AppVisualTokens.of(theme).toThemeData(theme).copyWith(
          textTheme: AppVisualTokens.of(theme)
              .toThemeData(theme)
              .textTheme
              .apply(fontFamily: fontFamily)),
      home: MediaQuery(
        data: MediaQueryData(
            disableAnimations: true, textScaler: TextScaler.linear(textScale)),
        child: AdaptiveDesktopHome(
          appLanguage: language,
          visualTheme: theme,
          profile: UserProfile.local(
              localProfileId: 'synthetic',
              nickname: 'Tester',
              timezone: 'Asia/Shanghai'),
          focusSession: focusSession ??
              FocusSession.fromJson(const {
                'active': true,
                'remainingSeconds': 1800,
                'taskName': 'Synthetic focus'
              }),
          checkInStatus: CheckInStatus.empty(),
          statsOverview: StatsOverview.empty(),
          teamOverview: TeamOverview.empty(),
          teamChatOverview: TeamChatOverview.empty(),
          friendOverview: FriendOverview.empty(),
          memoOverview: MemoOverview.empty(),
          notificationOverview: NotificationOverview.empty(),
          todayPlan: todayPlan ?? TodayPlan.empty(),
          monthPlanOverview: MonthPlanOverview.empty(),
          annualPlanOverview: AnnualPlanOverview.empty(),
          weeklyTemplates: const [],
          isOfflineMode: true,
          isBusy: false,
          isSavingPlan: isSavingPlan,
          onClearBanner: () {},
          onRefresh: () async {},
          onOpenStats: () async {},
          onOpenNotifications: () async {},
          onOpenFriends: () async {},
          onOpenMemos: () async {},
          onOpenSettings: () async {},
          onOpenTeamWorkspace: () async {},
          onStartFocus: () async {},
          onFinishFocus: () async {},
          onToggleFocus: () async {},
          onSubmitCheckIn: () async {},
          onEditTodayPlan: () async {},
          onViewTodayArchives: () async {},
          onToggleTodayPlanItem: onToggle ?? (_, __) async {},
          onOpenPlanDate: (_) async {},
          onLoadMonthOverview: (_) async {},
          onPreviousMonth: () async {},
          onCurrentMonth: () async {},
          onNextMonth: () async {},
          onLoadAnnualOverview: (_) async {},
          onPreviousYear: () async {},
          onCurrentYear: () async {},
          onNextYear: () async {},
          onApplyDayTemplateToDate: (_, __, {required strategy}) async {},
          onApplyDayTemplateToDates: (_, __, {required strategy}) async {},
          onSavePlanAsDayTemplate: (_, __) async => true,
          onDeleteDayTemplate: (_) async {},
          onSaveAnnualSegment: (_) async {},
          onDeleteAnnualSegment: (_) async {},
        ),
      ),
    );

void main() {
  testWidgets('a pending plan save keeps task checkboxes interactive',
      (tester) async {
    tester.view.physicalSize = const Size(1360, 900);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);
    final toggles = <bool>[];
    final plan = TodayPlan.fromJson(const {
      'planDate': '2026-12-13',
      'items': [
        {'id': 7, 'title': 'Study', 'completed': true, 'plannedMinutes': 30}
      ]
    });
    await tester.pumpWidget(desktopSloganFixture(
        AppVisualTheme.minimalism, AppLanguage.values.first,
        todayPlan: plan,
        isSavingPlan: true,
        onToggle: (i, value) async => toggles.add(value)));
    await tester.pump(const Duration(milliseconds: 350));
    final checkbox = find.byType(Checkbox).first;
    await tester.ensureVisible(checkbox);
    await tester.pumpAndSettle();
    await tester.tap(checkbox);
    await tester.pump();
    expect(toggles, [false]);
  });
  for (final size in [const Size(460, 700), const Size(1360, 900)]) {
    testWidgets('desktop daily slogan stays visible during focus at $size',
        (tester) async {
      tester.view.physicalSize = size;
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.resetPhysicalSize);
      addTearDown(tester.view.resetDevicePixelRatio);
      for (final theme in AppVisualTheme.values) {
        for (final language in AppLanguage.values) {
          await tester.pumpWidget(desktopSloganFixture(theme, language));
          await tester.pump(const Duration(milliseconds: 350));
          final slogan = ThemeDailySlogans.resolve(
              theme: theme, localDate: DateTime.now());
          expect(find.text(slogan.title(isChinese: language.isChinese)),
              findsOneWidget);
          expect(find.text(slogan.subtitle(isChinese: language.isChinese)),
              findsOneWidget);
          if (theme == AppVisualTheme.minimalism) {
            expect(find.text('INNOCENCE'), findsOneWidget);
          } else {
            expect(find.byType(ThemeBrandWordmark), findsOneWidget);
          }
          expect(find.textContaining('每日标语'), findsNothing);
          expect(find.textContaining('DAILY INSPIRATION'), findsNothing);
          expect(find.text('Synthetic focus'), findsWidgets);
          expect(tester.takeException(), isNull);
        }
      }
      await tester.pumpWidget(const SizedBox.shrink());
    });
  }
}
