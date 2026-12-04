import 'package:flutter/material.dart';
import 'package:liquid_glass_renderer/liquid_glass_renderer.dart';

class TrackGlassPanel extends StatelessWidget {
  const TrackGlassPanel({required this.child, super.key});

  final Widget child;

  @override
  Widget build(BuildContext context) {
    final colorScheme = Theme.of(context).colorScheme;
    const shape = LiquidRoundedSuperellipse(borderRadius: 28);

    return LiquidGlass(
      shape: shape,
      clipBehavior: Clip.antiAlias,
      child: DecoratedBox(
        decoration: ShapeDecoration(
          shape: RoundedSuperellipseBorder(
            borderRadius: BorderRadius.circular(shape.borderRadius),
            side: BorderSide(
              color: colorScheme.outlineVariant.withValues(alpha: 0.62),
            ),
          ),
        ),
        child: Material(
          type: MaterialType.transparency,
          child: Padding(padding: const EdgeInsets.all(16), child: child),
        ),
      ),
    );
  }
}
