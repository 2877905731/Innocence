package com.innocence.server.modules.plan.service;

import com.innocence.server.common.sync.HomeChange;
import org.springframework.context.ApplicationEventPublisher;

import com.innocence.server.common.exception.BusinessException;
import com.innocence.server.common.exception.ErrorCode;
import com.innocence.server.modules.notification.service.NotificationService;
import com.innocence.server.modules.plan.domain.DailyPlan;
import com.innocence.server.modules.plan.domain.DailyPlanItem;
import com.innocence.server.modules.plan.domain.CompletionReceipt;
import com.innocence.server.modules.plan.dto.request.CompletePlanItemRequest;
import com.innocence.server.modules.plan.dto.response.CompletePlanItemResponse;
import com.innocence.server.modules.plan.domain.WeeklyPlanTemplate;
import com.innocence.server.modules.plan.domain.WeeklyPlanTemplateItem;
import com.innocence.server.modules.plan.domain.AnnualPlanSegment;
import com.innocence.server.modules.plan.domain.AnnualPlanSubtask;
import com.innocence.server.modules.plan.dto.request.AnnualPlanSubtaskRequest;
import com.innocence.server.modules.plan.dto.request.ApplyDayTemplateBatchRequest;
import com.innocence.server.modules.plan.dto.request.SaveAnnualPlanSegmentRequest;
import com.innocence.server.modules.plan.dto.request.ApplyWeeklyTemplateRequest;
import com.innocence.server.modules.plan.dto.request.SaveTodayPlanRequest;
import com.innocence.server.modules.plan.dto.request.TodayPlanItemRequest;
import com.innocence.server.modules.plan.dto.request.SaveWeeklyTemplateRequest;
import com.innocence.server.modules.plan.dto.response.WeekPlanDayResponse;
import com.innocence.server.modules.plan.dto.response.WeekPlanOverviewResponse;
import com.innocence.server.modules.plan.dto.response.TodayPlanItemResponse;
import com.innocence.server.modules.plan.dto.response.TodayPlanResponse;
import com.innocence.server.modules.plan.dto.response.WeeklyPlanTemplateResponse;
import com.innocence.server.modules.plan.dto.response.MonthPlanDayResponse;
import com.innocence.server.modules.plan.dto.response.MonthPlanOverviewResponse;
import com.innocence.server.modules.plan.dto.response.AnnualMonthSummaryResponse;
import com.innocence.server.modules.plan.dto.response.AnnualPlanOverviewResponse;
import com.innocence.server.modules.plan.dto.response.AnnualPlanSegmentResponse;
import com.innocence.server.modules.plan.dto.response.AnnualPlanSubtaskResponse;
import com.innocence.server.modules.plan.mapper.StudyPlanMapper;
import org.springframework.stereotype.Service;
import org.springframework.transaction.annotation.Transactional;

import java.time.LocalDate;
import java.time.LocalDateTime;
import java.time.temporal.ChronoUnit;
import java.util.Objects;
import java.time.YearMonth;
import java.time.format.TextStyle;
import java.util.ArrayList;
import java.util.Comparator;
import java.util.HashMap;
import java.util.List;
import java.util.Locale;
import java.util.Map;
import java.util.LinkedHashSet;
import java.util.UUID;

@Service
public class StudyPlanService {

    private final StudyPlanMapper studyPlanMapper;
    private final NotificationService notificationService;
    private final ApplicationEventPublisher events;

    public StudyPlanService(
            StudyPlanMapper studyPlanMapper,
            NotificationService notificationService,
            ApplicationEventPublisher events
    ) {
        this.studyPlanMapper = studyPlanMapper;
        this.notificationService = notificationService;
        this.events = events;
    }

    @Transactional(readOnly = true)
    public TodayPlanResponse getTodayPlan(Long userId, LocalDate planDate) {
        LocalDate normalizedPlanDate = normalizePlanDate(planDate);
        DailyPlan plan = studyPlanMapper.findDailyPlanByUserIdAndDate(userId, normalizedPlanDate);
        TodayPlanResponse response = plan == null ? emptyPlan(normalizedPlanDate)
                : buildPlanResponse(plan, studyPlanMapper.findDailyPlanItemsByPlanId(plan.getId()));
        Long revision = studyPlanMapper.findDayRevision(userId, normalizedPlanDate);
        response.setDayRevision(revision == null ? 0 : revision);
        return response;
    }

