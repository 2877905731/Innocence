import 'package:innocence_flutter/features/focus/application/pomodoro_controller.dart';
import 'package:innocence_flutter/features/updates/update_controller.dart';
import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'package:innocence_flutter/core/platform/focus_notice_bridge.dart';
import '../features/assistant/application/assistant_controller.dart';
import '../features/assistant/data/assistant_api.dart';
import '../features/assistant/application/assistant_app_tools.dart';
import '../features/assistant/application/chat_controller.dart';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:innocence_flutter/app/app_language.dart';
import 'package:innocence_flutter/app/team_workspace_snapshot.dart';
import 'package:innocence_flutter/core/config/app_config.dart';
import 'package:innocence_flutter/core/local/local_profile.dart';
import 'package:innocence_flutter/core/local/offline_store.dart';
import 'package:innocence_flutter/core/local/summary_preview.dart';
import 'package:innocence_flutter/core/local/offline_sync_models.dart';
import 'package:innocence_flutter/core/network/api_exception.dart';
import 'package:innocence_flutter/core/platform/desktop_widget_bridge.dart';
import 'package:innocence_flutter/features/account/domain/models/user_profile.dart';
import 'package:innocence_flutter/features/account/domain/models/blacklist_item.dart';
import 'package:innocence_flutter/features/account/domain/models/current_device_session.dart';
import 'package:innocence_flutter/features/admin/data/admin_report_api.dart';
import 'package:innocence_flutter/features/admin/domain/models/admin_report_models.dart';
import 'package:innocence_flutter/features/auth/data/auth_api.dart';
import 'package:innocence_flutter/features/auth/data/auth_local_storage.dart';
import 'package:innocence_flutter/features/auth/domain/models/app_session.dart';
import 'package:innocence_flutter/features/auth/domain/models/auth_result.dart';
import 'package:innocence_flutter/features/checkin/data/check_in_api.dart';
import 'package:innocence_flutter/features/checkin/domain/models/check_in_status.dart';
import 'package:innocence_flutter/features/focus/data/focus_session_api.dart';
import 'package:innocence_flutter/features/focus/domain/models/focus_session.dart';
import 'package:innocence_flutter/features/friends/data/friend_api.dart';
import 'package:innocence_flutter/features/friends/domain/models/friend_overview.dart';
import 'package:innocence_flutter/features/memos/data/memo_api.dart';
import 'package:innocence_flutter/features/memos/domain/models/memo_overview.dart';
import 'package:innocence_flutter/features/notifications/data/notification_api.dart';
import 'package:innocence_flutter/features/notifications/domain/models/notification_overview.dart';
import 'package:innocence_flutter/features/plans/data/study_plan_api.dart';
import 'package:innocence_flutter/features/plans/domain/models/today_plan.dart';
import 'package:innocence_flutter/features/plans/domain/models/plan_order.dart';
import 'package:innocence_flutter/features/plans/domain/models/month_plan_overview.dart';
import 'package:innocence_flutter/features/plans/domain/models/annual_plan_overview.dart';
import 'package:innocence_flutter/features/plans/domain/models/week_plan_overview.dart';
import 'package:innocence_flutter/features/plans/domain/models/weekly_plan_template.dart';
import 'package:innocence_flutter/features/settings/data/settings_api.dart';
import 'package:innocence_flutter/features/settings/domain/models/appearance_setting.dart';
import 'package:innocence_flutter/features/settings/domain/models/notification_setting.dart';
import 'package:innocence_flutter/features/settings/domain/models/privacy_setting.dart';
import 'package:innocence_flutter/features/settings/domain/models/setting_overview.dart';
import 'package:innocence_flutter/features/settings/domain/models/widget_setting.dart';
import 'package:innocence_flutter/features/stats/data/stats_api.dart';
import 'package:innocence_flutter/features/stats/domain/models/stats_overview.dart';
import 'package:innocence_flutter/features/sync/data/offline_sync_api.dart';
import 'package:innocence_flutter/features/team/data/team_api.dart';
import 'package:innocence_flutter/features/team/domain/models/team_chat_overview.dart';
import 'package:innocence_flutter/features/team/domain/models/team_overview.dart';
import 'package:innocence_flutter/features/plans/domain/models/plan_completion.dart';

part 'session_completions.dart';
part 'session_home_sync.dart';
part 'session_refresh.dart';
part 'session_previews.dart';

enum SessionStatus {
  initializing,
  unauthenticated,
  authenticated,
  offline,
}

class SessionController extends ChangeNotifier with WidgetsBindingObserver {
  SessionController({
    required AuthApi authApi,
    required AuthLocalStorage localStorage,
    this.enableHomeSync = false,
    required AppLanguageController languageController,
    OfflineStore? offlineStore,
    AssistantApi? assistantApi,
    StudyPlanApi? studyPlanApi,
    FocusSessionApi? focusSessionApi,
    CheckInApi? checkInApi,
    StatsApi? statsApi,
    TeamApi? teamApi,
    FriendApi? friendApi,
    MemoApi? memoApi,
    NotificationApi? notificationApi,
    SettingsApi? settingsApi,
    AdminReportApi? adminReportApi,
    OfflineSyncApi? offlineSyncApi,
    bool? restoreOfflineOnStartup,
    bool? offlineOnlyBuild,
    FocusNoticeBridge? focusNoticeBridge,
  })  : _focusNoticeBridge = focusNoticeBridge ?? FocusNoticeBridge(),
        _authApi = authApi,
        isOfflineOnlyBuild = offlineOnlyBuild ?? AppConfig.offlineOnlyBuild,
        _localStorage = localStorage,
        _languageController = languageController,
        _offlineStore = offlineStore ?? OfflineStore(),
        _studyPlanApi = studyPlanApi ?? StudyPlanApi(),
        _focusSessionApi = focusSessionApi ?? FocusSessionApi(),
        _checkInApi = checkInApi ?? CheckInApi(),
        _statsApi = statsApi ?? StatsApi(),
        _teamApi = teamApi ?? TeamApi(),
        _friendApi = friendApi ?? FriendApi(),
        _memoApi = memoApi ?? MemoApi(),
        _notificationApi = notificationApi ?? NotificationApi(),
        _settingsApi = settingsApi ?? SettingsApi(),
        _adminReportApi = adminReportApi ?? AdminReportApi(),
        _offlineSyncApi = offlineSyncApi ?? OfflineSyncApi(),
        _restoreOfflineOnStartup = restoreOfflineOnStartup ??
            AppConfig.capabilities.restoresLocalWorkspace {
    pomodoro = PomodoroController(
        store: _offlineStore,
        owner: () => _focusOwner,
        chinese: () => _isChineseLanguage,
        focusWindow: _pomodoroFocusWindow,
        onBoundPause: toggleFocusPause,
        onBoundFinish: finishFocusSession,
        boundFocus: () => _focusSession.active ? _focusSession : null,
        onRecorded: _recordPomodoroStudies);
    _focusNoticeBridge.setTimerControlHandler(_handleTimerControl);
    WidgetsBinding.instance.addObserver(this);
    updates = UpdateController(
        session: () => _status == SessionStatus.authenticated &&
                !isOffline &&
                !AppConfig.offlineOnlyBuild
            ? _session
            : null,
        hasActiveTimer: () => _focusSession.active || pomodoro.timer.active,
        prepareInstall: pomodoro.checkpoint);
    addListener(updates.identityChanged);
    _languageController.addListener(_refreshFocusNotices);
    assistant = AssistantController(
        identity: this,
        owner: () => isOffline
            ? localOwnerScope
            : _session == null
                ? null
                : 'user:${_session!.userId}',
        offline: () => isOffline || isOfflineOnlyBuild,
        session: () => _session,
        loadPlan: loadPlanByDate,
        refresh: _refreshAssistantPlans,
        store: _offlineStore,
        api: assistantApi ?? AssistantApi());
    assistantTools = AssistantAppTools(
        session: this,
        store: _offlineStore,
        refresh: _refreshAssistantPlans,
        api: assistantApi);
    chat = AssistantChatController(
        identity: this,
        owner: () => assistantTools.owner,
        host: assistantTools,
        offlineOnly: isOfflineOnlyBuild);
  }

  late final PomodoroController pomodoro;
  late final UpdateController updates;
  late final AssistantController assistant;
  final FocusNoticeBridge _focusNoticeBridge;
  FocusNoticeStatus _focusNoticeStatus = FocusNoticeStatus.available;
  bool _disposed = false;
  String? _naturalCompletionKey;
  FocusNoticeStatus get focusNoticeStatus => _focusNoticeStatus;
  late final AssistantAppTools assistantTools;
  late final AssistantChatController chat;
  final AuthApi _authApi;
  final bool isOfflineOnlyBuild;
  final AuthLocalStorage _localStorage;
  final AppLanguageController _languageController;
  final OfflineStore _offlineStore;
  final StudyPlanApi _studyPlanApi;
  final FocusSessionApi _focusSessionApi;
  final CheckInApi _checkInApi;
  final StatsApi _statsApi;
  final TeamApi _teamApi;
  final FriendApi _friendApi;
  final MemoApi _memoApi;
  final NotificationApi _notificationApi;
  final SettingsApi _settingsApi;
  final AdminReportApi _adminReportApi;
  final OfflineSyncApi _offlineSyncApi;
  final bool _restoreOfflineOnStartup;

  SessionStatus _status = SessionStatus.initializing;
  AppSession? _session;
  LocalProfile? _localProfile;
  UserProfile? _profile;
  final bool enableHomeSync;
  _HomeSync? _homeSync;
  FocusSession _focusSession = FocusSession.empty();
  late final focusClock = ValueNotifier<FocusSession>(focusSession);

  void _publishTick() {
    if (AppConfig.capabilities.usesPcLayout ||
        AppConfig.capabilities.isAndroidPhone) {
      focusClock.value = focusSession;
    } else {
      notifyListeners();
    }
  }

  FocusSession? _focusPreview;
  Timer? _previewTicker;
  int _focusEpoch = 0;
  bool get isSyncingFocus => _focusPreview != null;
  CheckInStatus _checkInStatus = CheckInStatus.empty();
  StatsOverview _statsOverview = StatsOverview.empty();
  TeamOverview _teamOverview = TeamOverview.empty();
  TeamChatOverview _teamChatOverview = TeamChatOverview.empty();
  FriendOverview _friendOverview = FriendOverview.empty();
  MemoOverview _memoOverview = MemoOverview.empty();
  NotificationOverview _notificationOverview = NotificationOverview.empty();
  TodayPlan _todayPlan = TodayPlan.empty();
  _CompletionQueue? _completions;
  TodayPlan? _startupPreview;
  TodayPlan? get startupPreview => _startupPreview;
  Future<void> _cacheWrites = Future.value();
  SessionPreviews? _previews;
  SessionPreviews? get previews => _previews;
  int _summaryEpoch = 0;
  int _teamEpoch = 0;
  int _memoVersion = 0;
  final _reads = <(_Section, int), Future<Object>>{};

  // A foreground read may join the same pending network request. A new
  // refresh after a write must never join a pre-write read.
  Future<T> _share<T extends Object>(
      _Section section, int variant, Future<T> Function() request) {
    final key = (section, variant);
    final existing = _reads[key];
    if (existing != null) return existing as Future<T>;
    late final Future<T> result;
    result = request().timeout(const Duration(seconds: 15)).whenComplete(() {
      if (identical(_reads[key], result)) _reads.remove(key);
    });
    _reads[key] = result;
    return result;
  }

  Future<StatsOverview> _readStats(AppSession owner, int days) => _share(
      _Section.stats, days, () => _statsApi.getOverview(owner, days: days));

  Future<TeamOverview> _readTeam(AppSession owner) =>
      _share(_Section.team, 0, () => _teamApi.getCurrentTeam(owner));

  void _publishStats(StatsOverview value) {
    final invalidMembers = _teamEpoch > 0 &&
        value.teammates.any((item) =>
            !_teamOverview.inTeam ||
            item.teamId != _teamOverview.teamId ||
            !_teamOverview.members.any((member) =>
                member.userId == item.userId &&
                (!item.allowStudyView || member.allowStudyView)));
    _statsOverview = invalidMembers ? value.withoutTeammates() : value;
    _previews?._saveStats(value);
  }

  void _publishTeam(TeamOverview value) {
    final lostAccess = _teamOverview.inTeam &&
        (!value.inTeam ||
            _teamOverview.teamId != value.teamId ||
            _teamOverview.members.any((old) => !value.members.any((member) =>
                member.userId == old.userId &&
                (!old.allowStudyView || member.allowStudyView))));
    if (lostAccess || !value.inTeam || _teamOverview.teamId != value.teamId) {
      _teamEpoch++;
      _teamChatOverview = TeamChatOverview.empty();
      _reads.removeWhere((key, _) => key.$1 == _Section.chat);
      if (!value.inTeam || lostAccess) {
        _statsOverview = _statsOverview.withoutTeammates();
      }
    }
    _teamOverview = value;
    _previews?._saveTeam(value);
    if (lostAccess) _previews?._teamChanged();
  }

  void _publishMemos(MemoOverview value, {required bool total}) {
    _memoOverview = value;
    _previews?._saveMemos(value, total: total);
  }

  void _discardDenied(ApiException? error) {
    if (error == null ||
        (!_isAuthenticationFailure(error) &&
            error.statusCode != 403 &&
            error.code != 2001)) {
      return;
    }
    _summaryEpoch++;
    _teamEpoch++;
    _reads.clear();
    _previews?._invalidate();
    _refreshNotice = null;
    _statsOverview = StatsOverview.empty(_statsRangeDays);
    _memoOverview = MemoOverview.empty();
    _teamOverview = TeamOverview.empty();
    _teamChatOverview = TeamChatOverview.empty();
  }

  _SummaryLoader? _summaries;
  String? _refreshNotice;
  WeekPlanOverview _weekPlanOverview = WeekPlanOverview.empty();
  MonthPlanOverview _monthPlanOverview = MonthPlanOverview.empty();
  AnnualPlanOverview _annualPlanOverview = AnnualPlanOverview.empty();
  SettingOverview _settingOverview = SettingOverview.empty();
  List<BlacklistItem> _blacklist = const [];
  CurrentDeviceSession? _currentDeviceSession;
  String? _weekAnchorDate;
  int _statsRequest = 0;
  int _statsRangeDays = 7;
  List<WeeklyPlanTemplate> _weeklyTemplates = const [];
  bool _isBusy = false;
  bool _didInitialize = false;
  bool _isReconcilingFocusCompletion = false;
  String? _bannerMessage;
  ApiException? _lastOperationError;
  ApiException? get lastOperationError => _lastOperationError;
  Timer? _focusTicker;
  OfflineImportPreview? _offlineImportPreview;

  bool get _isChineseLanguage => _languageController.currentLanguage.isChinese;

  SessionStatus get status => _status;
  AppSession? get session => _session;
  UserProfile? get profile => _profile;
  FocusSession get focusSession =>
      _focusPreview?.advanceTo(DateTime.now()) ?? _focusSession;
  CheckInStatus get checkInStatus => _checkInStatus;
  StatsOverview get statsOverview => _statsOverview;
  TeamOverview get teamOverview => _teamOverview;
  TeamChatOverview get teamChatOverview => _teamChatOverview;
  FriendOverview get friendOverview => _friendOverview;
  MemoOverview get memoOverview => _memoOverview;
  NotificationOverview get notificationOverview => _notificationOverview;
  TodayPlan get todayPlan => _completions?.project(_todayPlan) ?? _todayPlan;
  bool get isSavingPlan => _completions?.pending ?? false;
  WeekPlanOverview get weekPlanOverview => _weekPlanOverview;
  MonthPlanOverview get monthPlanOverview => _monthPlanOverview;
  AnnualPlanOverview get annualPlanOverview => _annualPlanOverview;
  SettingOverview get settingOverview => _settingOverview;
  List<BlacklistItem> get blacklist => _blacklist;
  CurrentDeviceSession? get currentDeviceSession => _currentDeviceSession;
  List<WeeklyPlanTemplate> get weeklyTemplates => _weeklyTemplates;
  bool get isBusy => _isBusy;
  bool get isOffline => _status == SessionStatus.offline;
  String? get localOwnerScope => _localProfile?.ownerScope;
  String? get bannerMessage => isSyncingFocus
      ? _message('正在同步专注状态…', 'Syncing focus…')
      : _bannerMessage ?? _completions?.notice ?? _refreshNotice;
  int get unreadNotificationCount => _notificationOverview.unreadCount;
  OfflineImportPreview? get offlineImportPreview => _offlineImportPreview;
  ThemeMode get themeMode => _settingOverview.appearanceSetting.isLightMode
      ? ThemeMode.light
      : ThemeMode.dark;

  String _message(String zh, String en) {
    return _isChineseLanguage ? zh : en;
  }

  String _weeklyTemplateSavedMessage() {
    return _message('任务存档已保存。', 'Task archive saved.');
  }

  bool _isCurrent(AppSession owner) =>
      !_disposed &&
      _status == SessionStatus.authenticated &&
      identical(_session, owner);

  Future<void> _restoreCompletions(AppSession owner) async {
    final queue = _CompletionQueue(this, owner);
    _completions = queue;
    await queue.restore();
    if (!_isCurrent(owner)) return;
    if (enableHomeSync && !isOfflineOnlyBuild) {
      final sync = _homeSync = _HomeSync(this, owner);
      unawaited(sync.connect());
    }
  }

  void _cachePlan(AppSession owner) {
    if (!_isCurrent(owner) ||
        _todayPlan.planDate != TodayPlan.empty().planDate) {
      return;
    }
    final plan = _todayPlan;
    final scope = _studyPlanApi.completionOwner(owner);
    _cacheWrites = _cacheWrites.then((_) async {
      if (!_isCurrent(owner)) return;
      try {
        await _offlineStore.writeOnlinePlan(scope, plan);
      } catch (_) {
        // The optional launch cache cannot invalidate an acknowledged write.
      }
    });
  }

  // A dialog outlives its HomePage snapshot. Resolve archives on opening it,
  // including any just saved from this editor, and bind the read to its owner.
  Future<List<WeeklyPlanTemplate>> Function() get loadTodayArchives {
    final owner = _session;
    final local = localOwnerScope;
    return () async {
      if (owner == null) {
        if (!_disposed &&
            isOffline &&
            local != null &&
            local == localOwnerScope) {
          return _weeklyTemplates;
        }
        throw StateError('Local profile changed');
      }
      if (!_isCurrent(owner)) throw StateError('Session changed');
      final before = _weeklyTemplates;
      final epoch = _summaryEpoch;
      final List<WeeklyPlanTemplate> archives;
      try {
        archives = await _share(
            _Section.templates, 0, () => _studyPlanApi.getDayTemplates(owner));
      } on ApiException catch (error) {
        if (_isCurrent(owner) && epoch == _summaryEpoch) {
          _summaryFailed(owner, error);
        }
        rethrow;
      }
      if (!_isCurrent(owner) || epoch != _summaryEpoch) {
        throw StateError('Session changed');
      }
      if (identical(before, _weeklyTemplates)) {
        _weeklyTemplates = archives;
        notifyListeners();
      }
      return _weeklyTemplates;
    };
  }

