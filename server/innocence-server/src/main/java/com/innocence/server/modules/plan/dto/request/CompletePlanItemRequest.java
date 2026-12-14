package com.innocence.server.modules.plan.dto.request;

import jakarta.validation.constraints.Max;
import jakarta.validation.constraints.Min;
import jakarta.validation.constraints.NotBlank;
import jakarta.validation.constraints.NotNull;
import jakarta.validation.constraints.PositiveOrZero;
import java.time.LocalDate;
import java.time.OffsetDateTime;
import java.util.UUID;

public record CompletePlanItemRequest(
        @NotNull LocalDate planDate,
        @NotBlank String clientEntityId,
        @NotNull Boolean completed,
        @NotNull @PositiveOrZero Long baseRevision,
        @NotNull UUID operationId,
        UUID previousOperationId,
        @NotNull OffsetDateTime clientTime,
        @NotNull @Min(1) @Max(1) Integer clientVersion
) {}
