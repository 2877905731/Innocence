package com.innocence.server.modules.focus.service;

import com.innocence.server.common.sync.HomeChange;
import org.springframework.context.ApplicationEventPublisher;

import com.innocence.server.common.exception.BusinessException;
import com.innocence.server.common.exception.ErrorCode;
import com.innocence.server.modules.focus.domain.StudyTimerRecord;
import com.innocence.server.modules.focus.dto.request.FinishFocusSessionRequest;
import com.innocence.server.modules.focus.dto.request.StartFocusSessionRequest;
import com.innocence.server.modules.focus.dto.request.ConfigurePomodoroRequest;
import com.innocence.server.modules.focus.dto.request.PomodoroStudyRequest;
import com.innocence.server.modules.focus.dto.response.FocusSessionResponse;
import com.innocence.server.modules.focus.mapper.FocusSessionMapper;
import com.innocence.server.modules.notification.service.NotificationService;
import org.springframework.stereotype.Service;
import org.springframework.transaction.annotation.Transactional;

import java.time.Duration;
import java.time.LocalDateTime;

@Service
public class FocusSessionService {

    private static final int MAX_SESSION_MINUTES = 24 * 60;

    private final FocusSessionMapper focusSessionMapper;
    private final NotificationService notificationService;
    private final ApplicationEventPublisher events;

    public FocusSessionService(
            FocusSessionMapper focusSessionMapper,
            NotificationService notificationService,
            ApplicationEventPublisher events
    ) {
        this.focusSessionMapper = focusSessionMapper;
        this.notificationService = notificationService;
        this.events = events;
    }

    /** Cumulative per-device/day/round record; never accepts an owner from the client. */
    @Transactional
    public void recordPomodoroStudy(Long userId, PomodoroStudyRequest request) {
        if (userId == null || userId <= 0) throw new BusinessException(ErrorCode.UNAUTHORIZED, "Authentication required.");
        if (request == null || request.recordKey() == null || request.recordKey().length() > 160 ||
                !request.recordKey().matches("[a-zA-Z0-9_-]+/[1-9][0-9]*/[0-9]{4}-[0-9]{2}-[0-9]{2}") ||
                request.startTime() == null || request.endTime() == null || request.studySeconds() == null ||
                request.creditedSeconds() == null || request.completedRounds() == null) {
            throw new BusinessException(ErrorCode.BAD_REQUEST, "Missing or invalid study fields.");
        }
        int study = request.studySeconds(), credit = request.creditedSeconds(), rounds = request.completedRounds();
        long wallSeconds = Duration.between(request.startTime(), request.endTime()).getSeconds();
        String date = request.recordKey().substring(request.recordKey().length() - 10);
        if (study < 0 || study > 86400 || credit < 0 || credit > study || rounds < 0 || rounds > 1 ||
                wallSeconds < study || request.endTime().isBefore(request.startTime()) ||
                request.endTime().isAfter(LocalDateTime.now().plusMinutes(5)) ||
                !request.startTime().toLocalDate().toString().equals(date) ||
                request.endTime().isAfter(request.startTime().toLocalDate().plusDays(1).atStartOfDay())) {
            throw new BusinessException(ErrorCode.BAD_REQUEST, "Invalid study duration or date.");
        }
        focusSessionMapper.upsertPomodoroStudy(userId, request);
    }

    @Transactional
    public FocusSessionResponse getCurrentSession(Long userId) {
        StudyTimerRecord currentRecord = focusSessionMapper.findCurrentSessionByUserId(userId);
        if (currentRecord == null) {
            return emptyResponse();
        }

        LocalDateTime now = LocalDateTime.now();
        if (!isPaused(currentRecord) && !currentRecord.getPlannedEndTime().isAfter(now)) {
            finalizeRecordAndNotify(currentRecord, currentRecord.getPlannedEndTime());
            return buildFinishedResponse(currentRecord);
        }

        return buildCurrentResponse(currentRecord, now);
    }

