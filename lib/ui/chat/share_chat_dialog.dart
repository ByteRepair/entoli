import "package:entoli_core/model/l10n/phrases.dart";
import "package:flutter/material.dart";
import "package:flutter/services.dart";
import "package:flutter_riverpod/flutter_riverpod.dart";
import "package:entoli_core/model/formatting.dart" show formatSize;
import "package:entoli_core/model/log.dart";
import "package:entoli_core/model/chat_share.dart";
import "package:entoli_core/model/models.dart";
import "package:entoli_core/transcript/storage.dart" show fileSystemProvider;
import "package:entoli_core/transcript/translation.dart";
import "package:entoli_core/view/translation.dart";
import "package:entoli_core/view/widgets/dialogs.dart"
    show copyToClipboard, say;

import "../../app/chat_shares.dart";
import "../../app/share_choices.dart";
import "../../app/share_targets.dart";
import "../../core/l10n/phrases.dart";
import "../../providers.dart" show backupHandoffProvider, shareSheetProvider;
import "../widgets/palette_drawer.dart";
import "../widgets/search_field.dart";
import "../widgets/nothing.dart";

/// Share on a chat: which of its files go with it, as a link or a file, then
/// the system's share sheet with the link or a save for the file. Framed as
/// the project palette is.
Future<void> showShareChat(
  BuildContext context,
  ChatState chat, {
  Rect? origin,
}) async {
  final result = await openPalette<ShareResult>(
    context,
    ShareChatDialog(chat: chat),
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
    await copyToClipboard(
      context,
      link,
      said: context.tr(ChatPhrase.shareLinkCopied),
    );
  }
}

/// A save dialog where the platform has one, the share sheet where it has
/// not: the backup's route out.
Future<void> _saveFile(BuildContext context, SharedFile file) async {
  final container = ProviderScope.containerOf(context, listen: false);
  final fs = container.read(fileSystemProvider);
  final tr = context.tr;
  try {
    final saved = await container
        .read(backupHandoffProvider)
        .save(
          file.name,
          (path) => fs.file(path).writeAsBytes(file.bytes),
          types: chatFileTypes.named(tr(ModelPhrase.entoliChat)),
        );
    if (saved && context.mounted) {
      say(context, context.tr(ChatPhrase.exportedName, {"name": file.name}));
    }
  } catch (e) {
    logFailure("share", "exporting a chat failed", e);
    if (context.mounted) {
      say(context, context.tr(ChatPhrase.couldNotExportThisChat, {"error": e}));
    }
  }
}

/// The dialog's choices, and what it pops with: a [ShareResult].
class ShareChatDialog extends ConsumerStatefulWidget {
  const ShareChatDialog({super.key, required this.chat});

  final ChatState chat;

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

  final Phrase text;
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
  late final _choices = ShareChoices(
    ref.read(chatSharesProvider),
    widget.chat,
    ref.read(translationProvider),
  );
  late final _tabs = TabController(
    length: ShareTarget.values.length,
    vsync: this,
  );

  bool _attachmentsOpen = false;
  int _active = 0;
  bool _packing = false;
  String? _error;

  ShareTarget get _target => ShareTarget.values[_tabs.index];

