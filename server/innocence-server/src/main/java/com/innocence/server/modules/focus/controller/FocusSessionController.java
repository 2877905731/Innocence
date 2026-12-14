package com.innocence.server.modules.focus.controller;

import com.innocence.server.common.api.ApiResponse;
import com.innocence.server.common.web.RequestUserContext;
import com.innocence.server.modules.focus.dto.request.FinishFocusSessionRequest;
import com.innocence.server.modules.focus.dto.request.StartFocusSessionRequest;
import com.innocence.server.modules.focus.dto.request.ConfigurePomodoroRequest;
import com.innocence.server.modules.focus.dto.request.PomodoroStudyRequest;
import com.innocence.server.modules.focus.dto.response.FocusSessionResponse;
import com.innocence.server.modules.focus.service.FocusSessionService;
import jakarta.validation.Valid;
import org.springframework.web.bind.annotation.GetMapping;
import org.springframework.web.bind.annotation.PostMapping;
import org.springframework.web.bind.annotation.RequestBody;
import org.springframework.web.bind.annotation.RequestMapping;
import org.springframework.web.bind.annotation.RestController;

@RestController
@RequestMapping("/api/app/v1/focus/session")
public class FocusSessionController {

    private final FocusSessionService focusSessionService;

    public FocusSessionController(FocusSessionService focusSessionService) {
        this.focusSessionService = focusSessionService;
    }

    @PostMapping("/start")
    public ApiResponse<FocusSessionResponse> startSession(@Valid @RequestBody StartFocusSessionRequest request) {
        return ApiResponse.success(focusSessionService.startSession(currentUserId(), request));
    }

    @GetMapping("/current")
    public ApiResponse<FocusSessionResponse> getCurrentSession() {
        return ApiResponse.success(focusSessionService.getCurrentSession(currentUserId()));
    }

    @PostMapping("/pomodoro")
    public ApiResponse<FocusSessionResponse> configurePomodoro(@Valid @RequestBody ConfigurePomodoroRequest request) {
        return ApiResponse.success(focusSessionService.configurePomodoro(currentUserId(), request));
    }

    @PostMapping("/pomodoro-study")
    public ApiResponse<Void> recordPomodoroStudy(@Valid @RequestBody PomodoroStudyRequest request) {
        focusSessionService.recordPomodoroStudy(currentUserId(), request);
        return ApiResponse.success(null);
    }

    @PostMapping("/finish")
    public ApiResponse<FocusSessionResponse> finishSession(
            @RequestBody(required = false) FinishFocusSessionRequest request
    ) {
        return ApiResponse.success(focusSessionService.finishSession(currentUserId(), request));
    }

    @PostMapping("/pause")
    public ApiResponse<FocusSessionResponse> pauseSession(
            @Valid @RequestBody(required = false) TimerTarget target) {
        return ApiResponse.success(focusSessionService.pauseSession(currentUserId(), target == null ? null : target.sessionId()));
    }

    @PostMapping("/resume")
    public ApiResponse<FocusSessionResponse> resumeSession(
            @Valid @RequestBody(required = false) TimerTarget target) {
        return ApiResponse.success(focusSessionService.resumeSession(currentUserId(), target == null ? null : target.sessionId()));
    }

    public record TimerTarget(@jakarta.validation.constraints.Positive Long sessionId) {}

    private Long currentUserId() {
        Long userId = RequestUserContext.getUserId();
        if (userId == null) {
            throw new IllegalStateException("Missing authenticated user context");
        }
        return userId;
    }
}