    @Transactional
    public FocusSessionResponse startSession(Long userId, StartFocusSessionRequest request) {
        focusSessionMapper.lockPlanningOwner(userId);
        StudyTimerRecord currentRecord = focusSessionMapper.findCurrentSessionByUserId(userId);
        if (currentRecord != null) {
            LocalDateTime now = LocalDateTime.now();
            if (isPaused(currentRecord) || currentRecord.getPlannedEndTime().isAfter(now)) {
                throw new BusinessException(
                        ErrorCode.BAD_REQUEST,
                        "An active study session is already running."
                );
            }
            finalizeRecordAndNotify(currentRecord, currentRecord.getPlannedEndTime());
        }

        LocalDateTime now = LocalDateTime.now();
        LocalDateTime endTime = request.getEndTime();
        if (request.getDurationMinutes() != null) {
            int minutes = request.getDurationMinutes();
            if (minutes < 1 || minutes > MAX_SESSION_MINUTES) {
                throw new BusinessException(ErrorCode.BAD_REQUEST, "Focus duration must be between 1 and 1440 minutes.");
            }
            endTime = now.plusMinutes(minutes);
        }
        if (endTime == null || !endTime.isAfter(now)) {
            throw new BusinessException(ErrorCode.BAD_REQUEST, "End time must be later than now.");
        }

        long plannedSeconds = Duration.between(now, endTime).getSeconds();
        if (plannedSeconds < 60) {
            throw new BusinessException(ErrorCode.BAD_REQUEST, "Study duration must be at least 1 minute.");
        }
        if (plannedSeconds > MAX_SESSION_MINUTES * 60L) {
            throw new BusinessException(ErrorCode.BAD_REQUEST, "Study duration cannot exceed 24 hours.");
        }

        boolean bindPomodoro = Boolean.TRUE.equals(request.getBindPomodoro());
        boolean manualPomodoro = Boolean.TRUE.equals(request.getManualPomodoro());
        if (manualPomodoro && !bindPomodoro) throw new BusinessException(ErrorCode.BAD_REQUEST, "Manual pomodoro must be bound.");
        int pomodoroStudyMinutes = 0;
        int pomodoroBreakMinutes = 0;
        if (bindPomodoro) {
            pomodoroStudyMinutes = requirePositiveMinutes(
                    request.getPomodoroStudyMinutes(),
                    "Pomodoro study minutes must be greater than 0."
            );
            pomodoroBreakMinutes = requireNonNegativeMinutes(
                    request.getPomodoroBreakMinutes(),
                    "Pomodoro break minutes cannot be negative."
            );
            if (pomodoroStudyMinutes > 1440 || pomodoroBreakMinutes > 1440)
                throw new BusinessException(ErrorCode.BAD_REQUEST, "Pomodoro duration cannot exceed 1440 minutes.");
        }

        StudyTimerRecord record = new StudyTimerRecord();
        // A task that entered focus must never be removed by an older assistant undo,
        // even after that focus session has finished. The revision is a conservative day guard.
        focusSessionMapper.ensureDayRevision(userId, now.toLocalDate());
        focusSessionMapper.advanceDayRevision(userId, now.toLocalDate());
        events.publishEvent(HomeChange.plan(userId));
        focusSessionMapper.invalidateAssistantUndo(userId);
        record.setUserId(userId);
        record.setTaskName(normalizeTaskName(request.getTaskName()));
        record.setPlannedEndTime(endTime);
        record.setActualEndTime(null);
        record.setPlannedMinutes((int) ((plannedSeconds + 59) / 60));
        record.setDurationSeconds(0);
        record.setStatus("active");
        record.setPausedAt(null);
        record.setPausedDurationSeconds(0);
        record.setBindPomodoroFlag(bindPomodoro ? (manualPomodoro ? 2 : 1) : 0);
        record.setPomodoroStudyMinutes(pomodoroStudyMinutes);
        record.setPomodoroBreakMinutes(pomodoroBreakMinutes);
        record.setCompletedPomodoroCount(0);
        record.setCompletionNotifiedFlag(0);
        record.setCreateTime(now);
        focusSessionMapper.insertStudyTimerRecord(record);

        events.publishEvent(HomeChange.focus(userId));
        return buildCurrentResponse(record, now);
    }