  Future<TodayPlan?> Function()? get readTodayDraft {
    final owner = _session;
    if (owner == null || !_isCurrent(owner)) return null;
    final date = _todayPlan.planDate;
    return () async {
      if (!_isCurrent(owner)) return null;
      final draft = await _offlineStore.readOnlinePlan(
          _studyPlanApi.completionOwner(owner), date,
          draft: true);
      return _isCurrent(owner) ? draft : null;
    };
  }

  Future<bool> Function(TodayPlan)? get saveTodayDraft {
    final owner = _session;
    if (owner == null || !_isCurrent(owner)) return null;
    return (plan) async {
      if (!_isCurrent(owner) ||
          plan.planDate != _todayPlan.planDate ||
          _isBusy) {
        return false;
      }
      try {
        await _offlineStore.writeOnlinePlan(
            _studyPlanApi.completionOwner(owner), plan,
            draft: true);
        if (!_isCurrent(owner)) return false;
        _bannerMessage = _message('草稿已保存在本机，重新打开今日计划可继续编辑。',
            'Draft saved on this device. Reopen today’s plan to continue.');
        notifyListeners();
        return true;
      } catch (_) {
        return false;
      }
    };
  }

  Future<bool> Function(TodayPlan) get saveFromEditor {
    final owner = _session;
    final local = localOwnerScope;
    return (plan) async {
      if (owner != null && _isCurrent(owner)) {
        return saveTodayPlan(plan, checkRevision: true);
      }
      if (owner == null &&
          isOffline &&
          local != null &&
          localOwnerScope == local) {
        return saveTodayPlan(plan);
      }
      return false;
    };
  }

  void _resetRefreshes() {
    _summaryEpoch++;
    _teamEpoch++;
    _reads.clear();
    _previews?._invalidate(close: true, erase: !_disposed);
    _previews = null;
    _startupPreview = null;
    _summaries?.dispose();
    _summaries = null;
    _homeSync?.dispose();
    _homeSync = null;
    _focusEpoch++;
    _previewTicker?.cancel();
    _focusPreview = null;
    _completions?.stop();
    _completions = null;
    _refreshNotice = null;
  }

  void _schedule(AppSession owner, Iterable<_Section> sections) {
    if (!_isCurrent(owner)) return;
    if (!identical(owner, _summaries?.owner)) {
      _summaries?.dispose();
      _summaries = _SummaryLoader(this, owner);
    }
    _reads.removeWhere((key, _) => sections.contains(key.$1));
    _summaries!.schedule(sections);
  }

  void _summaryChanged() {
    if (!_disposed) notifyListeners();
  }

  void _summaryFailed(AppSession owner, ApiException? error) {
    if (!_isCurrent(owner)) return;
    _discardDenied(error);
    final expired = error != null && _isAuthenticationFailure(error);
    final message = expired
        ? _message('会话已失效，请重新登录。', 'Session expired. Please sign in again.')
        : _message('部分信息未能刷新，请稍后刷新。',
            'Some information could not be refreshed. Please refresh later.');
    if (!expired && _refreshNotice != null) return;
    _refreshNotice = message;
    notifyListeners();
  }

  // Publish only after all primary responses are valid, never a mixture of
  // partial snapshots. Nonessential sections run separately without isBusy.
  Future<void> _loadHome(AppSession owner, {bool refreshing = false}) async {
    late final SettingOverview settings;
    late final FocusSession focus;
    late final TodayPlan plan;
    late final CheckInStatus checkIn;
    var loading = true;
    Future<void> showCache() async {
      try {
        final date = TodayPlan.empty().planDate;
        final cached = await _offlineStore.readOnlinePlan(
            _studyPlanApi.completionOwner(owner), date);
        if (cached == null ||
            !loading ||
            _disposed ||
            _status != SessionStatus.initializing) {
          return;
        }
        _startupPreview = cached;
        notifyListeners();
      } catch (_) {
        // Corrupt or unavailable cache is ignored. The authenticated reads continue.
      }
    }

    try {
      await Future.wait<void>([
        _settingsApi.getOverview(owner).then((value) {
          if (value.accountSetting.userId != owner.userId ||
              owner.userId <= 0) {
            throw const ApiException('Invalid account response.',
                statusCode: 401);
          }
          settings = value;
          if (!refreshing && _status == SessionStatus.initializing && loading) {
            unawaited(showCache());
          }
        }),
        _focusSessionApi.getCurrentSession(owner).then((value) {
          focus = value;
        }),
        _studyPlanApi.getTodayPlan(owner).then((value) {
          plan = value;
        }),
        _checkInApi.getTodayStatus(owner).then((value) {
          checkIn = value;
        }),
      ], eagerError: true);
    } finally {
      loading = false;
      _startupPreview = null;
    }
    if (_disposed || (refreshing && !_isCurrent(owner))) return;
    _applySettingOverview(settings);
    _focusSession = focus.advanceTo(DateTime.now());
    _todayPlan = plan;
    _checkInStatus = checkIn;
    _previews ??= SessionPreviews._(this, owner);
    if (refreshing) _cachePlan(owner);
  }

  Future<void> initialize() async {
    if (_didInitialize) {
      return;
    }
    _didInitialize = true;

    if (_restoreOfflineOnStartup && _localStorage.offlineModeActive) {
      _status = SessionStatus.initializing;
      notifyListeners();
      try {
        final localProfile = await _offlineStore.readLocalProfile();
        if (localProfile != null) {
          await _loadOfflineProfile(localProfile);
          _status = SessionStatus.offline;
          _syncFocusTicker();
          notifyListeners();
          return;
        }
        await _localStorage.setOfflineModeActive(false);
        _bannerMessage = _message(
          '未找到上次的本机资料，请重新选择离线使用。',
          'Previous local data was not found. Choose offline use again.',
        );
      } catch (_) {
        _status = SessionStatus.unauthenticated;
        _bannerMessage = _message(
          '无法恢复本机离线资料，请检查设备存储后重试。',
          'Could not restore local offline data. Check device storage and retry.',
        );
        notifyListeners();
        return;
      }
    }

    if (isOfflineOnlyBuild) {
      _status = SessionStatus.unauthenticated;
      notifyListeners();
      return;
    }

    final savedSession = _localStorage.readSession();
    if (savedSession == null) {
      _status = SessionStatus.unauthenticated;
      notifyListeners();
      return;
    }

    _status = SessionStatus.initializing;
    notifyListeners();

    // Open the store alongside session recovery. No user data is read until
    // the account is verified. Consumers retry a failed open and report errors.
    _offlineStore.initialize().ignore();
    try {
      await _loadHome(savedSession);
      if (_disposed) return;
      _session = savedSession;
      _bannerMessage = null;
      _status = SessionStatus.authenticated;
      _cachePlan(savedSession);
      _syncFocusTicker();
    } on ApiException catch (error) {
      final authenticationFailure = _isAuthenticationFailure(error);
      if (authenticationFailure) {
        await _localStorage.clearSession();
      }
      _session = null;
      _profile = null;
      _focusSession = FocusSession.empty();
      _checkInStatus = CheckInStatus.empty();
      _statsOverview = StatsOverview.empty();
      _teamOverview = TeamOverview.empty();
      _teamChatOverview = TeamChatOverview.empty();
      _friendOverview = FriendOverview.empty();
      _memoOverview = MemoOverview.empty();
      _notificationOverview = NotificationOverview.empty();
      _todayPlan = TodayPlan.empty();
      _weekPlanOverview = WeekPlanOverview.empty();
      _monthPlanOverview = MonthPlanOverview.empty();
      _annualPlanOverview = AnnualPlanOverview.empty();
      _settingOverview = SettingOverview.empty();
      _blacklist = const [];
      _currentDeviceSession = null;
      _weeklyTemplates = const [];
      _bannerMessage = authenticationFailure
          ? _message(
              '会话已失效，请重新登录。',
              'Session expired. Please sign in again.',
            )
          : _message(
              '暂时无法恢复联网数据；登录凭据已保留，可重试或使用离线模式。',
              'Online data could not be restored. Your sign-in is preserved; retry or use offline mode.',
            );
      _status = SessionStatus.unauthenticated;
      _stopFocusTicker();
    } catch (_) {
      _session = null;
      _profile = null;
      _focusSession = FocusSession.empty();
      _checkInStatus = CheckInStatus.empty();
      _statsOverview = StatsOverview.empty();
      _teamOverview = TeamOverview.empty();
      _teamChatOverview = TeamChatOverview.empty();
      _friendOverview = FriendOverview.empty();
      _memoOverview = MemoOverview.empty();
      _notificationOverview = NotificationOverview.empty();
      _todayPlan = TodayPlan.empty();
      _weekPlanOverview = WeekPlanOverview.empty();
      _monthPlanOverview = MonthPlanOverview.empty();
      _annualPlanOverview = AnnualPlanOverview.empty();
      _settingOverview = SettingOverview.empty();
      _blacklist = const [];
      _currentDeviceSession = null;
      _weeklyTemplates = const [];
      _bannerMessage = _message(
        '恢复上一次会话失败；登录凭据未被清除。',
        'Failed to restore the previous session. Your sign-in was not cleared.',
      );
      _status = SessionStatus.unauthenticated;
      _stopFocusTicker();
    }

    if (_status == SessionStatus.authenticated && _session != null) {
      await _restoreCompletions(savedSession);
      if (!_isCurrent(savedSession)) return;
      // Only the completion queue affects the current plan. A large offline
      // outbox or a slow import preview must not hold up the verified home.
      unawaited(_prepareOfflineImportPreview(savedSession));
    }

    if (_disposed) return;
    if (_session case final account?) _schedule(account, _onHome);
    notifyListeners();
  }

  Future<void> enterOfflineMode() async {
    if (_isBusy) {
      return;
    }
    _isBusy = true;
    _bannerMessage = null;
    notifyListeners();
    try {
      final localProfile = await _offlineStore.getOrCreateLocalProfile();
      await _loadOfflineProfile(localProfile);
      if (_restoreOfflineOnStartup) {
        await _localStorage.setOfflineModeActive(true);
      }
      _status = SessionStatus.offline;
      _syncFocusTicker();
    } catch (_) {
      _status = SessionStatus.unauthenticated;
      _bannerMessage = _message(
        '无法初始化本地数据，请检查磁盘权限后重试。',
        'Could not initialize local data. Check disk permissions and retry.',
      );
    } finally {
      _isBusy = false;
      notifyListeners();
    }
  }

  Future<void> _loadOfflineProfile(LocalProfile localProfile) async {
    final ownerScope = localProfile.ownerScope;
    final now = DateTime.now();
    final profile = localProfile.toUserProfile();
    final focusSession = await _offlineStore.loadActiveFocusSession(ownerScope);
    final todayPlan = await _offlineStore.loadDailyPlan(
      ownerScope,
      _formatDate(now),
    );
    final memoOverview = await _offlineStore.loadMemoOverview(ownerScope);
    final checkInStatus = await _buildOfflineCheckInStatus(
      ownerScope,
      todayPlan,
    );
    final statsOverview = await _offlineStore.loadStatsOverview(
      ownerScope,
      days: _statsRangeDays,
    );
    final monthPlanOverview = await _offlineStore.loadMonthOverview(
      ownerScope,
      MonthPlanOverview.formatMonth(now),
    );
    final annualPlanOverview = await _offlineStore.loadAnnualOverview(
      ownerScope,
      now.year,
    );
    final localWidgetSetting =
        await _offlineStore.loadLocalWidgetSetting(ownerScope);
    final weeklyTemplates = await _offlineStore.loadDayTemplates(ownerScope);
    final pendingCount = await _offlineStore.pendingOutboxCount(ownerScope);
    await _applyDesktopShellSettings(widgetSetting: localWidgetSetting);

    _resetRefreshes();
    _localProfile = localProfile;
    _session = null;
    _profile = profile;
    _focusSession = focusSession;
    _todayPlan = todayPlan;
    _memoOverview = memoOverview;
    _checkInStatus = checkInStatus;
    _statsOverview = statsOverview;
    _teamOverview = TeamOverview.empty();
    _teamChatOverview = TeamChatOverview.empty();
    _friendOverview = FriendOverview.empty();
    _notificationOverview = NotificationOverview.empty();
    _weekPlanOverview = WeekPlanOverview.empty();
    _monthPlanOverview = monthPlanOverview;
    _annualPlanOverview = annualPlanOverview;
    _settingOverview = SettingOverview.empty(
      accountSetting: profile,
    ).copyWith(widgetSetting: localWidgetSetting);
    _blacklist = const [];
    _currentDeviceSession = null;
    _weeklyTemplates = weeklyTemplates;
    _offlineImportPreview = null;
    _bannerMessage = _message(
      pendingCount == 0
          ? '已进入离线模式，数据仅保存在此设备。'
          : isOfflineOnlyBuild
              ? '已恢复本机资料，$pendingCount 项变更仅保存在此设备。'
              : '已进入离线模式，有 $pendingCount 项本地变更将在登录并确认后同步。',
      pendingCount == 0
          ? 'Offline mode: data stays on this device.'
          : isOfflineOnlyBuild
              ? 'Local profile restored. $pendingCount changes are stored only on this device.'
              : 'Offline mode: $pendingCount local changes will sync after sign-in and confirmation.',
    );
  }

  void requireOnlineFeature(String featureName) {
    _bannerMessage = _message(
      isOfflineOnlyBuild
          ? '“$featureName”将在后续联网版本接入；当前数据仅保存在此设备。'
          : '“$featureName”需要登录并联网后使用；离线数据不会因此丢失。',
      isOfflineOnlyBuild
          ? '$featureName will be available in a future online edition. Current data stays on this device.'
          : '$featureName requires sign-in and a network connection. Your offline data is safe.',
    );
    notifyListeners();
  }

  Future<void> loginWithPassword({
    required String email,
    required String password,
  }) async {
    await _runBusyAction(() async {
      final deviceType = AppConfig.deviceType;
      final deviceId = await _localStorage.readOrCreateDeviceId(deviceType);
      final result = await _authApi.loginWithPassword(
        email: email,
        password: password,
        deviceType: deviceType,
        deviceId: deviceId,
      );
      await _completeAuthentication(result);
    });
  }

  Future<void> loginWithCode({
    required String email,
    required String emailCode,
  }) async {
    await _runBusyAction(() async {
      final deviceType = AppConfig.deviceType;
      final deviceId = await _localStorage.readOrCreateDeviceId(deviceType);
      final result = await _authApi.loginWithCode(
        email: email,
        emailCode: emailCode,
        deviceType: deviceType,
        deviceId: deviceId,
      );
      await _completeAuthentication(result);
    });
  }

  Future<void> register({
    required String email,
    required String password,
    required String emailCode,
  }) async {
    await _runBusyAction(() async {
      final deviceType = AppConfig.deviceType;
      final deviceId = await _localStorage.readOrCreateDeviceId(deviceType);
      final result = await _authApi.register(
        email: email,
        password: password,
        emailCode: emailCode,
        deviceType: deviceType,
        deviceId: deviceId,
      );
      await _completeAuthentication(result);
    });
  }

  Future<void> sendLoginCode(String email) {
    return _authApi.sendLoginCode(email);
  }

  Future<void> sendRegisterCode(String email) {
    return _authApi.sendRegisterCode(email);
  }

  Future<void> sendResetPasswordCode(String email) {
    return _authApi.sendResetPasswordCode(email);
  }

  Future<bool> resetPassword({
    required String email,
    required String emailCode,
    required String newPassword,
  }) async {
    var succeeded = false;
    await _runBusyAction(
      () async {
        await _authApi.resetPassword(
          email: email,
          emailCode: emailCode,
          newPassword: newPassword,
        );
        succeeded = true;
        _bannerMessage = _message(
          '密码已重置，请使用新密码登录。',
          'Password reset. Sign in with your new password.',
        );
      },
      fallbackMessage: _message(
        '重置密码失败，请稍后重试。',
        'Failed to reset the password. Please try again.',
      ),
    );
    return succeeded;
  }

  Future<void> refreshProfile() async {
    final ownerScope = localOwnerScope;
    if (isOffline && ownerScope != null) {
      await _runBusyAction(() async {
        _focusSession = await _offlineStore.loadActiveFocusSession(ownerScope);
        _todayPlan = await _offlineStore.loadDailyPlan(
          ownerScope,
          _formatDate(DateTime.now()),
        );
        _memoOverview = await _offlineStore.loadMemoOverview(ownerScope);
        _statsOverview = await _offlineStore.loadStatsOverview(
          ownerScope,
          days: _statsRangeDays,
        );
        _checkInStatus = await _buildOfflineCheckInStatus(
          ownerScope,
          _todayPlan,
        );
        _bannerMessage = _message(
          '本地数据已刷新。',
          'Local data refreshed.',
        );
        _syncFocusTicker();
      },
          fallbackMessage:
              _message('刷新本地数据失败。', 'Failed to refresh local data.'));
      return;
    }
    final currentSession = _session;
    if (currentSession == null) {
      return;
    }

    if (isSyncingFocus || _isBusy) return;
    if (isSavingPlan) {
      await _completions?.retry();
      // A retry returns the current plan. Do not clear a conflict or rejection
      // immediately with another full refresh.
      return;
    }
    await _runBusyAction(() async {
      await _loadHome(currentSession, refreshing: true);
      if (!_isCurrent(currentSession)) return;
      _bannerMessage = null;
      _refreshNotice = null;
      _syncFocusTicker();
      _schedule(currentSession, {..._onHome, _Section.month, _Section.year});
    }, fallbackMessage: _message('刷新资料失败。', 'Failed to refresh the profile.'));
  }

  Future<void> logout() async {
    final writes = _completions?._writes;
    _resetRefreshes();
    _isBusy = true;
    notifyListeners();
    try {
      await writes;
      await _cacheWrites;
      await _localStorage.clearSession();
      _session = null;
      _localProfile = null;
      _profile = null;
      _focusSession = FocusSession.empty();
      _checkInStatus = CheckInStatus.empty();
      _statsOverview = StatsOverview.empty();
      _teamOverview = TeamOverview.empty();
      _teamChatOverview = TeamChatOverview.empty();
      _friendOverview = FriendOverview.empty();
      _memoOverview = MemoOverview.empty();
      _notificationOverview = NotificationOverview.empty();
      _todayPlan = TodayPlan.empty();
      _weekPlanOverview = WeekPlanOverview.empty();
      _monthPlanOverview = MonthPlanOverview.empty();
      _annualPlanOverview = AnnualPlanOverview.empty();
      _weekAnchorDate = null;
      _statsRangeDays = 7;
      _settingOverview = SettingOverview.empty();
      _blacklist = const [];
      _currentDeviceSession = null;
      _weeklyTemplates = const [];
      _offlineImportPreview = null;
      _bannerMessage = null;
      _status = SessionStatus.unauthenticated;
      _stopFocusTicker();
    } finally {
      _isBusy = false;
      notifyListeners();
    }
  }

