package com.innocence.server.modules.plan.dto.response;

import java.time.LocalDateTime;

public record CompletePlanItemResponse(String operationId, String outcome, long appliedRevision,
                                       LocalDateTime updateTime, TodayPlanResponse plan) {}