    @Transactional
    public FocusSessionResponse pauseSession(Long userId) {
        return pauseSession(userId, null);
    }

    @Transactional
    public FocusSessionResponse pauseSession(Long userId, Long expectedId) {
        StudyTimerRecord record = focusSessionMapper.findCurrentSessionByUserId(userId);
        if (record == null || (expectedId != null && !expectedId.equals(record.getId()))) {
            throw new BusinessException(ErrorCode.NOT_FOUND, "No active study session was found.");
        }
        if (isPaused(record)) {
            throw new BusinessException(ErrorCode.BAD_REQUEST, "The study session is already paused.");
        }

        LocalDateTime now = LocalDateTime.now();
        if (!record.getPlannedEndTime().isAfter(now)) {
            finalizeRecordAndNotify(record, record.getPlannedEndTime());
            return buildFinishedResponse(record);
        }
        if (focusSessionMapper.pauseStudyTimerRecord(record.getId(), userId, now) != 1) {
            throw new BusinessException(ErrorCode.BAD_REQUEST, "The study session state changed.");
        }
        record.setStatus("paused");
        record.setPausedAt(now);
        events.publishEvent(HomeChange.focus(userId));
        return buildCurrentResponse(record, now);
    }

    @Transactional
    public FocusSessionResponse configurePomodoro(Long userId, ConfigurePomodoroRequest request) {
        focusSessionMapper.lockPlanningOwner(userId);
        StudyTimerRecord record = focusSessionMapper.findCurrentSessionByUserId(userId);
        if (record == null || !record.getId().equals(request.sessionId())) {
            throw new BusinessException(ErrorCode.NOT_FOUND, "No matching active focus session.");
        }
        LocalDateTime now = LocalDateTime.now();
        FocusSessionResponse current = buildCurrentResponse(record, now);
        if (isManualPomodoro(record)) throw new BusinessException(ErrorCode.BAD_REQUEST, "End this focus session before changing its pomodoro mode.");
        if (current.getRemainingSeconds() <= 0) throw new BusinessException(ErrorCode.BAD_REQUEST, "Focus session expired.");
        boolean bind = Boolean.TRUE.equals(request.bindPomodoro());
        int study = bind ? requirePositiveMinutes(request.pomodoroStudyMinutes(), "Study minutes are required.") : 0;
        int rest = bind ? requireNonNegativeMinutes(request.pomodoroBreakMinutes(), "Invalid break minutes.") : 0;
        if (bind && request.pomodoroBreakMinutes() == null || study > 1440 || rest > 1440) {
            throw new BusinessException(ErrorCode.BAD_REQUEST, "Pomodoro minutes must be within 0 to 1440.");
        }
        if (isPomodoroBound(record) == bind && defaultNumber(record.getPomodoroStudyMinutes()) == study
                && defaultNumber(record.getPomodoroBreakMinutes()) == rest) return current;
        record.setBindPomodoroFlag(bind ? 1 : 0);
        record.setPomodoroStudyMinutes(study);
        record.setPomodoroBreakMinutes(rest);
        record.setPomodoroElapsedOffsetSeconds(current.getElapsedSeconds());
        record.setCompletedPomodoroCount(current.getCompletedPomodoroCount());
        record.setPomodoroCompletedBaseCount(current.getCompletedPomodoroCount());
        if (focusSessionMapper.configurePomodoro(record) != 1) throw new BusinessException(ErrorCode.BAD_REQUEST, "Focus session changed.");
        events.publishEvent(HomeChange.focus(userId));
        return buildCurrentResponse(record, now);
    }