  void clearBanner() {
    if (bannerMessage == null) return;
    _bannerMessage = null;
    _completions?.notice = null;
    _refreshNotice = null;
    notifyListeners();
  }

  Future<bool> reorderPlans(PlanOrder order) async {
    final owner = localOwnerScope;
    final session = _session;
    final offline = isOffline;
    if (_isBusy ||
        isSavingPlan ||
        (offline ? owner == null : session == null)) {
      return false;
    }
    bool stillCurrent() => offline
        ? isOffline && localOwnerScope == owner
        : identical(_session, session) && !isOffline;
    final saved = await _runBusyAction(() async {
      if (offline) {
        await _offlineStore.reorderPlans(owner!, order);
      } else {
        await _studyPlanApi.reorderPlans(session!, order);
      }
      if (!stillCurrent()) return;
      if (order.scope == 'today') {
        final plan = offline
            ? await _offlineStore.loadDailyPlan(owner!, order.planDate!)
            : await _studyPlanApi.getTodayPlan(session!,
                planDate: order.planDate);
        if (stillCurrent() && _todayPlan.planDate == plan.planDate) {
          _todayPlan = plan;
        }
      } else {
        final overview = offline
            ? await _offlineStore.loadAnnualOverview(owner!, order.year!)
            : await _studyPlanApi.getAnnualPlanOverview(session!,
                year: order.year!);
        if (stillCurrent() && _annualPlanOverview.year == overview.year) {
          _annualPlanOverview = overview;
        }
      }
      if (stillCurrent()) {
        _bannerMessage = _message('任务顺序已保存。', 'Task order saved.');
      }
    },
        fallbackMessage:
            _message('保存排序失败，请重试。', 'Failed to save order. Please retry.'));
    return saved && stillCurrent();
  }

  Future<bool> saveTodayPlan(TodayPlan plan,
      {bool checkRevision = false}) async {
    final ownerScope = localOwnerScope;
    if (isOffline && ownerScope != null) {
      return _runBusyAction(() async {
        final savedPlan = await _offlineStore.saveDailyPlan(ownerScope, plan);
        if (savedPlan.planDate == _todayPlan.planDate) {
          _todayPlan = savedPlan;
          _checkInStatus = await _buildOfflineCheckInStatus(
            ownerScope,
            savedPlan,
          );
        }
        _monthPlanOverview = await _offlineStore.loadMonthOverview(
          ownerScope,
          savedPlan.planDate.substring(0, 7),
        );
        _annualPlanOverview = await _offlineStore.loadAnnualOverview(
          ownerScope,
          DateTime.parse(savedPlan.planDate).year,
        );
        _statsOverview = await _offlineStore.loadStatsOverview(
          ownerScope,
          days: _statsRangeDays,
        );
        _bannerMessage = _message(
          isOfflineOnlyBuild ? '计划已保存在本机。' : '计划已保存在本机，登录并确认后可同步。',
          isOfflineOnlyBuild
              ? 'Plan saved on this device.'
              : 'Plan saved on this device. Sign in and confirm to sync it.',
        );
      },
          fallbackMessage:
              _message('本地计划保存失败。', 'Failed to save the local plan.'));
    }
    final currentSession = _session;
    if (currentSession == null) {
      return false;
    }

    if (isSavingPlan) return false;
    final saved = await _runBusyAction(() async {
      final savedPlan = await _studyPlanApi
          .saveTodayPlan(currentSession, plan, checkRevision: checkRevision)
          .timeout(const Duration(seconds: 12));
      if (!_isCurrent(currentSession)) return;
      if (savedPlan.planDate == _todayPlan.planDate) {
        _todayPlan = savedPlan;
        _cachePlan(currentSession);
        if (checkRevision) {
          try {
            await _offlineStore.clearOnlineDraft(
                _studyPlanApi.completionOwner(currentSession), plan.planDate);
          } catch (_) {
            // The server has already accepted this version.
          }
          if (!_isCurrent(currentSession)) return;
        }
      }
      _schedule(currentSession, {
        ..._afterPlan,
        if (_monthPlanOverview.days.isNotEmpty &&
            savedPlan.planDate.startsWith(_monthPlanOverview.month))
          _Section.month,
        if (DateTime.tryParse(savedPlan.planDate)?.year ==
            _annualPlanOverview.year)
          _Section.year,
      });
      _bannerMessage = null;
    },
        fallbackMessage:
            _message('保存今日计划失败。', 'Failed to save the today plan.'));
    return saved && _isCurrent(currentSession);
  }

  Future<void> toggleTodayPlanItem(int index, bool completed) async {
    final plan = todayPlan;
    if (_isBusy || index < 0 || index >= plan.items.length) return;
    final item = plan.items[index];
    if (item.completed == completed) return;
    if (isOffline) {
      await saveTodayPlan(plan.toggleAt(index, completed));
      return;
    }
    if (item.id <= 0) {
      _bannerMessage =
          _message('缺少任务编号，请刷新后重试。', 'Missing task ID. Refresh and try again.');
      notifyListeners();
      return;
    }
    await _completions?.setCompleted(item.id, completed);
  }

  Future<void> saveWeeklyTemplate(String templateName) async {
    await savePlanAsWeeklyTemplate(
      templateName,
      _todayPlan,
      successMessage: _message('周模板已保存。', 'Weekly template saved.'),
    );
  }

  Future<bool> savePlanAsWeeklyTemplate(
    String templateName,
    TodayPlan sourcePlan, {
    String successMessage = '',
  }) async {
    final resolvedSuccessMessage =
        successMessage.isEmpty ? _weeklyTemplateSavedMessage() : successMessage;
    if (!sourcePlan.hasItems) {
      _bannerMessage = _message(
        '请先添加任务，再保存为任务存档。',
        'Add a task before saving the task archive.',
      );
      notifyListeners();
      return false;
    }

    final ownerScope = localOwnerScope;
    if (isOffline && ownerScope != null) {
      var saved = false;
      await _runBusyAction(() async {
        final templates = await _offlineStore.saveDayTemplate(
          ownerScope,
          templateName: templateName,
          sourcePlan: sourcePlan,
        );
        if (!isOffline || localOwnerScope != ownerScope) return;
        _weeklyTemplates = templates;
        saved = true;
        _bannerMessage = _message(
          '任务存档已保存在本机。',
          'Task archive saved on this device.',
        );
      },
          fallbackMessage: _message(
              '保存本机任务存档失败。', 'Failed to save the local task archive.'));
      return saved;
    }

    final currentSession = _session;
    if (currentSession == null) {
      return false;
    }

    var saved = false;
    await _runBusyAction(() async {
      final templates = await _studyPlanApi.saveDayTemplate(
        currentSession,
        templateName: templateName,
        sourcePlan: sourcePlan,
      );
      if (!_isCurrent(currentSession)) return;
      _reads.remove((_Section.templates, 0));
      _weeklyTemplates = templates;
      saved = true;
      _bannerMessage = resolvedSuccessMessage;
    },
        fallbackMessage:
            _message('保存任务存档失败。', 'Failed to save the task archive.'));
    return saved;
  }

  Future<void> deleteWeeklyTemplate(int templateId) async {
    final ownerScope = localOwnerScope;
    if (isOffline && ownerScope != null) {
      await _runBusyAction(() async {
        final templates =
            await _offlineStore.deleteDayTemplate(ownerScope, templateId);
        if (!isOffline || localOwnerScope != ownerScope) return;
        _weeklyTemplates = templates;
        _bannerMessage = _message(
          '任务存档已从本机删除。',
          'Task archive deleted from this device.',
        );
      },
          fallbackMessage: _message(
            '删除本地任务存档失败。',
            'Failed to delete the local task archive.',
          ));
      return;
    }
    final currentSession = _session;
    if (currentSession == null) {
      return;
    }

    await _runBusyAction(() async {
      final templates = await _studyPlanApi.deleteDayTemplate(
        currentSession,
        templateId: templateId,
      );
      if (!_isCurrent(currentSession)) return;
      _reads.remove((_Section.templates, 0));
      _weeklyTemplates = templates;
      _bannerMessage = _message('任务存档已删除。', 'Task archive deleted.');
    },
        fallbackMessage:
            _message('删除任务存档失败。', 'Failed to delete the task archive.'));
  }

  Future<void> copyPlanToDate(
    String sourcePlanDate,
    String targetPlanDate,
  ) async {
    await copyPlanToDates(sourcePlanDate, [targetPlanDate]);
  }

  Future<void> copyPlanToDates(
    String sourcePlanDate,
    List<String> targetPlanDates,
  ) async {
    if (isSavingPlan) return;
    final currentSession = _session;
    if (currentSession == null) {
      return;
    }
    final uniqueTargetDates = targetPlanDates
        .where(
            (date) => date.trim().isNotEmpty && date.trim() != sourcePlanDate)
        .map((date) => date.trim())
        .toSet()
        .toList()
      ..sort();
    if (uniqueTargetDates.isEmpty) {
      _bannerMessage = _message(
        '请选择一个不同的目标日期进行复制。',
        'Choose a different target day to copy into.',
      );
      notifyListeners();
      return;
    }

    await _runBusyAction(() async {
      final sourcePlan = await _studyPlanApi.getTodayPlan(
        currentSession,
        planDate: sourcePlanDate,
      );
      if (!sourcePlan.hasItems) {
        throw ApiException(
          _message('源日期没有可复制的任务。', 'The source day has no tasks to copy.'),
        );
      }

      final copiedPlan = _buildReusablePlanCopy(
        sourcePlan,
        planDate: uniqueTargetDates.first,
      );
      var updatedTodayPlan = false;
      for (final targetPlanDate in uniqueTargetDates) {
        final nextPlan = targetPlanDate == uniqueTargetDates.first
            ? copiedPlan
            : _buildReusablePlanCopy(
                sourcePlan,
                planDate: targetPlanDate,
              );
        final savedPlan =
            await _studyPlanApi.saveTodayPlan(currentSession, nextPlan);
        if (savedPlan.planDate == _todayPlan.planDate) {
          _todayPlan = savedPlan;
          updatedTodayPlan = true;
        }
      }
      await _refreshAfterPlanMutation(
        currentSession,
        reloadTodayPlan: !updatedTodayPlan &&
            uniqueTargetDates.contains(_todayPlan.planDate),
      );
      _bannerMessage = uniqueTargetDates.length == 1
          ? _message(
              '已将 $sourcePlanDate 复制到 ${uniqueTargetDates.first}。',
              'Copied $sourcePlanDate into ${uniqueTargetDates.first}.',
            )
          : _message(
              '已将 $sourcePlanDate 复制到 ${uniqueTargetDates.length} 天。',
              'Copied $sourcePlanDate into ${uniqueTargetDates.length} days.',
            );
    },
        fallbackMessage:
            _message('复制指定日期计划失败。', 'Failed to copy the selected day plan.'));
  }

  Future<void> clearPlanDate(String planDate) async {
    if (isSavingPlan) return;
    final currentSession = _session;
    if (currentSession == null) {
      return;
    }

    await _runBusyAction(() async {
      final emptyPlan = TodayPlan.empty(planDate).copyWith(
        planName: '',
        items: const [],
      );
      final saved =
          await _studyPlanApi.saveTodayPlan(currentSession, emptyPlan);
      if (!_isCurrent(currentSession)) return;
      if (planDate == _todayPlan.planDate) _todayPlan = saved;
      _schedule(currentSession, _afterPlan);
      _bannerMessage = _message(
        '已清空 $planDate 的计划。',
        'Cleared the $planDate plan.',
      );
    },
        fallbackMessage:
            _message('清空指定日期计划失败。', 'Failed to clear the selected day plan.'));
  }

  Future<void> applyWeeklyTemplate(int templateId) async {
    await applyWeeklyTemplateToDate(
      templateId,
      _todayPlan.planDate,
      successMessage:
          _message('周模板已应用到今天。', 'Weekly template applied to today.'),
    );
  }

  Future<void> applyWeeklyTemplateToDate(
    int templateId,
    String planDate, {
    String successMessage = '',
  }) async {
    await applyDayTemplateToDate(
      templateId,
      planDate,
      strategy: PlanApplyStrategy.overwrite,
      successMessage: successMessage,
    );
  }

  Future<void> applyDayTemplateToDate(
    int templateId,
    String planDate, {
    required PlanApplyStrategy strategy,
    String successMessage = '',
  }) async {
    if (isSavingPlan) return;
    final resolvedSuccessMessage = successMessage.isEmpty
        ? _message('日模板已应用。', 'Day template applied.')
        : successMessage;
    final ownerScope = localOwnerScope;
    if (isOffline && ownerScope != null) {
      await _runBusyAction(() async {
        final appliedPlan = await _offlineStore.applyDayTemplate(
          ownerScope,
          templateId: templateId,
          planDate: planDate,
          strategy: strategy,
        );
        if (appliedPlan.planDate == _todayPlan.planDate) {
          _todayPlan = appliedPlan;
        }
        _monthPlanOverview = await _offlineStore.loadMonthOverview(
          ownerScope,
          planDate.substring(0, 7),
        );
        _annualPlanOverview = await _offlineStore.loadAnnualOverview(
          ownerScope,
          DateTime.parse(planDate).year,
        );
        _statsOverview = await _offlineStore.loadStatsOverview(
          ownerScope,
          days: _statsRangeDays,
        );
        _bannerMessage = resolvedSuccessMessage;
      },
          fallbackMessage: _message(
              '应用本地日模板失败。', 'Failed to apply the local day template.'));
      return;
    }
    final currentSession = _session;
    if (currentSession == null) {
      return;
    }

    await _runBusyAction(() async {
      final plans = await _studyPlanApi.applyDayTemplateBatch(
        currentSession,
        templateId: templateId,
        planDates: [planDate],
        strategy: strategy,
      );
      final appliedPlan = plans.isEmpty
          ? await _studyPlanApi.getTodayPlan(
              currentSession,
              planDate: planDate,
            )
          : plans.first;
      if (appliedPlan.planDate == _todayPlan.planDate) {
        _todayPlan = appliedPlan;
      }
      await _refreshAfterPlanMutation(
        currentSession,
        reloadTodayPlan: false,
      );
      _bannerMessage = resolvedSuccessMessage;
    },
        fallbackMessage:
            _message('应用日模板失败。', 'Failed to apply the day template.'));
  }

  Future<void> applyDayTemplateToDates(
    int templateId,
    List<String> planDates, {
    required PlanApplyStrategy strategy,
  }) async {
    if (isSavingPlan) return;
    final uniqueDates = planDates
        .where((date) => DateTime.tryParse(date.trim()) != null)
        .map((date) => date.trim())
        .toSet()
        .toList()
      ..sort();
    if (uniqueDates.isEmpty) {
      _bannerMessage = _message(
        '请至少选择一个有效日期。',
        'Choose at least one valid date.',
      );
      notifyListeners();
      return;
    }

    final ownerScope = localOwnerScope;
    if (isOffline && ownerScope != null) {
      await _runBusyAction(() async {
        for (final planDate in uniqueDates) {
          final appliedPlan = await _offlineStore.applyDayTemplate(
            ownerScope,
            templateId: templateId,
            planDate: planDate,
            strategy: strategy,
          );
          if (appliedPlan.planDate == _todayPlan.planDate) {
            _todayPlan = appliedPlan;
          }
        }
        _monthPlanOverview = await _offlineStore.loadMonthOverview(
          ownerScope,
          _monthPlanOverview.month,
        );
        _annualPlanOverview = await _offlineStore.loadAnnualOverview(
          ownerScope,
          _annualPlanOverview.year,
        );
        _statsOverview = await _offlineStore.loadStatsOverview(
          ownerScope,
          days: _statsRangeDays,
        );
        _bannerMessage = _message(
          '任务存档已套用到 ${uniqueDates.length} 天。',
          'Task archive applied to ${uniqueDates.length} days.',
        );
      },
          fallbackMessage: _message(
            '批量套用本地任务存档失败。',
            'Failed to apply the local task archive.',
          ));
      return;
    }

    final currentSession = _session;
    if (currentSession == null) {
      return;
    }
    await _runBusyAction(() async {
      final plans = await _studyPlanApi.applyDayTemplateBatch(
        currentSession,
        templateId: templateId,
        planDates: uniqueDates,
        strategy: strategy,
      );
      for (final plan in plans) {
        if (plan.planDate == _todayPlan.planDate) {
          _todayPlan = plan;
        }
      }
      _schedule(currentSession, {..._afterPlan, _Section.month, _Section.year});
      _bannerMessage = _message(
        '任务存档已套用到 ${uniqueDates.length} 天。',
        'Task archive applied to ${uniqueDates.length} days.',
      );
    },
        fallbackMessage: _message(
          '批量套用任务存档失败。',
          'Failed to apply the task archive.',
        ));
  }

  Future<void> applyWeeklyTemplateToDates(
    int templateId,
    List<String> planDates,
  ) async {
    if (isSavingPlan) return;
    final currentSession = _session;
    if (currentSession == null) {
      return;
    }

    final uniqueDates = planDates
        .where((date) => date.trim().isNotEmpty)
        .map((date) => date.trim())
        .toSet()
        .toList()
      ..sort();
    if (uniqueDates.isEmpty) {
      _bannerMessage = _message(
        '请至少选择一天再应用模板。',
        'Choose at least one day before applying a template.',
      );
      notifyListeners();
      return;
    }

    await _runBusyAction(() async {
      for (final planDate in uniqueDates) {
        final appliedPlan = await _studyPlanApi.applyWeeklyTemplate(
          currentSession,
          templateId: templateId,
          planDate: planDate,
        );
        if (appliedPlan.planDate == _todayPlan.planDate) {
          _todayPlan = appliedPlan;
        }
      }
      await _refreshAfterPlanMutation(
        currentSession,
        reloadTodayPlan: false,
      );
      _bannerMessage = uniqueDates.length == 1
          ? _message('周模板已应用。', 'Weekly template applied.')
          : _message(
              '周模板已应用到 ${uniqueDates.length} 天。',
              'Weekly template applied to ${uniqueDates.length} days.',
            );
    },
        fallbackMessage: _message(
            '批量应用周模板失败。', 'Failed to batch-apply the weekly template.'));
  }