    @Transactional(readOnly = true)
    public WeekPlanOverviewResponse getWeekPlanOverview(Long userId, LocalDate anchorDate) {
        LocalDate normalizedAnchorDate = normalizePlanDate(anchorDate);
        LocalDate weekStart = startOfWeek(normalizedAnchorDate);
        LocalDate weekEnd = weekStart.plusDays(6);

        List<DailyPlan> plans = studyPlanMapper.findDailyPlansByUserIdAndDateRange(userId, weekStart, weekEnd);
        Map<Long, List<DailyPlanItem>> itemsByPlanId = new HashMap<>();
        if (!plans.isEmpty()) {
            List<Long> planIds = plans.stream()
                    .map(DailyPlan::getId)
                    .toList();
            List<DailyPlanItem> items = studyPlanMapper.findDailyPlanItemsByPlanIds(planIds);
            for (DailyPlanItem item : items) {
                itemsByPlanId.computeIfAbsent(item.getPlanId(), key -> new ArrayList<>()).add(item);
            }
        }

        Map<LocalDate, DailyPlan> planByDate = new HashMap<>();
        for (DailyPlan plan : plans) {
            planByDate.put(plan.getPlanDate(), plan);
        }

        List<WeekPlanDayResponse> days = new ArrayList<>();
        LocalDate today = LocalDate.now();
        for (int offset = 0; offset < 7; offset++) {
            LocalDate currentDate = weekStart.plusDays(offset);
            DailyPlan plan = planByDate.get(currentDate);

            WeekPlanDayResponse dayResponse = new WeekPlanDayResponse();
            dayResponse.setPlanDate(currentDate.toString());
            dayResponse.setWeekdayLabel(currentDate.getDayOfWeek().getDisplayName(TextStyle.SHORT, Locale.ENGLISH));
            dayResponse.setToday(currentDate.equals(today));

            if (plan == null) {
                dayResponse.setHasPlan(false);
                dayResponse.setPlanName("No plan");
                dayResponse.setCompletedCount(0);
                dayResponse.setTotalCount(0);
                dayResponse.setTotalPlannedMinutes(0);
                dayResponse.setCompletedPlannedMinutes(0);
            } else {
                TodayPlanResponse planResponse = buildPlanResponse(
                        plan,
                        itemsByPlanId.getOrDefault(plan.getId(), List.of())
                );
                dayResponse.setHasPlan(true);
                dayResponse.setPlanName(planResponse.getPlanName());
                dayResponse.setCompletedCount(planResponse.getCompletedCount());
                dayResponse.setTotalCount(planResponse.getTotalCount());
                dayResponse.setTotalPlannedMinutes(planResponse.getTotalPlannedMinutes());
                dayResponse.setCompletedPlannedMinutes(planResponse.getCompletedPlannedMinutes());
            }

            days.add(dayResponse);
        }

        WeekPlanOverviewResponse response = new WeekPlanOverviewResponse();
        response.setWeekStartDate(weekStart.toString());
        response.setWeekEndDate(weekEnd.toString());
        response.setDays(days);
        return response;
    }

    @Transactional(readOnly = true)
    public MonthPlanOverviewResponse getMonthPlanOverview(Long userId, YearMonth month) {
        YearMonth normalizedMonth = month == null ? YearMonth.now() : month;
        LocalDate startDate = normalizedMonth.atDay(1);
        LocalDate endDate = normalizedMonth.atEndOfMonth();
        List<DailyPlan> plans = studyPlanMapper.findDailyPlansByUserIdAndDateRange(
                userId,
                startDate,
                endDate
        );
        Map<LocalDate, DailyPlan> planByDate = new HashMap<>();
        Map<Long, List<DailyPlanItem>> itemsByPlanId = loadItemsByPlanId(plans);
        for (DailyPlan plan : plans) {
            planByDate.put(plan.getPlanDate(), plan);
        }

        List<MonthPlanDayResponse> days = new ArrayList<>();
        for (int day = 1; day <= normalizedMonth.lengthOfMonth(); day++) {
            LocalDate date = normalizedMonth.atDay(day);
            DailyPlan plan = planByDate.get(date);
            if (plan == null) {
                days.add(new MonthPlanDayResponse(
                        date.toString(), false, "", 0, 0, 0, false
                ));
                continue;
            }
            TodayPlanResponse summary = buildPlanResponse(
                    plan,
                    itemsByPlanId.getOrDefault(plan.getId(), List.of())
            );
            days.add(new MonthPlanDayResponse(
                    date.toString(),
                    summary.getTotalCount() > 0,
                    summary.getPlanName(),
                    summary.getCompletedCount(),
                    summary.getTotalCount(),
                    summary.getTotalPlannedMinutes(),
                    false
            ));
        }
        return new MonthPlanOverviewResponse(normalizedMonth.toString(), days);
    }

    @Transactional(readOnly = true)
    public AnnualPlanOverviewResponse getAnnualPlanOverview(Long userId, int year) {
        LocalDate startDate = LocalDate.of(year, 1, 1);
        LocalDate endDate = LocalDate.of(year, 12, 31);
        List<DailyPlan> plans = studyPlanMapper.findDailyPlansByUserIdAndDateRange(
                userId,
                startDate,
                endDate
        );
        Map<Long, List<DailyPlanItem>> itemsByPlanId = loadItemsByPlanId(plans);
        List<AnnualMonthSummaryResponse> months = new ArrayList<>();
        for (int month = 1; month <= 12; month++) {
            int plannedDayCount = 0;
            int completedTaskCount = 0;
            int totalTaskCount = 0;
            int totalPlannedMinutes = 0;
            for (DailyPlan plan : plans) {
                if (plan.getPlanDate().getMonthValue() != month) {
                    continue;
                }
                TodayPlanResponse summary = buildPlanResponse(
                        plan,
                        itemsByPlanId.getOrDefault(plan.getId(), List.of())
                );
                if (summary.getTotalCount() > 0) {
                    plannedDayCount++;
                }
                completedTaskCount += summary.getCompletedCount();
                totalTaskCount += summary.getTotalCount();
                totalPlannedMinutes += summary.getTotalPlannedMinutes();
            }
            months.add(new AnnualMonthSummaryResponse(
                    month,
                    plannedDayCount,
                    completedTaskCount,
                    totalTaskCount,
                    totalPlannedMinutes
            ));
        }
        List<AnnualPlanSegment> parents = studyPlanMapper.findAnnualSegmentsByUserIdAndYear(userId, year);
        Map<Long, List<AnnualPlanSubtask>> bySegment = new HashMap<>();
        if (!parents.isEmpty()) {
            for (AnnualPlanSubtask task : studyPlanMapper.findAnnualSubtasksByUserIdAndYear(userId, year)) {
                bySegment.computeIfAbsent(task.getSegmentId(), key -> new ArrayList<>()).add(task);
            }
        }
        List<AnnualPlanSegmentResponse> segments = parents.stream()
                .map(segment -> buildAnnualSegmentResponse(segment, bySegment.getOrDefault(segment.getId(), List.of())))
                .toList();
        return new AnnualPlanOverviewResponse(year, months, segments);
    }

