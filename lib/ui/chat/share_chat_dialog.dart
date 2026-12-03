import "package:flutter/material.dart";
import "package:flutter/services.dart";
import "package:flutter_riverpod/flutter_riverpod.dart";
import "package:entoli_core/model/formatting.dart" show formatSize;
import "package:entoli_core/model/log.dart";
import "package:entoli_core/model/chat_share.dart";
import "package:entoli_core/model/models.dart";
import "package:entoli_core/transcript/storage.dart" show fileSystemProvider;
import "package:entoli_core/view/widgets/dialogs.dart"
    show copyToClipboard, say;

import "../../app/chat_shares.dart";
import "../../app/share_choices.dart";
import "../../app/share_targets.dart";
import "../../providers.dart" show backupHandoffProvider, shareSheetProvider;
import "../widgets/palette_dialog.dart";
import "../widgets/search_field.dart";

/// Share on a chat: which of its files go with it, as a link or a file, then
/// the system's share sheet with the link or a save for the file. Framed as
/// the project palette is.
Future<void> showShareChat(
  BuildContext context,
  ChatState chat, {
  Rect? origin,
}) async {
  final result = await showPaletteDialog<ShareResult>(
    context,
    (compact) => ShareChatDialog(chat: chat, compact: compact),
  );
  if (result == null || !context.mounted) return;
  switch (result) {
    case SharedLink(:final link):
      await _shareLink(context, link, origin: origin);
    case SharedFile():
      await _saveFile(context, result);
  }
}

/// The share sheet where the platform has one, and the clipboard where it
/// has none or the sheet did not open.
Future<void> _shareLink(
  BuildContext context,
  String link, {
  Rect? origin,
}) async {
  final sheet = ProviderScope.containerOf(
    context,
    listen: false,
  ).read(shareSheetProvider);
  try {
    if (await sheet.shareLink(Uri.parse(link), origin: origin)) return;
  } catch (e) {
    logFailure("share", "the share sheet did not open", e);
  }
  if (context.mounted) {
    await copyToClipboard(context, link, said: "Share link copied");
  }
}

/// A save dialog where the platform has one, the share sheet where it has
/// not: the backup's route out.
Future<void> _saveFile(BuildContext context, SharedFile file) async {
  final container = ProviderScope.containerOf(context, listen: false);
  final fs = container.read(fileSystemProvider);
  try {
    final saved = await container
        .read(backupHandoffProvider)
        .save(
          file.name,
          (path) => fs.file(path).writeAsBytes(file.bytes),
          types: chatFileTypes,
        );
    if (saved && context.mounted) say(context, "Exported ${file.name}");
  } catch (e) {
    logFailure("share", "exporting a chat failed", e);
    if (context.mounted) say(context, "Could not export this chat: $e");
  }
}

/// The dialog's choices, and what it pops with: a [ShareResult].
class ShareChatDialog extends ConsumerStatefulWidget {
  const ShareChatDialog({super.key, required this.chat, this.compact = false});

  final ChatState chat;
  final bool compact;

  @override
  ConsumerState<ShareChatDialog> createState() => _ShareChatDialogState();
}

/// One entry of the list: a line, or what parts the sections.
sealed class _Item {
  const _Item();
}

final class _Divider extends _Item {
  const _Divider();
}

final class _Heading extends _Item {
  const _Heading(this.text);

  final String text;
}

/// One line of the list, the one the arrow keys move between: a file, or
/// the line ticking every chat attachment at once.
sealed class _Line extends _Item {
  const _Line();
}

final class _Row extends _Line {
  const _Row(this.row);

  final ShareRow row;
}

final class _AllAttachmentsLine extends _Line {
  const _AllAttachmentsLine();
}

