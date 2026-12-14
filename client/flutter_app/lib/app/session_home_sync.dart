part of 'session_controller.dart';

/// A notice only invalidates a local snapshot. No socket payload can replace
/// account data, acknowledge a write or start a timer.
class _HomeSync {
  _HomeSync(this.state, this.owner);
  final SessionController state;
  final AppSession owner;
  final _pending = <String>{};
  Timer? _retry, _fallback, _delay, _catchUp;
  WebSocket? _socket;
  HttpClient? _client;
  int _attempts = 0;
  bool _reading = false, _connecting = false, _closed = false;

  bool get _active =>
      !_closed && identical(state._homeSync, this) && state._isCurrent(owner);

  void resume() {
    if (!_active) return;
    _requestBoth();
    _retry?.cancel();
    unawaited(connect());
  }

  Future<void> connect() async {
    if (!_active || _socket != null || _connecting) return;
    _connecting = true;
    final client =
        _client = HttpClient()..connectionTimeout = const Duration(seconds: 8);
    try {
      final socket = await WebSocket.connect(
              state._studyPlanApi.homeSocketUri.toString(),
              headers: owner.authHeaders,
              customClient: client)
          .timeout(const Duration(seconds: 10));
      if (!_active) {
        await socket.close();
        return;
      }
      _socket = socket;
      _attempts = 0;
      _fallback?.cancel();
      _fallback = null;
      socket.pingInterval = const Duration(seconds: 25);
      socket.listen(_notice,
          onError: (Object _) => _disconnected(socket),
          onDone: () => _disconnected(socket),
          cancelOnError: true);
      // Close the gap between the initial REST reads and subscription.
      _requestBoth();
    } catch (_) {
      _disconnected(null);
    } finally {
      _connecting = false;
    }
  }

  void _disconnected(WebSocket? socket) {
    if (!_active || !identical(_socket, socket)) return;
    _socket = null;
    _client?.close(force: true);
    _client = null;
    if (socket?.closeCode == 1008) {
      state._summaryFailed(
          owner, const ApiException('Session expired', statusCode: 401));
      dispose();
      return;
    }
    const delays = [2, 4, 8, 16, 32, 60];
    _retry?.cancel();
    _retry = Timer(Duration(seconds: delays[_attempts]), connect);
    if (_attempts < delays.length - 1) _attempts++;
    _fallback ??=
        Timer.periodic(const Duration(seconds: 45), (_) => _requestBoth());
  }

  void _notice(dynamic message) {
    if (!_active || message is! String || message.length > 512) return;
    try {
      final data = jsonDecode(message);
      if (data is! Map || data['type'] != 'sync.change.notice') return;
      final kind = data['bizType'];
      if (kind != 'plan' && kind != 'focus') return;
      _pending.add(kind as String);
      _schedule();
    } on FormatException {
      // Unsupported or malformed frames cannot change local state.
    }
  }

  void _requestBoth() {
    _pending.addAll(['plan', 'focus']);
    _schedule();
  }

  void retryRead() {
    if (!_active) return;
    _catchUp ??= Timer(const Duration(seconds: 15), () {
      _catchUp = null;
      _requestBoth();
    });
  }

  void _schedule({Duration delay = const Duration(milliseconds: 120)}) {
    if (!_active || _pending.isEmpty || _reading) return;
    _delay ??= Timer(delay, _drain);
  }

  Future<void> _drain() async {
    _delay = null;
    if (!_active) return;
    if (state._isBusy || state.isSyncingFocus) {
      _schedule(delay: const Duration(milliseconds: 500));
      return;
    }
    _reading = true;
    final requests = <Future<void>>[];
    if (_pending.remove('focus')) {
      requests.add(state._readFocus(owner, ++state._focusEpoch));
    }
    if (_pending.remove('plan')) requests.add(_readPlan());
    try {
      await Future.wait(requests);
    } finally {
      _reading = false;
      _schedule();
    }
  }

  Future<void> _readPlan() async {
    try {
      final plan = await state._studyPlanApi
          .getTodayPlan(owner, validate: true)
          .timeout(const Duration(seconds: 12));
      if (!_active || _pending.contains('plan')) return;
      if (state._isBusy) {
        _pending.add('plan');
        return;
      }
      final old = state._todayPlan;
      if (plan.planDate == old.planDate &&
          plan.dayRevision <= old.dayRevision) {
        return;
      }
      if (plan.planDate != old.planDate &&
          plan.planDate != TodayPlan.empty().planDate) {
        return;
      }
      state._todayPlan = plan;
      state._cachePlan(owner);
      state._schedule(owner, _afterPlan);
      state._summaryChanged();
    } catch (_) {
      retryRead();
    }
  }

  void dispose() {
    _closed = true;
    _catchUp?.cancel();
    _delay?.cancel();
    _retry?.cancel();
    _fallback?.cancel();
    _client?.close(force: true);
    unawaited(_socket?.close());
  }
}