    @Transactional
    public TodayPlanResponse saveTodayPlan(Long userId, SaveTodayPlanRequest request) {
        LocalDate normalizedPlanDate = normalizePlanDate(request.getPlanDate());
        String planName = normalizePlanName(request.getPlanName());
        List<TodayPlanItemRequest> requestItems = request.getItems() == null ? new ArrayList<>() : request.getItems();
        validateShortPlanItems(requestItems);

        long version = lockDay(userId, normalizedPlanDate);
        if (request.getBaseRevision() != null && request.getBaseRevision() != version) {
            throw new BusinessException(4101, "日计划已在其他设备更新，请核对最新计划后再保存。");
        }

        DailyPlan existingPlan = studyPlanMapper.findDailyPlanByUserIdAndDate(userId, normalizedPlanDate);
        boolean shouldClearPlan = requestItems.isEmpty() && (request.getPlanName() == null || request.getPlanName().isBlank());

        if (shouldClearPlan) {
            if (existingPlan != null) {
                studyPlanMapper.deleteDailyPlanItemsByPlanId(existingPlan.getId());
                studyPlanMapper.deleteDailyPlanById(existingPlan.getId());
            }
            advanceDay(userId, normalizedPlanDate);
            return getTodayPlan(userId, normalizedPlanDate);
        }

        DailyPlan targetPlan = existingPlan;
        if (targetPlan == null) {
            targetPlan = new DailyPlan();
            targetPlan.setUserId(userId);
            targetPlan.setPlanDate(normalizedPlanDate);
            targetPlan.setPlanName(planName);
            targetPlan.setPlanType(resolvePlanType(requestItems));
            studyPlanMapper.insertDailyPlan(targetPlan);
        } else {
            targetPlan.setPlanName(planName);
            targetPlan.setPlanType(resolvePlanType(requestItems));
            studyPlanMapper.updateDailyPlan(targetPlan);
            studyPlanMapper.deleteDailyPlanItemsByPlanId(targetPlan.getId());
        }

        int sortOrder = 0;
        for (TodayPlanItemRequest requestItem : requestItems) {
            DailyPlanItem item = new DailyPlanItem();
            item.setPlanId(targetPlan.getId());
            item.setUserId(userId);
            item.setTitle(requestItem.getTitle().trim());
            item.setStatus(Boolean.TRUE.equals(requestItem.getCompleted()) ? 1 : 0);
            item.setPlannedMinutes(resolvePlannedMinutes(requestItem));
            item.setActualMinutes(defaultNumber(requestItem.getActualMinutes()));
            item.setStartSlot(requestItem.getStartSlot());
            item.setEndSlot(requestItem.getEndSlot());
            item.setSortOrder(sortOrder++);
            studyPlanMapper.insertDailyPlanItem(item);
        }

        advanceDay(userId, normalizedPlanDate);
        TodayPlanResponse response = getTodayPlan(userId, normalizedPlanDate);
        notificationService.createPlanCompletionNotifications(
                userId,
                response.getPlanDate(),
                response.getPlanName(),
                response.getCompletedCount(),
                response.getTotalCount()
        );
        return response;
    }

    @Transactional
    public CompletePlanItemResponse completeItem(Long userId, Long itemId, CompletePlanItemRequest request) {
        if (itemId == null || itemId <= 0 || !itemId.toString().equals(request.clientEntityId())
                || request.operationId().equals(request.previousOperationId())) {
            throw new BusinessException(ErrorCode.VALIDATION_ERROR, "无效的任务或操作标识。");
        }
        LocalDate date = request.planDate();
        String operation = request.operationId().toString();
        String previous = Objects.toString(request.previousOperationId(), null);
        long revision = lockDay(userId, date);
        CompletionReceipt receipt = studyPlanMapper.completionReceipt(userId, operation);
        if (receipt != null) {
            if (!date.equals(receipt.planDate()) || !itemId.equals(receipt.itemId())
                    || !request.completed().equals(receipt.completed())
                    || !request.baseRevision().equals(receipt.baseRevision())
                    || !Objects.equals(previous, receipt.previousId())) {
                throw new BusinessException(ErrorCode.BAD_REQUEST, "该操作标识已用于其他请求。");
            }
            return new CompletePlanItemResponse(operation, receipt.outcome(), receipt.appliedRevision(),
                    receipt.updateTime(), getTodayPlan(userId, date));
        }

        DailyPlan day = studyPlanMapper.findDailyPlanByUserIdAndDate(userId, date);
        if (day == null) throw new BusinessException(ErrorCode.NOT_FOUND, "任务不存在。");
        DailyPlanItem item = studyPlanMapper.findDailyPlanItemsByPlanId(day.getId()).stream()
                .filter(row -> itemId.equals(row.getId()) && userId.equals(row.getUserId()))
                .findFirst().orElseThrow(() -> new BusinessException(ErrorCode.NOT_FOUND, "任务不存在。"));

        long observed = request.baseRevision();
        boolean conflict = observed > revision;
        if (previous != null) {
            CompletionReceipt prior = studyPlanMapper.completionReceipt(userId, previous);
            if (prior == null || !itemId.equals(prior.itemId()) || !date.equals(prior.planDate())
                    || "conflict".equals(prior.outcome())) {
                conflict = true;
            } else {
                // Rapid consecutive taps may have been queued before the first acknowledgement.
                observed = Math.max(observed, prior.appliedRevision());
            }
        }
        int target = request.completed() ? 1 : 0;
        boolean changed = !Objects.equals(item.getStatus(), target);
        if (changed && observed < revision) {
            Long lastChange = studyPlanMapper.lastCompletionRevision(userId, itemId);
            if (lastChange != null && lastChange > observed) conflict = true;
        }
        String outcome = conflict ? "conflict" : changed ? "applied" : "unchanged";
        if (changed && !conflict) {
            if (studyPlanMapper.setItemCompletion(userId, day.getId(), itemId, target) != 1) {
                throw new BusinessException(ErrorCode.NOT_FOUND, "任务不存在。");
            }
            advanceDay(userId, date);
            revision++;
        }
        TodayPlanResponse plan = getTodayPlan(userId, date);
        if (changed && !conflict) {
            notificationService.createPlanCompletionNotifications(userId, plan.getPlanDate(),
                    plan.getPlanName(), plan.getCompletedCount(), plan.getTotalCount());
        }
        LocalDateTime time = LocalDateTime.now().truncatedTo(ChronoUnit.MICROS);
        studyPlanMapper.insertCompletionReceipt(userId, new CompletionReceipt(operation, date, itemId,
                request.completed(), request.baseRevision(), previous, outcome, revision, time));
        return new CompletePlanItemResponse(operation, outcome, revision, time, plan);
    }

