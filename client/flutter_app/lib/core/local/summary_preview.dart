enum SummaryKind {
  stats7,
  stats30,
  statsAll,
  team,
  memos;

  static SummaryKind stats(int days) => switch (days) {
        0 => statsAll,
        7 => stats7,
        30 => stats30,
        _ => throw ArgumentError.value(days, 'days'),
      };
}

/// A small numeric projection, deliberately separate from writable models.
class SummaryPreview {
  const SummaryPreview(this.kind, this.count, this.secondary, this.savedAt);

  final SummaryKind kind;
  final int count;
  final int secondary;
  final DateTime savedAt;

  Duration get lifetime => Duration(minutes: kind == SummaryKind.team ? 5 : 15);

  DateTime get expiresAt {
    final midnight = DateTime(savedAt.year, savedAt.month, savedAt.day + 1);
    final deadline = savedAt.add(lifetime);
    return midnight.isBefore(deadline) ? midnight : deadline;
  }

  bool validAt(DateTime now) {
    if (savedAt.isAfter(now) ||
        now.difference(savedAt) >= lifetime ||
        now.year != savedAt.year ||
        now.month != savedAt.month ||
        now.day != savedAt.day ||
        count < 0 ||
        secondary < 0) {
      return false;
    }
    return switch (kind) {
      SummaryKind.team => count > 0 && count <= secondary,
      SummaryKind.memos => secondary <= 1, // 1 = total, 0 = page length
      _ => true,
    };
  }
}
