import "package:clock/clock.dart";
import "package:entoli_core/view/edition.dart" show Corners;
import "package:entoli_core/view/translation.dart";
import "package:entoli_tutorial/entoli_tutorial.dart" show TutorialAnchor;
import "package:flutter/material.dart";
import "package:flutter_riverpod/flutter_riverpod.dart";

import "../../app/profile_summary.dart";
import "../../providers.dart";
import "../anchor_ids.dart";
import "settings_category.dart";

class ProfileCard extends ConsumerWidget {
  const ProfileCard({super.key, required this.selected, required this.onTap});

  final bool selected;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final theme = Theme.of(context);
    final colours = theme.colorScheme;
    final summary = ProfileSummary(
      ref.watch(appSettingsProvider.select((s) => s.profile)),
      today: clock.now(),
      tr: context.tr,
    );
    final small = theme.textTheme.bodySmall!;
    Widget line(ProfileLine line, TextStyle style, {int lines = 1}) {
      final text = Text(
        line.text,
        maxLines: lines,
        overflow: TextOverflow.ellipsis,
        style: line.set ? style : style.copyWith(color: colours.outline),
      );
      if (lines == 1) return text;
      // Two lines tall whatever it says, so the card keeps its height.
      return Stack(
        children: [
          Visibility.maintain(visible: false, child: Text("\n", style: style)),
          text,
        ],
      );
    }

    return Padding(
      padding: const EdgeInsets.fromLTRB(12, 8, 12, 8),
      child: TutorialAnchor(
        id: settingsCategoryAnchor(SettingsCategory.profile),
        radius: Corners.composer,
        child: Material(
          color: selected
              ? colours.secondaryContainer
              : colours.surfaceContainerHigh,
          borderRadius: BorderRadius.circular(Corners.composer),
          clipBehavior: Clip.antiAlias,
          child: InkWell(
            onTap: onTap,
            child: Padding(
              padding: const EdgeInsets.all(12),
              child: Row(
                children: [
                  const ProfileFigure(size: 56),
                  const SizedBox(width: 12),
                  Expanded(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        line(summary.name, theme.textTheme.titleMedium!),
                        line(summary.age, small),
                        line(summary.religion, small),
                        line(summary.profession, small, lines: 2),
                      ],
                    ),
                  ),
                ],
              ),
            ),
          ),
        ),
      ),
    );
  }
}

/// A generic person, drawn rather than an icon so it scales with the card.
class ProfileFigure extends StatelessWidget {
  const ProfileFigure({super.key, required this.size});

  final double size;

  @override
  Widget build(BuildContext context) {
    final colours = Theme.of(context).colorScheme;
    return CustomPaint(
      size: Size.square(size),
      painter: _FigurePainter(
        background: colours.primaryContainer,
        figure: colours.onPrimaryContainer,
      ),
    );
  }
}

class _FigurePainter extends CustomPainter {
  const _FigurePainter({required this.background, required this.figure});

  final Color background;
  final Color figure;

  @override
  void paint(Canvas canvas, Size size) {
    final r = size.width / 2;
    final centre = Offset(r, r);
    canvas
      ..save()
      ..clipPath(Path()..addOval(Rect.fromCircle(center: centre, radius: r)))
      ..drawCircle(centre, r, Paint()..color = background);
    final paint = Paint()..color = figure;
    canvas
      ..drawCircle(Offset(r, r * 0.78), r * 0.36, paint)
      ..drawOval(
        Rect.fromCenter(
          center: Offset(r, r * 1.85),
          width: r * 1.5,
          height: r * 1.3,
        ),
        paint,
      )
      ..restore();
  }

  @override
  bool shouldRepaint(_FigurePainter old) =>
      old.background != background || old.figure != figure;
}
