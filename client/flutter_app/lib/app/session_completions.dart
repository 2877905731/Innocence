part of 'session_controller.dart';

/// Only the verified account may project or send its own pending operations.
/// SQLite writes stay independent of network backpressure.
class _CompletionQueue {
  _CompletionQueue(this.state, this.owner)
      : scope = state._studyPlanApi.completionOwner(owner);

  final SessionController state;
  final AppSession owner;
  final String scope;
  final _pending = <PlanCompletion>[];
  final _stored = <String>{};
  Future<void> _writes = Future.value();
  Future<void>? _restoring;
  Future<void>? _sending;
  Timer? _timer;
  int _attempt = 0;
  bool _ready = false;
  bool _expired = false;
  String? notice;

  bool get _active =>
      identical(state._completions, this) && state._isCurrent(owner);
  bool get pending => !_ready || _pending.isNotEmpty;
  bool get _canSend =>
      _active &&
      !_expired &&
      _timer == null &&
      _pending.isNotEmpty &&
      _stored.contains(_pending.first.id);

  Future<void> restore() =>
      _restoring ??= _restore().whenComplete(() => _restoring = null);

  Future<void> _restore() async {
    try {
      final saved = await state._offlineStore.pendingCompletions(scope);
      if (!_active) return;
      _pending.addAll(saved);
      _stored.addAll(saved.map((entry) => entry.id));
      _ready = true;
      notice = null;
      if (_pending.isNotEmpty) unawaited(_send());
    } catch (_) {
      if (!_active) return;
      notice = state._message('无法读取本机待同步任务，请刷新重试。',
          'Cannot read pending tasks on this device. Refresh to retry.');
    }
  }

  TodayPlan project(TodayPlan confirmed) {
    if (_pending.isEmpty) return confirmed;
    final targets = <int, bool>{
      for (final op in _pending)
        if (op.date == confirmed.planDate) op.itemId: op.completed
    };
    if (targets.isEmpty) return confirmed;
    return confirmed.copyWith(items: [
      for (final item in confirmed.items)
        if (targets.containsKey(item.id))
          item.copyWith(completed: targets[item.id])
        else
          item
    ]);
  }

  Future<void> setCompleted(int itemId, bool completed) async {
    if (!_active || !_ready) return;
    final plan = state._todayPlan;
    final previous = _pending
        .where((op) => op.itemId == itemId && op.date == plan.planDate)
        .lastOrNull;
    final op = PlanCompletion.create(plan, itemId, completed, previous?.id);
    _pending.add(op);
    state._lastOperationError = null;
    state._bannerMessage = null;
    // Queue before notifying listeners so immediate logout can await the write.
    _writes = _writes.then((_) async {
      try {
        await state._offlineStore.enqueueCompletion(scope, op);
        _stored.add(op.id);
      } catch (_) {
        _pending.remove(op);
        if (!_active) return;
        state._bannerMessage = state._message('本机保存失败，本次勾选未提交，请重试。',
            'Could not save locally. This change was not sent. Please retry.');
        state._summaryChanged();
      }
    });
    state._summaryChanged();
    await _writes;
    if (_canSend) await _send();
  }

  Future<void> retry() async {
    if (!_active || !pending) return;
    if (_expired) {
      _showExpired();
      return;
    }
    _timer?.cancel();
    _timer = null;
    if (!_ready) {
      await restore();
      if (_active) state._summaryChanged();
      return;
    }
    await _writes;
    if (_canSend) await _send();
  }

  void _showExpired() {
    notice = state._message('登录已过期，请重新登录原账号以同步本机勾选。',
        'Sign in to the same account again to sync pending changes.');
    state._summaryChanged();
  }

  Future<void> _send() => _sending ??= _drain().whenComplete(() {
        _sending = null;
        if (_canSend) unawaited(_send());
      });

  Future<void> _drain() async {
    while (_canSend) {
      final op = _pending.first;
      CompletionResult? receipt;
      ApiException? rejected;
      try {
        receipt = await state._studyPlanApi
            .completeItem(owner, op)
            .timeout(const Duration(seconds: 12));
      } on ApiException catch (error) {
        if (!_active) return;
        if (state._isAuthenticationFailure(error)) {
          state._discardDenied(error);
          _expired = true;
          state._lastOperationError = error;
          _showExpired();
          return;
        }
        if (error.statusCode == 400 ||
            error.statusCode == 403 ||
            (error.statusCode == 404 && error.code == 4004)) {
          rejected = error;
        } else {
          _defer(error);
          return;
        }
      } catch (_) {
        _defer(null);
        return;
      }
      if (!_active) return;
      try {
        // If deletion fails, replaying this exact key is safe.
        await state._offlineStore.removeCompletion(scope, op.id);
      } catch (_) {
        _defer(null);
        return;
      }
      if (!_active) return;
      _pending.removeAt(0);
      _stored.remove(op.id);
      notice = null;
      _attempt = 0;
      state._lastOperationError = rejected;
      if (receipt != null) {
        _publish(receipt.plan);
        if (receipt.conflict) {
          state._bannerMessage = state._message('任务已在其他设备修改，已保留服务器结果，请核对后重新选择。',
              'Task changed on another device. Review the server version and try again.');
        }
      } else {
        state._bannerMessage = rejected!.message;
        if (rejected.code == 4004) unawaited(_reloadMissing(op.date));
      }
      if (_pending.isEmpty) state._schedule(owner, _afterPlan);
      state._summaryChanged();
    }
  }

  void _publish(TodayPlan plan) {
    final current = state._todayPlan;
    if (plan.planDate == current.planDate &&
        plan.dayRevision >= current.dayRevision) {
      state._todayPlan = plan;
      state._cachePlan(owner);
    }
  }

  Future<void> _reloadMissing(String date) async {
    if (date != state._todayPlan.planDate) return;
    try {
      final plan = await state._studyPlanApi
          .getTodayPlan(owner, planDate: date)
          .timeout(const Duration(seconds: 12));
      if (!_active) return;
      _publish(plan);
      state._summaryChanged();
    } catch (_) {
      if (_active) state._summaryFailed(owner, null);
    }
  }

  void _defer(ApiException? error) {
    if (!_active) return;
    const delays = [2, 4, 8, 16, 32, 60];
    final seconds = delays[_attempt];
    if (_attempt < delays.length - 1) _attempt++;
    _timer = Timer(Duration(seconds: seconds), retry);
    state._lastOperationError =
        error ?? const ApiException('Unconfirmed task change');
    notice = state._message('勾选已保存在本机，将自动同步。也可刷新重试。',
        'Saved locally. Will sync automatically. Refresh to retry.');
    state._summaryChanged();
  }

  void stop() => _timer?.cancel();
}
