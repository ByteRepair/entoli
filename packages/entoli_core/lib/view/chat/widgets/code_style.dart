import "package:flutter/material.dart";

import "../../edition.dart";
import "../../fonts.dart";

/// What both code styles below are built on, so the two can only differ in
/// what each of them adds. See `monoFamily` for why the face is bundled.
TextStyle _codeFont(ThemeData theme) => TextStyle(
  fontFamily: monoFamily,
  // Mono faces run wider than the prose beside them, so matching the body
  // size makes inline code look larger than the sentence holding it.
  fontSize: theme.textTheme.bodyMedium!.fontSize! * 0.85,
  color: theme.colorScheme.onSurface,
);

/// What inline `code` adds: a surface, so a word in a sentence reads as code.
///
/// A `backgroundColor` paints tight to the glyphs with no room either side,
/// where a builder returning a padded `WidgetSpan` would not wrap with the
/// sentence. **Translucent, not a surface colour**: a paragraph paints its
/// selection highlight first, so an opaque background hid the highlight on
/// inline code; [_inlineCodeTint] of the text colour lets it show through.
TextStyle inlineCodeStyle(ThemeData theme) => _codeFont(theme).copyWith(
  backgroundColor: theme.colorScheme.onSurface.withValues(
    alpha: _inlineCodeTint,
  ),
);

/// How much of the text colour inline code's background carries.
const _inlineCodeTint = 0.08;

/// What a block adds: room between the lines, because a block is read as lines
/// where an inline span is read as part of a sentence. Public because the
/// composer sets its field in it while a `!` command is being typed, so what is
/// about to run looks like what it is.
TextStyle codeBlockStyle(ThemeData theme) =>
    _codeFont(theme).copyWith(height: 1.45);

/// The surface a code block sits on, above the page behind it. It belongs to
/// the markdown style sheet rather than to the block: `pre` is wrapped in the
/// sheet's `codeblockDecoration` whether or not a builder drew inside it.
BoxDecoration codeBlockDecoration(ThemeData theme) => BoxDecoration(
  color: theme.colorScheme.surfaceContainer,
  borderRadius: BorderRadius.circular(Corners.control),
  border: Border.all(color: theme.colorScheme.outlineVariant),
);
