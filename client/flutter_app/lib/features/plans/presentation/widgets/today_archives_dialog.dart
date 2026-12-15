import 'package:flutter/material.dart';
import 'package:innocence_flutter/core/utils/localized_text.dart';
import 'package:innocence_flutter/core/widgets/themed_dialog.dart';
import 'package:innocence_flutter/features/plans/domain/models/today_plan.dart';
import 'package:innocence_flutter/features/plans/domain/models/weekly_plan_template.dart';

typedef LoadTodayArchives = Future<List<WeeklyPlanTemplate>> Function();

/// Returns an editable draft. Browsing and selecting never save a daily plan.
Future<TodayPlan?> showTodayArchives(
  BuildContext context, {
  required LoadTodayArchives load,
  required TodayPlan day,
  required bool hasUnsavedChanges,
}) =>
    showThemedDialog<TodayPlan>(
      context: context,
      builder: (_) => _TodayArchivesDialog(
        load: load,
        day: day,
        confirmReplacement: hasUnsavedChanges ||
            day.hasItems ||
            (day.planName.isNotEmpty && day.planName != 'Today'),
      ),
    );

class _TodayArchivesDialog extends StatefulWidget {
  const _TodayArchivesDialog({
    required this.load,
    required this.day,
    required this.confirmReplacement,
  });

  final LoadTodayArchives load;
  final TodayPlan day;
  final bool confirmReplacement;

  @override
  State<_TodayArchivesDialog> createState() => _TodayArchivesDialogState();
}

class _TodayArchivesDialogState extends State<_TodayArchivesDialog> {
  late Future<List<WeeklyPlanTemplate>> _archives = widget.load();

  String _t(String zh, String en) => localizedText(context, zh, en);

