part of 'session_controller.dart';

/// A handle belongs to a single verified login, even when the same account
/// signs in again. Routes hold the handle they opened with.
class SessionPreviews extends ChangeNotifier {
  SessionPreviews._(this._state, this._owner)
      : _scope = _state._studyPlanApi.completionOwner(_owner);

  final SessionController _state;
  final AppSession _owner;
  final String _scope;
  final _versions = <SummaryKind, int>{};
  final _memory = <SummaryKind, SummaryPreview?>{};
  bool _closed = false;
  final _teamAccess = ValueNotifier<int>(0);
  Listenable get teamAccess => _teamAccess;
  void _teamChanged() => _teamAccess.value++;

  bool get active => !_closed && _state._isCurrent(_owner);

  Future<SummaryPreview?> read(SummaryKind kind) async {
    if (!active) return null;
    final version = _versions[kind];
    if (!_memory.containsKey(kind)) {
      try {
        final disk = await _state._offlineStore.readSummary(_scope, kind);
        if (!active) return null;
        if (version == _versions[kind]) _memory[kind] = disk;
      } catch (_) {
        return null;
      }
    }
    final result = _memory[kind];
    return result != null && result.validAt(DateTime.now()) ? result : null;
  }

  void _enqueue(Future<void> Function() write) {
    _state._cacheWrites = _state._cacheWrites.then((_) async {
      try {
        await write();
      } catch (_) {
        // A cache miss must not roll back an acknowledged server change.
      }
    });
  }

  void _replace(SummaryKind kind, SummaryPreview? preview) {
    if (!active) return;
    _versions[kind] = (_versions[kind] ?? 0) + 1;
    _memory[kind] = preview;
    _enqueue(() => preview == null
        ? _state._offlineStore.clearSummaries(_scope, kind)
        : _state._offlineStore.writeSummary(_scope, preview));
  }

  void _saveStats(StatsOverview value) {
    final kind = SummaryKind.stats(value.rangeDays);
    _replace(
        kind,
        SummaryPreview(kind, value.totalStudyDurationMinutes,
            value.totalPomodoroCompleted, DateTime.now()));
  }

  void _saveTeam(TeamOverview value) {
    const kind = SummaryKind.team;
    _replace(
        kind,
        value.inTeam && value.memberCount > 0
            ? SummaryPreview(
                kind, value.memberCount, value.memberLimit, DateTime.now())
            : null);
  }

  void _saveMemos(MemoOverview value, {required bool total}) {
    const kind = SummaryKind.memos;
    _replace(kind,
        SummaryPreview(kind, value.totalCount, total ? 1 : 0, DateTime.now()));
  }

  void _invalidate({bool close = false, bool erase = true}) {
    if (_closed) return;
    _closed = close;
    for (final kind in SummaryKind.values) {
      _versions[kind] = (_versions[kind] ?? 0) + 1;
      _memory[kind] = null;
    }
    if (erase) _enqueue(() => _state._offlineStore.clearSummaries(_scope));
    notifyListeners();
  }
}
