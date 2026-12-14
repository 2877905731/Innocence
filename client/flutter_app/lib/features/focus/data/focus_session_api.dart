import 'package:innocence_flutter/core/network/api_client.dart';
import 'package:innocence_flutter/core/network/api_exception.dart';
import 'package:innocence_flutter/features/auth/domain/models/app_session.dart';
import 'package:innocence_flutter/features/focus/domain/models/focus_session.dart';
import 'package:innocence_flutter/features/focus/domain/models/pomodoro_study_record.dart';

class FocusSessionApi {
  FocusSessionApi({ApiClient? apiClient})
      : _apiClient = apiClient ?? ApiClient();

  final ApiClient _apiClient;

  Future<void> recordPomodoroStudy(
      AppSession session, PomodoroStudyRecord record) async {
    await _apiClient.post('focus/session/pomodoro-study',
        headers: session.authHeaders, body: record.request);
  }

  Future<FocusSession> getCurrentSession(AppSession session,
      {bool validate = false}) async {
    final data = await _apiClient.get(
      'focus/session/current',
      headers: session.authHeaders,
    );
    if (data is! Map<String, dynamic> ||
        (validate &&
            (data['active'] is! bool ||
                (data['active'] == true &&
                    (data['sessionId'] is! int ||
                        (data['sessionId'] as int) <= 0 ||
                        data['remainingSeconds'] is! int ||
                        data['paused'] is! bool))))) {
      throw const ApiException('Failed to load the current focus session.');
    }
    return FocusSession.fromJson(data);
  }

  Future<FocusSession> startSession(
    AppSession session, {
    required DateTime endTime,
    String? taskName,
    bool bindPomodoro = false,
    int pomodoroStudyMinutes = 0,
    int pomodoroBreakMinutes = 0,
  }) async {
    final duration =
        (endTime.difference(DateTime.now()).inMilliseconds / 60000).round();
    if (duration < 1 || duration > 1440) {
      throw const ApiException(
          'Focus duration must be between 1 and 1440 minutes.');
    }
    final data = await _apiClient.post(
      'focus/session/start',
      headers: session.authHeaders,
      body: {
        'taskName': taskName,
        'endTime': endTime.toIso8601String(),
        'durationMinutes': duration,
        'bindPomodoro': bindPomodoro,
        'manualPomodoro': bindPomodoro,
        'pomodoroStudyMinutes': pomodoroStudyMinutes,
        'pomodoroBreakMinutes': pomodoroBreakMinutes,
      },
    );
    if (data is! Map<String, dynamic> ||
        data['active'] != true ||
        data['sessionId'] is! int ||
        (data['sessionId'] as int) <= 0 ||
        data['remainingSeconds'] is! int) {
      throw const ApiException('Failed to start the focus session.');
    }
    return FocusSession.fromJson(data);
  }

  Future<FocusSession> finishSession(
    AppSession session, {
    int? sessionId,
  }) async {
    final data = await _apiClient.post(
      'focus/session/finish',
      headers: session.authHeaders,
      body: {
        if (sessionId != null && sessionId > 0) 'sessionId': sessionId,
      },
    );
    if (data is! Map<String, dynamic> ||
        data['active'] != false ||
        (data['sessionId'] != null &&
            sessionId != null &&
            data['sessionId'] != sessionId)) {
      throw const ApiException('Failed to finish the focus session.');
    }
    return FocusSession.fromJson(data);
  }

  Future<FocusSession> configurePomodoro(
    AppSession session, {
    required int sessionId,
    required bool bindPomodoro,
    required int pomodoroStudyMinutes,
    required int pomodoroBreakMinutes,
  }) async {
    final data = await _apiClient
        .post('focus/session/pomodoro', headers: session.authHeaders, body: {
      'sessionId': sessionId,
      'bindPomodoro': bindPomodoro,
      'pomodoroStudyMinutes': pomodoroStudyMinutes,
      'pomodoroBreakMinutes': pomodoroBreakMinutes,
    });
    if (data is! Map<String, dynamic>) {
      throw const ApiException('Failed to update pomodoro.');
    }
    return FocusSession.fromJson(data);
  }

  Future<FocusSession> pauseSession(AppSession session,
      {int? sessionId}) async {
    final data = await _apiClient.post(
      'focus/session/pause',
      body: {if (sessionId != null) 'sessionId': sessionId},
      headers: session.authHeaders,
    );
    if (data is! Map<String, dynamic> ||
        data['active'] is! bool ||
        (sessionId != null && data['sessionId'] != sessionId) ||
        (data['active'] == true && data['paused'] != true)) {
      throw const ApiException('Failed to pause the focus session.');
    }
    return FocusSession.fromJson(data);
  }

  Future<FocusSession> resumeSession(AppSession session,
      {int? sessionId}) async {
    final data = await _apiClient.post(
      'focus/session/resume',
      body: {if (sessionId != null) 'sessionId': sessionId},
      headers: session.authHeaders,
    );
    if (data is! Map<String, dynamic> ||
        data['active'] != true ||
        (sessionId != null && data['sessionId'] != sessionId) ||
        data['paused'] != false) {
      throw const ApiException('Failed to resume the focus session.');
    }
    return FocusSession.fromJson(data);
  }
}
