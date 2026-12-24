/// The ways a [CopiedDocument] is written out: HTML for a target that keeps
/// formatting, markdown for one that takes plain text, so what lands there
/// is the reply as it was written rather than words with the rest gone.
library;

import "dart:math" as math;

import "package:flutter/rendering.dart" show RenderObject;

import "../rich_clipboard.dart";
import "../../transcript/copy.dart" show formulaHtml, replyClipboard;
import "../../model/html_writer.dart" show HtmlWriter;
import "../../model/math_syntax.dart" show displayMathStyle;
import "../../model/quote.dart" show blockquoted;
import "copied_document.dart";
import "selectable_formula.dart" show formulaPicturesUnder;

abstract interface class CopyFormat {
  String write(CopiedDocument document);
}

/// What a copy puts on the clipboard: both formats of one [document], its
/// formulas drawn for the formatted half.
Future<ClipboardContent> clipboardContentOf(CopiedDocument document) async =>
    ClipboardContent(
      plain: plainCopyFormatFor(document).write(document),
      html: htmlClipboardDocument(
        const HtmlCopyFormat().write(await document.drawn()),
      ),
    );

/// The plain half alone, for Copy Text: the words with no formatting and no
/// HTML beside them.
ClipboardContent plainClipboardContentOf(CopiedDocument document) =>
    ClipboardContent(plain: const PlainTextCopyFormat().write(document));

/// The format a selection's plain half takes: markdown as near to how it was
/// written as what was selected allows, or the words alone when the selection
/// is [CopiedDocument.confined] to one formatted construct.
CopyFormat plainCopyFormatFor(CopiedDocument document) => document.confined
    ? const PlainTextCopyFormat()
    : const MarkdownCopyFormat();

/// What the copy button puts on the clipboard: the whole of [markdown],
/// formatted, each formula pasting as the picture [drawn] has of it — the
/// one a selection's copy pastes too.
Future<ClipboardContent> replyContentOf(
  String markdown,
  RenderObject? drawn,
) async => replyClipboard(markdown, {
  for (final MapEntry(:key, :value) in (await formulaPicturesUnder(
    drawn,
  )).entries)
    key: value.pasted,
});

/// An HTML fragment, blocks grouped back into the lists, tables and quotes
/// they were drawn in. Styles are inline, since a word processor reads no
/// stylesheet, and a formula is its picture — no word processor can typeset
/// TeX — or its TeX where it could not be drawn.
class HtmlCopyFormat implements CopyFormat {
  const HtmlCopyFormat();

  @override
  String write(CopiedDocument document) =>
      _HtmlCopiedDocument().write(document);
}

/// One document's pass through [HtmlWriter]: the state is which list, table
/// row and quote the blocks are still inside.
class _HtmlCopiedDocument {
  final _out = HtmlWriter();
  String? _list;
  var _table = false;
  var _quote = false;

  String write(CopiedDocument document) {
    for (final block in document.blocks) {
      if (block.quoted != _quote) {
        _closeList();
        _closeTable();
        if (_quote) {
          _out.closeTag("blockquote");
        } else {
          _out.openTag("blockquote");
        }
        _quote = block.quoted;
      }
      // Closed before this block is written, or it lands inside them.
      if (block.kind != BlockKind.listItem) _closeList();
      if (!block.isCell) _closeTable();
      switch (block.kind) {
        case BlockKind.cell || BlockKind.headerCell:
          if (!_table) {
            _out.openTag("table");
            _out.openTag("tr");
          } else if (!block.sameRow) {
            _out.closeTag("tr");
            _out.openTag("tr");
          }
          _table = true;
          final tag = block.kind == BlockKind.headerCell ? "th" : "td";
          _tagged(tag, block);
        case BlockKind.listItem:
          final tag = block.ordered ? "ol" : "ul";
          if (_list != tag) {
            _closeList();
            if (block.ordered && block.number != 1) {
              _out.openTag(tag, attributes: {"start": "${block.number}"});
            } else {
              _out.openTag(tag);
            }
            _list = tag;
          }
          _tagged("li", block);
        case BlockKind.heading:
          _tagged("h${block.level}", block);
        case BlockKind.code:
          _tagged("pre", block);
        case BlockKind.paragraph:
          final display = block.inlines.any(
            (inline) => inline is CopiedFormula && inline.display,
          );
          _tagged("p", block, style: display ? displayMathStyle : null);
      }
    }
    _closeList();
    _closeTable();
    if (_quote) _out.closeTag("blockquote");
    return _out.toString();
  }

  void _tagged(String tag, CopiedBlock block, {String? style}) {
    _out.openTag(tag, style: style);
    _writeInlines(block);
    _out.closeTag(tag);
  }

  void _closeList() {
    final list = _list;
    if (list == null) return;
    _out.closeTag(list);
    _list = null;
  }

  void _closeTable() {
    if (!_table) return;
    _out.closeTag("tr");
    _out.closeTag("table");
    _table = false;
  }

  void _writeInlines(CopiedBlock block) {
    final code = block.kind == BlockKind.code;
    for (final inline in block.inlines) {
      switch (inline) {
        case CopiedFormula(:final written, :final picture):
          _out.raw(formulaHtml(written, picture?.pasted));
        case CopiedText(:final text, :final marks, :final href):
          final tags = [
            if (marks.contains(TextMark.code)) "code",
            if (marks.contains(TextMark.bold)) "b",
            if (marks.contains(TextMark.italic)) "i",
            if (marks.contains(TextMark.strike)) "s",
          ];
          if (href != null) _out.openTag("a", attributes: {"href": href});
          for (final tag in tags) {
            _out.openTag(tag);
          }
          // Line breaks are kept by a `pre` and are `br` anywhere else.
          _out.text(text, breaks: !code);
          for (final tag in tags.reversed) {
            _out.closeTag(tag);
          }
          if (href != null) _out.closeTag("a");
      }
    }
  }
}

