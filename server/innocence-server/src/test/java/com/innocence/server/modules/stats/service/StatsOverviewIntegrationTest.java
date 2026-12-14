package com.innocence.server.modules.stats.service;

import com.innocence.server.modules.team.mapper.TeamMapper;
import com.innocence.server.modules.team.service.TeamService;
import org.junit.jupiter.api.Test;
import org.springframework.beans.factory.annotation.Autowired;
import org.springframework.boot.test.context.SpringBootTest;
import org.springframework.jdbc.core.JdbcTemplate;
import org.springframework.transaction.annotation.Transactional;

import java.time.LocalDate;
import java.time.LocalDateTime;
import java.util.UUID;

import static org.junit.jupiter.api.Assertions.*;

@SpringBootTest(properties = "logging.level.com.innocence.server=INFO")
@Transactional
class StatsOverviewIntegrationTest {
    @Autowired JdbcTemplate db;
    @Autowired StatsService stats;
    @Autowired TeamService teams;
    @Autowired TeamMapper teamMapper;

    private final LocalDate today = LocalDate.now();

    private long user() {
        String id = UUID.randomUUID().toString().replace("-", "");
        db.update("insert into app_user(user_no,nickname) values(?,'Stats fixture')", id);
        return db.queryForObject("select id from app_user where user_no=?", Long.class, id);
    }

    private void focus(long owner, LocalDateTime created, LocalDateTime ended, int seconds) {
        db.update("""
                insert into study_timer_record(user_id,create_time,planned_end_time,actual_end_time,
                    status,duration_seconds,completed_pomodoro_count) values(?,?,?,?,'finished',?,1)
                """, owner, created, created.plusMinutes(20), ended, seconds);
    }

    private void plan(long owner, long stranger) {
        db.update("insert into daily_plan(user_id,plan_date) values(?,?)", owner, today);
        Long plan = db.queryForObject("select id from daily_plan where user_id=?", Long.class, owner);
        // A malformed foreign child must count towards neither account.
        db.update("""
                insert into daily_plan_item(plan_id,user_id,title,status)
                values(?,?,'one',1),(?,?,'two',0),(?,?,'foreign',1)
                """, plan, owner, plan, owner, plan, stranger);
    }

    @Test
    void allTimeCombinesOnlyOwnersRecordedDaysThroughToday() {
        long owner = user(), stranger = user();
        var early = today.minusYears(3);
        var failed = today.minusDays(75);
        var checked = today.minusDays(45);
        var future = today.plusDays(1);
        focus(owner, early.atStartOfDay(), null, 600);
        focus(owner, early.atStartOfDay(), today.atStartOfDay(), 180);
        focus(owner, today.atStartOfDay(), future.atStartOfDay(), 900);
        focus(stranger, early.atStartOfDay(), null, 3600);
        plan(owner, stranger);
        db.update("insert into daily_plan(user_id,plan_date) values(?,?),(?,?)",
                owner, early, owner, future);
        db.update("""
                insert into daily_plan_item(plan_id,user_id,title,status)
                select id,user_id,'done',1 from daily_plan where user_id=? and plan_date<>?
                """, owner, today);
        db.update("insert into check_in_record(user_id,check_in_date) values(?,?),(?,?),(?,?)",
                owner, checked, owner, future, stranger, early);
        db.update("""
                insert into check_in_fail_record(user_id,check_in_date,attempt_count,latest_reason)
                values(?,?,3,'before'),(?,?,7,'future'),(?,?,8,'other')
                """, owner, failed, owner, future, stranger, failed);

        var all = stats.getOverview(owner, 0);
        assertEquals(0, all.getRangeDays());
        assertEquals(13, all.getTotalStudyDurationMinutes());
        assertEquals(2, all.getTotalPomodoroCompleted());
        assertEquals(2, all.getActivePlanDays());
        assertEquals(67, all.getPlanCompletionRate());
        assertEquals(1, all.getTotalCheckInDays());
        assertEquals(50, all.getCheckInSuccessRate());
        assertEquals(3, all.getTotalFailedCheckInAttempts());
        assertEquals(1, all.getFailures().size());
        assertEquals(3, all.getTrend().get(1).getFailedCheckInAttempts());
        var dates = java.util.List.of(early.toString(), failed.toString(), checked.toString(), today.toString());
        assertEquals(dates, all.getTrend().stream().map(day -> day.getDate()).toList());
        assertEquals(dates, stats.getTrend(owner, "all").getXAxis());
        assertEquals(3, stats.getOverview(owner, 30).getTotalStudyDurationMinutes());
        assertTrue(stats.getOverview(user(), 0).getTrend().isEmpty());
    }

