package com.innocence.server.modules.plan.domain;

import java.time.LocalDate;
import java.time.LocalDateTime;

public record CompletionReceipt(
        String operationId, LocalDate planDate, Long itemId, Boolean completed,
        Long baseRevision, String previousId, String outcome, Long appliedRevision,
        LocalDateTime updateTime
) {}