/// Markdown, as near to how the reply was written as what was selected
/// allows: the blocks' own syntax and the runs', with every formula the TeX
/// it was written as. Which selections take it rather than plain words is
/// [plainCopyFormatFor]'s to decide.
class MarkdownCopyFormat implements CopyFormat {
  const MarkdownCopyFormat();

  @override
  String write(CopiedDocument document) =>
      _MarkdownCopiedDocument().write(document);
}

/// The words alone: every block's text and every formula's TeX, with no
/// marks, links, block syntax or table pipes. Blocks are a line apart and a
/// table's cells a tab apart.
class PlainTextCopyFormat implements CopyFormat {
  const PlainTextCopyFormat();

  @override
  String write(CopiedDocument document) {
    final out = StringBuffer();
    for (final (i, block) in document.blocks.indexed) {
      if (i > 0) out.write(block.isCell && block.sameRow ? "\t" : "\n");
      out.write(block.text);
    }
    return out.toString();
  }
}

/// One document's pass through markdown, holding the table rows and the block
/// before it until the next one says how to part them.
class _MarkdownCopiedDocument {
  final _out = StringBuffer();
  final _rows = <({bool header, List<String> cells})>[];
  CopiedBlock? _previous;

  String write(CopiedDocument document) {
    for (final block in document.blocks) {
      if (block.isCell) {
        if (_rows.isEmpty) _separate(block);
        if (_rows.isEmpty || !block.sameRow) {
          _rows.add((header: block.kind == BlockKind.headerCell, cells: []));
        }
        _rows.last.cells.add(_inlines(block).replaceAll("|", r"\|"));
        _previous = block;
        continue;
      }
      _flushTable();
      _separate(block);
      _append(_block(block), quoted: block.quoted);
      _previous = block;
    }
    _flushTable();
    return _out.toString();
  }

  void _flushTable() {
    if (_rows.isEmpty) return;
    final lines = <String>[];
    for (final (i, row) in _rows.indexed) {
      lines.add("| ${row.cells.join(" | ")} |");
      if (i == 0 && row.header) {
        lines.add("|${List.filled(row.cells.length, "---").join("|")}|");
      }
    }
    _append(lines.join("\n"), quoted: _previous!.quoted);
    _rows.clear();
  }

  /// Items of one list are a line apart; anything else a blank line, which
  /// inside a quote is a quote mark on its own.
  void _separate(CopiedBlock next) {
    final before = _previous;
    if (before == null) return;
    final sameList =
        before.kind == BlockKind.listItem &&
        next.kind == BlockKind.listItem &&
        before.ordered == next.ordered;
    if (sameList) {
      _out.write("\n");
    } else {
      _out.write(before.quoted && next.quoted ? "\n>\n" : "\n\n");
    }
  }

  void _append(String text, {required bool quoted}) {
    if (!quoted) return _out.write(text);
    _out.write(blockquoted(text));
  }

  static String _block(CopiedBlock block) => switch (block.kind) {
    BlockKind.heading => "${"#" * block.level} ${_inlines(block)}",
    BlockKind.listItem =>
      "${block.ordered ? "${block.number}." : "-"} ${_inlines(block)}",
    BlockKind.code => _fenced(block.text, block.language),
    _ => _inlines(block),
  };

  /// A fence longer than any run of backticks inside, so the code cannot
  /// close it.
  static String _fenced(String code, String? language) {
    final longest = _longestBackticks(code);
    final fence = "`" * (longest < 3 ? 3 : longest + 1);
    return "$fence${language ?? ""}\n$code\n$fence";
  }

  static String _inlines(CopiedBlock block) =>
      block.inlines.map(_inline).join();

  static String _inline(CopiedInline inline) => switch (inline) {
    CopiedFormula(:final written) => written,
    CopiedText(:final text, :final marks, :final href) => _run(
      text,
      marks,
      href,
    ),
  };

  /// [text] in its marks, the whitespace at either end kept outside them:
  /// `** bold**` is no emphasis.
  static String _run(String text, Set<TextMark> marks, String? href) {
    if (marks.isEmpty && href == null) return text;
    final lead = RegExp(r"^\s*").firstMatch(text)![0]!;
    final trail = RegExp(r"\s*$").firstMatch(text.substring(lead.length))![0]!;
    var inner = text.substring(lead.length, text.length - trail.length);
    if (inner.isEmpty) return text;
    if (marks.contains(TextMark.code)) inner = _codeSpan(inner);
    if (marks.contains(TextMark.strike)) inner = "~~$inner~~";
    if (marks.contains(TextMark.italic)) inner = "*$inner*";
    if (marks.contains(TextMark.bold)) inner = "**$inner**";
    if (href != null) inner = "[$inner]($href)";
    return "$lead$inner$trail";
  }

  static String _codeSpan(String code) {
    final ticks = "`" * (_longestBackticks(code) + 1);
    final pad = code.startsWith("`") || code.endsWith("`") ? " " : "";
    return "$ticks$pad$code$pad$ticks";
  }

  static int _longestBackticks(String text) => RegExp("`+")
      .allMatches(text)
      .fold(0, (most, run) => math.max(most, run.end - run.start));
}