    void advanceDay(Long userId, LocalDate date) {
        studyPlanMapper.advanceDayRevision(userId, date);
        events.publishEvent(HomeChange.plan(userId));
    }

    /** Common lock order: owner first, then date, including legacy saves and template imports. */
    public long lockDay(Long userId, LocalDate date) {
        studyPlanMapper.lockPlanningOwner(userId);
        studyPlanMapper.ensureDayRevision(userId, date);
        Long revision = studyPlanMapper.lockDayRevision(userId, date);
        return revision == null ? 0 : revision;
    }

    public record AssistantAddition(TodayPlanResponse plan, List<DailyPlanItem> added, boolean createdPlan) {}

    @Transactional
    public AssistantAddition appendAssistantTasks(Long userId, LocalDate date, long expectedRevision,
                                                  List<TodayPlanItemRequest> additions) {
        long current = lockDay(userId, date);
        if (current != expectedRevision) throw new BusinessException(4101, "日计划已变化，请重新生成或校验。");
        DailyPlan plan = studyPlanMapper.findDailyPlanByUserIdAndDate(userId, date);
        List<DailyPlanItem> existing = plan == null ? List.of() : studyPlanMapper.findDailyPlanItemsByPlanId(plan.getId());
        List<TodayPlanItemRequest> combined = new ArrayList<>();
        for (DailyPlanItem item : existing) {
            TodayPlanItemRequest value = new TodayPlanItemRequest();
            value.setTitle(item.getTitle()); value.setPlannedMinutes(item.getPlannedMinutes());
            value.setStartSlot(item.getStartSlot()); value.setEndSlot(item.getEndSlot()); combined.add(value);
        }
        combined.addAll(additions); validateShortPlanItems(combined);
        if (additions.isEmpty()) return new AssistantAddition(getTodayPlan(userId, date), List.of(), false);
        boolean created = plan == null;
        if (created) {
            plan = new DailyPlan(); plan.setUserId(userId); plan.setPlanDate(date);
            plan.setPlanName("Today"); plan.setPlanType("manual"); studyPlanMapper.insertDailyPlan(plan);
        }
        int order = existing.stream().mapToInt(DailyPlanItem::getSortOrder).max().orElse(-1) + 1;
        List<DailyPlanItem> added = new ArrayList<>();
        for (TodayPlanItemRequest request : additions) {
            DailyPlanItem item = new DailyPlanItem(); item.setUserId(userId); item.setPlanId(plan.getId());
            item.setTitle(request.getTitle().trim()); item.setStatus(0); item.setActualMinutes(0);
            item.setStartSlot(request.getStartSlot()); item.setEndSlot(request.getEndSlot());
            item.setPlannedMinutes((request.getEndSlot() - request.getStartSlot()) * 30);
            item.setSortOrder(order++); studyPlanMapper.insertDailyPlanItem(item); added.add(item);
        }
        advanceDay(userId, date);
        return new AssistantAddition(getTodayPlan(userId, date), List.copyOf(added), created);
    }

    @Transactional
    public TodayPlanResponse undoAssistantTasks(Long userId, LocalDate date, long expectedRevision,
                                               List<Long> itemIds, boolean createdPlan) {
        if (lockDay(userId, date) != expectedRevision)
            throw new BusinessException(4101, "日计划已变化，不能覆盖新修改撤销。");
        DailyPlan plan = studyPlanMapper.findDailyPlanByUserIdAndDate(userId, date);
        if (itemIds.isEmpty()) return getTodayPlan(userId, date);
        if (plan == null) throw new BusinessException(4101, "待撤销任务已变化。");
        List<DailyPlanItem> items = studyPlanMapper.findDailyPlanItemsByPlanId(plan.getId());
        for (Long id : itemIds) {
            DailyPlanItem item = items.stream().filter(value -> id.equals(value.getId())).findFirst()
                    .orElseThrow(() -> new BusinessException(4101, "待撤销任务已变化。"));
            if (item.getStatus() != 0 || item.getActualMinutes() > 0)
                throw new BusinessException(4101, "任务已有完成或学习记录，无法直接撤销。");
        }
        for (Long id : itemIds) studyPlanMapper.deleteAssistantItem(userId, plan.getId(), id);
        if (createdPlan && items.size() == itemIds.size()) studyPlanMapper.deleteDailyPlanById(plan.getId());
        advanceDay(userId, date);
        return getTodayPlan(userId, date);
    }

