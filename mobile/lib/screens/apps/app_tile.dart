import 'package:flutter/material.dart';

import '../../theme/app_theme.dart';

/// An app's icon: its emoji on a rounded tile, as a store shows it.
final class AppIcon extends StatelessWidget {
  const AppIcon({required this.emoji, this.size = 56, super.key});

  final String emoji;
  final double size;

  @override
  Widget build(BuildContext context) {
    final palette = EchoPalette.of(context);
    return Container(
      width: size,
      height: size,
      alignment: Alignment.center,
      decoration: BoxDecoration(
        color: palette.surface2,
        borderRadius: BorderRadius.circular(size * 0.24),
      ),
      child: ExcludeSemantics(child: Text(emoji, style: TextStyle(fontSize: size * 0.5))),
    );
  }
}

/// Get, or Open once installed: a small rounded button, a spinner while installing.
final class AppGetButton extends StatelessWidget {
  const AppGetButton({required this.label, required this.onPressed, this.busy = false, super.key});

  final String label;
  final VoidCallback onPressed;
  final bool busy;

  @override
  Widget build(BuildContext context) {
    final palette = EchoPalette.of(context);
    return FilledButton.tonal(
      onPressed: busy ? null : onPressed,
      style: FilledButton.styleFrom(
        minimumSize: const Size(72, 36),
        padding: const EdgeInsets.symmetric(horizontal: 16),
        // The accent pair: blue on grey was 4.3:1, under the 4.5 small text needs
        backgroundColor: palette.accentSoft,
        foregroundColor: palette.onAccentSoft,
        textStyle: const TextStyle(fontWeight: FontWeight.w700),
      ),
      child: busy
          ? const SizedBox.square(dimension: 16, child: CircularProgressIndicator(strokeWidth: 2))
          : Text(label),
    );
  }
}
