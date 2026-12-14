import 'package:flutter/material.dart';
import 'package:innocence_flutter/features/focus/domain/models/focus_session.dart';

/// Only the timer surfaces depend on the one-second tick. The session still
/// publishes commands, acknowledgements and natural completion to the whole UI.
class FocusClockScope extends InheritedNotifier<ValueNotifier<FocusSession>> {
  const FocusClockScope(
      {super.key, required super.notifier, required super.child});

  static FocusSession watch(BuildContext context, FocusSession fallback) {
    if (!TickerMode.valuesOf(context).enabled) return fallback;
    return context
            .dependOnInheritedWidgetOfExactType<FocusClockScope>()
            ?.notifier
            ?.value ??
        fallback;
  }
}