  @override
  void initState() {
    super.initState();
    _search.addListener(() => setState(() => _active = 0));
    _choices.addListener(() => setState(() {}));
    _tabs.addListener(() {
      _choices.exact = _target.exact;
      setState(() => _error = null);
    });
    // On File where no link could hold even the conversation, unless the
    // user has picked a tab meanwhile.
    _choices.load().then((_) {
      if (mounted && _choices.linkPossible == false && _tabs.index == 0) {
        _tabs.index = ShareTarget.file.index;
      }
    });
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
        items.add(_Heading(section.heading));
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
        say(
          context,
          context.tr(ChatPhrase.couldNotShareThisChat, {"error": e}),
        );
      }
      return;
    }
    if (!mounted) return;
    if (result == null) {
      // The measure said it fits; a file that grew since says otherwise.
      setState(() {
        _packing = false;
        _error = context.tr(ChatPhrase.theFilesChangedWhilePicking);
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
    final target = _target;
    final (items, lines) = _entries;
    final active = lines.isEmpty ? 0 : _active.clamp(0, lines.length - 1);
    final activeLine = lines.elementAtOrNull(active);
    final leftOut = target.leftOut(_choices);
    final ready = target.ready(_choices) && !_packing;
    final error = theme.colorScheme.error;

    /// What a line looks like left out: everything in it red.
    TextStyle? redIfOut(ShareSection section, bool ticked, TextStyle? style) =>
        ticked && leftOut.contains(section)
        ? (style ?? const TextStyle()).copyWith(color: error)
        : style;

    Widget fileLine(ShareRow r, {required bool selected}) {
      final ticked = _choices.isPicked(r);
      return CheckboxListTile(
        dense: true,
        value: ticked,
        onChanged: _packing ? null : (_) => _choices.toggle(r),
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
              ? context.tr(ChatPhrase.secretOrBuildFolder)
              : context.tr(ChatPhrase.secretOrBuildFile),
          style: redIfOut(r.section, ticked, theme.textTheme.bodySmall),
        ),
      );
    }

    Widget allAttachmentsLine({required bool selected}) {
      final all = _choices.rowsIn(ShareSection.attachments);
      final ticked = _choices.attachmentsTicked;
      final size = all.fold(0, (sum, r) => sum + r.file.size);
      return CheckboxListTile(
        dense: true,
        tristate: true,
        value: ticked,
        onChanged: _packing ? null : (_) => _choices.toggleAttachments(),
        selected: selected,
        controlAffinity: ListTileControlAffinity.leading,
        title: Text(
          context.tr(ChatPhrase.chatAttachments),
          style: redIfOut(
            ShareSection.attachments,
            ticked ?? true,
            theme.textTheme.titleSmall,
          ),
        ),
        subtitle: Text(
          context.tr.count(
            all.length,
            ChatPhrase.nFileSize,
            ChatPhrase.nFilesSize,
            {"size": formatSize(size)},
          ),
          style: redIfOut(
            ShareSection.attachments,
            ticked ?? true,
            theme.textTheme.bodySmall,
          ),
        ),
        secondary: IconButton(
          tooltip: context.tr(
            _attachmentsOpen
                ? ChatPhrase.hideAttachments
                : ChatPhrase.showAttachments,
          ),
          icon: Icon(_attachmentsOpen ? Icons.expand_less : Icons.expand_more),
          onPressed: () => setState(() => _attachmentsOpen = !_attachmentsOpen),
        ),
      );
    }

    Widget heading(Phrase text) => Padding(
      padding: const EdgeInsets.fromLTRB(16, 12, 16, 4),
      child: Text(context.tr(text), style: theme.textTheme.labelLarge),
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
        lines.isEmpty &&
        ShareSection.values.any((s) => _choices.rowsIn(s).isNotEmpty);

    final problem = _error ?? _choices.error;
    final ShareStatus status = problem != null
        ? (text: problem, alarming: true)
        : target.status(_choices, context.tr);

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
              const PaletteBack(),
              Expanded(
                child: TabBar(
                  controller: _tabs,
                  tabs: [
                    for (final t in ShareTarget.values)
                      Tab(text: context.tr(t.tab)),
                  ],
                ),
              ),
            ],
          ),
          Padding(
            padding: const EdgeInsets.all(12),
            child: SearchField(
              controller: _search,
              hint: context.tr(ChatPhrase.searchFilesToShare),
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
            child: !_choices.loaded
                ? const Center(child: CircularProgressIndicator())
                : ListView.builder(
                    itemCount: items.length + (noMatch ? 2 : 1),
                    itemBuilder: (context, i) => i == 0
                        ? Padding(
                            padding: const EdgeInsets.fromLTRB(16, 12, 16, 0),
                            child: Text(
                              target.intro(context.tr),
                              style: theme.textTheme.bodySmall,
                            ),
                          )
                        : i <= items.length
                        ? item(items[i - 1])
                        : Padding(
                            padding: const EdgeInsets.symmetric(vertical: 24),
                            child: Nothing(
                              context.tr(ChatPhrase.noFileMatches),
                            ),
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
                  label: Text(context.tr(CommonPhrase.share)),
                ),
              ],
            ),
          ),
        ],
      ),
    );
  }
}