  Future<void> quickArrangeWeek(
    Map<String, int> templateAssignments,
    List<String> clearDates,
  ) async {
    if (isSavingPlan) return;
    final currentSession = _session;
    if (currentSession == null) {
      return;
    }

    final normalizedAssignments = <String, int>{};
    for (final entry in templateAssignments.entries) {
      final planDate = entry.key.trim();
      if (planDate.isEmpty) {
        continue;
      }
      normalizedAssignments[planDate] = entry.value;
    }

    final normalizedClearDates = clearDates
        .where((date) => date.trim().isNotEmpty)
        .map((date) => date.trim())
        .toSet()
        .toList()
      ..sort();

    normalizedClearDates.removeWhere(normalizedAssignments.containsKey);

    if (normalizedAssignments.isEmpty && normalizedClearDates.isEmpty) {
      _bannerMessage = _message(
        '请至少选择一个本周安排操作。',
        'Choose at least one weekly arrangement action.',
      );
      notifyListeners();
      return;
    }

    await _runBusyAction(() async {
      var updatedTodayPlan = false;

      for (final planDate in normalizedClearDates) {
        final emptyPlan = TodayPlan.empty(planDate).copyWith(
          planName: '',
          items: const [],
        );
        await _studyPlanApi.saveTodayPlan(currentSession, emptyPlan);
        if (planDate == _todayPlan.planDate) {
          _todayPlan = TodayPlan.empty(planDate);
          updatedTodayPlan = true;
        }
      }

      final assignmentDates = normalizedAssignments.keys.toList()..sort();
      for (final planDate in assignmentDates) {
        final appliedPlan = await _studyPlanApi.applyWeeklyTemplate(
          currentSession,
          templateId: normalizedAssignments[planDate]!,
          planDate: planDate,
        );
        if (appliedPlan.planDate == _todayPlan.planDate) {
          _todayPlan = appliedPlan;
          updatedTodayPlan = true;
        }
      }

      await _refreshAfterPlanMutation(
        currentSession,
        reloadTodayPlan: !updatedTodayPlan &&
            (assignmentDates.contains(_todayPlan.planDate) ||
                normalizedClearDates.contains(_todayPlan.planDate)),
      );

      final totalChanged =
          normalizedAssignments.length + normalizedClearDates.length;
      _bannerMessage = totalChanged == 1
          ? _message('本周安排已更新。', 'Weekly arrangement updated.')
          : _message(
              '已更新 $totalChanged 天的本周安排。',
              'Weekly arrangement updated for $totalChanged days.',
            );
    },
        fallbackMessage: _message(
            '应用本周快速安排失败。', 'Failed to apply the weekly quick arrangement.'));
  }

  Future<void> _refreshAssistantPlans(String date) async {
    final identityOwner = isOffline ? localOwnerScope : _session?.userId;
    final capturedSession = _session;
    final capturedLocal = localOwnerScope;
    final plan = isOffline && capturedLocal != null
        ? await _offlineStore.loadDailyPlan(capturedLocal, date)
        : capturedSession != null
            ? await _studyPlanApi.getTodayPlan(capturedSession, planDate: date)
            : null;
    if (identityOwner != (isOffline ? localOwnerScope : _session?.userId)) {
      return;
    }
    if (plan != null &&
        date == _todayPlan.planDate &&
        (isOffline || plan.dayRevision >= _todayPlan.dayRevision)) {
      _todayPlan = plan;
    }
    if (isOffline && capturedLocal != null) {
      final month = await _offlineStore.loadMonthOverview(
          capturedLocal, date.substring(0, 7));
      final stats = await _offlineStore.loadStatsOverview(capturedLocal,
          days: _statsRangeDays);
      if (identityOwner != (isOffline ? localOwnerScope : _session?.userId)) {
        return;
      }
      _monthPlanOverview = month;
      _statsOverview = stats;
      if (date == _todayPlan.planDate) {
        _checkInStatus =
            await _buildOfflineCheckInStatus(capturedLocal, _todayPlan);
      }
    } else if (capturedSession != null) {
      final month = await _studyPlanApi.getMonthPlanOverview(capturedSession,
          month: date.substring(0, 7));
      if (_session != capturedSession) return;
      final summary = await Future.wait([
        _checkInApi.getTodayStatus(capturedSession),
        _statsApi.getOverview(capturedSession, days: _statsRangeDays),
        _studyPlanApi.getWeekPlanOverview(capturedSession,
            anchorDate: _weekAnchorDate),
      ]);
      if (_session != capturedSession) return;
      _monthPlanOverview = month;
      _checkInStatus = summary[0] as CheckInStatus;
      _statsOverview = summary[1] as StatsOverview;
      _weekPlanOverview = summary[2] as WeekPlanOverview;
    }
    if (identityOwner == (isOffline ? localOwnerScope : _session?.userId)) {
      notifyListeners();
    }
  }

  Future<void> _refreshAfterPlanMutation(
    AppSession currentSession, {
    bool reloadTodayPlan = false,
  }) async {
    if (reloadTodayPlan) {
      final plan = await _studyPlanApi.getTodayPlan(currentSession);
      if (!_isCurrent(currentSession)) return;
      _todayPlan = plan;
    }
    _schedule(currentSession, _afterPlan);
  }

  TodayPlan _buildReusablePlanCopy(
    TodayPlan sourcePlan, {
    required String planDate,
  }) {
    final resetItems = sourcePlan.items.map((item) {
      return item.copyWith(
        completed: false,
        actualMinutes: 0,
      );
    }).toList();
    return sourcePlan.copyWith(
      planDate: planDate,
      items: resetItems,
    );
  }

  Future<void> _completeAuthentication(AuthResult result) async {
    _resetRefreshes();
    await _localStorage.saveSession(result.session);
    _session = result.session;
    _profile = result.userInfo;
    _settingOverview = SettingOverview.empty(accountSetting: result.userInfo);
    try {
      await _loadHome(result.session);
      if (_disposed || !identical(_session, result.session)) return;
      _bannerMessage = null;
      _status = SessionStatus.authenticated;
      _cachePlan(result.session);
      _syncFocusTicker();
    } on ApiException catch (error) {
      if (!_isAuthenticationFailure(error)) {
        _status = SessionStatus.authenticated;
        _bannerMessage = _message(
          '登录成功，但部分联网数据暂时无法加载。',
          'Signed in, but some online data is temporarily unavailable.',
        );
        _stopFocusTicker();
      } else {
        await _localStorage.clearSession();
        _session = null;
        _profile = null;
        _focusSession = FocusSession.empty();
        _checkInStatus = CheckInStatus.empty();
        _statsOverview = StatsOverview.empty();
        _teamOverview = TeamOverview.empty();
        _teamChatOverview = TeamChatOverview.empty();
        _friendOverview = FriendOverview.empty();
        _memoOverview = MemoOverview.empty();
        _notificationOverview = NotificationOverview.empty();
        _todayPlan = TodayPlan.empty();
        _weekPlanOverview = WeekPlanOverview.empty();
        _settingOverview = SettingOverview.empty();
        _blacklist = const [];
        _currentDeviceSession = null;
        _weeklyTemplates = const [];
        _status = SessionStatus.unauthenticated;
        _stopFocusTicker();
        rethrow;
      }
    } catch (_) {
      _status = SessionStatus.authenticated;
      _bannerMessage = _message(
        '登录成功，但本地界面初始化未完全完成。',
        'Signed in, but the local interface did not fully initialize.',
      );
      _stopFocusTicker();
    }

    if (_status == SessionStatus.authenticated) {
      await _restoreCompletions(result.session);
      if (!_isCurrent(result.session)) return;
      unawaited(_prepareOfflineImportPreview(result.session));
    }
    if (_isCurrent(result.session)) _schedule(result.session, _onHome);
  }

  Future<void> _prepareOfflineImportPreview(AppSession owner) async {
    final queue = _completions;
    bool current() =>
        queue != null && identical(queue, _completions) && _isCurrent(owner);
    _offlineImportPreview = null;
    try {
      final profile = await _offlineStore.readLocalProfile();
      if (!current() || profile == null) return;
      final manifest = await _offlineStore.buildImportManifest(
        profile.ownerScope,
        profile.localProfileId,
      );
      if (!current() || manifest.pendingOperationCount <= 0) return;
      final preview = await _offlineSyncApi.preview(owner, manifest);
      if (!current()) return;
      if (preview.targetUserId != owner.userId || owner.userId <= 0) {
        throw const ApiException('Invalid offline import target.');
      }
      _offlineImportPreview = preview;
    } catch (_) {
      if (!current()) return;
      _bannerMessage ??= _message(
        '暂时无法预览离线数据，数据仍保存在本机。',
        'The import preview is unavailable. Offline data remains on this device.',
      );
    }
    notifyListeners();
  }

  Future<void> importOfflineData(OfflineConflictStrategy strategy) async {
    final preview = _offlineImportPreview;
    final currentSession = _session;
    if (preview == null || currentSession == null || _isBusy || isSavingPlan) {
      return;
    }
    await _runBusyAction(() async {
      final localProfile = await _offlineStore.readLocalProfile();
      if (localProfile == null ||
          localProfile.localProfileId != preview.localProfileId) {
        throw StateError('The local profile changed before import.');
      }
      final operations = await _offlineStore.loadPendingSyncOperations(
        localProfile.ownerScope,
      );
      final result = await _offlineSyncApi.import(
        currentSession,
        localProfileId: localProfile.localProfileId,
        targetUserNo: preview.targetUserNo,
        conflictStrategy: strategy,
        operations: operations,
      );
      await _offlineStore.applyImportResult(
        localProfile.ownerScope,
        localProfileId: localProfile.localProfileId,
        serverUserId: currentSession.userId,
        result: result,
      );
      _offlineImportPreview = null;
      _bannerMessage = _message(
        '离线导入完成：成功 ${result.acceptedCount} 项，冲突 ${result.conflictCount} 项，失败 ${result.rejectedCount} 项。本地原始数据已保留。',
        'Offline import finished: ${result.acceptedCount} accepted, ${result.conflictCount} conflicts, ${result.rejectedCount} rejected. Original local data was retained.',
      );
      await _reloadOnlineDataAfterImport(currentSession);
    },
        fallbackMessage: _message('离线数据导入失败，本地数据未删除。',
            'Offline import failed. Local data was not deleted.'));
  }

  void dismissOfflineImport() {
    if (_offlineImportPreview == null) {
      return;
    }
    _offlineImportPreview = null;
    _bannerMessage = _message(
      '已取消导入，离线数据继续保存在本机。',
      'Import cancelled. Offline data remains on this device.',
    );
    notifyListeners();
  }

  Future<void> _reloadOnlineDataAfterImport(AppSession currentSession) async {
    _todayPlan = await _studyPlanApi.getTodayPlan(currentSession);
    _weekPlanOverview = await _studyPlanApi.getWeekPlanOverview(
      currentSession,
      anchorDate: _weekAnchorDate,
    );
    _monthPlanOverview = await _studyPlanApi.getMonthPlanOverview(
      currentSession,
      month: _monthPlanOverview.month,
    );
    _annualPlanOverview = await _studyPlanApi.getAnnualPlanOverview(
      currentSession,
      year: _annualPlanOverview.year,
    );
    _weeklyTemplates = await _studyPlanApi.getDayTemplates(currentSession);
    _memoOverview = await _memoApi.getWidgetSummary(currentSession);
    _checkInStatus = await _checkInApi.getTodayStatus(currentSession);
    _statsOverview = await _statsApi.getOverview(
      currentSession,
      days: _statsRangeDays,
    );
  }

  bool _isAuthenticationFailure(ApiException error) {
    return error.statusCode == 401 || error.code == 2000;
  }

  // Publish a tentative view without starting system reminders or accounting.
  // Unlike a general busy action this only serializes commands for the timer.
  Future<bool> _changeFocus(AppSession owner, FocusSession preview,
      Future<FocusSession> Function() send, String success,
      {bool Function()? stillCurrent, bool starting = false}) async {
    if (!_isCurrent(owner) || _isBusy || isSyncingFocus) return false;
    final original = _focusSession;
    final epoch = ++_focusEpoch;
    bool current() => _isCurrent(owner) && epoch == _focusEpoch;
    _lastOperationError = null;
    _focusPreview = preview;
    if (preview.active && !preview.paused) {
      _previewTicker = Timer.periodic(const Duration(seconds: 1), (_) {
        if (current()) _publishTick();
      });
    }
    notifyListeners();
    try {
      await pomodoro.checkpoint();
      if (!current() ||
          stillCurrent?.call() == false ||
          original.sessionId != _focusSession.sessionId) {
        return false;
      }
      final confirmed = await send().timeout(const Duration(seconds: 12));
      if (!current()) return false;
      _focusSession = confirmed;
      _bannerMessage = success;
      _syncFocusTicker();
      if (starting) {
        _schedule(owner, {_Section.profile, _Section.team});
      } else if (!confirmed.active) {
        _schedule(owner, _afterFocus);
      }
      return true;
    } catch (failure) {
      if (!current()) return false;
      final error = failure is ApiException ? failure : null;
      _discardDenied(error);
      _lastOperationError =
          error ?? const ApiException('Unconfirmed focus change');
      _bannerMessage = error?.message ??
          _message(
              '专注状态未确认，请刷新核对。', 'Focus change unconfirmed. Refresh to check.');
      // Never replay an unconfirmed start, pause or finish.
      if (error?.statusCode != 401 && error?.statusCode != 403) {
        unawaited(_readFocus(owner, epoch));
      }
      return false;
    } finally {
      if (current()) {
        _previewTicker?.cancel();
        _focusPreview = null;
        notifyListeners();
      }
    }
  }

  Future<void> _readFocus(AppSession owner, int epoch) async {
    try {
      final result = await _focusSessionApi
          .getCurrentSession(owner, validate: true)
          .timeout(const Duration(seconds: 12));
      if (!_isCurrent(owner) || epoch != _focusEpoch || isSyncingFocus) return;
      if (_isBusy) {
        _homeSync?.retryRead();
        return;
      }
      final previous = _focusSession;
      if (previous.active == result.active &&
          previous.sessionId == result.sessionId &&
          previous.paused == result.paused &&
          previous.manualPomodoro == result.manualPomodoro &&
          previous.bindPomodoro == result.bindPomodoro &&
          previous.pomodoroStudyMinutes == result.pomodoroStudyMinutes &&
          previous.pomodoroBreakMinutes == result.pomodoroBreakMinutes &&
          (previous.remainingSeconds - result.remainingSeconds).abs() <= 1) {
        return;
      }
      _focusSession = result;
      _syncFocusTicker();
      _schedule(owner, _afterFocus);
      notifyListeners();
    } catch (error) {
      if (_isCurrent(owner) && epoch == _focusEpoch) {
        _summaryFailed(owner, error is ApiException ? error : null);
        _homeSync?.retryRead();
      }
    }
  }

  Future<void> startFocusSession({
    required DateTime endTime,
    String? taskName,
    bool bindPomodoro = false,
    int pomodoroStudyMinutes = 0,
    int pomodoroBreakMinutes = 0,
  }) async {
    if (isSyncingFocus || _isBusy || _focusSession.active) return;
    final ownerScope = localOwnerScope;
    if (isOffline && ownerScope != null) {
      await pomodoro.checkpoint();
      if (bindPomodoro && pomodoro.timer.active) {
        await pomodoro.finish(fromFocus: true);
      }
      await _runBusyAction(() async {
        _focusSession = await _offlineStore.startFocusSession(
          ownerScope,
          endTime: endTime,
          taskName: taskName,
          bindPomodoro: bindPomodoro,
          manualPomodoro: bindPomodoro,
          pomodoroStudyMinutes: pomodoroStudyMinutes,
          pomodoroBreakMinutes: pomodoroBreakMinutes,
        );
        _bannerMessage = _message(
          '离线专注已开始，记录保存在本机。',
          'Offline focus started and saved on this device.',
        );
        _syncFocusTicker();
      },
          fallbackMessage:
              _message('开始离线专注失败。', 'Failed to start offline focus.'));
      if (_focusSession.active) {
        if (bindPomodoro) await _startBoundPomodoro();
        await _syncFocusNotice(requestPermission: true);
      }
      return;
    }
    final currentSession = _session;
    if (currentSession == null) {
      return;
    }

    final now = DateTime.now();
    final minutes = (endTime.difference(now).inMilliseconds / 60000).round();
    if (minutes < 1 || minutes > 1440) {
      _bannerMessage =
          _message('专注时长应为 1 到 1440 分钟。', 'Choose 1 to 1440 minutes.');
      notifyListeners();
      return;
    }
    final preview = FocusSession.fromJson({
      'active': true,
      'taskName': taskName ?? '',
      'startTime': now.toIso8601String(),
      'plannedEndTime': endTime.toIso8601String(),
      'plannedMinutes': minutes,
      'remainingSeconds': minutes * 60,
      'bindPomodoro': bindPomodoro,
      'manualPomodoro': bindPomodoro,
      'pomodoroStudyMinutes': pomodoroStudyMinutes,
      'pomodoroBreakMinutes': pomodoroBreakMinutes,
    });
    final ok = await _changeFocus(
        currentSession,
        preview,
        () => _focusSessionApi.startSession(currentSession,
            endTime: endTime,
            taskName: taskName,
            bindPomodoro: bindPomodoro,
            pomodoroStudyMinutes: pomodoroStudyMinutes,
            pomodoroBreakMinutes: pomodoroBreakMinutes),
        _message('专注已开始。', 'Focus session started.'),
        starting: true);
    if (ok && _isCurrent(currentSession) && _focusSession.active) {
      if (bindPomodoro && pomodoro.timer.active && !pomodoro.timer.bound) {
        await pomodoro.finish(fromFocus: true);
      }
      if (!_isCurrent(currentSession)) return;
      if (bindPomodoro) await _startBoundPomodoro();
      await _syncFocusNotice(requestPermission: true);
    }
  }

  Future<void> finishFocusSession() => _finishFocusSession();

  Future<void> _finishFocusSession({bool Function()? stillCurrent}) async {
    if (!_focusSession.active || isSyncingFocus || _isBusy) return;
    final owner = _focusOwner;
    final sessionId = _focusSession.sessionId;
    final ownerScope = localOwnerScope;
    if (isOffline && ownerScope != null) {
      await pomodoro.checkpoint();
      if (stillCurrent?.call() == false) return;
      if (_focusSession.manualPomodoro) await pomodoro.finish(fromFocus: true);
      if (owner != _focusOwner || sessionId != _focusSession.sessionId) return;
      await _runBusyAction(() async {
        _focusSession = await _offlineStore.finishFocusSession(
          ownerScope,
          _focusSession.sessionId,
        );
        _bannerMessage = _message(
          '离线专注已结束，记录保存在本机。',
          'Offline focus finished and saved on this device.',
        );
        _stopFocusTicker();
        unawaited(pomodoro.updateFocusCoverage());
      },
          fallbackMessage:
              _message('结束离线专注失败。', 'Failed to finish offline focus.'));
      return;
    }
    final currentSession = _session;
    if (currentSession == null) {
      return;
    }

    final bound = _focusSession.manualPomodoro;
    final ok = await _changeFocus(
        currentSession,
        _focusSession.preview(running: false, paused: false),
        () => _focusSessionApi.finishSession(currentSession,
            sessionId: sessionId),
        _message('专注已结束。', 'Focus session finished.'),
        stillCurrent: stillCurrent);
    if (ok &&
        bound &&
        _isCurrent(currentSession) &&
        pomodoro.timer.bound &&
        pomodoro.timer.boundSessionId == sessionId) {
      await pomodoro.finish(fromFocus: true);
    }
  }

