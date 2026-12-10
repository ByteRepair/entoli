import "package:entoli_core/model/l10n/phrases.dart";
import "package:flutter/material.dart";
import "package:flutter_riverpod/flutter_riverpod.dart";
import "package:entoli_core/model/formatting.dart" show safeCut;
import "package:entoli_core/model/project.dart" show ProjectRef;
import "package:entoli_core/view/widgets/dialogs.dart";
import "package:entoli_core/view/widgets/drawer_route.dart";
import "package:entoli_core/view/widgets/empty_pane.dart";
import "package:entoli_core/view/widgets/page_bar.dart";
import "package:entoli_core/agent/memory/store.dart";
import "package:entoli_core/view/translation.dart";

import "../../app/memories.dart";
import "../../core/l10n/phrases.dart";
import "../../providers.dart";
import "../chat/widgets/view_only_bar.dart" show MirrorStrip;
import "../widgets/search_field.dart";

/// Opens [project]'s memories, the bar saying [title].
Future<void> openMemories(
  BuildContext context, {
  required ProjectRef project,
  required String title,
}) => openDrawer(context, (_) => MemoryPage(project: project, title: title));

/// A project's memories: what they are, and what can be done with them — add
/// one, pin one, delete one, and a search that matches the way a turn's
/// recall does. The rules are [MemoryListController]'s.
class MemoryPage extends ConsumerStatefulWidget {
  const MemoryPage({super.key, required this.project, required this.title});

  /// Whose store: a paired device's is read there, and frozen while it is
  /// away.
  final ProjectRef project;

  /// What the bar says: whose memories these are.
  final String title;

  @override
  ConsumerState<MemoryPage> createState() => _MemoryPageState();
}

class _MemoryPageState extends ConsumerState<MemoryPage> {
  final _search = TextEditingController();

  MemoryListController get _list =>
      ref.read(memoryListProvider(widget.project).notifier);

  @override
  void dispose() {
    _search.dispose();
    super.dispose();
  }

  /// What a write said went wrong, if it said anything.
  void _said(String? refusal) {
    if (refusal != null && mounted) say(context, refusal);
  }

  Future<void> _add() async {
    final text = await promptForText(
      context,
      title: context.tr(LibraryPhrase.newMemory),
      initial: "",
      confirmLabel: context.tr(CommonPhrase.save),
      hint: context.tr(LibraryPhrase.aFactWorthKeepingA),
      maxLines: 4,
    );
    if (text == null || !mounted) return;
    _said(await _list.add(text));
  }

  Future<void> _delete(MemoryEntry entry) async {
    final shown = entry.text.length > 80
        ? "${safeCut(entry.text, 80)}…"
        : entry.text;
    if (!await confirm(
      context,
      title: context.tr(LibraryPhrase.deleteMemoryQuestion),
      message: context.tr(LibraryPhrase.deleteShown, {"shown": shown}),
      confirmLabel: context.tr(CommonPhrase.delete),
      destructive: true,
    )) {
      return;
    }
    _said(await _list.delete(entry));
  }

  void _view(MemoryEntry entry) => showDialog<void>(
    context: context,
    builder: (context) => AlertDialog(
      title: Text(context.tr(CatalogPhrase.memory)),
      content: SingleChildScrollView(
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            SelectableText(entry.text),
            const SizedBox(height: 12),
            Text(
              memoryByline(entry, context.tr),
              style: Theme.of(context).textTheme.bodySmall,
            ),
          ],
        ),
      ),
      actions: [
        TextButton(
          onPressed: () => Navigator.of(context).pop(),
          child: Text(context.tr(CommonPhrase.close)),
        ),
      ],
    ),
  );

  @override
  Widget build(BuildContext context) {
    final list = ref.watch(memoryListProvider(widget.project));
    final query = list.query;
    final entries = list.entries;
    final frozen = ref.watch(projectFrozenProvider(widget.project));
    return Scaffold(
      appBar: PageBar(
        title: widget.title,
        actions: [
          PageAction.icon(
            icon: Icons.add,
            label: context.tr(LibraryPhrase.addAMemory),
            onPressed: frozen ? null : _add,
          ),
        ],
      ),
      // Offline, the store is still there to search and read; only what
      // writes it is off.
      body: Column(
        children: [
          if (widget.project.device case final device?)
            if (ref.watch(syncPeersProvider.select((p) => p[device]?.name)) ??
                    context.tr(ShellPhrase.theDevice)
                case final name)
              frozen
                  ? MirrorStrip.offline(deviceName: name)
                  : MirrorStrip.remote(deviceName: name),
          SearchField(
            controller: _search,
            hint: context.tr(LibraryPhrase.searchMemories),
            padding: const EdgeInsets.fromLTRB(16, 0, 16, 8),
            onChanged: _list.search,
          ),
          Expanded(
            child: entries == null
                ? const Center(child: CircularProgressIndicator())
                : entries.isEmpty
                ? EmptyPane(
                    icon: Icons.psychology_outlined,
                    title: query.isEmpty
                        ? context.tr(LibraryPhrase.noMemoriesYet)
                        : context.tr(LibraryPhrase.noMemoriesMatch),
                    detail: query.isEmpty
                        ? context.tr(LibraryPhrase.factsTheAgentKeepsAnd)
                        : context.tr(LibraryPhrase.nothingTheStoreHoldsIs, {
                            "query": query,
                          }),
                    action: query.isEmpty
                        ? FilledButton(
                            onPressed: frozen ? null : _add,
                            child: Text(context.tr(LibraryPhrase.addAMemory)),
                          )
                        : null,
                  )
                : ListView.separated(
                    padding: const EdgeInsets.only(bottom: 72),
                    itemCount: entries.length,
                    separatorBuilder: (_, _) => const Divider(height: 1),
                    itemBuilder: (context, i) =>
                        _row(entries[i], frozen: frozen),
                  ),
          ),
        ],
      ),
    );
  }

  Widget _row(MemoryEntry entry, {required bool frozen}) => ListTile(
    title: Text(entry.text, maxLines: 2, overflow: TextOverflow.ellipsis),
    subtitle: Text(
      entry.pinned
          ? context.tr(LibraryPhrase.bylinePinned, {
              "byline": memoryByline(entry, context.tr),
            })
          : memoryByline(entry, context.tr),
    ),
    trailing: Row(
      mainAxisSize: MainAxisSize.min,
      children: [
        IconButton(
          icon: Icon(entry.pinned ? Icons.push_pin : Icons.push_pin_outlined),
          tooltip: context.tr(
            entry.pinned ? ShellPhrase.unpin : LibraryPhrase.pinInEveryTurn,
          ),
          onPressed: frozen
              ? null
              : () async => _said(await _list.togglePin(entry)),
        ),
        IconButton(
          icon: const Icon(Icons.delete_outline),
          tooltip: context.tr(LibraryPhrase.deleteMemory),
          onPressed: frozen ? null : () => _delete(entry),
        ),
      ],
    ),
    onTap: () => _view(entry),
  );
}
