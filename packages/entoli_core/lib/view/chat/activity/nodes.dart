import "package:flutter/material.dart";

import "../../../model/l10n/phrases.dart";
import "../../edition.dart" show Corners;
import "../../../transcript/activity.dart";
import "../../fonts.dart";
import "../../translation.dart";
import "../widgets/plan_view.dart" show PlanTaskList;
import "glyphs.dart";
import "label.dart";

/// A [LabelNode]: the one line, and while a thought is being written its
/// last lines streaming under it.
class LabelNodeView extends StatelessWidget {
  const LabelNodeView(this.node, {super.key, required this.onTap});

  final LabelNode node;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final label = ActivityLabel(
      icon: iconOf(node.shownGlyph),
      text: node.text,
      isError: node.isError,
      iconWidget: node.busy ? labelSpinner(context) : null,
      onTap: onTap,
    );
    final tail = node.tail;
    if (tail == null) return label;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      mainAxisSize: MainAxisSize.min,
      children: [
        label,
        _ThoughtTail(text: tail, onTap: onTap),
      ],
    );
  }
}

/// The last few lines of a thought being written, faded at the top so it
/// reads as the end of something longer. The detail has the whole of it.
class _ThoughtTail extends StatelessWidget {
  const _ThoughtTail({required this.text, required this.onTap});

  final String text;
  final VoidCallback onTap;

  static const _lines = 4;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final style = theme.textTheme.bodySmall?.copyWith(
      color: theme.colorScheme.onSurfaceVariant,
      fontStyle: FontStyle.italic,
    );
    final lineHeight = (style?.fontSize ?? 12) * (style?.height ?? 1.4);
    return GestureDetector(
      onTap: onTap,
      behavior: HitTestBehavior.opaque,
      child: Padding(
        padding: const EdgeInsets.fromLTRB(
          labelPadX + labelIcon + labelGap,
          0,
          labelPadX,
          6,
        ),
        child: ShaderMask(
          shaderCallback: (bounds) => const LinearGradient(
            begin: Alignment.topCenter,
            end: Alignment.bottomCenter,
            colors: [Colors.transparent, Colors.black],
            stops: [0, 0.45],
          ).createShader(bounds),
          blendMode: BlendMode.dstIn,
          child: SizedBox(
            height: lineHeight * _lines,
            width: double.infinity,
            // Reversed so the newest line is the one held in view.
            child: SingleChildScrollView(
              reverse: true,
              physics: const NeverScrollableScrollPhysics(),
              child: Text(text, style: style),
            ),
          ),
        ),
      ),
    );
  }
}

/// A [DiffNode]: the lines a small change took out, in red, and put in, in
/// green.
class DiffNodeView extends StatelessWidget {
  const DiffNodeView(this.node, {super.key, required this.onTap});

  final DiffNode node;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final red = theme.colorScheme.error;
    final green = theme.brightness == Brightness.dark
        ? const Color(0xFF3FB950)
        : const Color(0xFF1A7F37);
    TextStyle mono(Color colour) =>
        TextStyle(fontFamily: monoFamily, fontSize: 12.5, color: colour);
    return Align(
      alignment: Alignment.centerLeft,
      child: TextButton(
        onPressed: onTap,
        style: labelStyle(theme.colorScheme.onSurfaceVariant, labelText(theme)),
        child: SingleChildScrollView(
          scrollDirection: Axis.horizontal,
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Row(
                children: [
                  const Icon(Icons.description_outlined, size: labelIcon),
                  const SizedBox(width: labelGap),
                  Text(node.title),
                ],
              ),
              const SizedBox(height: 4),
              for (final line in node.removed)
                Text("- $line", style: mono(red)),
              for (final line in node.added)
                Text("+ $line", style: mono(green)),
            ],
          ),
        ),
      ),
    );
  }
}

/// A [PlanNode]: the plan put to the user, every task, each opening to its
/// details.
class PlanNodeView extends StatelessWidget {
  const PlanNodeView(this.node, {super.key, required this.onTap});