    @Test
    void indexedRangesUseCreationTimeOnlyWhenActualEndIsMissing() {
        long owner = user();
        var first = today.minusDays(29).atStartOfDay();
        var last = today.plusDays(1).atStartOfDay();
        focus(owner, first.minusSeconds(1), null, 3600);
        focus(owner, first, null, 600);
        focus(owner, first.minusDays(1), first.plusMinutes(2), 120);
        focus(owner, last.minusSeconds(1), null, 180);
        focus(owner, last, null, 3600);
        focus(owner, today.atStartOfDay(), last, 3600);
        focus(owner, today.atStartOfDay(), today.atTime(11, 0), 300);
        db.update("""
                insert into study_timer_record(user_id,create_time,planned_end_time,status,duration_seconds)
                values(?,?,?,'paused',3600)
                """, owner, today.atStartOfDay(), last);

        var month = stats.getOverview(owner, 30);
        assertEquals(20, month.getTotalStudyDurationMinutes());
        assertEquals(4, month.getTotalPomodoroCompleted());
        assertEquals(12, month.getTrend().getFirst().getStudyDurationMinutes());
        assertEquals(8, month.getTrend().getLast().getStudyDurationMinutes());
        assertEquals(8, stats.getOverview(owner, 7).getTotalStudyDurationMinutes());
    }

    @Test
    void dailyTotalsKeepSparseDatesBoundariesAndFailuresWithoutMultiplyingTasks() {
        long owner = user(), stranger = user();
        LocalDateTime start = today.minusDays(6).atStartOfDay();
        focus(owner, start.minusDays(1), start, 600);
        focus(owner, start, start.minusSeconds(1), 1200);
        focus(owner, today.atStartOfDay(), today.plusDays(1).atStartOfDay(), 1800);
        focus(owner, today.atStartOfDay(), null, 120);
        focus(owner, today.atStartOfDay(), today.atTime(23, 59, 59), 180);
        focus(stranger, today.atStartOfDay(), null, 3600);
        plan(owner, stranger);
        db.update("insert into check_in_record(user_id,check_in_date) values(?,?),(?,?)",
                owner, today, owner, today.minusDays(1));
        db.update("""
                insert into check_in_fail_record(user_id,check_in_date,attempt_count,latest_reason)
                values(?,?,2,'today'),(?,?,3,'earlier'),(?,?,9,'other')
                """, owner, today, owner, today.minusDays(2), stranger, today);

        var overview = stats.getOverview(owner, 7);
        assertEquals(15, overview.getTotalStudyDurationMinutes());
        assertEquals(3, overview.getTotalPomodoroCompleted());
        assertEquals(1, overview.getActivePlanDays());
        assertEquals(50, overview.getPlanCompletionRate());
        assertEquals(2, overview.getTotalCheckInDays());
        assertEquals(5, overview.getTotalFailedCheckInAttempts());
        assertEquals(2, overview.getFailures().size());
        assertEquals("today", overview.getFailures().getFirst().getLatestReason());
        assertEquals(10, overview.getTrend().getFirst().getStudyDurationMinutes());
        assertEquals(3, overview.getTrend().get(4).getFailedCheckInAttempts());
        assertEquals(1, overview.getTrend().get(5).getCheckInSuccessCount());
        assertEquals(2, overview.getTrend().getLast().getPlanTotalCount());
        assertEquals(5, overview.getTrend().getLast().getStudyDurationMinutes());
        assertTrue(overview.getTeammates().isEmpty());
        var trend = stats.getTrend(owner, "7d");
        for (int index = 0; index < 7; index++) {
            var day = overview.getTrend().get(index);
            assertEquals(day.getStudyDurationMinutes(), trend.getSeries().get(0).getData().get(index));
            assertEquals(day.getPomodoroCompletedCount(), trend.getSeries().get(1).getData().get(index));
            assertEquals(day.getPlanCompletionRate(), trend.getSeries().get(2).getData().get(index));
            assertEquals(day.getCheckInSuccessRate(), trend.getSeries().get(3).getData().get(index));
        }
    }