    @Transactional(readOnly = true)
    public List<WeeklyPlanTemplateResponse> getWeeklyTemplates(Long userId) {
        List<WeeklyPlanTemplate> templates = studyPlanMapper.findWeeklyTemplatesByUserId(userId);
        if (templates.isEmpty()) return List.of();
        Map<Long, List<WeeklyPlanTemplateItem>> byTemplate = new HashMap<>();
        for (WeeklyPlanTemplateItem item : studyPlanMapper.findTemplateItemsByUserId(userId)) {
            byTemplate.computeIfAbsent(item.getTemplateId(), key -> new ArrayList<>()).add(item);
        }
        return templates.stream()
                .map(template -> buildWeeklyTemplateResponse(template, byTemplate.getOrDefault(template.getId(), List.of())))
                .toList();
    }

    @Transactional(readOnly = true)
    public List<WeeklyPlanTemplateResponse> getDayTemplates(Long userId) {
        return getWeeklyTemplates(userId);
    }

    @Transactional
    public WeeklyPlanTemplateResponse saveWeeklyTemplate(Long userId, SaveWeeklyTemplateRequest request) {
        List<TodayPlanItemRequest> requestItems = request.getItems() == null ? new ArrayList<>() : request.getItems();
        if (requestItems.isEmpty()) {
            throw new BusinessException(ErrorCode.VALIDATION_ERROR, "Weekly template must contain at least one task.");
        }
        validateShortPlanItems(requestItems);

        String templateName = normalizeTemplateName(request.getTemplateName());
        String sourcePlanName = normalizePlanName(request.getSourcePlanName());
        WeeklyPlanTemplate existingTemplate =
                studyPlanMapper.findWeeklyTemplateByUserIdAndName(userId, templateName);

        WeeklyPlanTemplate targetTemplate = existingTemplate;
        if (targetTemplate == null) {
            targetTemplate = new WeeklyPlanTemplate();
            targetTemplate.setUserId(userId);
            targetTemplate.setTemplateName(templateName);
            targetTemplate.setSourcePlanName(sourcePlanName);
            studyPlanMapper.insertWeeklyPlanTemplate(targetTemplate);
        } else {
            targetTemplate.setSourcePlanName(sourcePlanName);
            studyPlanMapper.updateWeeklyPlanTemplate(targetTemplate);
            studyPlanMapper.deleteWeeklyPlanTemplateItemsByTemplateId(targetTemplate.getId());
        }

        int sortOrder = 0;
        for (TodayPlanItemRequest requestItem : requestItems) {
            WeeklyPlanTemplateItem item = new WeeklyPlanTemplateItem();
            item.setTemplateId(targetTemplate.getId());
            item.setUserId(userId);
            item.setTitle(requestItem.getTitle().trim());
            item.setPlannedMinutes(resolvePlannedMinutes(requestItem));
            item.setStartSlot(requestItem.getStartSlot());
            item.setEndSlot(requestItem.getEndSlot());
            item.setSortOrder(sortOrder++);
            studyPlanMapper.insertWeeklyPlanTemplateItem(item);
        }

        List<WeeklyPlanTemplateItem> savedItems =
                studyPlanMapper.findWeeklyTemplateItemsByTemplateId(targetTemplate.getId());
        return buildWeeklyTemplateResponse(targetTemplate, savedItems);
    }

    @Transactional
    public WeeklyPlanTemplateResponse saveDayTemplate(Long userId, SaveWeeklyTemplateRequest request) {
        return saveWeeklyTemplate(userId, request);
    }

    @Transactional
    public List<TodayPlanResponse> applyDayTemplateBatch(
            Long userId,
            Long templateId,
            ApplyDayTemplateBatchRequest request
    ) {
        if (request == null || request.getPlanDates().isEmpty()) {
            throw new BusinessException(ErrorCode.VALIDATION_ERROR, "At least one plan date is required.");
        }
        String strategy = request.getStrategy() == null
                ? "skip"
                : request.getStrategy().trim().toLowerCase(Locale.ROOT);
        if (!strategy.equals("skip") && !strategy.equals("overwrite")) {
            throw new BusinessException(ErrorCode.BAD_REQUEST, "Strategy must be skip or overwrite.");
        }
        WeeklyPlanTemplate template = studyPlanMapper.findWeeklyTemplateByIdAndUserId(templateId, userId);
        if (template == null) {
            throw new BusinessException(ErrorCode.NOT_FOUND, "Day template not found.");
        }

        List<TodayPlanResponse> results = new ArrayList<>();
        for (LocalDate planDate : new LinkedHashSet<>(request.getPlanDates())) {
            DailyPlan existing = studyPlanMapper.findDailyPlanByUserIdAndDate(userId, planDate);
            if (existing != null && strategy.equals("skip")) {
                results.add(getTodayPlan(userId, planDate));
                continue;
            }
            ApplyWeeklyTemplateRequest singleRequest = new ApplyWeeklyTemplateRequest();
            singleRequest.setPlanDate(planDate);
            results.add(applyWeeklyTemplate(userId, templateId, singleRequest));
        }
        return results;
    }