  Future<void> configureFocusPomodoro({
    required bool bindPomodoro,
    required int pomodoroStudyMinutes,
    required int pomodoroBreakMinutes,
  }) async {
    if (!_focusSession.active || _isBusy || isSyncingFocus) return;
    final owner = localOwnerScope;
    final account = _session;
    final id = _focusSession.sessionId;
    await _runBusyAction(() async {
      final updated = isOffline && owner != null
          ? await _offlineStore.configureFocusPomodoro(owner, id,
              bindPomodoro: bindPomodoro,
              pomodoroStudyMinutes: pomodoroStudyMinutes,
              pomodoroBreakMinutes: pomodoroBreakMinutes)
          : account != null
              ? await _focusSessionApi.configurePomodoro(account,
                  sessionId: id,
                  bindPomodoro: bindPomodoro,
                  pomodoroStudyMinutes: pomodoroStudyMinutes,
                  pomodoroBreakMinutes: pomodoroBreakMinutes)
              : null;
      if (updated == null ||
          _disposed ||
          localOwnerScope != owner ||
          _session != account ||
          _focusSession.sessionId != id ||
          !_focusSession.active) {
        return;
      }
      _focusSession = updated;
      _bannerMessage = bindPomodoro
          ? _message('番茄闹钟已绑定。', 'Pomodoro bound.')
          : _message('番茄闹钟已解除绑定。', 'Pomodoro unbound.');
      _syncFocusTicker();
      await _syncFocusNotice(force: true);
    }, fallbackMessage: _message('保存番茄闹钟失败。', 'Failed to save pomodoro.'));
  }

  Future<void> _handleTimerControl(MethodCall call) async {
    if (call.method != 'timerControl') throw MissingPluginException();
    final args = call.arguments;
    if (args is! Map ||
        (args['command'] != 'togglePause' && args['command'] != 'finish') ||
        (args['command'] == 'finish' && args['paused'] != true) ||
        args['paused'] is! bool ||
        args['independent'] is! bool ||
        _disposed ||
        _isBusy ||
        // Restoring an unrelated pomodoro must not swallow a focus card tap.
        // Focus changes already serialize writes through checkpoint().
        (args['independent'] == true && pomodoro.busy) ||
        _focusOwner == null) {
      return;
    }

    bool matchesTimer() {
      if (_disposed || _isBusy || _focusOwner == null) return false;
      if (args['independent'] == true) {
        final timer = pomodoro.timer;
        return timer.active &&
            timer.notices &&
            !timer.awaitingNext &&
            (timer.paused ||
                timer.deadlineMs > DateTime.now().millisecondsSinceEpoch) &&
            args['key'] == '$_focusOwner/pomodoro/${timer.id}' &&
            args['stage'] == timer.stage &&
            args['cycle'] == timer.cycle &&
            args['paused'] == timer.paused &&
            (!timer.bound ||
                (_focusSession.active &&
                    timer.boundSessionId == _focusSession.sessionId &&
                    _focusSession.paused == timer.paused));
      }
      final focus = _focusSession.advanceTo(DateTime.now());
      return focus.active &&
          args['key'] == '$_focusOwner/${focus.sessionId}' &&
          args['paused'] == focus.paused &&
          (args['stage'] == '' ||
              (focus.bindPomodoro &&
                  !focus.manualPomodoro &&
                  args['stage'] == focus.stageName &&
                  args['cycle'] == focus.currentCycleNo));
    }

    if (!matchesTimer()) return;
    if (args['independent'] == true && !pomodoro.timer.bound) {
      if (args['command'] == 'finish') {
        await pomodoro.finish(stillCurrent: matchesTimer);
      } else {
        await pomodoro.togglePause();
      }
    } else if (args['command'] == 'finish') {
      await _finishFocusSession(stillCurrent: matchesTimer);
    } else {
      await _toggleFocusPause(stillCurrent: matchesTimer);
    }
  }

  Future<void> toggleFocusPause() => _toggleFocusPause();

  Future<void> _toggleFocusPause({bool Function()? stillCurrent}) async {
    if (isSyncingFocus || _isBusy) return;
    if (!_focusSession.active || stillCurrent?.call() == false) {
      return;
    }
    final ownerScope = localOwnerScope;
    if (isOffline && ownerScope != null) {
      await pomodoro.checkpoint();
      if (!_focusSession.active || stillCurrent?.call() == false) return;
      await _runBusyAction(() async {
        _focusSession = _focusSession.paused
            ? await _offlineStore.resumeFocusSession(
                ownerScope,
                _focusSession.sessionId,
              )
            : await _offlineStore.pauseFocusSession(
                ownerScope,
                _focusSession.sessionId,
              );
        _bannerMessage = _focusSession.paused
            ? _message('离线计时已暂停。', 'Offline timer paused.')
            : _message('离线计时已继续。', 'Offline timer resumed.');
        _syncFocusTicker();
      },
          fallbackMessage:
              _message('切换离线计时状态失败。', 'Failed to update the offline timer.'));
      return;
    }

    final currentSession = _session;
    if (currentSession == null) {
      return;
    }
    final id = _focusSession.sessionId;
    final pause = !_focusSession.paused;
    await _changeFocus(
        currentSession,
        _focusSession.preview(running: true, paused: pause),
        () => pause
            ? _focusSessionApi.pauseSession(currentSession, sessionId: id)
            : _focusSessionApi.resumeSession(currentSession, sessionId: id),
        pause
            ? _message('计时已暂停。', 'Timer paused.')
            : _message('计时已继续。', 'Timer resumed.'),
        stillCurrent: stillCurrent);
  }

  Future<void> submitTodayCheckIn() async {
    if (isSavingPlan || isSyncingFocus) return;
    final ownerScope = localOwnerScope;
    if (isOffline && ownerScope != null) {
      if (!_todayPlan.hasItems ||
          _todayPlan.completedCount != _todayPlan.totalCount) {
        _bannerMessage = _message(
          '完成当天全部计划后才能记录离线签到。',
          'Complete every task before recording an offline check-in.',
        );
        notifyListeners();
        return;
      }
      await _runBusyAction(() async {
        await _offlineStore.recordCheckInIntent(
          ownerScope,
          _todayPlan.planDate,
        );
        _checkInStatus = await _buildOfflineCheckInStatus(
          ownerScope,
          _todayPlan,
        );
        _bannerMessage = _message(
          '离线签到已记录；登录后需由服务器校验。',
          'Offline check-in recorded; the server will validate it after sign-in.',
        );
      },
          fallbackMessage:
              _message('记录离线签到失败。', 'Failed to record the offline check-in.'));
      return;
    }
    final currentSession = _session;
    if (currentSession == null) {
      return;
    }

    await _runBusyAction(() async {
      final result = await _checkInApi.submitTodayCheckIn(currentSession);
      if (!_isCurrent(currentSession)) return;
      _checkInStatus = result.status;
      _schedule(currentSession, {
        _Section.profile,
        _Section.stats,
        _Section.team,
        _Section.notifications
      });
      _bannerMessage = result.message;
    },
        fallbackMessage:
            _message('提交今日签到失败。', 'Failed to submit today check-in.'));
  }

  Future<bool> deleteCheckInFailureRecord(String date) async {
    final currentSession = _session;
    if (currentSession == null || date.trim().isEmpty) {
      return false;
    }

    var deleted = false;
    await _runBusyAction(() async {
      deleted = await _checkInApi.deleteFailureRecord(
        currentSession,
        date: date,
      );
      final checkInStatus = await _checkInApi.getTodayStatus(currentSession);
      final statsOverview = await _statsApi.getOverview(
        currentSession,
        days: _statsRangeDays,
      );
      final teamOverview = await _teamApi.getCurrentTeam(currentSession);
      final teamChatOverview = teamOverview.inTeam
          ? await _teamApi.getTeamChat(currentSession)
          : TeamChatOverview.empty();
      if (!_isCurrent(currentSession)) return;
      _checkInStatus = checkInStatus;
      _publishStats(statsOverview);
      _statsRangeDays = statsOverview.rangeDays;
      _publishTeam(teamOverview);
      _teamChatOverview = teamChatOverview;
      _bannerMessage = deleted
          ? _message('失败记录已删除。', 'Failure record removed.')
          : _message('没有删除任何失败记录。', 'No failure record was removed.');
    },
        fallbackMessage:
            _message('删除失败记录失败。', 'Failed to delete the failure record.'));
    return deleted;
  }

  Future<SettingOverview?> loadSettingsOverview() async {
    final currentSession = _session;
    if (currentSession == null) {
      return null;
    }

    SettingOverview? latestOverview;
    await _runBusyAction(() async {
      final settingsOverview = await _settingsApi.getOverview(currentSession);
      _applySettingOverview(settingsOverview);
      latestOverview = settingsOverview;
      _bannerMessage = null;
    },
        fallbackMessage:
            _message('加载设置概览失败。', 'Failed to load the settings overview.'));
    return latestOverview;
  }

  Future<List<BlacklistItem>> loadBlacklist() async {
    final currentSession = _session;
    if (currentSession == null) {
      return const [];
    }

    var latest = _blacklist;
    await _runBusyAction(() async {
      latest = await _settingsApi.getBlacklist(currentSession);
      _blacklist = latest;
    },
        fallbackMessage: _message(
          '加载黑名单失败。',
          'Failed to load the blacklist.',
        ));
    return latest;
  }

  Future<bool> addBlacklist(int targetUserId) async {
    final currentSession = _session;
    if (currentSession == null || targetUserId <= 0) {
      return false;
    }

    var added = false;
    await _runBusyAction(() async {
      added = await _settingsApi.addBlacklist(currentSession, targetUserId);
      if (added) {
        _blacklist = await _settingsApi.getBlacklist(currentSession);
        _bannerMessage = _message('已加入黑名单。', 'Added to the blacklist.');
      }
    },
        fallbackMessage: _message(
          '加入黑名单失败。',
          'Failed to add the blacklist entry.',
        ));
    return added;
  }

  Future<bool> removeBlacklist(int blockedUserId) async {
    final currentSession = _session;
    if (currentSession == null || blockedUserId <= 0) {
      return false;
    }

    var removed = false;
    await _runBusyAction(() async {
      removed = await _settingsApi.removeBlacklist(
        currentSession,
        blockedUserId,
      );
      if (removed) {
        _blacklist = _blacklist
            .where((item) => item.blockedUserId != blockedUserId)
            .toList(growable: false);
        _bannerMessage = _message('已解除拉黑。', 'Removed from the blacklist.');
      }
    },
        fallbackMessage: _message(
          '解除拉黑失败。',
          'Failed to remove the blacklist entry.',
        ));
    return removed;
  }

  Future<CurrentDeviceSession?> loadCurrentDeviceSession() async {
    final currentSession = _session;
    if (currentSession == null) {
      return null;
    }

    CurrentDeviceSession? latest = _currentDeviceSession;
    await _runBusyAction(() async {
      latest = await _settingsApi.getCurrentDeviceSession(currentSession);
      _currentDeviceSession = latest;
    },
        fallbackMessage: _message(
          '加载当前设备会话失败。',
          'Failed to load the current device session.',
        ));
    return latest;
  }

  Future<UserProfile?> updateMySettingProfile({
    required String nickname,
    required String avatarUrl,
    required String bio,
  }) async {
    final currentSession = _session;
    if (currentSession == null) {
      return null;
    }

    UserProfile? updatedProfile;
    await _runBusyAction(() async {
      updatedProfile = await _settingsApi.updateProfile(
        currentSession,
        nickname: nickname.trim(),
        avatarUrl: avatarUrl.trim(),
        bio: bio.trim(),
      );
      if (updatedProfile != null) {
        _syncProfile(updatedProfile!);
      }
      _bannerMessage = _message('资料已更新。', 'Profile updated.');
    }, fallbackMessage: _message('更新资料失败。', 'Failed to update the profile.'));
    return updatedProfile;
  }

  Future<UserProfile?> uploadMyAvatar({
    required List<int> bytes,
    required String filename,
  }) async {
    final currentSession = _session;
    if (currentSession == null) {
      return null;
    }

    UserProfile? updatedProfile;
    await _runBusyAction(() async {
      await _settingsApi.uploadAvatar(
        currentSession,
        bytes: bytes,
        filename: filename,
      );
      updatedProfile = await _authApi.getProfile(currentSession);
      _syncProfile(updatedProfile!);
      _bannerMessage = _message('头像已更新。', 'Avatar updated.');
    }, fallbackMessage: _message('头像上传失败。', 'Failed to upload the avatar.'));
    return updatedProfile;
  }

  Future<PrivacySetting?> updateMyPrivacySetting({
    required bool allowFriendViewProfile,
    required bool allowTeammateViewStudy,
  }) async {
    final currentSession = _session;
    if (currentSession == null) {
      return null;
    }

    PrivacySetting? updatedSetting;
    await _runBusyAction(() async {
      updatedSetting = await _settingsApi.updatePrivacy(
        currentSession,
        allowFriendViewProfile: allowFriendViewProfile,
        allowTeammateViewStudy: allowTeammateViewStudy,
      );
      if (updatedSetting != null) {
        _settingOverview = _settingOverview.copyWith(
          privacySetting: updatedSetting,
        );
      }
      _bannerMessage = _message('隐私设置已更新。', 'Privacy settings updated.');
    },
        fallbackMessage:
            _message('更新隐私设置失败。', 'Failed to update privacy settings.'));
    return updatedSetting;
  }

  Future<NotificationSetting?> updateNotificationSetting({
    required bool mobilePushEnabled,
    required bool desktopNoticeEnabled,
    required bool teamRemindEnabled,
    required bool systemAnnouncementEnabled,
  }) async {
    final currentSession = _session;
    if (currentSession == null) {
      return null;
    }

    NotificationSetting? updatedSetting;
    await _runBusyAction(() async {
      updatedSetting = await _settingsApi.updateNotifications(
        currentSession,
        mobilePushEnabled: mobilePushEnabled,
        desktopNoticeEnabled: desktopNoticeEnabled,
        teamRemindEnabled: teamRemindEnabled,
        systemAnnouncementEnabled: systemAnnouncementEnabled,
      );
      if (updatedSetting != null) {
        _settingOverview = _settingOverview.copyWith(
          notificationSetting: updatedSetting,
        );
      }
      _bannerMessage = _message('通知设置已更新。', 'Notification settings updated.');
    },
        fallbackMessage: _message(
          '更新通知设置失败。',
          'Failed to update notification settings.',
        ));
    return updatedSetting;
  }

  Future<WidgetSetting?> updateWidgetSetting({
    required bool autoStart,
    required bool alwaysOnTop,
    required bool showPlan,
    required bool showTimer,
    required bool showMemo,
  }) async {
    final currentSession = _session;
    final ownerScope = localOwnerScope;
    if (isOffline && ownerScope != null) {
      WidgetSetting? updatedSetting;
      await _runBusyAction(() async {
        updatedSetting = await _offlineStore.saveLocalWidgetSetting(
          ownerScope,
          WidgetSetting(
            autoStart: autoStart,
            alwaysOnTop: alwaysOnTop,
            showPlan: showPlan,
            showTimer: showTimer,
            showMemo: showMemo,
          ),
        );
        _settingOverview = _settingOverview.copyWith(
          widgetSetting: updatedSetting,
        );
        await _applyDesktopShellSettings(widgetSetting: updatedSetting!);
        _bannerMessage = _message(
          '桌面偏好已保存到本机。',
          'Desktop preferences were saved on this device.',
        );
      },
          fallbackMessage: _message(
            '保存本机桌面偏好失败。',
            'Failed to save desktop preferences on this device.',
          ));
      return updatedSetting;
    }
    if (currentSession == null) {
      return null;
    }

    WidgetSetting? updatedSetting;
    await _runBusyAction(() async {
      updatedSetting = await _settingsApi.updateWidget(
        currentSession,
        autoStart: autoStart,
        alwaysOnTop: alwaysOnTop,
        showPlan: showPlan,
        showTimer: showTimer,
        showMemo: showMemo,
      );
      if (updatedSetting != null) {
        _settingOverview = _settingOverview.copyWith(
          widgetSetting: updatedSetting,
        );
        await _applyDesktopShellSettings(
          widgetSetting: updatedSetting!,
        );
      }
      _bannerMessage = _message('挂件设置已更新。', 'Widget settings updated.');
    },
        fallbackMessage:
            _message('更新挂件设置失败。', 'Failed to update widget settings.'));
    return updatedSetting;
  }

  Future<AppearanceSetting?> updateAppearanceSetting({
    required String themeMode,
  }) async {
    final currentSession = _session;
    if (currentSession == null) {
      return null;
    }

    AppearanceSetting? updatedSetting;
    await _runBusyAction(() async {
      updatedSetting = await _settingsApi.updateAppearance(
        currentSession,
        themeMode: themeMode,
      );
      if (updatedSetting != null) {
        _settingOverview = _settingOverview.copyWith(
          appearanceSetting: updatedSetting,
        );
      }
      _bannerMessage = _message('外观设置已更新。', 'Appearance settings updated.');
    },
        fallbackMessage:
            _message('更新外观设置失败。', 'Failed to update appearance settings.'));
    return updatedSetting;
  }

  Future<bool> clearSettingsCache() async {
    final currentSession = _session;
    if (currentSession == null) {
      return false;
    }

    var cleared = false;
    await _runBusyAction(() async {
      cleared = await _settingsApi.clearCache(currentSession);
      if (!_isCurrent(currentSession)) return;
      _previews?._invalidate();
      _bannerMessage = cleared
          ? _message('缓存已清理。', 'Cache cleared.')
          : _message('没有清理任何缓存。', 'No cache was cleared.');
    }, fallbackMessage: _message('清理缓存失败。', 'Failed to clear the cache.'));
    return cleared;
  }

  Future<void> sendCancelAccountCode(String email) {
    return _settingsApi.sendCancelCode(email.trim());
  }