    @Test
    void teammateTotalsRespectMembershipActivityDayWindowAndReminderSender() {
        long owner = user(), member = user(), stranger = user();
        String code = UUID.randomUUID().toString().substring(0, 12);
        db.update("insert into study_team(team_name,invite_code,owner_user_id) values('Stats',?,?)", code, owner);
        Long team = db.queryForObject("select id from study_team where invite_code=?", Long.class, code);
        db.update("""
                insert into study_team_member(team_id,user_id,role,status)
                values(?,?,'owner',1),(?,?,'member',1),(?,?,'member',0)
                """, team, owner, team, member, team, stranger);
        db.update("""
                insert into study_team_reminder(team_id,from_user_id,to_user_id,create_time)
                values(?,?,?,?),(?,?,?,?),(?,?,?,?)
                """, team, owner, member, today.atStartOfDay(), team, stranger, member, today.atStartOfDay(),
                team, owner, member, today.minusDays(1).atStartOfDay());
        plan(member, owner);
        focus(member, today.atStartOfDay(), null, 120);
        focus(member, today.minusDays(2).atStartOfDay(), today.atStartOfDay(), 300);
        focus(member, today.minusDays(1).atStartOfDay(), null, 600);
        focus(stranger, today.atStartOfDay(), null, 3600);
        db.update("""
                insert into study_timer_record(user_id,planned_end_time,status,task_name,duration_seconds)
                values(?,?,'active','Current',3600),(?,?,'active','Other',3600)
                """, member, today.plusDays(1).atStartOfDay(), stranger, today.plusDays(1).atStartOfDay());
        var teammates = stats.getOverview(owner, 30).getTeammates();
        assertEquals(1, teammates.size());
        var row = teammates.getFirst();
        assertEquals(member, row.getUserId());
        assertEquals(17, row.getTotalStudyDurationMinutes());
        assertEquals(7, row.getTodayStudyDurationMinutes());
        assertEquals(2, row.getTodayTotalCount());
        assertEquals(1, row.getTodayCompletedCount());
        assertEquals(1, row.getReminderCountToday());
        assertTrue(row.isActiveStudy());
        assertEquals("Current", row.getActiveTaskName());
        var members = teams.getCurrentTeam(owner).getMembers();
        assertEquals(2, members.size());
        assertEquals(owner, members.getFirst().getUserId());
        assertEquals(0, members.getFirst().getTodayTotalCount());
        assertEquals(7, members.getLast().getTodayStudyDurationMinutes());
        assertTrue(teams.getTeammateStats(stranger).isEmpty());
        assertEquals(1, teamMapper.updateTeamMemberStatus(team, owner, 0));
        assertTrue(teams.getTeammateStats(owner).isEmpty());
        assertEquals(1, teamMapper.updateTeamMemberStatus(team, owner, 1));
        assertEquals(1, teams.getTeammateStats(owner).size());
        assertEquals(1, teamMapper.updateTeamStatus(team, 0));
        assertTrue(teams.getTeammateStats(owner).isEmpty());
    }
}
