part of 'session_controller.dart';

enum _Section {
  checkIn,
  stats,
  team,
  chat,
  friends,
  memos,
  notifications,
  week,
  templates,
  month,
  year,
  profile,
}

const _afterPlan = {
  _Section.checkIn,
  _Section.stats,
  _Section.team,
  _Section.week
};
const _afterFocus = {
  _Section.profile,
  _Section.team,
  _Section.checkIn,
  _Section.stats
};
const _onHome = {
  _Section.stats,
  _Section.team,
  _Section.week,
  _Section.memos,
  _Section.notifications,
  _Section.friends,
  _Section.templates,
};

/// Read-only refreshes have a separate lifetime from the write that triggered
/// them. A newer request for the same section supersedes an in-flight result.
class _SummaryLoader {
  _SummaryLoader(this.state, this.owner);
  final SessionController state;
  final AppSession owner;
  final _pending = <_Section>{};
  final _running = <_Section>{};
  Timer? _timer;

  bool get _active =>
      state._isCurrent(owner) && identical(state._summaries, this);

  void schedule(Iterable<_Section> sections) {
    _pending.addAll(sections);
    _timer ??= Timer(const Duration(milliseconds: 40), _drain);
  }

  // The open team workspace reads chat itself.
  void consumeChatRefresh() => _pending.remove(_Section.chat);

  void dispose() {
    _timer?.cancel();
    _pending.clear();
  }

  void _drain() {
    _timer = null;
    if (!_active) return;
    // Leave capacity for interactive writes, even during initial loading.
    for (final section in _pending.difference(_running)) {
      if (_running.length >= 4) break;
      _pending.remove(section);
      _running.add(section);
      unawaited(_run(section));
    }
  }

  Future<void> _run(_Section section) async {
    final epoch = state._summaryEpoch;
    final teamEpoch = state._teamEpoch;
    final memoVersion = state._memoVersion;
    bool current() =>
        _active &&
        epoch == state._summaryEpoch &&
        (section != _Section.chat || teamEpoch == state._teamEpoch) &&
        (section != _Section.memos || memoVersion == state._memoVersion) &&
        !_pending.contains(section);
    try {
      await _read(section, current);
    } on ApiException catch (error) {
      if (current()) state._summaryFailed(owner, error);
    } catch (_) {
      if (current()) state._summaryFailed(owner, null);
    } finally {
      _running.remove(section);
      if (_timer == null && _pending.isNotEmpty) _drain();
    }
  }

  Future<void> _read(_Section section, bool Function() current) async {
    // Foreground navigation and editor saves can also publish new snapshots.
    // Never overwrite those from a slower background read.
    Future<void> load<T>(T Function() snapshot, Future<T> Function() request,
        void Function(T result) publish) async {
      final before = snapshot();
      final result = await request().timeout(const Duration(seconds: 15));
      if (!current() || !identical(before, snapshot())) return;
      publish(result);
      state._summaryChanged();
    }

    switch (section) {
      case _Section.checkIn:
        return load(
            () => state._checkInStatus,
            () => state._checkInApi.getTodayStatus(owner),
            (value) => state._checkInStatus = value);
      case _Section.stats:
        return load(
            () => state._statsOverview,
            () => state._readStats(owner, state._statsRangeDays),
            state._publishStats);
      case _Section.team:
        return load(() => state._teamOverview, () => state._readTeam(owner),
            (team) {
          final previous = state._teamOverview;
          state._publishTeam(team);
          if (team.inTeam &&
              (!previous.inTeam ||
                  previous.teamId != team.teamId ||
                  previous.unreadChatCount != team.unreadChatCount ||
                  previous.latestChatPreview != team.latestChatPreview)) {
            schedule({_Section.chat});
          }
        });
      case _Section.chat:
        if (!state._teamOverview.inTeam) return;
        return load(
            () => state._teamChatOverview,
            () => state._share(_Section.chat, state._teamOverview.teamId,
                () => state._teamApi.getTeamChat(owner)), (value) {
          if (value.teamId != state._teamOverview.teamId) {
            throw const ApiException('Team changed while loading chat.',
                statusCode: 403);
          }
          state._teamChatOverview = value;
        });
      case _Section.friends:
        return load(
            () => state._friendOverview,
            () => state._share(
                _Section.friends, 0, () => state._friendApi.getOverview(owner)),
            (value) => state._friendOverview = value);
      case _Section.memos:
        return load(
            () => state._memoOverview,
            () => state._memoApi.getWidgetSummary(owner),
            (value) => state._publishMemos(value, total: true));
      case _Section.notifications:
        return load(
            () => state._notificationOverview,
            () => state._notificationApi.getOverview(owner),
            (value) => state._notificationOverview = value);
      case _Section.week:
        return load(
            () => state._weekPlanOverview,
            () => state._studyPlanApi
                .getWeekPlanOverview(owner, anchorDate: state._weekAnchorDate),
            (value) => state._weekPlanOverview = value);
      case _Section.templates:
        return load(
            () => state._weeklyTemplates,
            () => state._share(_Section.templates, 0,
                () => state._studyPlanApi.getDayTemplates(owner)),
            (value) => state._weeklyTemplates = value);
      case _Section.month:
        return load(
            () => state._monthPlanOverview,
            () => state._studyPlanApi.getMonthPlanOverview(owner,
                month: state._monthPlanOverview.month),
            (value) => state._monthPlanOverview = value);
      case _Section.year:
        return load(
            () => state._annualPlanOverview,
            () => state._studyPlanApi.getAnnualPlanOverview(owner,
                year: state._annualPlanOverview.year),
            (value) => state._annualPlanOverview = value);
      case _Section.profile:
        return load(
            () => state._profile, () => state._authApi.getProfile(owner),
            (value) {
          if (value?.userId != owner.userId) {
            throw const FormatException('Invalid profile');
          }
          state._syncProfile(value!);
        });
    }
  }
}