  Future<bool> cancelAccount({
    String password = '',
    String emailCode = '',
  }) async {
    final currentSession = _session;
    if (currentSession == null) {
      return false;
    }

    var cancelled = false;
    await _runBusyAction(() async {
      cancelled = await _settingsApi.cancelAccount(
        currentSession,
        password: password.trim(),
        emailCode: emailCode.trim(),
      );
      if (!cancelled) {
        return;
      }
      final queue = _completions;
      _resetRefreshes();
      await queue?._writes;
      await _cacheWrites;
      await _offlineStore
          .clearOnlinePlans(_studyPlanApi.completionOwner(currentSession));
      await _offlineStore
          .clearCompletions(_studyPlanApi.completionOwner(currentSession));
      await _offlineStore.clearAssistantOwner('user:${currentSession.userId}');
      await chat.eraseIdentityData('user:${currentSession.userId}');
      await _localStorage.clearSession();
      _monthPlanOverview = MonthPlanOverview.empty();
      _annualPlanOverview = AnnualPlanOverview.empty();
      _teamChatOverview = TeamChatOverview.empty();
      _weekAnchorDate = null;
      _statsRangeDays = 7;
      _session = null;
      _profile = null;
      _focusSession = FocusSession.empty();
      _checkInStatus = CheckInStatus.empty();
      _statsOverview = StatsOverview.empty();
      _teamOverview = TeamOverview.empty();
      _friendOverview = FriendOverview.empty();
      _memoOverview = MemoOverview.empty();
      _notificationOverview = NotificationOverview.empty();
      _todayPlan = TodayPlan.empty();
      _weekPlanOverview = WeekPlanOverview.empty();
      _settingOverview = SettingOverview.empty();
      _blacklist = const [];
      _currentDeviceSession = null;
      _weeklyTemplates = const [];
      _bannerMessage = _message('账号已注销。', 'Account cancelled.');
      _status = SessionStatus.unauthenticated;
      _stopFocusTicker();
    }, fallbackMessage: _message('注销账号失败。', 'Failed to cancel the account.'));
    return cancelled;
  }

  Future<StatsOverview?> loadStatsOverview({int days = 7}) async {
    if (!StatsOverview.ranges.contains(days)) return null;
    final ownerScope = localOwnerScope;
    if (isOffline && ownerScope != null) {
      StatsOverview? latestOverview;
      await _runBusyAction(() async {
        final result = await _offlineStore.loadStatsOverview(
          ownerScope,
          days: days,
        );
        if (!isOffline || localOwnerScope != ownerScope) return;
        _statsRangeDays = result.rangeDays;
        _statsOverview = latestOverview = result;
        _bannerMessage = _message(
          '显示的是本机离线记录；签到结果仍需登录后由服务端验证。',
          'Showing local offline records. Check-ins still require server validation after sign-in.',
        );
      },
          fallbackMessage:
              _message('加载本地统计失败。', 'Failed to load local statistics.'));
      return latestOverview;
    }
    final currentSession = _session;
    if (currentSession == null) {
      return null;
    }

    StatsOverview? latestOverview;
    final epoch = _summaryEpoch;
    final request = ++_statsRequest;
    await _runBusyAction(() async {
      final statsOverview = await _readStats(currentSession, days);
      if (!_isCurrent(currentSession) ||
          epoch != _summaryEpoch ||
          request != _statsRequest) {
        return;
      }
      _statsRangeDays = days;
      _publishStats(statsOverview);
      latestOverview = _statsOverview;
      _bannerMessage = null;
    },
        fallbackMessage:
            _message('加载统计概览失败。', 'Failed to load the statistics overview.'));
    return latestOverview;
  }

  Future<bool> remindTeammate(int teammateUserId) async {
    final currentSession = _session;
    if (currentSession == null) {
      return false;
    }

    bool sent = false;
    await _runBusyAction(() async {
      final reminderCount = await _teamApi.remindTeammate(
        currentSession,
        teammateUserId: teammateUserId,
      );
      final statsOverview = await _statsApi.getOverview(
        currentSession,
        days: _statsRangeDays,
      );
      final teamOverview = await _teamApi.getCurrentTeam(currentSession);
      final teamChatOverview = teamOverview.inTeam
          ? await _teamApi.getTeamChat(currentSession)
          : TeamChatOverview.empty();
      if (!_isCurrent(currentSession)) return;
      _publishStats(statsOverview);
      _statsRangeDays = statsOverview.rangeDays;
      _publishTeam(teamOverview);
      _teamChatOverview = teamChatOverview;
      _bannerMessage = reminderCount == null
          ? _message('已向队友发送提醒。', 'Reminder sent to your teammate.')
          : _message(
              '提醒已发送，今日已用 $reminderCount/5 次。',
              'Reminder sent. Today: $reminderCount/5.',
            );
      sent = true;
    },
        fallbackMessage:
            _message('发送队友提醒失败。', 'Failed to send the teammate reminder.'));
    return sent;
  }

  Future<FriendOverview?> loadFriendOverview() async {
    final currentSession = _session;
    if (currentSession == null) {
      return null;
    }

    FriendOverview? latestOverview;
    await _runBusyAction(() async {
      final friendOverview = await _friendApi.getOverview(currentSession);
      _friendOverview = friendOverview;
      latestOverview = friendOverview;
      _bannerMessage = null;
    },
        fallbackMessage:
            _message('加载好友概览失败。', 'Failed to load the friend overview.'));
    return latestOverview;
  }

  Future<List<FriendSearchItemModel>> searchFriends(String keyword) async {
    final currentSession = _session;
    final trimmedKeyword = keyword.trim();
    if (currentSession == null || trimmedKeyword.isEmpty) {
      return const [];
    }

    _isBusy = true;
    notifyListeners();
    try {
      final items = await _friendApi.search(
        currentSession,
        keyword: trimmedKeyword,
      );
      _bannerMessage = null;
      return items;
    } on ApiException catch (error) {
      _bannerMessage = error.message;
      return const [];
    } catch (_) {
      _bannerMessage = _message('搜索用户失败。', 'Failed to search for users.');
      return const [];
    } finally {
      _isBusy = false;
      notifyListeners();
    }
  }

  Future<FriendOverview?> sendFriendRequest(
    int targetUserId, {
    String message = '',
  }) async {
    final currentSession = _session;
    if (currentSession == null) {
      return null;
    }

    FriendOverview? latestOverview;
    await _runBusyAction(() async {
      final friendOverview = await _friendApi.createRequest(
        currentSession,
        targetUserId: targetUserId,
        message: message.trim(),
      );
      _friendOverview = friendOverview;
      latestOverview = friendOverview;
      _bannerMessage = _message('好友申请已发送。', 'Friend request sent.');
    },
        fallbackMessage:
            _message('发送好友申请失败。', 'Failed to send the friend request.'));
    return latestOverview;
  }

  Future<FriendOverview?> respondToFriendRequest(
    int requestId, {
    required bool accept,
  }) async {
    final currentSession = _session;
    if (currentSession == null) {
      return null;
    }

    FriendOverview? latestOverview;
    await _runBusyAction(() async {
      final friendOverview = await _friendApi.respondRequest(
        currentSession,
        requestId: requestId,
        accept: accept,
      );
      final notificationOverview = await _notificationApi.getOverview(
        currentSession,
      );
      _friendOverview = friendOverview;
      _notificationOverview = notificationOverview;
      latestOverview = friendOverview;
      _bannerMessage = accept
          ? _message('已接受好友申请。', 'Friend request accepted.')
          : _message('已拒绝好友申请。', 'Friend request declined.');
    },
        fallbackMessage:
            _message('处理好友申请失败。', 'Failed to respond to the friend request.'));
    return latestOverview;
  }

  Future<NotificationOverview?> respondNotificationFriendRequest(
    int requestId, {
    required bool accept,
  }) async {
    final currentSession = _session;
    if (currentSession == null) {
      return null;
    }

    NotificationOverview? latestOverview;
    await _runBusyAction(() async {
      final friendOverview = await _friendApi.respondRequest(
        currentSession,
        requestId: requestId,
        accept: accept,
      );
      final notificationOverview = await _notificationApi.getOverview(
        currentSession,
      );
      _friendOverview = friendOverview;
      _notificationOverview = notificationOverview;
      latestOverview = notificationOverview;
      _bannerMessage = accept
          ? _message('已接受好友申请。', 'Friend request accepted.')
          : _message('已拒绝好友申请。', 'Friend request declined.');
    },
        fallbackMessage:
            _message('处理好友申请失败。', 'Failed to respond to the friend request.'));
    return latestOverview;
  }

  Future<FriendOverview?> createFriendGroup(String groupName) async {
    final currentSession = _session;
    final trimmedGroupName = groupName.trim();
    if (currentSession == null || trimmedGroupName.isEmpty) {
      return null;
    }

    FriendOverview? latestOverview;
    await _runBusyAction(() async {
      final friendOverview = await _friendApi.createGroup(
        currentSession,
        groupName: trimmedGroupName,
      );
      _friendOverview = friendOverview;
      latestOverview = friendOverview;
      _bannerMessage = _message('好友分组已创建。', 'Friend group created.');
    },
        fallbackMessage:
            _message('创建好友分组失败。', 'Failed to create the friend group.'));
    return latestOverview;
  }

  Future<FriendOverview?> moveFriendToGroup(
    int friendUserId, {
    required int groupId,
  }) async {
    final currentSession = _session;
    if (currentSession == null) {
      return null;
    }

    FriendOverview? latestOverview;
    await _runBusyAction(() async {
      final friendOverview = await _friendApi.moveToGroup(
        currentSession,
        friendUserId: friendUserId,
        groupId: groupId,
      );
      _friendOverview = friendOverview;
      latestOverview = friendOverview;
      _bannerMessage =
          _message('好友已移动到所选分组。', 'Friend moved to the selected group.');
    }, fallbackMessage: _message('移动好友失败。', 'Failed to move the friend.'));
    return latestOverview;
  }

  Future<FriendOverview?> deleteFriend(int friendUserId) async {
    final currentSession = _session;
    if (currentSession == null) {
      return null;
    }

    FriendOverview? latestOverview;
    await _runBusyAction(() async {
      final friendOverview = await _friendApi.deleteFriend(
        currentSession,
        friendUserId: friendUserId,
      );
      _friendOverview = friendOverview;
      latestOverview = friendOverview;
      _bannerMessage = _message('好友已移除。', 'Friend removed.');
    }, fallbackMessage: _message('移除好友失败。', 'Failed to remove the friend.'));
    return latestOverview;
  }

  Future<MemoOverview?> loadMemoOverview() async {
    final ownerScope = localOwnerScope;
    if (isOffline && ownerScope != null) {
      _memoOverview = await _offlineStore.loadMemoOverview(ownerScope);
      notifyListeners();
      return _memoOverview;
    }
    final currentSession = _session;
    if (currentSession == null) {
      return null;
    }

    MemoOverview? latestOverview;
    final epoch = _summaryEpoch;
    final version = _memoVersion;
    await _runBusyAction(() async {
      final memoOverview = await _share(
          _Section.memos, 1, () => _memoApi.getOverview(currentSession));
      if (!_isCurrent(currentSession) ||
          epoch != _summaryEpoch ||
          version != _memoVersion) {
        return;
      }
      _publishMemos(memoOverview, total: false);
      latestOverview = memoOverview;
      _bannerMessage = null;
    }, fallbackMessage: _message('加载备忘录失败。', 'Failed to load memos.'));
    return latestOverview;
  }

  Future<MemoCardModel?> loadMemoDetail(int memoId) async {
    final ownerScope = localOwnerScope;
    if (isOffline && ownerScope != null) {
      return _offlineStore.loadMemo(ownerScope, memoId);
    }
    final currentSession = _session;
    if (currentSession == null) {
      return null;
    }

    MemoCardModel? memoDetail;
    await _runBusyAction(() async {
      final value = await _memoApi.getDetail(
        currentSession,
        memoId: memoId,
      );
      if (!_isCurrent(currentSession)) return;
      memoDetail = value;
      _bannerMessage = null;
    },
        fallbackMessage:
            _message('加载备忘录详情失败。', 'Failed to load the memo detail.'));
    return memoDetail;
  }

  Future<MemoOverview?> _reloadMemosAfterWrite(AppSession owner) async {
    if (!_isCurrent(owner)) return null;
    final version = ++_memoVersion;
    final epoch = _summaryEpoch;
    _reads.removeWhere((key, _) => key.$1 == _Section.memos);
    _previews?._replace(SummaryKind.memos, null);
    _memoOverview = MemoOverview.empty();
    final value = await _memoApi.getOverview(owner);
    if (!_isCurrent(owner) ||
        epoch != _summaryEpoch ||
        version != _memoVersion) {
      return null;
    }
    _publishMemos(value, total: false);
    return value;
  }

  Future<MemoOverview?> createMemo(MemoCardModel draft) async {
    final ownerScope = localOwnerScope;
    if (isOffline && ownerScope != null) {
      await _runBusyAction(() async {
        _memoOverview = await _offlineStore.saveMemo(ownerScope, draft);
        _bannerMessage = _message(
          '备忘录已保存在本机。',
          'Memo saved on this device.',
        );
      },
          fallbackMessage:
              _message('本地备忘录保存失败。', 'Failed to save the local memo.'));
      return _memoOverview;
    }
    final currentSession = _session;
    if (currentSession == null) {
      return null;
    }

    MemoOverview? latestOverview;
    await _runBusyAction(() async {
      await _memoApi.createMemo(
        currentSession,
        draft: draft,
      );
      latestOverview = await _reloadMemosAfterWrite(currentSession);
      if (latestOverview == null) return;
      _bannerMessage = _message('备忘录已保存。', 'Memo saved.');
    }, fallbackMessage: _message('保存备忘录失败。', 'Failed to save the memo.'));
    return latestOverview;
  }

  Future<MemoOverview?> updateMemo(
    int memoId,
    MemoCardModel draft,
  ) async {
    final ownerScope = localOwnerScope;
    if (isOffline && ownerScope != null) {
      await _runBusyAction(() async {
        _memoOverview = await _offlineStore.saveMemo(
          ownerScope,
          draft,
          memoId: memoId,
        );
        _bannerMessage = _message(
          '备忘录已在本机更新。',
          'Memo updated on this device.',
        );
      },
          fallbackMessage:
              _message('本地备忘录更新失败。', 'Failed to update the local memo.'));
      return _memoOverview;
    }
    final currentSession = _session;
    if (currentSession == null) {
      return null;
    }

    MemoOverview? latestOverview;
    await _runBusyAction(() async {
      await _memoApi.updateMemo(
        currentSession,
        memoId: memoId,
        draft: draft,
      );
      latestOverview = await _reloadMemosAfterWrite(currentSession);
      if (latestOverview == null) return;
      _bannerMessage = _message('备忘录已更新。', 'Memo updated.');
    }, fallbackMessage: _message('更新备忘录失败。', 'Failed to update the memo.'));
    return latestOverview;
  }

  Future<MemoOverview?> deleteMemo(int memoId) async {
    final ownerScope = localOwnerScope;
    if (isOffline && ownerScope != null) {
      await _runBusyAction(() async {
        _memoOverview = await _offlineStore.deleteMemo(ownerScope, memoId);
        _bannerMessage = _message(
          '本地备忘录已删除。',
          'Local memo deleted.',
        );
      },
          fallbackMessage:
              _message('删除本地备忘录失败。', 'Failed to delete the local memo.'));
      return _memoOverview;
    }
    final currentSession = _session;
    if (currentSession == null) {
      return null;
    }

    MemoOverview? latestOverview;
    await _runBusyAction(() async {
      final deleted = await _memoApi.deleteMemo(
        currentSession,
        memoId: memoId,
      );
      latestOverview = await _reloadMemosAfterWrite(currentSession);
      if (latestOverview == null) return;
      _bannerMessage = deleted
          ? _message('备忘录已删除。', 'Memo deleted.')
          : _message('没有删除任何备忘录。', 'No memo was deleted.');
    }, fallbackMessage: _message('删除备忘录失败。', 'Failed to delete the memo.'));
    return latestOverview;
  }

  Future<NotificationOverview?> loadNotifications({int limit = 40}) async {
    final currentSession = _session;
    if (currentSession == null) {
      return null;
    }

    NotificationOverview? latestOverview;
    await _runBusyAction(() async {
      final notificationOverview = await _notificationApi.getOverview(
        currentSession,
        limit: limit,
      );
      _notificationOverview = notificationOverview;
      latestOverview = notificationOverview;
      _bannerMessage = null;
    }, fallbackMessage: _message('加载通知失败。', 'Failed to load notifications.'));
    return latestOverview;
  }

  Future<TeamChatOverview?> loadTeamChatMessages({int limit = 50}) async {
    final currentSession = _session;
    if (currentSession == null) {
      return null;
    }
    if (!_teamOverview.inTeam) {
      _teamChatOverview = TeamChatOverview.empty();
      notifyListeners();
      return _teamChatOverview;
    }

    TeamChatOverview? latestOverview;
    await _runBusyAction(() async {
      final teamChatOverview = await _teamApi.getTeamChat(
        currentSession,
        limit: limit,
      );
      final teamOverview = await _teamApi.getCurrentTeam(currentSession);
      if (!_isCurrent(currentSession)) return;
      _publishTeam(teamOverview);
      if (!teamOverview.inTeam ||
          teamChatOverview.teamId != teamOverview.teamId) {
        _teamChatOverview = TeamChatOverview.empty();
        return;
      }
      _teamChatOverview = teamChatOverview;
      latestOverview = teamChatOverview;
      _bannerMessage = null;
    },
        fallbackMessage:
            _message('加载团队群聊消息失败。', 'Failed to load team chat messages.'));
    return latestOverview;
  }

  Future<TeamChatOverview?> sendTeamChatMessage(String content) async {
    final currentSession = _session;
    final trimmedContent = content.trim();
    if (currentSession == null || trimmedContent.isEmpty) {
      return null;
    }

    TeamChatOverview? latestOverview;
    await _runBusyAction(() async {
      final teamChatOverview = await _teamApi.sendTeamChatMessage(
        currentSession,
        content: trimmedContent,
      );
      final teamOverview = await _teamApi.getCurrentTeam(currentSession);
      final notificationOverview = await _notificationApi.getOverview(
        currentSession,
      );
      if (!_isCurrent(currentSession)) return;
      _publishTeam(teamOverview);
      if (!teamOverview.inTeam ||
          teamChatOverview.teamId != teamOverview.teamId) {
        _teamChatOverview = TeamChatOverview.empty();
        return;
      }
      _teamChatOverview = teamChatOverview;
      _notificationOverview = notificationOverview;
      latestOverview = teamChatOverview;
      _bannerMessage = _message('团队消息已发送。', 'Team message sent.');
    },
        fallbackMessage:
            _message('发送团队消息失败。', 'Failed to send the team message.'));
    return latestOverview;
  }

