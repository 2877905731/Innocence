package com.innocence.server.modules.stats.service;

import com.innocence.server.common.exception.BusinessException;
import com.innocence.server.modules.stats.dto.response.StatsTrendResponse;
import com.innocence.server.modules.stats.mapper.StatsMapper;
import com.innocence.server.modules.team.service.TeamService;
import com.innocence.server.modules.stats.domain.StatsDayValue;
import java.time.LocalDate;
import java.util.List;
import static org.mockito.Mockito.verifyNoInteractions;
import static org.mockito.Mockito.verify;
import static org.mockito.Mockito.never;
import org.junit.jupiter.api.BeforeEach;
import org.junit.jupiter.api.Test;

import static org.junit.jupiter.api.Assertions.assertEquals;
import static org.junit.jupiter.api.Assertions.assertThrows;
import static org.mockito.Mockito.mock;
import static org.mockito.Mockito.when;

class StatsServiceTest {

    private StatsMapper statsMapper;
    private TeamService teamService;
    private StatsService statsService;

    @BeforeEach
    void setUp() {
        statsMapper = mock(StatsMapper.class);
        teamService = mock(TeamService.class);
        statsService = new StatsService(statsMapper, teamService);
    }

    @Test
    void returnsSevenDayXAxisAndSeriesByDefault() {
        LocalDate today = LocalDate.now();
        StatsDayValue focus = new StatsDayValue();
        focus.setStatsDate(today);
        focus.setDurationMinutes(53);
        focus.setCompletedPomodoros(2);
        when(statsMapper.findDailyStats(7L, today.minusDays(6), today)).thenReturn(List.of(focus));

        StatsTrendResponse response = statsService.getTrend(7L, null);
        assertEquals(53, response.getSeries().get(0).getData().get(6));
        assertEquals(2, response.getSeries().get(1).getData().get(6));
        verifyNoInteractions(teamService);
        verify(statsMapper, never()).findFailureRecords(7L, today.minusDays(6), today);

        assertEquals(7, response.getXAxis().size());
        assertEquals(4, response.getSeries().size());
        assertEquals(7, response.getSeries().get(0).getData().size());
    }

    @Test
    void allTimeHasNoArtificialLowerBoundOrEmptyDays() {
        LocalDate today = LocalDate.now();
        var result = statsService.getOverview(7L, 0);
        assertEquals(0, result.getRangeDays());
        assertEquals(0, result.getTotalStudyDurationMinutes());
        assertEquals(0, result.getPlanCompletionRate());
        assertEquals(List.of(), result.getTrend());
        assertEquals(List.of(), result.getFailures());
        verify(statsMapper).findDailyStats(7L, null, today);
        verify(statsMapper).findFailureRecords(7L, null, today);
        assertEquals(7, statsService.getOverview(7L, null).getRangeDays());
        assertThrows(BusinessException.class, () -> statsService.getOverview(7L, -1));
        assertThrows(BusinessException.class, () -> statsService.getOverview(7L, 90));
    }

    @Test
    void allTimeTrendIncludesFailureOnlyDaysWithoutReadingReasons() {
        LocalDate today = LocalDate.now();
        LocalDate failureDate = today.minusYears(3);
        when(statsMapper.findFailureDates(7L, today)).thenReturn(List.of(failureDate));
        var result = statsService.getTrend(7L, "all");
        assertEquals(List.of(failureDate.toString()), result.getXAxis());
        assertEquals(List.of(0), result.getSeries().get(0).getData());
        verify(statsMapper, never()).findFailureRecords(7L, null, today);
    }

    @Test
    void acceptsThirtyDayRangeType() {
        StatsTrendResponse response = statsService.getTrend(7L, "30D");

        assertEquals(30, response.getXAxis().size());
    }

    @Test
    void rejectsUnsupportedRangeType() {
        assertThrows(BusinessException.class, () -> statsService.getTrend(7L, "90d"));
    }
}