    @Transactional
    public AnnualPlanOverviewResponse saveAnnualSegment(
            Long userId,
            Long segmentId,
            SaveAnnualPlanSegmentRequest request
    ) {
        studyPlanMapper.lockPlanningOwner(userId);
        validateAnnualSegment(request);
        AnnualPlanSegment segment = segmentId == null
                ? null
                : studyPlanMapper.findAnnualSegmentByIdAndUserId(segmentId, userId);
        if (segmentId != null && segment == null) {
            throw new BusinessException(ErrorCode.NOT_FOUND, "Annual plan segment not found.");
        }
        if (segment == null && request.getClientEntityId() != null && !request.getClientEntityId().isBlank()) {
            segment = studyPlanMapper.findAnnualSegmentByClientEntityIdAndUserId(
                    request.getClientEntityId().trim(),
                    userId
            );
        }
        boolean creating = segment == null;
        if (creating) {
            segment = new AnnualPlanSegment();
            segment.setUserId(userId);
            segment.setClientEntityId(
                    request.getClientEntityId() == null || request.getClientEntityId().isBlank()
                            ? UUID.randomUUID().toString()
                            : request.getClientEntityId().trim()
            );
            segment.setRevision(1);
        } else {
            int expectedRevision = request.getRevision() == null ? 0 : request.getRevision();
            int currentRevision = segment.getRevision() == null ? 0 : segment.getRevision();
            if (expectedRevision > 0 && expectedRevision != currentRevision) {
                throw new BusinessException(ErrorCode.BAD_REQUEST, "Annual plan segment revision conflict.");
            }
            segment.setRevision(currentRevision + 1);
        }
        segment.setPlanYear(request.getYear());
        segment.setTitle(request.getTitle().trim());
        segment.setStartMonth(request.getStartMonth());
        segment.setEndMonth(request.getEndMonth());
        segment.setColorKey(normalizeColorKey(request.getColorKey()));
        segment.setSortOrder(request.getSortOrder() == null ? 0 : request.getSortOrder());
        segment.setNote(request.getNote() == null ? "" : request.getNote().trim());
        segment.setProgressPercent(request.getProgressPercent() == null
                ? (creating || segment.getProgressPercent() == null ? 0 : segment.getProgressPercent())
                : request.getProgressPercent());
        if (creating) {
            studyPlanMapper.insertAnnualPlanSegment(segment);
        } else {
            studyPlanMapper.updateAnnualPlanSegment(segment);
        }
        studyPlanMapper.deleteAnnualPlanSubtasksBySegmentIdAndUserId(
                segment.getId(),
                userId
        );
        int subtaskOrder = 0;
        for (AnnualPlanSubtaskRequest requestSubtask : request.getSubtasks()) {
            AnnualPlanSubtask subtask = new AnnualPlanSubtask();
            subtask.setSegmentId(segment.getId());
            subtask.setUserId(userId);
            subtask.setTitle(requestSubtask.getTitle().trim());
            subtask.setDetail(
                    requestSubtask.getDetail() == null
                            ? ""
                            : requestSubtask.getDetail().trim()
            );
            subtask.setStatus(Boolean.TRUE.equals(requestSubtask.getCompleted()) ? 1 : 0);
            subtask.setSortOrder(
                    requestSubtask.getSortOrder() == null
                            ? subtaskOrder
                            : requestSubtask.getSortOrder()
            );
            studyPlanMapper.insertAnnualPlanSubtask(subtask);
            subtaskOrder++;
        }
        return getAnnualPlanOverview(userId, request.getYear());
    }

    @Transactional
    public void deleteAnnualSegment(Long userId, Long segmentId) {
        studyPlanMapper.lockPlanningOwner(userId);
        AnnualPlanSegment segment = studyPlanMapper.findAnnualSegmentByIdAndUserId(segmentId, userId);
        if (segment == null) {
            throw new BusinessException(ErrorCode.NOT_FOUND, "Annual plan segment not found.");
        }
        studyPlanMapper.deleteAnnualPlanSubtasksBySegmentIdAndUserId(segmentId, userId);
        studyPlanMapper.deleteAnnualPlanSegmentByIdAndUserId(segmentId, userId);
    }

    @Transactional
    public TodayPlanResponse applyWeeklyTemplate(Long userId, Long templateId, ApplyWeeklyTemplateRequest request) {
        WeeklyPlanTemplate template = studyPlanMapper.findWeeklyTemplateByIdAndUserId(templateId, userId);
        if (template == null) {
            throw new BusinessException(ErrorCode.NOT_FOUND, "Weekly template not found.");
        }

        List<WeeklyPlanTemplateItem> templateItems =
                studyPlanMapper.findWeeklyTemplateItemsByTemplateId(template.getId());

        SaveTodayPlanRequest saveRequest = new SaveTodayPlanRequest();
        LocalDate targetDate = request == null || request.getPlanDate() == null
                ? LocalDate.now()
                : request.getPlanDate();
        saveRequest.setPlanDate(targetDate);
        saveRequest.setPlanName(template.getTemplateName());

        List<TodayPlanItemRequest> items = new ArrayList<>();
        for (WeeklyPlanTemplateItem templateItem : templateItems) {
            TodayPlanItemRequest itemRequest = new TodayPlanItemRequest();
            itemRequest.setTitle(templateItem.getTitle());
            itemRequest.setPlannedMinutes(templateItem.getPlannedMinutes());
            itemRequest.setActualMinutes(0);
            itemRequest.setCompleted(false);
            itemRequest.setStartSlot(templateItem.getStartSlot());
            itemRequest.setEndSlot(templateItem.getEndSlot());
            items.add(itemRequest);
        }
        saveRequest.setItems(items);
        return saveTodayPlan(userId, saveRequest);
    }

    @Transactional
    public void deleteWeeklyTemplate(Long userId, Long templateId) {
        WeeklyPlanTemplate template = studyPlanMapper.findWeeklyTemplateByIdAndUserId(templateId, userId);
        if (template == null) {
            throw new BusinessException(ErrorCode.NOT_FOUND, "Weekly template not found.");
        }

        studyPlanMapper.deleteWeeklyPlanTemplateItemsByTemplateId(templateId);
        studyPlanMapper.deleteWeeklyPlanTemplateByIdAndUserId(templateId, userId);
    }