  Future<TeamChatOverview?> markTeamChatRead() async {
    final currentSession = _session;
    if (currentSession == null || !_teamOverview.inTeam) {
      return null;
    }

    TeamChatOverview? latestOverview;
    await _runBusyAction(() async {
      final teamChatOverview = await _teamApi.markTeamChatRead(currentSession);
      final teamOverview = await _teamApi.getCurrentTeam(currentSession);
      final notificationOverview = await _notificationApi.getOverview(
        currentSession,
      );
      if (!_isCurrent(currentSession)) return;
      _publishTeam(teamOverview);
      if (!teamOverview.inTeam ||
          teamChatOverview.teamId != teamOverview.teamId) {
        _teamChatOverview = TeamChatOverview.empty();
        return;
      }
      _teamChatOverview = teamChatOverview;
      _notificationOverview = notificationOverview;
      latestOverview = teamChatOverview;
      _bannerMessage = null;
    },
        fallbackMessage:
            _message('更新团队群聊状态失败。', 'Failed to update the team chat state.'));
    return latestOverview;
  }

  Future<TeamWorkspaceSnapshot?> loadTeamWorkspaceSnapshot() async {
    final currentSession = _session;
    if (currentSession == null) {
      return null;
    }

    TeamWorkspaceSnapshot? snapshot;
    final epoch = _summaryEpoch;
    final previousTeam = _teamOverview;
    await _runBusyAction(() async {
      late TeamOverview teamOverview;
      late FriendOverview friendOverview;
      await Future.wait<void>([
        _readTeam(currentSession).then((value) {
          teamOverview = value;
        }),
        _share(_Section.friends, 0,
            () => _friendApi.getOverview(currentSession)).then((value) {
          friendOverview = value;
        }),
      ], eagerError: true);
      if (!_isCurrent(currentSession) || epoch != _summaryEpoch) return;
      // Friends can arrive after a newer team refresh has revoked membership.
      // The same shared team response may already have been published.
      if (!identical(previousTeam, _teamOverview) &&
          !identical(teamOverview, _teamOverview)) {
        return;
      }
      _publishTeam(teamOverview);
      _summaries?.consumeChatRefresh();
      final membership = _teamEpoch;
      final teamChatOverview = teamOverview.inTeam
          ? await _share(_Section.chat, teamOverview.teamId,
              () => _teamApi.getTeamChat(currentSession))
          : TeamChatOverview.empty();
      if (!_isCurrent(currentSession) ||
          epoch != _summaryEpoch ||
          membership != _teamEpoch) {
        return;
      }
      if (teamOverview.inTeam &&
          teamChatOverview.teamId != teamOverview.teamId) {
        throw const ApiException('Team changed while loading the workspace.',
            statusCode: 403);
      }
      _teamChatOverview = teamChatOverview;
      _friendOverview = friendOverview;
      snapshot = TeamWorkspaceSnapshot(
        teamOverview: teamOverview,
        friendOverview: friendOverview,
        teamChatOverview: teamChatOverview,
        bannerMessage: _bannerMessage,
      );
    },
        fallbackMessage:
            _message('刷新团队工作区失败。', 'Failed to refresh the team workspace.'));
    return snapshot;
  }

  Future<bool> reportTeamChatMessage(
    int messageId, {
    required String reason,
    String description = '',
  }) async {
    final currentSession = _session;
    final trimmedReason = reason.trim();
    final trimmedDescription = description.trim();
    if (currentSession == null || messageId <= 0 || trimmedReason.isEmpty) {
      return false;
    }

    var reported = false;
    await _runBusyAction(() async {
      final result = await _teamApi.reportTeamChatMessage(
        currentSession,
        messageId: messageId,
        reason: trimmedReason,
        description: trimmedDescription,
      );
      _bannerMessage = result.message.isEmpty
          ? _message('举报已提交。', 'Report submitted.')
          : result.message;
      reported = true;
    },
        fallbackMessage:
            _message('提交聊天举报失败。', 'Failed to submit the chat report.'));
    return reported;
  }

  Future<List<AdminReportListItem>> loadAdminReports({
    String status = 'pending',
    String reportType = 'team_chat',
    int limit = 50,
  }) async {
    final currentSession = _session;
    if (currentSession == null) {
      return const [];
    }

    List<AdminReportListItem> items = const [];
    await _runBusyAction(() async {
      items = await _adminReportApi.getReports(
        currentSession,
        status: status,
        reportType: reportType,
        limit: limit,
      );
      _bannerMessage = null;
    }, fallbackMessage: _message('加载举报列表失败。', 'Failed to load report list.'));
    return items;
  }

  Future<AdminReportDetail?> loadAdminReportDetail(int reportId) async {
    final currentSession = _session;
    if (currentSession == null || reportId <= 0) {
      return null;
    }

    AdminReportDetail? detail;
    await _runBusyAction(() async {
      detail = await _adminReportApi.getReportDetail(
        currentSession,
        reportId: reportId,
      );
      _bannerMessage = null;
    }, fallbackMessage: _message('加载举报详情失败。', 'Failed to load report detail.'));
    return detail;
  }

  Future<AdminReportReviewResult?> reviewAdminReport(
    int reportId, {
    required String decision,
    required bool deleteContent,
    required String punishmentType,
    required int durationDays,
    required String reason,
  }) async {
    final currentSession = _session;
    if (currentSession == null || reportId <= 0) {
      return null;
    }

    AdminReportReviewResult? result;
    await _runBusyAction(() async {
      result = await _adminReportApi.reviewReport(
        currentSession,
        reportId: reportId,
        decision: decision,
        deleteContent: deleteContent,
        punishmentType: punishmentType,
        durationDays: durationDays,
        reason: reason.trim(),
      );
      final notificationOverview = await _notificationApi.getOverview(
        currentSession,
      );
      _notificationOverview = notificationOverview;
      _bannerMessage = result?.message.isNotEmpty == true
          ? result!.message
          : _message('举报审核已提交。', 'Report review submitted.');
    },
        fallbackMessage:
            _message('提交举报审核失败。', 'Failed to submit the report review.'));
    return result;
  }

  Future<List<AdminUserSearchItem>> searchAdminUsers({
    String keyword = '',
    int limit = 50,
  }) async {
    final currentSession = _session;
    if (currentSession == null) {
      return const [];
    }

    List<AdminUserSearchItem> items = const [];
    await _runBusyAction(() async {
      items = await _adminReportApi.searchUsers(
        currentSession,
        keyword: keyword,
        limit: limit,
      );
      _bannerMessage = null;
    },
        fallbackMessage:
            _message('加载用户搜索结果失败。', 'Failed to load user search results.'));
    return items;
  }

  Future<AdminUserDetail?> loadAdminUserDetail(int userId) async {
    final currentSession = _session;
    if (currentSession == null || userId <= 0) {
      return null;
    }

    AdminUserDetail? detail;
    await _runBusyAction(() async {
      detail = await _adminReportApi.getUserDetail(
        currentSession,
        userId: userId,
      );
      _bannerMessage = null;
    }, fallbackMessage: _message('加载用户详情失败。', 'Failed to load user detail.'));
    return detail;
  }

  Future<List<AdminUserReportItem>> loadAdminUserReports(
    int userId, {
    int limit = 50,
  }) async {
    final currentSession = _session;
    if (currentSession == null || userId <= 0) {
      return const [];
    }

    List<AdminUserReportItem> items = const [];
    await _runBusyAction(() async {
      items = await _adminReportApi.getUserReports(
        currentSession,
        userId: userId,
        limit: limit,
      );
      _bannerMessage = null;
    },
        fallbackMessage:
            _message('加载用户举报历史失败。', 'Failed to load user report history.'));
    return items;
  }

  Future<List<AdminUserPunishmentItem>> loadAdminUserPunishments(
    int userId, {
    String status = 'active',
    int limit = 50,
  }) async {
    final currentSession = _session;
    if (currentSession == null || userId <= 0) {
      return const [];
    }

    List<AdminUserPunishmentItem> items = const [];
    await _runBusyAction(() async {
      items = await _adminReportApi.getUserPunishments(
        currentSession,
        userId: userId,
        status: status,
        limit: limit,
      );
      _bannerMessage = null;
    },
        fallbackMessage:
            _message('加载用户处罚历史失败。', 'Failed to load user punishment history.'));
    return items;
  }

  Future<AdminLiftPunishmentResult?> liftAdminUserPunishment(
    int userId, {
    required int punishmentId,
  }) async {
    final currentSession = _session;
    if (currentSession == null || userId <= 0 || punishmentId <= 0) {
      return null;
    }

    AdminLiftPunishmentResult? result;
    await _runBusyAction(() async {
      result = await _adminReportApi.liftPunishment(
        currentSession,
        userId: userId,
        punishmentId: punishmentId,
      );
      final notificationOverview = await _notificationApi.getOverview(
        currentSession,
      );
      _notificationOverview = notificationOverview;
      _bannerMessage = result?.message.isNotEmpty == true
          ? result!.message
          : _message('处罚已解除。', 'Punishment lifted.');
    }, fallbackMessage: _message('解除处罚失败。', 'Failed to lift the punishment.'));
    return result;
  }

  Future<List<AdminTeamListItem>> loadAdminTeams({
    String keyword = '',
    int? status,
    int limit = 50,
  }) async {
    final currentSession = _session;
    if (currentSession == null) {
      return const [];
    }

    List<AdminTeamListItem> items = const [];
    await _runBusyAction(() async {
      items = await _adminReportApi.getTeams(
        currentSession,
        keyword: keyword,
        status: status,
        limit: limit,
      );
      _bannerMessage = null;
    }, fallbackMessage: _message('加载团队列表失败。', 'Failed to load team list.'));
    return items;
  }

  Future<AdminTeamDetail?> loadAdminTeamDetail(int teamId) async {
    final currentSession = _session;
    if (currentSession == null || teamId <= 0) {
      return null;
    }

    AdminTeamDetail? detail;
    await _runBusyAction(() async {
      detail = await _adminReportApi.getTeamDetail(
        currentSession,
        teamId: teamId,
      );
      _bannerMessage = null;
    }, fallbackMessage: _message('加载团队详情失败。', 'Failed to load team detail.'));
    return detail;
  }

  Future<AdminTeamActionResult?> removeAdminTeamMember(
    int teamId, {
    required int memberUserId,
  }) async {
    final currentSession = _session;
    if (currentSession == null || teamId <= 0 || memberUserId <= 0) {
      return null;
    }

    AdminTeamActionResult? result;
    await _runBusyAction(() async {
      result = await _adminReportApi.removeTeamMember(
        currentSession,
        teamId: teamId,
        memberUserId: memberUserId,
      );
      _bannerMessage = result?.message.isNotEmpty == true
          ? result!.message
          : _message('团队成员已移除。', 'Team member removed.');
    },
        fallbackMessage:
            _message('移除团队成员失败。', 'Failed to remove the team member.'));
    return result;
  }

  Future<AdminTeamActionResult?> dissolveAdminTeam(int teamId) async {
    final currentSession = _session;
    if (currentSession == null || teamId <= 0) {
      return null;
    }

    AdminTeamActionResult? result;
    await _runBusyAction(() async {
      result = await _adminReportApi.dissolveTeam(
        currentSession,
        teamId: teamId,
      );
      _bannerMessage = result?.message.isNotEmpty == true
          ? result!.message
          : _message('团队已解散。', 'Team dissolved.');
    }, fallbackMessage: _message('解散团队失败。', 'Failed to dissolve the team.'));
    return result;
  }

  Future<List<AdminAnnouncementItem>> loadAdminAnnouncements({
    int limit = 50,
  }) async {
    final currentSession = _session;
    if (currentSession == null) {
      return const [];
    }

    List<AdminAnnouncementItem> items = const [];
    await _runBusyAction(() async {
      items = await _adminReportApi.getAnnouncements(
        currentSession,
        limit: limit,
      );
      _bannerMessage = null;
    }, fallbackMessage: _message('加载公告失败。', 'Failed to load announcements.'));
    return items;
  }

  Future<AdminAnnouncementActionResult?> createAdminAnnouncement({
    required String title,
    required String content,
  }) async {
    final currentSession = _session;
    if (currentSession == null) {
      return null;
    }

    AdminAnnouncementActionResult? result;
    await _runBusyAction(() async {
      result = await _adminReportApi.createAnnouncement(
        currentSession,
        title: title.trim(),
        content: content.trim(),
      );
      final notificationOverview = await _notificationApi.getOverview(
        currentSession,
      );
      _notificationOverview = notificationOverview;
      _bannerMessage = result?.message.isNotEmpty == true
          ? result!.message
          : _message('公告已发布。', 'Announcement published.');
    },
        fallbackMessage:
            _message('发布公告失败。', 'Failed to publish the announcement.'));
    return result;
  }

  Future<AdminAnnouncementActionResult?> deleteAdminAnnouncement(
    int announcementId,
  ) async {
    final currentSession = _session;
    if (currentSession == null || announcementId <= 0) {
      return null;
    }

    AdminAnnouncementActionResult? result;
    await _runBusyAction(() async {
      result = await _adminReportApi.deleteAnnouncement(
        currentSession,
        announcementId: announcementId,
      );
      final notificationOverview = await _notificationApi.getOverview(
        currentSession,
      );
      _notificationOverview = notificationOverview;
      _bannerMessage = result?.message.isNotEmpty == true
          ? result!.message
          : _message('公告已删除。', 'Announcement deleted.');
    },
        fallbackMessage:
            _message('删除公告失败。', 'Failed to delete the announcement.'));
    return result;
  }

  Future<NotificationOverview?> markNotificationRead(int notificationId) async {
    final currentSession = _session;
    if (currentSession == null) {
      return null;
    }

    NotificationOverview? latestOverview;
    await _runBusyAction(() async {
      final notificationOverview = await _notificationApi.markRead(
        currentSession,
        notificationId: notificationId,
      );
      _notificationOverview = notificationOverview;
      latestOverview = notificationOverview;
      _bannerMessage = null;
    },
        fallbackMessage:
            _message('更新通知失败。', 'Failed to update the notification.'));
    return latestOverview;
  }

  Future<NotificationOverview?> markAllNotificationsRead() async {
    final currentSession = _session;
    if (currentSession == null) {
      return null;
    }

    NotificationOverview? latestOverview;
    await _runBusyAction(() async {
      final notificationOverview = await _notificationApi.markAllRead(
        currentSession,
      );
      _notificationOverview = notificationOverview;
      latestOverview = notificationOverview;
      _bannerMessage = null;
    },
        fallbackMessage:
            _message('批量更新通知失败。', 'Failed to update the notifications.'));
    return latestOverview;
  }

  Future<void> createTeam(String teamName) async {
    final currentSession = _session;
    if (currentSession == null) {
      return;
    }

    await _runBusyAction(() async {
      final teamOverview = await _teamApi.createTeam(
        currentSession,
        teamName: teamName.trim(),
      );
      final teamChatOverview = teamOverview.inTeam
          ? await _teamApi.getTeamChat(currentSession)
          : TeamChatOverview.empty();
      final statsOverview = await _statsApi.getOverview(
        currentSession,
        days: _statsRangeDays,
      );
      if (!_isCurrent(currentSession)) return;
      _publishTeam(teamOverview);
      _teamChatOverview = teamChatOverview;
      _publishStats(statsOverview);
      _statsRangeDays = statsOverview.rangeDays;
      _bannerMessage = _message(
        '团队已创建，可以把邀请码分享给可信好友。',
        'Team created. You can now share the invite code with trusted friends.',
      );
    }, fallbackMessage: _message('创建团队失败。', 'Failed to create the team.'));
  }

  Future<void> joinTeam(String inviteCode) async {
    final currentSession = _session;
    if (currentSession == null) {
      return;
    }

    await _runBusyAction(() async {
      final teamOverview = await _teamApi.joinTeam(
        currentSession,
        inviteCode: inviteCode.trim(),
      );
      final teamChatOverview = teamOverview.inTeam
          ? await _teamApi.getTeamChat(currentSession)
          : TeamChatOverview.empty();
      final statsOverview = await _statsApi.getOverview(
        currentSession,
        days: _statsRangeDays,
      );
      if (!_isCurrent(currentSession)) return;
      _publishTeam(teamOverview);
      _teamChatOverview = teamChatOverview;
      _publishStats(statsOverview);
      _statsRangeDays = statsOverview.rangeDays;
      _bannerMessage = _message('已成功加入团队。', 'Joined the team successfully.');
    }, fallbackMessage: _message('加入团队失败。', 'Failed to join the team.'));
  }

  Future<void> inviteTeamMember(int targetUserId) async {
    final currentSession = _session;
    if (currentSession == null || targetUserId <= 0) {
      return;
    }

    await _runBusyAction(() async {
      final teamOverview = await _teamApi.inviteMember(
        currentSession,
        targetUserId: targetUserId,
      );
      final friendOverview = await _friendApi.getOverview(currentSession);
      final notificationOverview = await _notificationApi.getOverview(
        currentSession,
      );
      if (!_isCurrent(currentSession)) return;
      _publishTeam(teamOverview);
      _friendOverview = friendOverview;
      _notificationOverview = notificationOverview;
      _bannerMessage = _message('团队邀请已发送。', 'Team invitation sent.');
    },
        fallbackMessage:
            _message('发送团队邀请失败。', 'Failed to send the team invitation.'));
  }

  Future<NotificationOverview?> respondNotificationTeamInvitation(
    int invitationId, {
    required bool accept,
  }) async {
    final currentSession = _session;
    if (currentSession == null) {
      return null;
    }

    NotificationOverview? latestOverview;
    await _runBusyAction(() async {
      final teamOverview = await _teamApi.respondInvitation(
        currentSession,
        invitationId: invitationId,
        accept: accept,
      );
      final teamChatOverview = teamOverview.inTeam
          ? await _teamApi.getTeamChat(currentSession)
          : TeamChatOverview.empty();
      final statsOverview = await _statsApi.getOverview(
        currentSession,
        days: _statsRangeDays,
      );
      final friendOverview = await _friendApi.getOverview(currentSession);
      final notificationOverview = await _notificationApi.getOverview(
        currentSession,
      );
      if (!_isCurrent(currentSession)) return;
      _publishTeam(teamOverview);
      _teamChatOverview = teamChatOverview;
      _publishStats(statsOverview);
      _statsRangeDays = statsOverview.rangeDays;
      _friendOverview = friendOverview;
      _notificationOverview = notificationOverview;
      latestOverview = notificationOverview;
      _bannerMessage = accept
          ? _message('已接受团队邀请。', 'Team invitation accepted.')
          : _message('已拒绝团队邀请。', 'Team invitation declined.');
    },
        fallbackMessage:
            _message('处理团队邀请失败。', 'Failed to respond to the team invitation.'));
    return latestOverview;
  }

  Future<bool> removeTeamMember(int memberUserId) async {
    final currentSession = _session;
    if (currentSession == null) {
      return false;
    }

    var removed = false;
    await _runBusyAction(() async {
      removed = await _teamApi.removeMember(
        currentSession,
        memberUserId: memberUserId,
      );
      final teamOverview = await _teamApi.getCurrentTeam(currentSession);
      final teamChatOverview = teamOverview.inTeam
          ? await _teamApi.getTeamChat(currentSession)
          : TeamChatOverview.empty();
      final statsOverview = await _statsApi.getOverview(
        currentSession,
        days: _statsRangeDays,
      );
      if (!_isCurrent(currentSession)) return;
      _publishTeam(teamOverview);
      _teamChatOverview = teamChatOverview;
      _publishStats(statsOverview);
      _statsRangeDays = statsOverview.rangeDays;
      _bannerMessage = removed
          ? _message('团队成员已移除。', 'Team member removed.')
          : _message('没有移除任何团队成员。', 'No team member was removed.');
    },
        fallbackMessage:
            _message('移除团队成员失败。', 'Failed to remove the team member.'));
    return removed;
  }