  final PlanNode node;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final sections = node.sections;
    // The whole width of the reply's column, like the reply itself: task
    // details are prose, and a narrow card wrapped them into a ribbon.
    return Card.outlined(
      margin: const EdgeInsets.symmetric(vertical: 6),
      clipBehavior: Clip.antiAlias,
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          ListTile(
            leading: const Icon(Icons.checklist),
            title: Text(node.title, style: theme.textTheme.titleMedium),
            subtitle: Text(node.progress),
            trailing: sections == null
                ? null
                : IconButton(
                    tooltip: context.tr(ViewPhrase.openThePlan),
                    icon: const Icon(Icons.open_in_full),
                    onPressed: onTap,
                  ),
          ),
          if (sections != null) PlanTaskList(sections: sections),
        ],
      ),
    );
  }
}

/// An [OutputNode]: a card the user taps to open what the turn made.
class OutputNodeView extends StatelessWidget {
  const OutputNodeView(this.node, {super.key, required this.onTap});

  final OutputNode node;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final scheme = theme.colorScheme;
    final (icon, action, fill, ink) = switch (node.kind) {
      OutputKind.artifact => (
        Icons.insert_chart_outlined,
        Icons.open_in_new,
        scheme.primaryContainer,
        scheme.onPrimaryContainer,
      ),
      OutputKind.skill => (
        Icons.extension,
        Icons.install_desktop,
        scheme.secondaryContainer,
        scheme.onSecondaryContainer,
      ),
      OutputKind.integration => (
        Icons.hub_outlined,
        Icons.toggle_on_outlined,
        scheme.surfaceContainerHighest,
        scheme.onSurface,
      ),
    };
    final detail = node.detail;
    final outcome = node.outcome;
    // A spent card keeps its words and loses its colour: an outline, the ink
    // of anything disabled, and nothing to tap.
    final spent = node.isSpent;
    final background = spent ? scheme.surface : fill;
    final foreground = spent ? scheme.onSurfaceVariant : ink;
    return Align(
      alignment: Alignment.centerLeft,
      child: ConstrainedBox(
        constraints: const BoxConstraints(maxWidth: 420),
        child: Material(
          color: background,
          shape: RoundedRectangleBorder(
            borderRadius: BorderRadius.circular(Corners.card),
            side: spent
                ? BorderSide(color: scheme.outlineVariant)
                : BorderSide.none,
          ),
          clipBehavior: Clip.antiAlias,
          child: InkWell(
            onTap: spent ? null : onTap,
            child: Padding(
              padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 14),
              child: Row(
                children: [
                  Container(
                    width: 40,
                    height: 40,
                    decoration: BoxDecoration(
                      color: foreground.withValues(alpha: 0.12),
                      shape: BoxShape.circle,
                    ),
                    alignment: Alignment.center,
                    child: Icon(icon, size: 20, color: foreground),
                  ),
                  const SizedBox(width: 14),
                  Expanded(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        Text(
                          context.tr(node.kind.caption),
                          style: theme.textTheme.labelSmall?.copyWith(
                            color: foreground.withValues(alpha: 0.75),
                            letterSpacing: 0.5,
                            fontWeight: FontWeight.w600,
                          ),
                        ),
                        const SizedBox(height: 2),
                        Row(
                          children: [
                            Flexible(
                              child: Text(
                                node.label,
                                maxLines: 1,
                                overflow: TextOverflow.ellipsis,
                                style: theme.textTheme.titleSmall?.copyWith(
                                  color: foreground,
                                  fontWeight: FontWeight.w600,
                                ),
                              ),
                            ),
                            if (outcome != null) ...[
                              const SizedBox(width: 8),
                              Text(
                                outcome,
                                style: theme.textTheme.labelMedium?.copyWith(
                                  color: foreground,
                                ),
                              ),
                            ],
                          ],
                        ),
                        if (detail != null && detail.isNotEmpty)
                          Text(
                            detail,
                            maxLines: 2,
                            overflow: TextOverflow.ellipsis,
                            style: theme.textTheme.bodySmall?.copyWith(
                              color: foreground.withValues(alpha: 0.8),
                            ),
                          ),
                      ],
                    ),
                  ),
                  if (!spent) ...[
                    const SizedBox(width: 8),
                    Icon(
                      action,
                      size: 18,
                      color: foreground.withValues(alpha: 0.7),
                    ),
                  ],
                ],
              ),
            ),
          ),
        ),
      ),
    );
  }
}
