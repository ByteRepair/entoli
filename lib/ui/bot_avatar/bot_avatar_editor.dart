import "package:collection/collection.dart";
import "package:entoli_core/model/l10n/phrases.dart";
import "package:flutter/gestures.dart";
import "package:flutter/material.dart";
import "package:flutter/services.dart";
import "package:flutter_riverpod/flutter_riverpod.dart";
import "package:entoli_core/model/bot_avatar/definition.dart";
import "package:entoli_core/model/bot_avatar/import.dart";
import "package:entoli_core/model/bot_avatar/pose.dart";
import "package:entoli_core/model/bot_avatar/spec.dart";
import "package:entoli_core/view/fonts.dart";
import "package:entoli_core/view/widgets/context_menu_region.dart";
import "package:entoli_core/view/widgets/dialogs.dart";
import "package:entoli_core/view/widgets/page_bar.dart";
import "package:entoli_core/view/bot_avatar/bot_avatar_view.dart";
import "package:entoli_core/view/translation.dart";

import "../../app/bot_avatar/library.dart";
import "../../core/l10n/phrases.dart";
import "../../providers.dart";
import "../widgets/choice.dart";
import "colour_dialog.dart";

/// The spec an import is held to. The prompt a model designs one with is the
/// marketplace's `bot-avatar-creator` skill.
final _spec = Uri.parse(
  "https://dominikscholz.github.io/open-bot-avatar/#/docs",
);

/// Choose and colour the Bot Avatar an agent wears. The live preview stands
/// over the controls on a tall screen and beside them on a wide one; the
/// controls are two tabs — **Bots**, every preset and import in its own
/// colour over a bar of colours for the chosen one, and **Import**, where a
/// definition a model wrote is pasted in. An import joins the Bots tab and
/// leaves it by a long press or a right click.
///
/// Choosing, it pops the [BotAvatarSpec] chosen, or null where the page was
/// closed. [BotAvatarEditorPage.browse] is the same page with nothing to
/// choose for — opened from the agents list to look through the avatars and
/// import or delete them — so it has no Use and goes back rather than
/// closing.
class BotAvatarEditorPage extends ConsumerStatefulWidget {
  const BotAvatarEditorPage({super.key, this.initial}) : choosing = true;

  const BotAvatarEditorPage.browse({super.key})
    : initial = null,
      choosing = false;

  /// What the agent wears now, selected as the page opens.
  final BotAvatarSpec? initial;

  /// For an agent: Use pops the one chosen.
  final bool choosing;

  @override
  ConsumerState<BotAvatarEditorPage> createState() =>
      _BotAvatarEditorPageState();
}