  Future<bool> dissolveTeam() async {
    final currentSession = _session;
    if (currentSession == null) {
      return false;
    }

    var dissolved = false;
    await _runBusyAction(() async {
      dissolved = await _teamApi.dissolveTeam(currentSession);
      final teamOverview = await _teamApi.getCurrentTeam(currentSession);
      final teamChatOverview = teamOverview.inTeam
          ? await _teamApi.getTeamChat(currentSession)
          : TeamChatOverview.empty();
      final statsOverview = await _statsApi.getOverview(
        currentSession,
        days: _statsRangeDays,
      );
      if (!_isCurrent(currentSession)) return;
      _publishTeam(teamOverview);
      _teamChatOverview = teamChatOverview;
      _publishStats(statsOverview);
      _statsRangeDays = statsOverview.rangeDays;
      _bannerMessage = dissolved
          ? _message('团队已解散。', 'Team dissolved.')
          : _message('团队未被解散。', 'The team was not dissolved.');
    }, fallbackMessage: _message('解散团队失败。', 'Failed to dissolve the team.'));
    return dissolved;
  }

  void _applySettingOverview(SettingOverview overview) {
    _settingOverview = overview;
    _profile = overview.accountSetting;
    unawaited(
      _applyDesktopShellSettings(
        widgetSetting: overview.widgetSetting,
      ),
    );
  }

  void _syncProfile(UserProfile profile) {
    _profile = profile;
    _settingOverview = _settingOverview.copyWith(
      accountSetting: profile,
    );
  }

  void _syncFocusTicker() {
    unawaited(pomodoro.syncBoundFocus(_focusSession));
    unawaited(pomodoro.updateFocusCoverage());
    if (_focusSession.active) _naturalCompletionKey = null;
    if (_focusSession.active && !_focusSession.paused) {
      _focusTicker ??= Timer.periodic(const Duration(seconds: 1), (_) {
        if (!_focusSession.active || _focusSession.paused) {
          _stopFocusTicker();
          return;
        }
        _advanceFocus();
      });
      return;
    }
    _stopFocusTicker();
  }

  void _stopFocusTicker() {
    _focusTicker?.cancel();
    _focusTicker = null;
  }

  String? get _focusOwner => isOffline
      ? localOwnerScope
      : _status == SessionStatus.authenticated && _session != null
          ? 'user:${_session!.userId}'
          : null;

  List<int> _pomodoroFocusWindow() {
    if (!_focusSession.active ||
        _focusSession.paused ||
        _focusSession.manualPomodoro) {
      return [0, 0];
    }
    final start =
        DateTime.tryParse(_focusSession.startTime)?.millisecondsSinceEpoch ??
            _focusSession.referenceTime.millisecondsSinceEpoch;
    return [
      start,
      _focusSession.referenceTime.millisecondsSinceEpoch +
          _focusSession.remainingSeconds * 1000
    ];
  }

  Future<void> _recordPomodoroStudies(String owner) async {
    if (_disposed || owner != _focusOwner) return;
    if (isOffline) {
      final stats =
          await _offlineStore.loadStatsOverview(owner, days: _statsRangeDays);
      if (_disposed || owner != _focusOwner) return;
      _statsOverview = stats;
      notifyListeners();
      return;
    }
    final account = _session;
    if (account == null || owner != 'user:${account.userId}') return;
    final records = await _offlineStore.pendingPomodoroStudies(owner);
    if (records.isEmpty) return;
    for (final record in records) {
      if (_disposed || owner != _focusOwner || account != _session) return;
      await _focusSessionApi.recordPomodoroStudy(account, record);
      await _offlineStore.acknowledgePomodoroStudy(owner, record);
    }
    _schedule(account, {_Section.stats, _Section.profile, _Section.checkIn});
  }

  Future<void> _startBoundPomodoro() async {
    final focus = _focusSession;
    if (!focus.active || !focus.manualPomodoro) return;
    await pomodoro.start(
        focus.pomodoroStudyMinutes, focus.pomodoroBreakMinutes, true,
        boundSessionId: focus.sessionId,
        boundUntilMs: focus.referenceTime.millisecondsSinceEpoch +
            focus.remainingSeconds * 1000);
  }

  void _advanceFocus() {
    if (isSyncingFocus || !_focusSession.active || _focusSession.paused) return;
    _focusSession = _focusSession.advanceTo(DateTime.now());
    if (!_focusSession.active) {
      unawaited(pomodoro.syncBoundFocus(_focusSession));
      _naturalCompletionKey = '$_focusOwner/${_focusSession.sessionId}';
      _stopFocusTicker();
      unawaited(pomodoro.updateFocusCoverage());
      unawaited(_reconcileFocusCompletion());
      notifyListeners();
    } else {
      _publishTick();
      // The native reminder may need a new deadline at a Pomodoro boundary.
      if (_focusSession.bindPomodoro) unawaited(_syncFocusNotice());
    }
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    if (state == AppLifecycleState.resumed && !_disposed) {
      _homeSync?.resume();
      unawaited(_completions?.retry());
      _advanceFocus();
      unawaited(_syncFocusNotice(force: true));
    }
  }

  void _refreshFocusNotices() {
    unawaited(_syncFocusNotice());
    unawaited(pomodoro.refreshNotices());
  }

  Future<void> _syncFocusNotice({
    bool requestPermission = false,
    bool force = false,
  }) async {
    if (_disposed || _status == SessionStatus.initializing) return;
    final owner = _focusOwner;
    final sessionId = _focusSession.sessionId;
    final status = await _focusNoticeBridge.sync(
      session: _focusSession,
      owner: owner,
      isChinese: _isChineseLanguage,
      completed: _naturalCompletionKey == '$owner/$sessionId',
      requestPermission: requestPermission,
      force: force,
    );
    if (_disposed ||
        owner != _focusOwner ||
        sessionId != _focusSession.sessionId) {
      return;
    }
    if (_focusNoticeStatus != status) {
      _focusNoticeStatus = status;
      super.notifyListeners();
    }
  }

  Future<void> enableFocusNotices() async {
    try {
      if (_focusNoticeStatus == FocusNoticeStatus.permissionRequired) {
        await _syncFocusNotice(requestPermission: true, force: true);
      }
      if (_focusNoticeStatus == FocusNoticeStatus.exactPermissionRequired ||
          _focusNoticeStatus == FocusNoticeStatus.permissionRequired) {
        await _focusNoticeBridge.openSettings();
      }
    } on PlatformException {
      _focusNoticeStatus = FocusNoticeStatus.unavailable;
      super.notifyListeners();
    } on MissingPluginException {
      _focusNoticeStatus = FocusNoticeStatus.unavailable;
      super.notifyListeners();
    }
  }

  @override
  void notifyListeners() {
    focusClock.value = focusSession;
    super.notifyListeners();
    unawaited(_syncFocusNotice());
    unawaited(pomodoro.updateIdentity());
  }

  Future<void> _applyDesktopShellSettings({
    required WidgetSetting widgetSetting,
  }) {
    return DesktopWidgetBridge.applySettings(
      widgetSetting: widgetSetting,
    );
  }

  Future<void> _reconcileFocusCompletion() async {
    final completedOwner = _focusOwner;
    final completedSessionId = _focusSession.sessionId;
    final ownerScope = localOwnerScope;
    if (isOffline && ownerScope != null) {
      FocusSession finished;
      try {
        finished = await _offlineStore.finishFocusSession(
            ownerScope, completedSessionId);
      } catch (_) {
        if (!_disposed &&
            completedOwner == _focusOwner &&
            completedSessionId == _focusSession.sessionId) {
          _bannerMessage = _message('计时已到点，完成记录保存失败，请重新打开应用后核对。',
              'Timer ended, but its record could not be saved. Reopen the app to check.');
          notifyListeners();
        }
        return;
      }
      if (_disposed ||
          completedOwner != _focusOwner ||
          completedSessionId != _focusSession.sessionId) {
        return;
      }
      _focusSession = finished;
      notifyListeners();
      return;
    }
    final currentSession = _session;
    if (currentSession == null || _isReconcilingFocusCompletion) {
      return;
    }

    _isReconcilingFocusCompletion = true;
    try {
      final focusSession =
          await _focusSessionApi.getCurrentSession(currentSession);
      if (!_isCurrent(currentSession) ||
          completedOwner != _focusOwner ||
          completedSessionId != _focusSession.sessionId) {
        return;
      }
      _focusSession = focusSession;
      _schedule(currentSession, _afterFocus);
      notifyListeners();
    } catch (_) {
      // Keep the local completed state if the silent refresh fails.
    } finally {
      _isReconcilingFocusCompletion = false;
    }
  }

  Future<TodayPlan?> loadPlanByDate(String planDate) async {
    final ownerScope = localOwnerScope;
    if (isOffline && ownerScope != null) {
      try {
        final plan = await _offlineStore.loadDailyPlan(ownerScope, planDate);
        _bannerMessage = null;
        return plan;
      } catch (_) {
        _bannerMessage = _message(
          '加载本地计划失败。',
          'Failed to load the local plan.',
        );
        notifyListeners();
        return null;
      }
    }
    final currentSession = _session;
    if (currentSession == null) {
      return null;
    }

    _isBusy = true;
    notifyListeners();
    try {
      final plan = await _studyPlanApi.getTodayPlan(
        currentSession,
        planDate: planDate,
      );
      _bannerMessage = null;
      return plan;
    } on ApiException catch (error) {
      _bannerMessage = error.message;
      return null;
    } catch (_) {
      _bannerMessage =
          _message('加载所选日期计划失败。', 'Failed to load the selected day plan.');
      return null;
    } finally {
      _isBusy = false;
      notifyListeners();
    }
  }

  Future<void> loadMonthOverview(String month) async {
    if (DateTime.tryParse('$month-01') == null) {
      _bannerMessage = _message(
        '月份格式无效。',
        'Invalid month value.',
      );
      notifyListeners();
      return;
    }
    final ownerScope = localOwnerScope;
    if (isOffline && ownerScope != null) {
      await _runBusyAction(() async {
        _monthPlanOverview =
            await _offlineStore.loadMonthOverview(ownerScope, month);
        _bannerMessage = null;
      },
          fallbackMessage:
              _message('加载本地月计划失败。', 'Failed to load the local month plan.'));
      return;
    }
    final currentSession = _session;
    if (currentSession == null) {
      return;
    }
    await _runBusyAction(() async {
      _monthPlanOverview = await _studyPlanApi.getMonthPlanOverview(
        currentSession,
        month: month,
      );
      _bannerMessage = null;
    }, fallbackMessage: _message('加载月计划失败。', 'Failed to load the month plan.'));
  }

  Future<void> loadCurrentMonth() => loadMonthOverview(
        MonthPlanOverview.formatMonth(DateTime.now()),
      );

  Future<void> loadPreviousMonth() => _shiftMonth(-1);

  Future<void> loadNextMonth() => _shiftMonth(1);

  Future<void> _shiftMonth(int offset) {
    final current =
        DateTime.tryParse('${_monthPlanOverview.month}-01') ?? DateTime.now();
    return loadMonthOverview(
      MonthPlanOverview.formatMonth(
        DateTime(current.year, current.month + offset),
      ),
    );
  }

  Future<void> loadAnnualOverview(int year) async {
    if (year < 1 || year > 9999) {
      _bannerMessage = _message('年份无效。', 'Invalid year value.');
      notifyListeners();
      return;
    }
    final ownerScope = localOwnerScope;
    if (isOffline && ownerScope != null) {
      await _runBusyAction(() async {
        _annualPlanOverview =
            await _offlineStore.loadAnnualOverview(ownerScope, year);
        _bannerMessage = null;
      },
          fallbackMessage:
              _message('加载本地年计划失败。', 'Failed to load the local annual plan.'));
      return;
    }
    final currentSession = _session;
    if (currentSession == null) {
      return;
    }
    await _runBusyAction(() async {
      _annualPlanOverview = await _studyPlanApi.getAnnualPlanOverview(
        currentSession,
        year: year,
      );
      _bannerMessage = null;
    },
        fallbackMessage:
            _message('加载年计划失败。', 'Failed to load the annual plan.'));
  }

  Future<void> loadCurrentYear() => loadAnnualOverview(DateTime.now().year);

  Future<void> loadPreviousYear() =>
      loadAnnualOverview(_annualPlanOverview.year - 1);

  Future<void> loadNextYear() =>
      loadAnnualOverview(_annualPlanOverview.year + 1);

  Future<bool> saveAnnualSegment(AnnualPlanSegment segment,
      {String? requestId}) async {
    final ownerScope = localOwnerScope;
    if (isOffline && ownerScope != null) {
      return _runBusyAction(() async {
        _annualPlanOverview =
            await _offlineStore.saveAnnualSegment(ownerScope, segment);
        _bannerMessage = _message(
          '年度任务已保存在本机。',
          'Annual task saved on this device.',
        );
      },
          fallbackMessage:
              _message('保存本机年度任务失败。', 'Failed to save the local annual task.'));
    }
    final currentSession = _session;
    if (currentSession == null) {
      return false;
    }
    return _runBusyAction(() async {
      _annualPlanOverview = await _studyPlanApi
          .saveAnnualSegment(currentSession, segment, requestId: requestId);
      _bannerMessage = _message('年度任务已保存。', 'Annual task saved.');
    },
        fallbackMessage:
            _message('保存年度任务失败。', 'Failed to save the annual task.'));
  }

  Future<void> deleteAnnualSegment(AnnualPlanSegment segment,
      {String? requestId}) async {
    final ownerScope = localOwnerScope;
    if (isOffline && ownerScope != null) {
      await _runBusyAction(() async {
        _annualPlanOverview =
            await _offlineStore.deleteAnnualSegment(ownerScope, segment);
        _bannerMessage = _message(
          '年度任务已从本机删除。',
          'Annual task deleted from this device.',
        );
      },
          fallbackMessage: _message(
              '删除本机年度任务失败。', 'Failed to delete the local annual task.'));
      return;
    }
    final currentSession = _session;
    if (currentSession == null) {
      return;
    }
    await _runBusyAction(() async {
      _annualPlanOverview = await _studyPlanApi
          .deleteAnnualSegment(currentSession, segment, requestId: requestId);
      _bannerMessage = _message('年度任务已删除。', 'Annual task deleted.');
    },
        fallbackMessage:
            _message('删除年度任务失败。', 'Failed to delete the annual task.'));
  }

  Future<void> loadCurrentWeek() async {
    await _reloadWeekOverview();
  }

  Future<void> loadPreviousWeek() async {
    await _shiftWeek(-7);
  }

  Future<void> loadNextWeek() async {
    await _shiftWeek(7);
  }

  Future<void> _shiftWeek(int days) async {
    final baseAnchorDate = _weekAnchorDate ?? _todayPlan.planDate;
    final nextAnchorDate = _formatDate(
      _parseDate(baseAnchorDate).add(Duration(days: days)),
    );
    await _reloadWeekOverview(anchorDate: nextAnchorDate);
  }

  Future<void> _reloadWeekOverview({String? anchorDate}) async {
    final currentSession = _session;
    if (currentSession == null) {
      return;
    }

    await _runBusyAction(() async {
      final weekPlanOverview = await _studyPlanApi.getWeekPlanOverview(
        currentSession,
        anchorDate: anchorDate,
      );
      _weekAnchorDate = anchorDate;
      _weekPlanOverview = weekPlanOverview;
      _bannerMessage = null;
    },
        fallbackMessage:
            _message('加载周视图失败。', 'Failed to load the weekly overview.'));
  }

  static DateTime _parseDate(String value) {
    return DateTime.tryParse(value) ?? DateTime.now();
  }

  static String _formatDate(DateTime value) {
    final year = value.year.toString().padLeft(4, '0');
    final month = value.month.toString().padLeft(2, '0');
    final day = value.day.toString().padLeft(2, '0');
    return '$year-$month-$day';
  }

  Future<CheckInStatus> _buildOfflineCheckInStatus(
    String ownerScope,
    TodayPlan plan,
  ) async {
    final checkedIn = await _offlineStore.hasCheckInIntent(
      ownerScope,
      plan.planDate,
    );
    final completed = plan.hasItems && plan.completedCount == plan.totalCount;
    return CheckInStatus(
      checkInDate: plan.planDate,
      checkedInToday: checkedIn,
      canCheckInToday: !checkedIn && completed,
      todayPlanCompleted: completed,
      todayPlanCompletedCount: plan.completedCount,
      todayPlanTotalCount: plan.totalCount,
      consecutiveDays: checkedIn ? 1 : 0,
      totalDays: checkedIn ? 1 : 0,
      totalStudyDurationMinutes: 0,
      todayFailedAttempts: 0,
      latestFailureReason: '',
      lastCheckInTime: checkedIn ? DateTime.now().toIso8601String() : '',
      lastFailureTime: '',
    );
  }

  Future<bool> _runBusyAction(
    Future<void> Function() action, {
    String fallbackMessage = '',
  }) async {
    final actionOwner = _session;
    final resolvedFallbackMessage = fallbackMessage.isEmpty
        ? _message('操作失败，请稍后重试。', 'Operation failed. Please try again.')
        : fallbackMessage;
    _lastOperationError = null;
    _isBusy = true;
    notifyListeners();

    try {
      await action();
      return true;
    } on ApiException catch (error) {
      if (_disposed || !identical(actionOwner, _session)) return false;
      _discardDenied(error);
      _bannerMessage = error.message;
      _lastOperationError = error;
      return false;
    } catch (_) {
      if (_disposed || !identical(actionOwner, _session)) return false;
      _bannerMessage = resolvedFallbackMessage;
      return false;
    } finally {
      _isBusy = false;
      if (!_disposed) notifyListeners();
    }
  }

  @override
  void dispose() {
    _disposed = true;
    final writes = _completions?._writes;
    _resetRefreshes();
    _focusNoticeBridge.setTimerControlHandler(null);
    WidgetsBinding.instance.removeObserver(this);
    _languageController.removeListener(_refreshFocusNotices);
    _stopFocusTicker();
    focusClock.dispose();
    pomodoro.dispose();
    removeListener(updates.identityChanged);
    updates.dispose();
    assistant.dispose();
    chat.dispose();
    unawaited(Future.wait([_cacheWrites, if (writes != null) writes])
        .whenComplete(_offlineStore.close));
    super.dispose();
  }
}