    @Transactional
    public void configureImportedPomodoro(Long userId, Long sessionId, boolean bind, int study, int rest, int offset, int base) {
        StudyTimerRecord record = focusSessionMapper.findSessionByIdAndUserId(sessionId, userId);
        if (record == null) throw new BusinessException(ErrorCode.NOT_FOUND, "Imported focus session was not found.");
        if (offset < 0 || base < 0 || base > offset / 60 || offset > defaultNumber(record.getPlannedMinutes()) * 60
                || (bind && (study < 1 || study > 1440 || rest < 0 || rest > 1440))) {
            throw new BusinessException(ErrorCode.BAD_REQUEST, "Invalid imported pomodoro snapshot.");
        }
        record.setBindPomodoroFlag(bind ? 1 : 0);
        record.setPomodoroStudyMinutes(bind ? study : 0);
        record.setPomodoroBreakMinutes(bind ? rest : 0);
        record.setPomodoroElapsedOffsetSeconds(offset);
        record.setCompletedPomodoroCount(base);
        record.setPomodoroCompletedBaseCount(base);
        if (focusSessionMapper.configurePomodoro(record) != 1) throw new BusinessException(ErrorCode.BAD_REQUEST, "Imported focus session changed.");
    }

    @Transactional
    public FocusSessionResponse resumeSession(Long userId) {
        return resumeSession(userId, null);
    }

    @Transactional
    public FocusSessionResponse resumeSession(Long userId, Long expectedId) {
        StudyTimerRecord record = focusSessionMapper.findCurrentSessionByUserId(userId);
        if (record == null || (expectedId != null && !expectedId.equals(record.getId()))) {
            throw new BusinessException(ErrorCode.NOT_FOUND, "No paused study session was found.");
        }
        if (!isPaused(record) || record.getPausedAt() == null) {
            throw new BusinessException(ErrorCode.BAD_REQUEST, "The study session is not paused.");
        }

        LocalDateTime now = LocalDateTime.now();
        int currentPauseSeconds = calculateElapsedSeconds(record.getPausedAt(), now);
        int totalPauseSeconds = defaultNumber(record.getPausedDurationSeconds()) + currentPauseSeconds;
        LocalDateTime extendedEndTime = record.getPlannedEndTime().plusSeconds(currentPauseSeconds);
        if (focusSessionMapper.resumeStudyTimerRecord(
                record.getId(), userId, extendedEndTime, totalPauseSeconds
        ) != 1) {
            throw new BusinessException(ErrorCode.BAD_REQUEST, "The study session state changed.");
        }
        record.setStatus("active");
        record.setPausedAt(null);
        record.setPausedDurationSeconds(totalPauseSeconds);
        record.setPlannedEndTime(extendedEndTime);
        events.publishEvent(HomeChange.focus(userId));
        return buildCurrentResponse(record, now);
    }

    @Transactional
    public FocusSessionResponse finishSession(Long userId, FinishFocusSessionRequest request) {
        StudyTimerRecord record;
        if (request != null && request.getSessionId() != null) {
            record = focusSessionMapper.findSessionByIdAndUserId(request.getSessionId(), userId);
        } else {
            record = focusSessionMapper.findCurrentSessionByUserId(userId);
        }

        if (record == null || (!"active".equalsIgnoreCase(record.getStatus()) && !isPaused(record))) {
            throw new BusinessException(ErrorCode.NOT_FOUND, "No active study session was found.");
        }

        finalizeRecordAndNotify(record, LocalDateTime.now());
        return buildFinishedResponse(record);
    }