  Future<void> _import(WeeklyPlanTemplate archive) async {
    final draft = archive.draftFor(widget.day);
    if (draft == null || widget.confirmReplacement) {
      final confirmed = await showThemedDialog<bool>(
        context: context,
        builder: (context) => AlertDialog(
          scrollable: true,
          title: Text(draft == null
              ? _t('无法导入存档', 'Cannot import archive')
              : _t('替换当前安排？', 'Replace current plan?')),
          content: Text(draft == null
              ? _t('任务内容不完整或时间段有冲突，请在月计划中检查这份存档。',
                  'Check this archive in the monthly plan for missing tasks or conflicting times.')
              : _t(
                  '导入「${archive.templateName}」会替换编辑器中的计划名称和所有任务，完成进度将重置。保存当天计划后才会更新今日安排并清除本机草稿。',
                  'Importing “${archive.templateName}” replaces the name and tasks in the editor and resets progress. Saving the daily plan updates today’s schedule and clears the local draft.')),
          actions: [
            TextButton(
              onPressed: () => Navigator.pop(context, false),
              child:
                  Text(draft == null ? _t('返回', 'Back') : _t('取消', 'Cancel')),
            ),
            if (draft != null)
              FilledButton(
                key: const ValueKey('today-archive-replace'),
                onPressed: () => Navigator.pop(context, true),
                child: Text(_t('替换并导入', 'Replace and import')),
              ),
          ],
        ),
      );
      if (!mounted || confirmed != true || draft == null) return;
    }
    Navigator.pop(context, draft);
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    return Dialog(
      insetPadding: const EdgeInsets.all(16),
      child: ConstrainedBox(
        constraints: const BoxConstraints(maxWidth: 560, maxHeight: 620),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Padding(
              padding: const EdgeInsets.fromLTRB(20, 12, 8, 4),
              child: Row(children: [
                Expanded(
                    child: Text(_t('任务存档', 'Task archives'),
                        style: theme.textTheme.titleLarge)),
                IconButton(
                  key: const ValueKey('today-archives-close'),
                  tooltip: _t('关闭', 'Close'),
                  onPressed: () => Navigator.pop(context),
                  icon: const Icon(Icons.close),
                ),
              ]),
            ),
            Flexible(
              child: FutureBuilder<List<WeeklyPlanTemplate>>(
                future: _archives,
                builder: (context, snapshot) {
                  if (snapshot.connectionState != ConnectionState.done) {
                    return const Padding(
                      padding: EdgeInsets.all(32),
                      child: Center(
                          heightFactor: 1, child: CircularProgressIndicator()),
                    );
                  }
                  final archives = snapshot.data;
                  if (archives == null || archives.isEmpty) {
                    return SingleChildScrollView(
                      padding: const EdgeInsets.fromLTRB(20, 12, 20, 28),
                      child: Column(children: [
                        Icon(
                            archives == null
                                ? Icons.cloud_off_outlined
                                : Icons.inventory_2_outlined,
                            size: 32),
                        const SizedBox(height: 12),
                        Text(
                            archives == null
                                ? _t(
                                    '暂时无法读取任务存档。', 'Cannot load task archives.')
                                : _t('还没有任务存档。在今日计划中添加任务后，就可以把安排保存为存档。',
                                    'No task archives yet. Add tasks to today’s plan, then save it as an archive.'),
                            textAlign: TextAlign.center),
                        if (archives == null)
                          TextButton(
                            onPressed: () => setState(() {
                              _archives = widget.load();
                            }),
                            child: Text(_t('重试', 'Retry')),
                          ),
                      ]),
                    );
                  }
                  return ListView.builder(
                    shrinkWrap: true,
                    padding: const EdgeInsets.fromLTRB(20, 0, 20, 12),
                    itemCount: archives.length + 1,
                    itemBuilder: (context, index) {
                      if (index == 0) {
                        return Padding(
                          padding: const EdgeInsets.only(bottom: 12),
                          child: Text(
                              _t('点击名称查看任务。导入后可继续编辑，保存当天计划后生效。',
                                  'Select a name to preview tasks. Review and save the daily plan to apply an import.'),
                              style: theme.textTheme.bodyMedium),
                        );
                      }
                      return _archiveRow(archives[index - 1]);
                    },
                  );
                },
              ),
            ),
          ],
        ),
      ),
    );
  }

  String _duration(int minutes) => _t('$minutes 分钟', '$minutes min');

  Widget _archiveRow(WeeklyPlanTemplate archive) {
    final count = archive.items.length;
    final duration = _duration(archive.totalPlannedMinutes);
    return Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
      const Divider(height: 1),
      ExpansionTile(
        key: PageStorageKey('today-archive-${archive.id}'),
        tilePadding: EdgeInsets.zero,
        shape: const Border(),
        collapsedShape: const Border(),
        controlAffinity: ListTileControlAffinity.leading,
        title: Text(archive.templateName),
        subtitle:
            Text(_t('$count 项任务 · $duration', '$count tasks · $duration')),
        trailing: TextButton(
          key: ValueKey('today-archive-import-${archive.id}'),
          onPressed: () => _import(archive),
          child: Text(_t('导入', 'Import')),
        ),
        childrenPadding: const EdgeInsets.only(bottom: 12),
        children: [
          for (final task in archive.items)
            Padding(
              padding: const EdgeInsets.symmetric(vertical: 6),
              child: Row(children: [
                Icon(
                    task.hasSchedule
                        ? Icons.schedule_outlined
                        : Icons.checklist_outlined,
                    color: Theme.of(context).colorScheme.onSurfaceVariant,
                    size: 18),
                const SizedBox(width: 12),
                Expanded(
                    child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                      Text(task.title,
                          style: Theme.of(context).textTheme.titleSmall),
                      Text(
                          [
                            task.hasSchedule
                                ? task.scheduleLabel
                                : _t('灵活任务', 'Flexible task'),
                            if (task.plannedMinutes > 0)
                              _duration(task.plannedMinutes),
                          ].join(' · '),
                          style: Theme.of(context).textTheme.bodySmall),
                    ])),
              ]),
            ),
        ],
      ),
    ]);
  }
}