class _BotAvatarEditorPageState extends ConsumerState<BotAvatarEditorPage>
    with SingleTickerProviderStateMixin {
  late final _tabs = TabController(length: 2, vsync: this);
  final _paste = TextEditingController();
  late final _specLink = TapGestureRecognizer()
    ..onTap = () => ref.read(linkOpenerProvider).open(context, _spec);

  /// The chosen shape; null takes the first entry there is. The page opens
  /// on what the agent wears, coloured as it was.
  late BotAvatarDefinition? _selected = widget.initial?.definition;

  /// Colours picked this visit, by shape.
  late final _colours = <BotAvatarDefinition, int>{
    if (widget.initial case final initial?) initial.definition: initial.colour,
  };
  var _mood = BotMood.idle;
  BotAvatarImport? _import;

  @override
  void dispose() {
    _tabs.dispose();
    _paste.dispose();
    _specLink.dispose();
    super.dispose();
  }

  List<BotAvatarEntry> _entries() => botAvatarEntries(
    ref.watch(botAvatarPresetsProvider).value ?? const [],
    ref.watch(importedBotAvatarsProvider).value ?? const [],
    initial: widget.initial,
  );

  BotAvatarEntry? _current(List<BotAvatarEntry> entries) =>
      entries.firstWhereOrNull((e) => e.definition == _selected) ??
      entries.firstOrNull;

  int _colourOf(BotAvatarEntry entry) =>
      _colours[entry.definition] ?? entry.ownColour;

  BotAvatarSpec _specOf(BotAvatarEntry entry) =>
      BotAvatarSpec(definition: entry.definition, colour: _colourOf(entry));

  Future<void> _pickCustom(BotAvatarEntry entry) async {
    final rgb = await showBotColourDialog(context, _colourOf(entry));
    if (rgb != null && mounted) {
      setState(() => _colours[entry.definition] = rgb);
    }
  }

  Future<void> _delete(BotAvatarEntry entry) async {
    await ref
        .read(importedBotAvatarsProvider.notifier)
        .remove(entry.definition.id);
    if (!mounted) return;
    setState(() {
      if (_selected == entry.definition) _selected = null;
      _colours.remove(entry.definition);
    });
    say(
      context,
      context.tr(LibraryPhrase.deletedName, {"name": entry.definition.name}),
    );
  }

  Future<void> _runImport() async {
    final result = BotAvatarImport.parse(_paste.text);
    setState(() => _import = result);
    if (result is! BotAvatarImported) return;
    await ref.read(importedBotAvatarsProvider.notifier).add(result.definitions);
    if (!mounted) return;
    final last = result.definitions.last;
    setState(() {
      _selected = last;
      _colours.remove(last);
      _paste.clear();
    });
    _tabs.animateTo(0);
    say(
      context,
      result.definitions.length == 1
          ? context.tr(SettingsPhrase.importedName, {"name": last.name})
          : context.tr(LibraryPhrase.importedNAvatars, {
              "n": result.definitions.length,
            }),
    );
  }

  @override
  Widget build(BuildContext context) {
    final entries = _entries();
    final current = _current(entries);
    return Scaffold(
      appBar: PageBar(
        title: context.tr(
          widget.choosing ? LibraryPhrase.botAvatar : LibraryPhrase.botAvatars,
        ),
        leading: widget.choosing ? PageLeading.close : PageLeading.back,
        actions: [
          if (widget.choosing)
            PageAction.text(
              label: context.tr(LibraryPhrase.use),
              prominent: true,
              onPressed: current == null
                  ? null
                  : () => Navigator.of(context).pop(_specOf(current)),
            ),
        ],
      ),
      body: SafeArea(
        child: LayoutBuilder(
          builder: (context, box) {
            // Beside on a landscape screen, above on a portrait one: one
            // Flex, the direction the only difference.
            final wide = box.maxWidth > box.maxHeight;
            return Flex(
              direction: wide ? Axis.horizontal : Axis.vertical,
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                Flexible(
                  flex: wide ? 5 : 4,
                  child: current == null
                      ? const Center(child: CircularProgressIndicator())
                      : _stage(current),
                ),
                if (wide)
                  const VerticalDivider(width: 1)
                else
                  const Divider(height: 1),
                Flexible(flex: 6, child: _controls(entries, current)),
              ],
            );
          },
        ),
      ),
    );
  }

  Widget _stage(BotAvatarEntry current) {
    final theme = Theme.of(context);
    return Padding(
      padding: const EdgeInsets.all(16),
      child: Column(
        children: [
          Expanded(
            child: LayoutBuilder(
              builder: (context, box) => Center(
                child: BotAvatarView(
                  key: ValueKey(current.definition),
                  spec: _specOf(current),
                  size: (box.biggest.shortestSide * 0.85).clamp(48, 420),
                  mood: _mood,
                  turnable: true,
                ),
              ),
            ),
          ),
          Text(current.definition.name, style: theme.textTheme.titleMedium),
          const SizedBox(height: 8),
          SegmentedButton<BotMood>(
            showSelectedIcon: false,
            segments: [
              for (final mood in BotMood.values)
                ButtonSegment(value: mood, label: Text(context.tr(mood.label))),
            ],
            selected: {_mood},
            onSelectionChanged: (picked) =>
                setState(() => _mood = picked.single),
          ),
        ],
      ),
    );
  }

  Widget _controls(List<BotAvatarEntry> entries, BotAvatarEntry? current) {
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        TabBar(
          controller: _tabs,
          tabs: [
            Tab(text: context.tr(LibraryPhrase.bots)),
            Tab(text: context.tr(CommonPhrase.import)),
          ],
        ),
        Expanded(
          child: TabBarView(
            controller: _tabs,
            children: [_bots(entries, current), _importTab()],
          ),
        ),
      ],
    );
  }

  Widget _bots(List<BotAvatarEntry> entries, BotAvatarEntry? current) {
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Expanded(
          child: GridView.extent(
            maxCrossAxisExtent: 76,
            padding: const EdgeInsets.all(12),
            mainAxisSpacing: 8,
            crossAxisSpacing: 8,
            children: [
              for (final entry in entries)
                _cell(entry, selected: entry.definition == current?.definition),
            ],
          ),
        ),
        if (current != null) ...[const Divider(height: 1), _swatches(current)],
      ],
    );
  }

  Widget _cell(BotAvatarEntry entry, {required bool selected}) {
    final theme = Theme.of(context);
    final removable = entry.source == BotAvatarSource.imported;
    return Tooltip(
      message: removable
          ? context.tr(LibraryPhrase.nameYours, {"name": entry.definition.name})
          : entry.definition.name,
      waitDuration: const Duration(milliseconds: 500),
      child: ContextMenuRegion<String>(
        items: removable
            ? [
                PopupMenuItem(
                  value: "delete",
                  child: ListTile(
                    leading: const Icon(Icons.delete_outline),
                    title: Text(
                      context.tr(LibraryPhrase.deleteName, {
                        "name": entry.definition.name,
                      }),
                    ),
                  ),
                ),
              ]
            : null,
        onSelected: (_) => _delete(entry),
        child: Material(
          color: selected
              ? theme.colorScheme.secondaryContainer
              : Colors.transparent,
          shape: RoundedRectangleBorder(
            borderRadius: BorderRadius.circular(12),
            side: selected
                ? BorderSide(color: theme.colorScheme.primary, width: 2)
                : BorderSide.none,
          ),
          child: InkWell(
            borderRadius: BorderRadius.circular(12),
            onTap: () => setState(() => _selected = entry.definition),
            child: Padding(
              padding: const EdgeInsets.all(6),
              child: FittedBox(
                child: BotAvatarView.thumbnail(
                  spec: _specOf(entry),
                  semanticLabel: entry.definition.name,
                ),
              ),
            ),
          ),
        ),
      ),
    );
  }

  Widget _swatches(BotAvatarEntry current) {
    final colour = _colourOf(current);
    final own = current.ownColour;
    final ownName = switch (BotPalette.nameOf(own)) {
      final name? => context.tr(name),
      null => hexColour(own),
    };
    final custom = BotPalette.nameOf(colour) == null;
    return Padding(
      padding: const EdgeInsets.all(12),
      child: Wrap(
        spacing: 8,
        runSpacing: 8,
        crossAxisAlignment: WrapCrossAlignment.center,
        children: [
          for (final s in BotPalette.all)
            Choice(
              tooltip: s.rgb == own
                  ? context.tr(LibraryPhrase.nameDefault, {
                      "name": context.tr(s.name),
                    })
                  : context.tr(s.name),
              label: context.tr(s.name),
              selected: colour == s.rgb,
              fill: Color(0xff000000 | s.rgb),
              onTap: () => setState(() => _colours[current.definition] = s.rgb),
            ),
          Choice(
            tooltip: custom
                ? context.tr(LibraryPhrase.customColour, {
                    "colour": hexColour(colour),
                  })
                : context.tr(LibraryPhrase.customColourLabel),
            label: context.tr(LibraryPhrase.customColourLabel),
            selected: custom,
            fill: custom ? Color(0xff000000 | colour) : null,
            gradient: custom
                ? null
                : const SweepGradient(
                    colors: [
                      Colors.red,
                      Colors.yellow,
                      Colors.green,
                      Colors.cyan,
                      Colors.blue,
                      Colors.purple,
                      Colors.red,
                    ],
                  ),
            onTap: () => _pickCustom(current),
          ),
          IconButton(
            icon: const Icon(Icons.replay),
            tooltip: context.tr(LibraryPhrase.resetToItsOwnColour, {
              "ownName": ownName,
            }),
            onPressed: colour == own
                ? null
                : () => setState(() => _colours.remove(current.definition)),
          ),
        ],
      ),
    );
  }

  Widget _importTab() {
    final theme = Theme.of(context);
    final result = _import;
    // The link stands where the phrase says {spec}.
    final around = context
        .tr(LibraryPhrase.importNewLooksUsingThe)
        .split("{spec}");
    final muted = theme.textTheme.bodySmall?.copyWith(
      color: theme.colorScheme.onSurfaceVariant,
    );
    return ListView(
      padding: const EdgeInsets.all(16),
      children: [
        Text.rich(
          TextSpan(
            children: [
              TextSpan(text: around.first),
              TextSpan(
                text: "Open Bot Avatar",
                style: TextStyle(
                  color: theme.colorScheme.primary,
                  decoration: TextDecoration.underline,
                ),
                recognizer: _specLink,
              ),
              TextSpan(text: around.last),
            ],
          ),
          style: muted,
        ),
        const SizedBox(height: 8),
        TextField(
          controller: _paste,
          minLines: 6,
          maxLines: 14,
          style: const TextStyle(fontFamily: monoFamily, fontSize: 13),
          decoration: const InputDecoration(
            border: OutlineInputBorder(),
            hintText:
                '{\n  "version": 1,\n  "id": "box",\n  "name": "Box",\n'
                '  "body": { "path": "M20 20 H80 V80 H20 Z" },\n'
                '  "eyes": { "x": 50, "y": 46, "spacing": 15, "scale": 1 }\n}',
          ),
          onChanged: (_) {
            if (_import != null) setState(() => _import = null);
          },
        ),
        const SizedBox(height: 12),
        Row(
          spacing: 12,
          children: [
            FilledButton.icon(
              icon: const Icon(Icons.download_done),
              label: Text(context.tr(CommonPhrase.import)),
              onPressed: _runImport,
            ),
            OutlinedButton.icon(
              icon: const Icon(Icons.content_paste),
              label: Text(context.tr(CommonPhrase.paste)),
              onPressed: () async {
                final data = await Clipboard.getData(Clipboard.kTextPlain);
                final text = data?.text;
                if (text != null && mounted) {
                  setState(() {
                    _paste.text = text;
                    _import = null;
                  });
                }
              },
            ),
          ],
        ),
        if (result != null) ...[
          const SizedBox(height: 16),
          BotAvatarImportNotes(result),
        ],
      ],
    );
  }
}

/// What an import said: a failure's errors in the error colour and its hints,
/// then the reader's notes. The editor's Import tab and the install page.
class BotAvatarImportNotes extends StatelessWidget {
  const BotAvatarImportNotes(this.result, {super.key});

  final BotAvatarImport result;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final muted = theme.textTheme.bodySmall?.copyWith(
      color: theme.colorScheme.onSurfaceVariant,
    );
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        if (result case BotAvatarImportFailed(:final errors, :final hints)) ...[
          for (final e in errors)
            Padding(
              padding: const EdgeInsets.only(bottom: 4),
              child: Text(
                context.tr(e),
                style: theme.textTheme.bodyMedium?.copyWith(
                  color: theme.colorScheme.error,
                ),
              ),
            ),
          const SizedBox(height: 8),
          for (final h in hints) Text("• ${context.tr(h)}", style: muted),
        ],
        if (result.notes.isNotEmpty) ...[
          const SizedBox(height: 8),
          for (final n in result.notes) Text(context.tr(n), style: muted),
        ],
      ],
    );
  }
}