    @Transactional
    public Long importOfflineSession(
            Long userId,
            LocalDateTime startTime,
            LocalDateTime plannedEndTime,
            String taskName,
            boolean bindPomodoro,
            int pomodoroStudyMinutes,
            int pomodoroBreakMinutes
    ) {
        if (startTime == null || plannedEndTime == null || !plannedEndTime.isAfter(startTime)) {
            throw new BusinessException(ErrorCode.BAD_REQUEST, "Offline focus time range is invalid.");
        }
        LocalDateTime importedAt = LocalDateTime.now();
        LocalDateTime actualEndTime = plannedEndTime.isBefore(importedAt) ? plannedEndTime : importedAt;
        if (actualEndTime.isBefore(startTime)) {
            actualEndTime = startTime;
        }
        int durationSeconds = calculateElapsedSeconds(startTime, actualEndTime);

        StudyTimerRecord record = new StudyTimerRecord();
        record.setUserId(userId);
        record.setTaskName(normalizeTaskName(taskName));
        record.setPlannedEndTime(plannedEndTime);
        record.setActualEndTime(actualEndTime);
        record.setPlannedMinutes((int) Math.max(1, Duration.between(startTime, plannedEndTime).toMinutes()));
        record.setDurationSeconds(durationSeconds);
        record.setStatus("finished");
        record.setPausedAt(null);
        record.setPausedDurationSeconds(0);
        record.setBindPomodoroFlag(bindPomodoro ? 1 : 0);
        record.setPomodoroStudyMinutes(bindPomodoro ? Math.max(pomodoroStudyMinutes, 0) : 0);
        record.setPomodoroBreakMinutes(bindPomodoro ? Math.max(pomodoroBreakMinutes, 0) : 0);
        record.setCompletedPomodoroCount(resolveImportedPomodoroCount(record, durationSeconds));
        record.setCompletionNotifiedFlag(1);
        record.setCreateTime(startTime);
        record.setUpdateTime(importedAt);
        focusSessionMapper.insertImportedStudyTimerRecord(record);
        return record.getId();
    }

    @Transactional
    public void finishImportedSession(Long userId, Long sessionId, LocalDateTime actualEndTime) {
        finishImportedSession(userId, sessionId, actualEndTime, null);
    }

    @Transactional
    public void finishImportedSession(
            Long userId,
            Long sessionId,
            LocalDateTime actualEndTime,
            Integer importedDurationSeconds
    ) {
        finishImportedSession(userId, sessionId, actualEndTime, importedDurationSeconds, null);
    }

    @Transactional
    public void finishImportedSession(Long userId, Long sessionId, LocalDateTime actualEndTime,
            Integer importedDurationSeconds, Integer importedPomodoroCount) {
        StudyTimerRecord record = focusSessionMapper.findSessionByIdAndUserId(sessionId, userId);
        if (record == null) {
            throw new BusinessException(ErrorCode.NOT_FOUND, "Imported focus session was not found.");
        }
        LocalDateTime resolvedEnd = actualEndTime == null ? record.getPlannedEndTime() : actualEndTime;
        if (resolvedEnd.isBefore(record.getCreateTime())) {
            throw new BusinessException(ErrorCode.BAD_REQUEST, "Offline focus finish time is invalid.");
        }
        if (record.getPlannedEndTime() != null && resolvedEnd.isAfter(record.getPlannedEndTime())) {
            resolvedEnd = record.getPlannedEndTime();
        }
        int maximumDurationSeconds = calculateElapsedSeconds(
                record.getCreateTime(), record.getPlannedEndTime()
        );
        int durationSeconds = importedDurationSeconds == null
                ? calculateElapsedSeconds(record.getCreateTime(), resolvedEnd)
                : Math.min(Math.max(importedDurationSeconds, 0), maximumDurationSeconds);
        if (isManualPomodoro(record)) { durationSeconds = 0; importedPomodoroCount = 0; }
        if (importedPomodoroCount != null && (importedPomodoroCount < 0 || importedPomodoroCount > durationSeconds / 60)) {
            throw new BusinessException(ErrorCode.BAD_REQUEST, "Invalid imported pomodoro count.");
        }
        focusSessionMapper.finishImportedStudyTimerRecord(
                sessionId,
                userId,
                resolvedEnd,
                durationSeconds,
                importedPomodoroCount == null ? resolveImportedPomodoroCount(record, durationSeconds) : importedPomodoroCount
        );
    }

    private int resolveImportedPomodoroCount(StudyTimerRecord record, int durationSeconds) {
        if (defaultNumber(record.getPomodoroElapsedOffsetSeconds()) > 0 || defaultNumber(record.getPomodoroCompletedBaseCount()) > 0) {
            return calculateCompletedPomodoroCount(record, durationSeconds);
        }
        if (!isPomodoroBound(record) || defaultNumber(record.getPomodoroStudyMinutes()) <= 0) {
            return 0;
        }
        int cycleSeconds = (defaultNumber(record.getPomodoroStudyMinutes())
                + defaultNumber(record.getPomodoroBreakMinutes())) * 60;
        return cycleSeconds <= 0 ? 0 : durationSeconds / cycleSeconds;
    }

