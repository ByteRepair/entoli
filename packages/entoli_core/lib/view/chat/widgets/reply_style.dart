import "package:flutter/material.dart";
import "package:flutter_markdown_plus/flutter_markdown_plus.dart";

import "code_block.dart";

/// How a reply's markdown is set. `MarkdownStyleSheet.fromTheme` is the
/// starting point and most of what it answers is right; what is overridden
/// here is the handful of places where its defaults were written for a
/// document rather than for a chat, or read a Material 2 field that M3 leaves
/// null.
///
/// It is a function of the theme alone, which is what lets it live away from
/// the widget that draws with it — and the widget rebuilds it in
/// `didChangeDependencies`, so a palette change reaches it.
MarkdownStyleSheet replyStyleSheet(ThemeData theme) {
  final base = MarkdownStyleSheet.fromTheme(theme);
  // Not nullable, and provably so: `fromTheme` above asserts this is set, and
  // force-unwraps it either way in a release build where the assert is gone.
  final body = theme.textTheme.bodyMedium!;

  // Given to every element that is prose rather than to `p` alone: that is as
  // true of a list as of a paragraph. `fromTheme` hands all four plain
  // `bodyMedium`.
  final prose = replyProseStyle(theme);

  // Headings are a chat's, not a document's. `fromTheme` reaches for the
  // display scale — `headlineSmall` for h1, and `bodyLarge` for h4 down, which
  // is body size with no weight on it, so the last three levels did not read
  // as headings at all. These step down to the body and stop.
  TextStyle heading(double size, [FontWeight weight = FontWeight.w600]) =>
      body.copyWith(fontSize: size, fontWeight: weight, height: 1.3);
  final flat = heading(body.fontSize!);

  // A heading needs air above it and not below: the paragraph it introduces
  // belongs to it. `fromTheme` gives every level `EdgeInsets.zero`, so a
  // heading sat against the paragraph before it.
  const above = EdgeInsets.only(top: 12);

  return base.copyWith(
    p: prose,
    listBullet: prose,
    // A quote is someone else's words, so it reads a tone quieter than the
    // reply around it.
    blockquote: prose.copyWith(color: theme.colorScheme.onSurfaceVariant),
    tableBody: prose,
    a: prose.copyWith(
      color: theme.colorScheme.primary,
      decoration: TextDecoration.underline,
      decorationColor: theme.colorScheme.primary,
    ),
    code: inlineCodeStyle(theme),
    // `fromTheme` paints this in `cardColor`, which M3 defaults to
    // `colorScheme.surface` — the colour of the page the block is drawn on. It
    // is the one thing the sheet still decides about a `pre`, since the builder
    // draws everything inside the wrapper this decorates.
    codeblockDecoration: codeBlockDecoration(theme),
    h1: heading(21, FontWeight.w700),
    h2: heading(18, FontWeight.w700),
    h3: heading(16),
    h4: flat,
    h5: flat,
    h6: flat,
    h1Padding: above,
    h2Padding: above,
    h3Padding: above,
    h4Padding: above,
    h5Padding: above,
    h6Padding: above,
    // A bar and nothing else. `fromTheme` fills the quote and rounds it, and
    // the box shrinks to its own text: a slab of a different width per quote,
    // the bar cut off at the rounded corners, and a nested quote a box inside
    // a box. The bar alone says "quoted" at any width and any depth.
    blockquoteDecoration: BoxDecoration(
      border: Border(
        left: BorderSide(color: theme.colorScheme.outlineVariant, width: 3),
      ),
    ),
    blockquotePadding: const EdgeInsets.fromLTRB(14, 2, 0, 2),
    // Five pixels of `dividerColor` is a slab across the reply. A rule is a
    // rule — and `dividerColor` is `outline` in M3, a tone heavier than the
    // hairline this wants.
    horizontalRuleDecoration: BoxDecoration(
      border: Border(top: BorderSide(color: theme.colorScheme.outlineVariant)),
    ),
    tableBorder: TableBorder.all(color: theme.colorScheme.outlineVariant),
    // Sixteen either side is a table of two columns running off the width the
    // conversation is read in.
    tableCellsPadding: const EdgeInsets.symmetric(horizontal: 10, vertical: 6),
  );
}

/// A message's prose. Looser than Material's 1.43: a reply is read as prose in
/// a column, where the line to find is the next one down. `bodyMedium` is
/// never null: `ThemeData` fills its whole text theme from `Typography`.
TextStyle replyProseStyle(ThemeData theme) =>
    theme.textTheme.bodyMedium!.copyWith(height: 1.5);
