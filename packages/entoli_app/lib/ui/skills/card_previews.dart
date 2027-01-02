import "package:entoli_core/model/cards/card_preview.dart";
import "package:entoli_core/view/chat/cards/card_images.dart";
import "package:entoli_core/view/chat/cards/layout_card.dart";
import "package:entoli_core/view/translation.dart";
import "package:flutter/material.dart";

import "../../core/l10n/translation.dart";

/// A skill's cards drawn as a turn would show them, each under its name.
class CardPreviews extends StatelessWidget {
  const CardPreviews(this.previews, {super.key});

  final List<CardPreview> previews;

  @override
  Widget build(BuildContext context) => Column(
    crossAxisAlignment: CrossAxisAlignment.start,
    spacing: 16,
    children: [
      for (final preview in previews)
        _CardPreviewView(preview, key: ValueKey(preview.name)),
    ],
  );
}

class _CardPreviewView extends StatelessWidget {
  const _CardPreviewView(this.preview, {super.key});

  final CardPreview preview;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final caption = theme.textTheme.bodySmall?.copyWith(
      color: theme.colorScheme.onSurfaceVariant,
    );
    final card = drawLayout(
      preview.toolCard,
      images: SkillCardImages(preview.card.images),
    );
    final note = [
      preview.name,
      if (preview.sample) context.tr.library.placeholderData,
    ].join(" · ");
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      spacing: 6,
      children: [
        Text(note, style: caption),
        ?card,
        if (preview.problem case final problem?)
          Text(
            problem,
            style: caption?.copyWith(color: theme.colorScheme.error),
          ),
      ],
    );
  }
}
