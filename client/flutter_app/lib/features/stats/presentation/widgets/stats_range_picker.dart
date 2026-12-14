import 'package:flutter/material.dart';
import 'package:innocence_flutter/core/utils/localized_text.dart';
import 'package:innocence_flutter/features/stats/domain/models/stats_overview.dart';

String statsRangeLabel(BuildContext context, int days) =>
    days == StatsOverview.allTime
        ? localizedText(context, '总统计', 'All time')
        : localizedText(context, '近 $days 天', '$days days');

class StatsRangePicker extends StatelessWidget {
  const StatsRangePicker({
    super.key,
    required this.days,
    required this.onChanged,
  });

  final int days;
  final ValueChanged<int>? onChanged;

  @override
  Widget build(BuildContext context) {
    return Wrap(
      spacing: 8,
      runSpacing: 4,
      children: [
        for (final range in StatsOverview.ranges)
          ChoiceChip(
            key: ValueKey('stats-range-$range'),
            label: Text(statsRangeLabel(context, range)),
            selected: days == range,
            showCheckmark: false,
            onSelected: onChanged == null
                ? null
                : (selected) {
                    if (selected) onChanged!(range);
                  },
          ),
      ],
    );
  }
}
