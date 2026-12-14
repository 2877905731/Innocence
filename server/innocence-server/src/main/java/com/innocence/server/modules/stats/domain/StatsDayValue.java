package com.innocence.server.modules.stats.domain;

import java.time.LocalDate;

public class StatsDayValue {

    private LocalDate statsDate;
    private Integer durationMinutes;
    private Integer completedPomodoros;
    private Integer completedCount;
    private Integer totalCount;
    private Integer successCount;

    public Integer getCompletedCount() {
        return completedCount;
    }

    public void setCompletedCount(Integer completedCount) {
        this.completedCount = completedCount;
    }

    public Integer getTotalCount() {
        return totalCount;
    }

    public void setTotalCount(Integer totalCount) {
        this.totalCount = totalCount;
    }

    public Integer getSuccessCount() {
        return successCount;
    }

    public void setSuccessCount(Integer successCount) {
        this.successCount = successCount;
    }

    public Integer getCompletedPomodoros() {
        return completedPomodoros;
    }

    public void setCompletedPomodoros(Integer completedPomodoros) {
        this.completedPomodoros = completedPomodoros;
    }

    public LocalDate getStatsDate() {
        return statsDate;
    }

    public void setStatsDate(LocalDate statsDate) {
        this.statsDate = statsDate;
    }

    public Integer getDurationMinutes() {
        return durationMinutes;
    }

    public void setDurationMinutes(Integer durationMinutes) {
        this.durationMinutes = durationMinutes;
    }
}
