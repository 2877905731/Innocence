import 'dart:async';

import 'package:flutter/material.dart';
import 'package:innocence_flutter/app/session_controller.dart';
import 'package:innocence_flutter/core/local/summary_preview.dart';
import 'package:innocence_flutter/core/utils/localized_text.dart';

/// Open the route immediately. Only a fresh response can construct the editor,
/// membership controls or other interactive detail content.
class SummaryPage<T extends Object> extends StatefulWidget {
  const SummaryPage({
    super.key,
    required this.title,
    required this.kind,
    required this.previews,
    required this.load,
    required this.content,
  });

  final String title;
  final SummaryKind kind;
  final SessionPreviews previews;
  final Future<T?> Function() load;
  final Widget Function(T) content;

  @override
  State<SummaryPage<T>> createState() => _SummaryPageState<T>();
}

class _SummaryPageState<T extends Object> extends State<SummaryPage<T>> {
  SummaryPreview? _preview;
  Timer? _expiry;
  T? _result;
  bool _loading = true;
  int _request = 0;

  @override
  void initState() {
    super.initState();
    widget.previews.addListener(_invalidate);
    if (widget.kind != SummaryKind.memos) {
      widget.previews.teamAccess.addListener(_teamChanged);
    }
    scheduleMicrotask(_load);
  }

  @override
  void dispose() {
    _expiry?.cancel();
    widget.previews.removeListener(_invalidate);
    widget.previews.teamAccess.removeListener(_teamChanged);
    super.dispose();
  }

  void _teamChanged() {
    if (_loading) {
      // An in-flight workspace read checks its membership before publishing.
      setState(() => _preview = null);
      return;
    }
    _invalidate();
    scheduleMicrotask(_load);
  }

  void _invalidate() {
    _expiry?.cancel();
    _request++;
    setState(() {
      _result = null;
      _preview = null;
      _loading = false;
    });
  }

  Future<void> _load() async {
    if (!mounted || !widget.previews.active) return;
    final request = ++_request;
    bool current() => mounted && widget.previews.active && request == _request;
    if (!_loading) setState(() => _loading = true);
    unawaited(widget.previews.read(widget.kind).then((value) {
      if (!current() || value == null || _result != null) return;
      setState(() => _preview = value);
      _expiry?.cancel();
      _expiry = Timer(value.expiresAt.difference(DateTime.now()), () {
        if (mounted) setState(() => _preview = null);
      });
    }));
    T? result;
    try {
      result = await widget.load();
    } catch (_) {
      // The session owns error reporting. Never substitute a stale detail view.
    }
    if (!current()) return;
    setState(() {
      if (result != null) _expiry?.cancel();
      _result = result;
      _loading = false;
    });
  }

  String _text(String zh, String en) => localizedText(context, zh, en);

  String _description(SummaryPreview value) {
    final n = value.count;
    final m = value.secondary;
    return switch (value.kind) {
      SummaryKind.statsAll => _text('总统计 · 学习 $n 分钟 · 完成 $m 个番茄',
          'All time · $n min · $m pomodoros'),
      SummaryKind.stats7 || SummaryKind.stats30 => _text(
          '近 ${value.kind == SummaryKind.stats7 ? 7 : 30} 天 · 学习 $n 分钟 · 完成 $m 个番茄',
          'Last ${value.kind == SummaryKind.stats7 ? 7 : 30} days · $n min · $m pomodoros'),
      SummaryKind.team => _text('团队成员 $n / $m 人', 'Team members $n / $m'),
      SummaryKind.memos => m == 1
          ? _text('共 $n 条备忘录', '$n memos in total')
          : _text('上次加载了 $n 条备忘录', '$n memos loaded last time'),
    };
  }

  @override
  Widget build(BuildContext context) {
    if (_result case final result?) return widget.content(result);
    final active = widget.previews.active;
    final preview = _preview;
    return Scaffold(
      appBar: AppBar(title: Text(widget.title)),
      body: SafeArea(
        child: Center(
          child: ConstrainedBox(
            constraints: const BoxConstraints(maxWidth: 560),
            child: ListView(
                shrinkWrap: true,
                padding: const EdgeInsets.all(24),
                children: [
                  if (active &&
                      preview != null &&
                      preview.validAt(DateTime.now())) ...[
                    Text(_text('上次同步 · 只读', 'Last synced · Read only')),
                    const SizedBox(height: 12),
                    Text(_description(preview),
                        style: Theme.of(context).textTheme.titleLarge),
                    const SizedBox(height: 24),
                  ],
                  if (!active)
                    Text(_text('会话已结束，请返回首页。',
                        'Session ended. Return to the home page.'))
                  else if (_loading) ...[
                    const LinearProgressIndicator(),
                    const SizedBox(height: 12),
                    Text(_text('正在获取最新内容…', 'Checking for updates…')),
                  ] else ...[
                    Text(_text(
                        '暂时无法获取最新内容。', 'Could not load the latest data.')),
                    const SizedBox(height: 16),
                    OutlinedButton(
                        onPressed: _load, child: Text(_text('重试', 'Retry'))),
                  ],
                ]),
          ),
        ),
      ),
    );
  }
}
