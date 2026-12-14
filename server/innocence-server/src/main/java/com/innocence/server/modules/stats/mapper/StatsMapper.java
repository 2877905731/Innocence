package com.innocence.server.modules.stats.mapper;

import com.innocence.server.modules.stats.domain.StatsDayValue;
import com.innocence.server.modules.stats.domain.StatsFailureDayValue;
import org.apache.ibatis.annotations.Mapper;
import org.apache.ibatis.annotations.Param;

import java.time.LocalDate;
import java.util.List;

@Mapper
public interface StatsMapper {

    List<StatsDayValue> findDailyStats(
            @Param("userId") Long userId,
            @Param("startDate") LocalDate startDate,
            @Param("endDate") LocalDate endDate
    );

    List<LocalDate> findFailureDates(
            @Param("userId") Long userId,
            @Param("endDate") LocalDate endDate
    );

    List<StatsFailureDayValue> findFailureRecords(
            @Param("userId") Long userId,
            @Param("startDate") LocalDate startDate,
            @Param("endDate") LocalDate endDate
    );
}