    private void finalizeRecordAndNotify(StudyTimerRecord record, LocalDateTime finishTime) {
        finalizeRecord(record, finishTime);
        events.publishEvent(HomeChange.focus(record.getUserId()));
        notificationService.createFocusCompletionNotifications(record.getUserId(), record);
    }

    private void finalizeRecord(StudyTimerRecord record, LocalDateTime finishTime) {
        LocalDateTime effectiveEndTime = finishTime;
        if (!isPaused(record) && record.getPlannedEndTime() != null
                && record.getPlannedEndTime().isBefore(effectiveEndTime)) {
            effectiveEndTime = record.getPlannedEndTime();
        }

        LocalDateTime activeClockEnd = isPaused(record) && record.getPausedAt() != null
                ? record.getPausedAt()
                : effectiveEndTime;
        int durationSeconds = Math.max(
                0,
                calculateElapsedSeconds(record.getCreateTime(), activeClockEnd)
                        - defaultNumber(record.getPausedDurationSeconds())
        );
        int completedPomodoroCount = calculateCompletedPomodoroCount(record, durationSeconds);
        // A manual bound session is a status/window envelope. Its study is in the
        // per-round idempotent ledger; crediting wall time here would count twice.
        if (isManualPomodoro(record)) { durationSeconds = 0; completedPomodoroCount = 0; }

        focusSessionMapper.finishStudyTimerRecord(
                record.getId(),
                effectiveEndTime,
                durationSeconds,
                completedPomodoroCount,
                "finished"
        );

        record.setActualEndTime(effectiveEndTime);
        record.setDurationSeconds(durationSeconds);
        record.setCompletedPomodoroCount(completedPomodoroCount);
        record.setStatus("finished");
    }

    private FocusSessionResponse buildCurrentResponse(StudyTimerRecord record, LocalDateTime now) {
        boolean paused = isPaused(record);
        LocalDateTime referenceTime = paused && record.getPausedAt() != null
                ? record.getPausedAt()
                : now;
        int elapsedSeconds = Math.max(
                0,
                calculateElapsedSeconds(record.getCreateTime(), referenceTime)
                        - defaultNumber(record.getPausedDurationSeconds())
        );
        int remainingSeconds = calculateRemainingSeconds(referenceTime, record.getPlannedEndTime());
        PomodoroState pomodoroState = resolvePomodoroState(record, elapsedSeconds, remainingSeconds);

        FocusSessionResponse response = new FocusSessionResponse();
        response.setSessionId(record.getId());
        response.setActive(true);
        response.setPaused(paused);
        response.setTaskName(normalizeTaskName(record.getTaskName()));
        response.setStageName(paused ? "paused" : pomodoroState.stageName());
        response.setStartTime(formatDateTime(record.getCreateTime()));
        response.setPlannedEndTime(formatDateTime(record.getPlannedEndTime()));
        response.setActualEndTime("");
        response.setPlannedMinutes(defaultNumber(record.getPlannedMinutes()));
        response.setElapsedSeconds(elapsedSeconds);
        response.setRemainingSeconds(remainingSeconds);
        response.setBindPomodoro(isPomodoroBound(record));
        response.setManualPomodoro(isManualPomodoro(record));
        response.setPomodoroElapsedOffsetSeconds(defaultNumber(record.getPomodoroElapsedOffsetSeconds()));
        response.setPomodoroCompletedBaseCount(defaultNumber(record.getPomodoroCompletedBaseCount()));
        response.setPomodoroStudyMinutes(defaultNumber(record.getPomodoroStudyMinutes()));
        response.setPomodoroBreakMinutes(defaultNumber(record.getPomodoroBreakMinutes()));
        response.setCurrentCycleNo(pomodoroState.currentCycleNo());
        response.setCompletedPomodoroCount(pomodoroState.completedPomodoroCount());
        response.setStageRemainingSeconds(pomodoroState.stageRemainingSeconds());
        return response;
    }

