import 'package:flutter/material.dart';

import '../theme/app_theme.dart';

/// A tile of Library and Today: an icon, a title, a line under it, and faces.
final class EchoTile extends StatelessWidget {
  const EchoTile({
    super.key,
    required this.icon,
    required this.title,
    required this.subtitle,
    required this.onTap,
    this.faces = const [],
  });

  final IconData icon;
  final String title;
  final String subtitle;
  final List<String> faces;
  final VoidCallback? onTap;

  @override
  Widget build(BuildContext context) {
    final palette = EchoPalette.of(context);
    final textTheme = Theme.of(context).textTheme;
    return Semantics(
      label: '$title, $subtitle',
      button: onTap != null,
      excludeSemantics: true,
      onTap: onTap,
      child: Material(
        color: palette.surface,
        borderRadius: BorderRadius.circular(14),
        clipBehavior: Clip.antiAlias,
        child: InkWell(
          onTap: onTap,
          child: ConstrainedBox(
            constraints: const BoxConstraints(minHeight: 44),
            child: Padding(
              padding: const EdgeInsets.all(14),
              child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Icon(icon, size: 22, color: palette.accent),
                    const SizedBox(height: 10),
                    Text(title,
                        style: textTheme.titleMedium?.copyWith(
                            color: palette.text, fontWeight: FontWeight.w600)),
                    Text(subtitle,
                        style: textTheme.bodySmall
                            ?.copyWith(color: palette.text2)),
                    if (faces.isNotEmpty) ...[
                      const SizedBox(height: 8),
                      Wrap(spacing: 4, runSpacing: 4, children: [
                        for (final face in faces)
                          Container(
                            width: 24,
                            height: 24,
                            alignment: Alignment.center,
                            decoration: BoxDecoration(
                                color: palette.accentSoft,
                                shape: BoxShape.circle),
                            child: Text(face,
                                style: textTheme.labelSmall?.copyWith(
                                    color: palette.onAccentSoft,
                                    fontWeight: FontWeight.w600)),
                          ),
                      ]),
                    ],
                  ]),
            ),
          ),
        ),
      ),
    );
  }
}


/// Tiles two by two, each row as tall as its taller tile; an odd last one alone.
final class EchoTileGrid extends StatelessWidget {
  const EchoTileGrid({required this.tiles, super.key});

  final List<Widget> tiles;

  @override
  Widget build(BuildContext context) {
    return Column(
      children: [
        for (var i = 0; i < tiles.length; i += 2) ...[
          if (i > 0) const SizedBox(height: 12),
          IntrinsicHeight(
            child: Row(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
              Expanded(child: tiles[i]),
              const SizedBox(width: 12),
              Expanded(child: i + 1 < tiles.length ? tiles[i + 1] : const SizedBox()),
            ]),
          ),
        ],
      ],
    );
  }
}
