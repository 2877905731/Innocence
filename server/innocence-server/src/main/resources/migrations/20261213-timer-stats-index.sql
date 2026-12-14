-- MySQL 8. Run once on existing databases that do not execute schema.sql.
-- Repeat execution preserves the existing index. No timer data is rewritten.
SET @timer_stats_index_sql = (
    SELECT IF(EXISTS(
        SELECT 1 FROM information_schema.STATISTICS
        WHERE TABLE_SCHEMA = DATABASE() AND TABLE_NAME = 'study_timer_record'
          AND INDEX_NAME = 'idx_timer_stats_range'
    ), 'SELECT 1',
    'ALTER TABLE study_timer_record ADD INDEX idx_timer_stats_range (user_id, status, actual_end_time, create_time, duration_seconds, completed_pomodoro_count), ALGORITHM=INPLACE, LOCK=NONE')
);
PREPARE timer_stats_index_stmt FROM @timer_stats_index_sql;
EXECUTE timer_stats_index_stmt;
DEALLOCATE PREPARE timer_stats_index_stmt;