    private FocusSessionResponse buildFinishedResponse(StudyTimerRecord record) {
        FocusSessionResponse response = new FocusSessionResponse();
        response.setSessionId(record.getId());
        response.setActive(false);
        response.setPaused(false);
        response.setTaskName(normalizeTaskName(record.getTaskName()));
        response.setStageName("finished");
        response.setStartTime(formatDateTime(record.getCreateTime()));
        response.setPlannedEndTime(formatDateTime(record.getPlannedEndTime()));
        response.setActualEndTime(formatDateTime(record.getActualEndTime()));
        response.setPlannedMinutes(defaultNumber(record.getPlannedMinutes()));
        response.setElapsedSeconds(defaultNumber(record.getDurationSeconds()));
        response.setRemainingSeconds(0);
        response.setBindPomodoro(isPomodoroBound(record));
        response.setManualPomodoro(isManualPomodoro(record));
        response.setPomodoroStudyMinutes(defaultNumber(record.getPomodoroStudyMinutes()));
        response.setPomodoroBreakMinutes(defaultNumber(record.getPomodoroBreakMinutes()));
        response.setCurrentCycleNo(resolveFinishedCycleNo(record, defaultNumber(record.getDurationSeconds())));
        response.setCompletedPomodoroCount(defaultNumber(record.getCompletedPomodoroCount()));
        response.setStageRemainingSeconds(0);
        return response;
    }

    private FocusSessionResponse emptyResponse() {
        FocusSessionResponse response = new FocusSessionResponse();
        response.setSessionId(0L);
        response.setActive(false);
        response.setPaused(false);
        response.setTaskName("");
        response.setStageName("idle");
        response.setStartTime("");
        response.setPlannedEndTime("");
        response.setActualEndTime("");
        response.setPlannedMinutes(0);
        response.setElapsedSeconds(0);
        response.setRemainingSeconds(0);
        response.setBindPomodoro(false);
        response.setPomodoroStudyMinutes(0);
        response.setPomodoroBreakMinutes(0);
        response.setCurrentCycleNo(0);
        response.setCompletedPomodoroCount(0);
        response.setStageRemainingSeconds(0);
        return response;
    }

    private PomodoroState resolvePomodoroState(
            StudyTimerRecord record,
            int elapsedSeconds,
            int remainingSeconds
    ) {
        elapsedSeconds = Math.max(0, elapsedSeconds - defaultNumber(record.getPomodoroElapsedOffsetSeconds()));
        int base = defaultNumber(record.getPomodoroCompletedBaseCount());
        if (isManualPomodoro(record) || !isPomodoroBound(record) || defaultNumber(record.getPomodoroStudyMinutes()) <= 0) {
            return new PomodoroState("study", 1, base, remainingSeconds);
        }

        int studySeconds = defaultNumber(record.getPomodoroStudyMinutes()) * 60;
        int breakSeconds = defaultNumber(record.getPomodoroBreakMinutes()) * 60;
        if (breakSeconds <= 0) {
            int completedCount = elapsedSeconds / studySeconds;
            int currentCycleNo = completedCount + 1;
            int slotOffset = elapsedSeconds % studySeconds;
            int stageRemainingSeconds = slotOffset == 0 ? studySeconds : studySeconds - slotOffset;
            return new PomodoroState(
                    "study",
                    currentCycleNo,
                    base + completedCount,
                    Math.min(stageRemainingSeconds, remainingSeconds)
            );
        }

        int cycleSeconds = studySeconds + breakSeconds;
        int cycleIndex = elapsedSeconds / cycleSeconds;
        int cyclePosition = elapsedSeconds % cycleSeconds;
        if (cyclePosition < studySeconds) {
            return new PomodoroState(
                    "study",
                    cycleIndex + 1,
                    base + cycleIndex,
                    Math.min(studySeconds - cyclePosition, remainingSeconds)
            );
        }

        return new PomodoroState(
                "break",
                cycleIndex + 1,
                base + cycleIndex + 1,
                Math.min(cycleSeconds - cyclePosition, remainingSeconds)
        );
    }