    private Map<Long, List<DailyPlanItem>> loadItemsByPlanId(List<DailyPlan> plans) {
        Map<Long, List<DailyPlanItem>> itemsByPlanId = new HashMap<>();
        if (plans.isEmpty()) {
            return itemsByPlanId;
        }
        List<Long> planIds = plans.stream().map(DailyPlan::getId).toList();
        for (DailyPlanItem item : studyPlanMapper.findDailyPlanItemsByPlanIds(planIds)) {
            itemsByPlanId.computeIfAbsent(item.getPlanId(), key -> new ArrayList<>()).add(item);
        }
        return itemsByPlanId;
    }

    private AnnualPlanSegmentResponse buildAnnualSegmentResponse(
            AnnualPlanSegment segment, List<AnnualPlanSubtask> tasks) {
        List<AnnualPlanSubtaskResponse> subtasks = tasks.stream()
                .map(subtask -> new AnnualPlanSubtaskResponse(
                        String.valueOf(subtask.getId()),
                        subtask.getTitle(),
                        subtask.getDetail() == null ? "" : subtask.getDetail(),
                        subtask.getStatus() != null && subtask.getStatus() == 1,
                        subtask.getSortOrder() == null ? 0 : subtask.getSortOrder()
                ))
                .toList();
        return new AnnualPlanSegmentResponse(
                String.valueOf(segment.getId()),
                segment.getClientEntityId(),
                segment.getPlanYear() == null ? 0 : segment.getPlanYear(),
                segment.getTitle(),
                segment.getStartMonth() == null ? 1 : segment.getStartMonth(),
                segment.getEndMonth() == null ? 1 : segment.getEndMonth(),
                normalizeColorKey(segment.getColorKey()),
                segment.getSortOrder() == null ? 0 : segment.getSortOrder(),
                segment.getNote() == null ? "" : segment.getNote(),
                segment.getProgressPercent() == null ? 0 : segment.getProgressPercent(),
                segment.getRevision() == null ? 0 : segment.getRevision(),
                segment.getUpdateTime() == null ? "" : segment.getUpdateTime().toString(),
                subtasks
        );
    }

    private void validateAnnualSegment(SaveAnnualPlanSegmentRequest request) {
        if (request == null || request.getYear() == null || request.getYear() < 1
                || request.getYear() > 9999 || request.getTitle() == null
                || request.getTitle().isBlank() || request.getTitle().length() > 96) {
            throw new BusinessException(ErrorCode.VALIDATION_ERROR, "Annual task year and title are required.");
        }
        if (request.getStartMonth() == null || request.getEndMonth() == null
                || request.getStartMonth() < 1 || request.getStartMonth() > 12
                || request.getEndMonth() < 1 || request.getEndMonth() > 12) {
            throw new BusinessException(ErrorCode.VALIDATION_ERROR, "Start and end month must be within 1...12.");
        }
        if (request.getStartMonth() > request.getEndMonth()) {
            throw new BusinessException(ErrorCode.BAD_REQUEST, "Start month must not be after end month.");
        }
        if (request.getProgressPercent() != null
                && (request.getProgressPercent() < 0 || request.getProgressPercent() > 100)) {
            throw new BusinessException(ErrorCode.VALIDATION_ERROR, "Annual task progress must be within 0...100.");
        }
        if (request.getSubtasks().size() > 100) {
            throw new BusinessException(ErrorCode.VALIDATION_ERROR, "An annual task supports at most 100 subtasks.");
        }
        for (AnnualPlanSubtaskRequest subtask : request.getSubtasks()) {
            if (subtask == null || subtask.getTitle() == null
                    || subtask.getTitle().isBlank() || subtask.getTitle().length() > 128
                    || (subtask.getDetail() != null && subtask.getDetail().length() > 500)) {
                throw new BusinessException(ErrorCode.VALIDATION_ERROR, "Invalid annual subtask.");
            }
        }
    }

    private String normalizeColorKey(String colorKey) {
        if (colorKey == null || colorKey.isBlank()) {
            return "accent";
        }
        String normalized = colorKey.trim().toLowerCase(Locale.ROOT);
        if (!List.of("accent", "warm", "cool", "neutral", "coral", "gold", "cyan").contains(normalized)) {
            throw new BusinessException(ErrorCode.BAD_REQUEST, "Unsupported annual segment color key.");
        }
        return normalized;
    }

    private TodayPlanResponse buildPlanResponse(DailyPlan plan, List<DailyPlanItem> items) {
        TodayPlanResponse response = new TodayPlanResponse();
        response.setPlanDate(plan.getPlanDate().toString());
        response.setPlanName(normalizePlanName(plan.getPlanName()));

        int completedCount = 0;
        int totalPlannedMinutes = 0;
        int completedPlannedMinutes = 0;
        List<TodayPlanItemResponse> itemResponses = new ArrayList<>();

        for (DailyPlanItem item : items) {
            TodayPlanItemResponse itemResponse = new TodayPlanItemResponse();
            itemResponse.setId(item.getId());
            itemResponse.setTitle(item.getTitle());
            itemResponse.setCompleted(item.getStatus() == null ? 0 : item.getStatus());
            itemResponse.setPlannedMinutes(defaultNumber(item.getPlannedMinutes()));
            itemResponse.setActualMinutes(defaultNumber(item.getActualMinutes()));
            itemResponse.setStartSlot(item.getStartSlot());
            itemResponse.setEndSlot(item.getEndSlot());
            itemResponse.setSortOrder(item.getSortOrder() == null ? 0 : item.getSortOrder());
            itemResponses.add(itemResponse);

            totalPlannedMinutes += itemResponse.getPlannedMinutes();
            if (itemResponse.getCompleted() == 1) {
                completedCount++;
                completedPlannedMinutes += itemResponse.getPlannedMinutes();
            }
        }

        response.setCompletedCount(completedCount);
        response.setTotalCount(itemResponses.size());
        response.setTotalPlannedMinutes(totalPlannedMinutes);
        response.setCompletedPlannedMinutes(completedPlannedMinutes);
        response.setItems(itemResponses);
        return response;
    }

