CREATE TABLE IF NOT EXISTS daily_completion_operation
(
    user_id BIGINT NOT NULL,
    operation_id CHAR(36) NOT NULL,
    plan_date DATE NOT NULL,
    item_id BIGINT NOT NULL,
    completed TINYINT NOT NULL,
    base_revision BIGINT NOT NULL,
    previous_id CHAR(36) NULL,
    outcome VARCHAR(16) NOT NULL,
    applied_revision BIGINT NOT NULL,
    update_time DATETIME(6) NOT NULL,
    PRIMARY KEY (user_id, operation_id),
    KEY idx_item_completion (user_id, item_id, outcome, applied_revision)
);