    private int calculateCompletedPomodoroCount(StudyTimerRecord record, int elapsedSeconds) {
        return resolvePomodoroState(record, elapsedSeconds, 0).completedPomodoroCount();
    }

    private int resolveFinishedCycleNo(StudyTimerRecord record, int elapsedSeconds) {
        elapsedSeconds = Math.max(0, elapsedSeconds - defaultNumber(record.getPomodoroElapsedOffsetSeconds()));
        if (!isPomodoroBound(record) || defaultNumber(record.getPomodoroStudyMinutes()) <= 0) {
            return 1;
        }

        int studySeconds = defaultNumber(record.getPomodoroStudyMinutes()) * 60;
        int breakSeconds = defaultNumber(record.getPomodoroBreakMinutes()) * 60;
        if (breakSeconds <= 0) {
            return (elapsedSeconds / studySeconds) + 1;
        }

        int cycleSeconds = studySeconds + breakSeconds;
        return (elapsedSeconds / cycleSeconds) + 1;
    }

    private int calculateElapsedSeconds(LocalDateTime startTime, LocalDateTime currentTime) {
        if (startTime == null || currentTime == null || currentTime.isBefore(startTime)) {
            return 0;
        }
        long seconds = Duration.between(startTime, currentTime).getSeconds();
        return (int) Math.max(seconds, 0);
    }

    private int calculateRemainingSeconds(LocalDateTime currentTime, LocalDateTime endTime) {
        if (currentTime == null || endTime == null || !endTime.isAfter(currentTime)) {
            return 0;
        }
        long seconds = Duration.between(currentTime, endTime).getSeconds();
        return (int) Math.max(seconds, 0);
    }

    private int requirePositiveMinutes(Integer value, String message) {
        if (value == null || value <= 0) {
            throw new BusinessException(ErrorCode.BAD_REQUEST, message);
        }
        return value;
    }

    private int requireNonNegativeMinutes(Integer value, String message) {
        if (value == null) {
            return 0;
        }
        if (value < 0) {
            throw new BusinessException(ErrorCode.BAD_REQUEST, message);
        }
        return value;
    }

    private boolean isPomodoroBound(StudyTimerRecord record) {
        return record != null && defaultNumber(record.getBindPomodoroFlag()) > 0;
    }

    private boolean isManualPomodoro(StudyTimerRecord record) {
        return record != null && defaultNumber(record.getBindPomodoroFlag()) == 2;
    }

    @Transactional
    public Long importOfflineManualSession(Long userId, LocalDateTime start, LocalDateTime end,
            String task, int study, int rest) {
        if (study < 1 || study > 1440 || rest < 0 || rest > 1440)
            throw new BusinessException(ErrorCode.BAD_REQUEST, "Invalid manual pomodoro durations.");
        Long id = importOfflineSession(userId, start, end, task, true, study, rest);
        StudyTimerRecord record = focusSessionMapper.findSessionByIdAndUserId(id, userId);
        record.setBindPomodoroFlag(2); record.setPomodoroCompletedBaseCount(0); record.setPomodoroElapsedOffsetSeconds(0);
        focusSessionMapper.configurePomodoro(record);
        focusSessionMapper.finishImportedStudyTimerRecord(id, userId, record.getActualEndTime(), 0, 0);
        return id;
    }

    private boolean isPaused(StudyTimerRecord record) {
        return record != null && "paused".equalsIgnoreCase(record.getStatus());
    }

    private int defaultNumber(Integer value) {
        return value == null ? 0 : Math.max(value, 0);
    }

    private String normalizeTaskName(String taskName) {
        if (taskName == null || taskName.isBlank()) {
            return "Focus session";
        }
        return taskName.trim();
    }

    private String formatDateTime(LocalDateTime value) {
        return value == null ? "" : value.toString();
    }

    private record PomodoroState(
            String stageName,
            int currentCycleNo,
            int completedPomodoroCount,
            int stageRemainingSeconds
    ) {
    }
}
