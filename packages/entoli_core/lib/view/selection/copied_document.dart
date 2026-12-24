/// What a selection copies, before it is anything in particular.
/// See "Selecting a reply, and copying it" in
/// `packages/entoli_core/lib/view/chat/selection.md`.
library;

import "dart:typed_data";

import "../../transcript/copy.dart" show PastedFormula;
import "../../model/rendered_outline.dart" show BlockKind;
export "../../model/rendered_outline.dart" show BlockKind;

class CopiedDocument {
  const CopiedDocument(this.blocks);

  final List<CopiedBlock> blocks;

  /// The selection lies wholly inside one formatted construct, so its markdown
  /// copy is the words rather than the syntax that made them formatted.
  bool get confined => blocks.length == 1 && _oneConstruct(blocks.single);

  /// Whether [block] is one formatted construct: a block that is not a plain
  /// paragraph, a quoted block, or a paragraph whose runs all share a mark or
  /// a link. A formula is inside whatever formatting surrounds it.
  static bool _oneConstruct(CopiedBlock block) {
    if (block.kind != BlockKind.paragraph || block.quoted) return true;
    final runs = block.inlines.whereType<CopiedText>().toList();
    if (runs.isEmpty) return false;
    final first = runs.first;
    final shared = {...first.marks};
    for (final run in runs.skip(1)) {
      shared.removeWhere((mark) => !run.marks.contains(mark));
    }
    return shared.isNotEmpty ||
        (first.href != null && runs.every((run) => run.href == first.href));
  }

  bool get isEmpty => blocks.every((block) => block.inlines.isEmpty);

  /// This document with every drawable formula drawn, all at once: what the
  /// formatted half pastes as a picture.
  Future<CopiedDocument> drawn() async {
    final pictures = {
      for (final block in blocks)
        for (final inline in block.inlines)
          if (inline case CopiedFormula(:final drawing?))
            inline: drawing.picture(),
    };
    final drawn = Map.fromIterables(
      pictures.keys,
      await Future.wait(pictures.values),
    );
    return CopiedDocument([
      for (final block in blocks)
        block.withInlines([
          for (final inline in block.inlines)
            switch (inline) {
              CopiedFormula() when drawn.containsKey(inline) => CopiedFormula(
                inline.written,
                display: inline.display,
                picture: drawn[inline],
              ),
              _ => inline,
            },
        ]),
    ]);
  }
}

class CopiedBlock {
  CopiedBlock(
    this.kind,
    this.inlines, {
    this.level = 0,
    this.ordered = false,
    this.number = 1,
    this.quoted = false,
    this.language,
    this.sameRow = false,
  });

  final BlockKind kind;
  final List<CopiedInline> inlines;

  final int level;

  /// A list item's list is numbered, and this item is [number] in it.
  final bool ordered;
  final int number;

  final bool quoted;

  final String? language;

  /// A cell on the rendered row of the cell before it.
  final bool sameRow;

  CopiedBlock withInlines(List<CopiedInline> inlines) => CopiedBlock(
    kind,
    inlines,
    level: level,
    ordered: ordered,
    number: number,
    quoted: quoted,
    language: language,
    sameRow: sameRow,
  );

  bool get isCell => kind == BlockKind.cell || kind == BlockKind.headerCell;

  /// The block's words, formulas as the TeX they were written as.
  String get text => inlines.map((inline) => inline.source).join();
}

sealed class CopiedInline {
  const CopiedInline();

  /// What it reads as written: a run's words, a formula's TeX.
  String get source;
}

final class CopiedText extends CopiedInline {
  const CopiedText(this.text, {this.marks = const {}, this.href});

  final String text;
  final Set<TextMark> marks;
  final String? href;

  @override
  String get source => text;
}

/// A formula, which is selected whole: a part of a drawn formula is no TeX.
final class CopiedFormula extends CopiedInline {
  const CopiedFormula(
    this.written, {
    this.display = false,
    this.drawing,
    this.picture,
  });

  /// The TeX as it was written, delimiters and all.
  final String written;

  /// On a line of its own rather than in a sentence.
  final bool display;

  /// What can draw it, where it was on screen.
  final FormulaDrawing? drawing;

  /// It drawn, once [CopiedDocument.drawn] has asked: what a target that
  /// keeps formatting pastes, since none of them can typeset TeX.
  final FormulaPicture? picture;

  @override
  String get source => written;
}

/// A formula on screen, able to draw itself again for a copy.
abstract interface class FormulaDrawing {
  /// Null where it cannot be drawn — gone from the screen since the copy.
  Future<FormulaPicture?> picture();
}

/// A formula drawn in black on nothing, at [width] by [height] logical
/// pixels — the size it was on screen.
class FormulaPicture {
  const FormulaPicture(this.png, {required this.width, required this.height});

  final Uint8List png;
  final double width;
  final double height;

  PastedFormula get pasted => (png: png, width: width, height: height);
}

/// What a run's style said, as the formats name it.
enum TextMark { code, bold, italic, strike }