    private WeeklyPlanTemplateResponse buildWeeklyTemplateResponse(
            WeeklyPlanTemplate template,
            List<WeeklyPlanTemplateItem> items
    ) {
        WeeklyPlanTemplateResponse response = new WeeklyPlanTemplateResponse();
        response.setId(template.getId());
        response.setTemplateName(template.getTemplateName());
        response.setSourcePlanName(normalizePlanName(template.getSourcePlanName()));

        int totalPlannedMinutes = 0;
        List<TodayPlanItemResponse> itemResponses = new ArrayList<>();
        for (WeeklyPlanTemplateItem item : items) {
            TodayPlanItemResponse itemResponse = new TodayPlanItemResponse();
            itemResponse.setId(item.getId());
            itemResponse.setTitle(item.getTitle());
            itemResponse.setCompleted(0);
            itemResponse.setPlannedMinutes(defaultNumber(item.getPlannedMinutes()));
            itemResponse.setActualMinutes(0);
            itemResponse.setStartSlot(item.getStartSlot());
            itemResponse.setEndSlot(item.getEndSlot());
            itemResponse.setSortOrder(item.getSortOrder() == null ? 0 : item.getSortOrder());
            itemResponses.add(itemResponse);
            totalPlannedMinutes += itemResponse.getPlannedMinutes();
        }

        response.setItemCount(itemResponses.size());
        response.setTotalPlannedMinutes(totalPlannedMinutes);
        response.setItems(itemResponses);
        return response;
    }

    private TodayPlanResponse emptyPlan(LocalDate planDate) {
        TodayPlanResponse response = new TodayPlanResponse();
        response.setPlanDate(planDate.toString());
        response.setPlanName("Today");
        response.setCompletedCount(0);
        response.setTotalCount(0);
        response.setTotalPlannedMinutes(0);
        response.setCompletedPlannedMinutes(0);
        response.setItems(new ArrayList<>());
        return response;
    }

    private LocalDate normalizePlanDate(LocalDate planDate) {
        return planDate == null ? LocalDate.now() : planDate;
    }

    private LocalDate startOfWeek(LocalDate date) {
        return date.minusDays(date.getDayOfWeek().getValue() - 1L);
    }

    private String normalizePlanName(String planName) {
        if (planName == null || planName.isBlank()) {
            return "Today";
        }
        return planName.trim();
    }

    private String normalizeTemplateName(String templateName) {
        if (templateName == null || templateName.isBlank()) {
            throw new BusinessException(ErrorCode.VALIDATION_ERROR, "Template name is required.");
        }
        return templateName.trim();
    }

    private int defaultNumber(Integer value) {
        return value == null ? 0 : Math.max(value, 0);
    }

    private int resolvePlannedMinutes(TodayPlanItemRequest requestItem) {
        if (requestItem.getStartSlot() != null && requestItem.getEndSlot() != null) {
            return (requestItem.getEndSlot() - requestItem.getStartSlot()) * 30;
        }
        return defaultNumber(requestItem.getPlannedMinutes());
    }

    private String resolvePlanType(List<TodayPlanItemRequest> requestItems) {
        return requestItems.stream().anyMatch(this::hasSchedule) ? "short_schedule" : "manual";
    }

    private void validateShortPlanItems(List<TodayPlanItemRequest> requestItems) {
        List<ShortPlanRange> scheduledRanges = new ArrayList<>();

        for (TodayPlanItemRequest requestItem : requestItems) {
            boolean hasStart = requestItem.getStartSlot() != null;
            boolean hasEnd = requestItem.getEndSlot() != null;

            if (hasStart != hasEnd) {
                throw new BusinessException(
                        ErrorCode.BAD_REQUEST,
                        "A short-plan block must include both start and end time."
                );
            }

            if (!hasStart) {
                continue;
            }

            int startSlot = requestItem.getStartSlot();
            int endSlot = requestItem.getEndSlot();
            if (endSlot <= startSlot) {
                throw new BusinessException(
                        ErrorCode.BAD_REQUEST,
                        "Short-plan blocks must end after they start."
                );
            }

            scheduledRanges.add(new ShortPlanRange(startSlot, endSlot, requestItem.getTitle().trim()));
        }

        scheduledRanges.sort(Comparator.comparingInt(ShortPlanRange::startSlot));
        for (int index = 1; index < scheduledRanges.size(); index++) {
            ShortPlanRange previous = scheduledRanges.get(index - 1);
            ShortPlanRange current = scheduledRanges.get(index);
            if (current.startSlot() < previous.endSlot()) {
                throw new BusinessException(
                        ErrorCode.BAD_REQUEST,
                        "Short-plan time blocks cannot overlap."
                );
            }
        }
    }

    private boolean hasSchedule(TodayPlanItemRequest requestItem) {
        return requestItem.getStartSlot() != null && requestItem.getEndSlot() != null;
    }

    private record ShortPlanRange(int startSlot, int endSlot, String title) {
    }
}