class _ShareChatDialogState extends ConsumerState<ShareChatDialog>
    with SingleTickerProviderStateMixin {
  final _search = TextEditingController();
  late final _choices = ShareChoices(ref.read(chatSharesProvider), widget.chat);
  late final _tabs = TabController(length: ShareTarget.all.length, vsync: this);

  /// Whether the tab is settled: by the user, or once the conversation is
  /// measured, on File where it alone is too long for a link.
  bool _tabChosen = false;

  bool _attachmentsOpen = false;
  int _active = 0;
  bool _packing = false;
  String? _error;

  ShareTarget get _target => ShareTarget.all[_tabs.index];

  @override
  void initState() {
    super.initState();
    _search.addListener(() => setState(() => _active = 0));
    _choices.addListener(_changed);
    _tabs.addListener(() {
      _tabChosen = true;
      _choices.exact = _target.exact;
      setState(() => _error = null);
    });
    _choices.load();
  }

  void _changed() {
    if (!_tabChosen && _choices.loaded) {
      _tabChosen = true;
      if (_choices.linkPossible == false) {
        _tabs.index = ShareTarget.all.indexWhere((t) => t is FileTarget);
      }
    }
    setState(() {});
  }

  @override
  void dispose() {
    _search.dispose();
    _tabs.dispose();
    _choices.dispose();
    super.dispose();
  }

  String get _query => _search.text.trim().toLowerCase();

  List<ShareRow> _matching(ShareSection section) => _choices
      .rowsIn(section)
      .where((r) => _query.isEmpty || r.label.toLowerCase().contains(_query))
      .toList();

  /// What the list draws, in order, and the lines among it. A search opens
  /// the attachments to show which of them match; a divider parts them from
  /// the rest.
  (List<_Item>, List<_Line>) get _entries {
    final items = <_Item>[];
    final lines = <_Line>[];
    for (final section in ShareSection.values) {
      final rows = _matching(section).map(_Row.new).toList();
      if (rows.isEmpty) continue;
      if (section == ShareSection.attachments) {
        items.add(const _AllAttachmentsLine());
        lines.add(const _AllAttachmentsLine());
        if (!_attachmentsOpen && _query.isEmpty) continue;
      } else {
        if (lines.firstOrNull is _AllAttachmentsLine &&
            !items.any((i) => i is _Heading)) {
          items.add(const _Divider());
        }
        items.add(
          _Heading(
            section == ShareSection.artifacts ? "Artifacts" : "Workspace",
          ),
        );
      }
      items.addAll(rows);
      lines.addAll(rows);
    }
    return (items, lines);
  }

  void _toggleLine(_Line line) => switch (line) {
    _Row(:final row) => _choices.toggle(row),
    _AllAttachmentsLine() => _choices.toggleAttachments(),
  };

  Future<void> _share() async {
    final target = _target;
    if (_packing || !target.ready(_choices)) return;
    setState(() {
      _packing = true;
      _error = null;
    });
    final ShareResult? result;
    try {
      result = await target.make(_choices);
    } catch (e) {
      logFailure("share", "packing a chat failed", e);
      if (mounted) {
        setState(() => _packing = false);
        say(context, "Could not share this chat: $e");
      }
      return;
    }
    if (!mounted) return;
    if (result == null) {
      // The measure said it fits; a file that grew since says otherwise.
      setState(() {
        _packing = false;
        _error = "The files changed while picking them. Try again.";
      });
      return;
    }
    Navigator.of(context).pop(result);
  }

  void _move(int by) {
    final count = _entries.$2.length;
    if (count == 0) return;
    setState(() => _active = (_active + by).clamp(0, count - 1));
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final choices = _choices;
    final target = _target;
    final (items, lines) = _entries;
    final active = lines.isEmpty ? 0 : _active.clamp(0, lines.length - 1);
    final activeLine = lines.elementAtOrNull(active);
    final leftOut = target.leftOut(choices);
    final ready = target.ready(choices) && !_packing;
    final error = theme.colorScheme.error;

    /// What a line looks like left out: everything in it red.
    TextStyle? redIfOut(ShareSection section, bool ticked, TextStyle? style) =>
        ticked && leftOut.contains(section)
        ? (style ?? const TextStyle()).copyWith(color: error)
        : style;

    Widget fileLine(ShareRow r, {required bool selected}) {
      final ticked = choices.isPicked(r);
      return CheckboxListTile(
        dense: true,
        value: ticked,
        onChanged: _packing ? null : (_) => choices.toggle(r),
        selected: selected,
        controlAffinity: ListTileControlAffinity.leading,
        contentPadding: r.section == ShareSection.attachments
            ? const EdgeInsets.only(left: 40, right: 16)
            : null,
        title: Text(
          r.label,
          overflow: TextOverflow.ellipsis,
          style: redIfOut(r.section, ticked, null),
        ),
        secondary: Text(
          r.file.suggested
              ? formatSize(r.file.size)
              : r.file.folder
              ? "Secret or build folder"
              : "Secret or build file",
          style: redIfOut(r.section, ticked, theme.textTheme.bodySmall),
        ),
      );
    }

    Widget allAttachmentsLine({required bool selected}) {
      final all = choices.rowsIn(ShareSection.attachments);
      final ticked = choices.attachmentsTicked;
      final size = all.fold(0, (sum, r) => sum + r.file.size);
      return CheckboxListTile(
        dense: true,
        tristate: true,
        value: ticked,
        onChanged: _packing ? null : (_) => choices.toggleAttachments(),
        selected: selected,
        controlAffinity: ListTileControlAffinity.leading,
        title: Text(
          "Chat Attachments",
          style: redIfOut(
            ShareSection.attachments,
            ticked ?? true,
            theme.textTheme.titleSmall,
          ),
        ),
        subtitle: Text(
          "${all.length} ${all.length == 1 ? "file" : "files"}, "
          "${formatSize(size)}",
          style: redIfOut(
            ShareSection.attachments,
            ticked ?? true,
            theme.textTheme.bodySmall,
          ),
        ),
        secondary: IconButton(
          tooltip: _attachmentsOpen ? "Hide attachments" : "Show attachments",
          icon: Icon(_attachmentsOpen ? Icons.expand_less : Icons.expand_more),
          onPressed: () => setState(() => _attachmentsOpen = !_attachmentsOpen),
        ),
      );
    }

    Widget heading(String text) => Padding(
      padding: const EdgeInsets.fromLTRB(16, 12, 16, 4),
      child: Text(text, style: theme.textTheme.labelLarge),
    );

    Widget item(_Item item) => switch (item) {
      _Divider() => const Divider(height: 24),
      _Heading(:final text) => heading(text),
      _Row(:final row) => fileLine(row, selected: identical(item, activeLine)),
      _AllAttachmentsLine() => allAttachmentsLine(
        selected: identical(item, activeLine),
      ),
    };
    final noMatch =
        (choices.rows?.values.any((r) => r.isNotEmpty) ?? false) &&
        lines.isEmpty;

    final problem = _error ?? choices.error;
    final ShareStatus status = problem != null
        ? (text: problem, alarming: true)
        : target.status(choices);

    return CallbackShortcuts(
      bindings: {
        const SingleActivator(LogicalKeyboardKey.arrowDown): () => _move(1),
        const SingleActivator(LogicalKeyboardKey.arrowUp): () => _move(-1),
        const SingleActivator(LogicalKeyboardKey.space, control: true): () {
          if (activeLine != null) _toggleLine(activeLine);
        },
      },
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Row(
            children: [
              if (widget.compact)
                IconButton(
                  icon: const Icon(Icons.arrow_back),
                  tooltip: "Close",
                  onPressed: () => Navigator.of(context).pop(),
                ),
              Expanded(
                child: TabBar(
                  controller: _tabs,
                  tabs: [for (final t in ShareTarget.all) Tab(text: t.tab)],
                ),
              ),
            ],
          ),
          Padding(
            padding: const EdgeInsets.all(12),
            child: SearchField(
              controller: _search,
              hint: "Search files to share",
              padding: EdgeInsets.zero,
              autofocus: true,
              textInputAction: TextInputAction.go,
              onSubmitted: (_) {
                if (ready) _share();
              },
            ),
          ),
          const Divider(height: 1),
          Expanded(
            child: !choices.loaded
                ? const Center(child: CircularProgressIndicator())
                : ListView.builder(
                    itemCount: items.length + (noMatch ? 2 : 1),
                    itemBuilder: (context, i) => i == 0
                        ? Padding(
                            padding: const EdgeInsets.fromLTRB(16, 12, 16, 0),
                            child: Text(
                              target.intro,
                              style: theme.textTheme.bodySmall,
                            ),
                          )
                        : i <= items.length
                        ? item(items[i - 1])
                        : const Padding(
                            padding: EdgeInsets.all(24),
                            child: Center(child: Text("No file matches")),
                          ),
                  ),
          ),
          const Divider(height: 1),
          Padding(
            padding: const EdgeInsets.all(12),
            child: Row(
              children: [
                Expanded(
                  child: Text(
                    status.text,
                    style: theme.textTheme.bodySmall?.copyWith(
                      color: status.alarming ? error : null,
                    ),
                  ),
                ),
                const SizedBox(width: 12),
                FilledButton.icon(
                  onPressed: ready ? _share : null,
                  icon: _packing
                      ? const SizedBox.square(
                          dimension: 16,
                          child: CircularProgressIndicator(strokeWidth: 2),
                        )
                      : const Icon(Icons.ios_share),
                  label: const Text("Share"),
                ),
              ],
            ),
          ),
        ],
      ),
    );
  }
}
