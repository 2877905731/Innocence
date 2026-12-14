import 'package:flutter/material.dart';

/// A crisp white workspace on the neutral grey canvas, without blur or shadow.
class WhiteSurfacePanel extends StatelessWidget {
  const WhiteSurfacePanel({
    super.key,
    required this.child,
    this.padding = EdgeInsets.zero,
    this.radius = 0,
    this.hovered = false,
  });

  final Widget child;
  final EdgeInsets padding;
  final double radius;
  final bool hovered;

  @override
  Widget build(BuildContext context) {
    final borderRadius = BorderRadius.circular(radius);
    final content = Padding(padding: padding, child: child);
    return DecoratedBox(
      decoration: BoxDecoration(
        borderRadius: radius == 0 ? null : borderRadius,
        color: Colors.white,
        border: Border.all(
            color: hovered ? const Color(0xFF9B9B9B) : const Color(0xFFD6D6D6)),
      ),
      child: radius == 0
          ? ClipRect(child: content)
          : ClipRRect(borderRadius: borderRadius, child: content),
    );
  }
}
