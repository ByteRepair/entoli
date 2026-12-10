import "dart:async";

import "package:entoli_core/model/l10n/phrases.dart";
import "package:flutter/material.dart";
import "package:flutter/services.dart";
import "package:flutter_riverpod/flutter_riverpod.dart";
import "package:entoli_core/model/log.dart";
import "package:entoli_core/model/models.dart";
import "package:entoli_core/model/project.dart";
import "package:entoli_core/model/project_settings.dart";
import "package:entoli_core/view/translation.dart";
import "package:entoli_core/view/widgets/dialogs.dart" show notify;

import "../../core/l10n/phrases.dart";
import "../../providers.dart";
import "package:entoli_core/view/widgets/nav_drawer.dart";
import "../widgets/palette_drawer.dart";
import "../widgets/search_field.dart";
import "../widgets/nothing.dart";
import "../../app/palette.dart";
import "../../app/remote_projects.dart";
export "../../app/palette.dart";
import "../app_routes.dart";
import "../selection.dart";

/// What picking a row does. Run by whoever opened the palette, with its own
/// context and ref: the palette's are disposed by the time the pick lands, and
/// the drawer a picked chat should close is the opener's.
typedef PaletteAction =
    FutureOr<void> Function(BuildContext context, WidgetRef ref);

/// The project switcher: the whole screen on a phone, a box in the middle of
/// anything wider.
Future<void> showProjectPalette(BuildContext context, WidgetRef ref) async {
  final action = await openPalette<PaletteAction>(
    context,
    const ProjectPalette(),
  );
  if (action == null || !context.mounted) return;
  // A pick changes what the pane shows, so the pages over it close first —
  // and a page asking before it goes is left asking, the pick not taken.
  if (!await toConversation(context, ref.read(appRoutesProvider)) ||
      !context.mounted) {
    return;
  }
  try {
    await action(context, ref);
  } catch (e) {
    logFailure("palette", "a pick did not go through", e);
  }
}

/// The icon a project's row and the sidebar's switcher show: a built-in's own,
/// else one for the default project and one for the user's.
IconData projectGlyph(String? project) =>
    projectIcon(project) ??
    (project == null ? Icons.home_outlined : Icons.folder_outlined);

const remoteGlyph = Icons.devices_outlined;

/// What the new-project page hands back. A blank description is left unset,
/// which is the default question rather than none at all.
typedef NewProjectAnswer = ({String name, String description, bool omada});

/// Made on the device the sidebar is showing, which may be a paired one: the
/// palette's new-project page.
PaletteAction createProject(NewProjectAnswer answer, String? device) =>
    (context, ref) async {
      if (device != null) {
        final description = answer.description.trim();
        if (!await ref
            .read(syncHubProvider)
            .createRemoteProject(
              device,
              answer.name,
              settings: answer.omada || description.isNotEmpty
                  ? ProjectSettings(
                      omada: answer.omada,
                      description: description.isEmpty ? null : description,
                    )
                  : null,
            )) {
          throw StateError("${answer.name} was not made on $device");
        }
        selectProject(ref, (device: device, project: answer.name));
        return;
      }
      await ref.read(chatRepositoryProvider).createProject(answer.name);
      final settings = ref.read(projectSettingsProvider(answer.name).notifier);
      if (answer.omada) await settings.setOmada(true);
      if (answer.description.trim().isNotEmpty) {
        await settings.setDescription(answer.description.trim());
      }
      ref.invalidate(projectListProvider);
      selectProject(ref, localProject(answer.name));
    };

sealed class _Item {
  const _Item();
}

class _Heading extends _Item {
  const _Heading(this.text);
  final Phrase text;
}

class _Rule extends _Item {
  const _Rule();
}

class _Choice extends _Item {
  const _Choice({required this.build, required this.action});

  /// The row, told whether it is the one the arrow keys are on.
  final Widget Function(bool active) build;
  final PaletteAction action;
}

class ProjectPalette extends ConsumerStatefulWidget {
  const ProjectPalette({super.key});

  @override
  ConsumerState<ProjectPalette> createState() => _ProjectPaletteState();
}

class _ProjectPaletteState extends ConsumerState<ProjectPalette> {
  final TextEditingController _search = TextEditingController();
  final GlobalKey _activeKey = GlobalKey();
  String _query = "";

  /// Which choice the arrow keys are on, counting choices only. Null until a
  /// key or a query moves it, and then the row of the scope being shown.
  int? _active;

  @override
  void initState() {
    super.initState();
    _search.addListener(() {
      if (_search.text == _query) return;
      setState(() {
        _query = _search.text;
        _active = _query.isEmpty ? null : 0;
      });
    });
  }

  @override
  void dispose() {
    _search.dispose();
    super.dispose();
  }

  void _pick(PaletteAction action) => Navigator.of(context).pop(action);

  void _move(int by, int count, int current) {
    if (count == 0) return;
    setState(() => _active = (current + by).clamp(0, count - 1));
    WidgetsBinding.instance.addPostFrameCallback((_) {
      final row = _activeKey.currentContext;
      if (row == null) return;
      Scrollable.ensureVisible(
        row,
        alignmentPolicy: by > 0
            ? ScrollPositionAlignmentPolicy.keepVisibleAtEnd
            : ScrollPositionAlignmentPolicy.keepVisibleAtStart,
      );
    });
  }

  /// Over the list rather than in its place, so every way back is the list.
  Future<void> _newProject() async {
    final made = await openPalette<bool>(context, const _NewProject());
    if (made == true && mounted) Navigator.of(context).pop();
  }

  @override
  Widget build(BuildContext context) {
    final selected = ref.watch(selectedProjectProvider);
    final selectedChat = ref.watch(selectedChatIdProvider);
    final named = ref.watch(projectListProvider).value ?? const <String>[];
    final chats = (ref.watch(chatListProvider).value ?? const <ChatState>[])
        .where((c) => !c.isExpired())
        .toList();
    final remotes = remoteEntries(
      context.tr,
      ref.watch(remoteChatsProvider),
      ref.watch(deviceProjectsProvider),
      ref.watch(syncPeersProvider),
    );
    final running = ref.watch(busyChatsProvider);

    return ValueListenableBuilder<Set<String>>(
      valueListenable: running,
      builder: (context, runningIds, _) {
        final (:counts, :busy) = projectCounts(chats, runningIds);

        _Choice local(String? p) => _Choice(
          build: (active) => _Row(
            active: active,
            current: selected == localProject(p),
            running: busy.contains(p),
            icon: projectGlyph(p),
            label: projectName(context.tr, p),
            omada: ref.watch(omadaOnProvider(p)),
            trailing: _Count(counts[p] ?? 0),
          ),
          action: (_, ref) => selectProject(ref, localProject(p)),
        );
        _Choice mirrored(RemoteEntry e) => _Choice(
          build: (active) => _Row(
            active: active,
            current: e.scope == selected,
            running: false,
            icon: remoteGlyph,
            label: e.label,
            omada: e.omada,
            trailing: _Count(e.count),
          ),
          action: (_, ref) => selectProject(ref, e.scope),
        );

        final listing = paletteListing(
          tr: context.tr,
          named: named,
          chats: chats,
          remotes: remotes,
          query: _query,
          running: runningIds,
        );
        final items = <_Item>[];
        int? current;
        if (!listing.searching) {
          var index = 0;
          void add(_Choice choice, {required bool isCurrent}) {
            if (isCurrent) current = index;
            items.add(choice);
            index++;
          }

          for (final p in listing.projects) {
            add(local(p), isCurrent: selected == localProject(p));
          }
          items.add(const _Rule());
          for (final p in listing.mine) {
            add(local(p), isCurrent: selected == localProject(p));
          }
          if (listing.devices.isNotEmpty) {
            items.add(const _Heading(ShellPhrase.otherDevices));
            for (final e in listing.devices) {
              add(mirrored(e), isCurrent: e.scope == selected);
            }
          }
        } else {
          final projects = [
            for (final p in listing.projects) local(p),
            for (final e in listing.devices) mirrored(e),
          ];
          if (projects.isNotEmpty) {
            items
              ..add(const _Heading(ShellPhrase.projects))
              ..addAll(projects);
          }
        }

        final found = listing.chats;
        if (found.isNotEmpty) {
          if (items.isNotEmpty) items.add(const _Rule());
          for (final chat in found) {
            items.add(
              _Choice(
                build: (active) => _Row(
                  active: active,
                  current: chat.id == selectedChat,
                  running: runningIds.contains(chat.id),
                  label: chat.title.titled(context.tr),
                  trailing: _ProjectTag(projectName(context.tr, chat.project)),
                ),
                action: (context, ref) {
                  ref.read(selectedChatIdProvider.notifier).reveal(chat);
                  closeNavDrawer(context);
                },
              ),
            );
          }
        }

        final choices = items.whereType<_Choice>().toList();
        final active = (_active ?? current ?? 0).clamp(
          0,
          choices.isEmpty ? 0 : choices.length - 1,
        );
        return Column(
          children: [
            _header(context, choices, active),
            const Divider(height: 1),
            Expanded(
              child: choices.isEmpty
                  ? Nothing(context.tr(ShellPhrase.nothingMatchesThat))
                  : SingleChildScrollView(
                      padding: const EdgeInsets.symmetric(vertical: 8),
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.stretch,
                        children: _rows(items, choices, active),
                      ),
                    ),
            ),
          ],
        );
      },
    );
  }

  // A column rather than a lazy list: the arrow keys scroll the active row
  // into view, which a row never built cannot be.
  List<Widget> _rows(List<_Item> items, List<_Choice> choices, int active) {
    var index = 0;
    return [
      for (final item in items)
        switch (item) {
          _Heading(:final text) => ListHeading(context.tr(text), top: 12),
          _Rule() => const Divider(indent: 16, endIndent: 16),
          _Choice() => () {
            final i = index++;
            return InkWell(
              key: i == active ? _activeKey : null,
              onTap: () => _pick(item.action),
              child: item.build(i == active),
            );
          }(),
        },
    ];
  }

  Widget _header(BuildContext context, List<_Choice> choices, int active) {
    return Padding(
      padding: const EdgeInsets.all(12),
      child: Row(
        children: [
          const PaletteBack(),
          Expanded(
            child: CallbackShortcuts(
              bindings: {
                const SingleActivator(LogicalKeyboardKey.arrowDown): () =>
                    _move(1, choices.length, active),
                const SingleActivator(LogicalKeyboardKey.arrowUp): () =>
                    _move(-1, choices.length, active),
              },
              child: SearchField(
                controller: _search,
                hint: context.tr(ShellPhrase.searchProjectsAndChats),
                padding: EdgeInsets.zero,
                autofocus: true,
                textInputAction: TextInputAction.go,
                onSubmitted: (_) {
                  if (choices.isNotEmpty) _pick(choices[active].action);
                },
              ),
            ),
          ),
          const SizedBox(width: 12),
          FilledButton.icon(
            icon: const Icon(Icons.add),
            label: Text(context.tr(ShellPhrase.newProject)),
            onPressed: _newProject,
          ),
        ],
      ),
    );
  }
}

class _Row extends StatelessWidget {
  const _Row({
    required this.active,
    required this.current,
    required this.running,
    required this.label,
    this.icon,
    this.omada = false,
    this.trailing,
  });

  /// Where the arrow keys are.
  final bool active;

  /// What the sidebar is showing.
  final bool current;

  final bool running;
  final IconData? icon;
  final String label;
  final bool omada;
  final Widget? trailing;

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    return Container(
      margin: const EdgeInsets.symmetric(horizontal: 8),
      padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 10),
      decoration: BoxDecoration(
        color: current
            ? scheme.secondaryContainer
            : active
            ? scheme.onSurface.withValues(alpha: 0.08)
            : null,
        borderRadius: BorderRadius.circular(20),
      ),
      child: Row(
        children: [
          // Reserved whether or not a turn runs, so a turn starting or ending
          // does not move the row.
          SizedBox.square(
            dimension: 16,
            child: running
                ? const CircularProgressIndicator(strokeWidth: 2)
                : null,
          ),
          const SizedBox(width: 12),
          if (icon != null) ...[
            Icon(icon, size: 20),
            const SizedBox(width: 12),
          ],
          Expanded(
            child: Text(
              label,
              overflow: TextOverflow.ellipsis,
              style: TextStyle(
                color: current ? scheme.onSecondaryContainer : null,
              ).merge(projectLabelStyle(omada)),
            ),
          ),
          if (trailing != null) ...[const SizedBox(width: 12), trailing!],
        ],
      ),
    );
  }
}

class _Count extends StatelessWidget {
  const _Count(this.count);

  final int count;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    return Text(
      "$count",
      style: theme.textTheme.bodySmall?.copyWith(
        color: theme.colorScheme.onSurfaceVariant,
      ),
    );
  }
}

class _ProjectTag extends StatelessWidget {
  const _ProjectTag(this.label);

  final String label;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    return ConstrainedBox(
      constraints: const BoxConstraints(maxWidth: 140),
      child: Container(
        padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 2),
        decoration: BoxDecoration(
          color: theme.colorScheme.surfaceContainerHighest,
          borderRadius: BorderRadius.circular(8),
        ),
        child: Text(
          label,
          overflow: TextOverflow.ellipsis,
          style: theme.textTheme.labelSmall?.copyWith(
            color: theme.colorScheme.onSurfaceVariant,
          ),
        ),
      ),
    );
  }
}

/// The new-project page, over the palette. It pops with true once the
/// project is made — on a paired device, once that device lists it — and
/// waits there, spinning, until then.
class _NewProject extends ConsumerStatefulWidget {
  const _NewProject();

  @override
  ConsumerState<_NewProject> createState() => _NewProjectState();
}

class _NewProjectState extends ConsumerState<_NewProject> {
  final TextEditingController _name = TextEditingController();
  final TextEditingController _description = TextEditingController();
  late bool _omada = ref.read(appSettingsProvider).omadaByDefault;

  /// [projectNameFrom]'s answer is the only name that leaves.
  String? get _dir => projectNameFrom(_name.text);

  @override
  void initState() {
    super.initState();
    _name.addListener(() => setState(() {}));
  }

  @override
  void dispose() {
    _name.dispose();
    _description.dispose();
    super.dispose();
  }

  bool _making = false;

  Future<void> _submit() async {
    final dir = _dir;
    if (dir == null || _making) return;
    setState(() => _making = true);
    try {
      await createProject((
        name: dir,
        description: _description.text,
        omada: _omada,
      ), ref.read(selectedProjectProvider).device)(context, ref);
      if (mounted) Navigator.of(context).pop(true);
    } catch (e) {
      logFailure("palette", "could not create $dir", e);
      if (!mounted) return;
      setState(() => _making = false);
      notify(context, context.tr(ShellPhrase.theProjectCouldNotBe));
    }
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final dir = _dir;
    // Said only where it differs from what was typed, which is the case
    // worth knowing about: it is the directory and what the agent sees.
    final renamed = dir != null && dir != _name.text.trim();
    return Column(
      children: [
        Padding(
          padding: const EdgeInsets.all(12),
          child: Row(
            children: [
              const BackButton(),
              const SizedBox(width: 4),
              Expanded(
                child: Text(
                  context.tr(ShellPhrase.newProjectLabel),
                  style: theme.textTheme.titleLarge,
                ),
              ),
            ],
          ),
        ),
        const Divider(height: 1),
        Expanded(
          child: ListView(
            padding: const EdgeInsets.all(20),
            children: [
              TextField(
                controller: _name,
                autofocus: true,
                textInputAction: TextInputAction.next,
                decoration: InputDecoration(
                  labelText: context.tr(CommonPhrase.nameLabel),
                  border: const OutlineInputBorder(),
                  helperText: renamed
                      ? context.tr(ShellPhrase.savedAsDir, {"dir": dir})
                      : null,
                  errorText: _name.text.trim().isNotEmpty && dir == null
                      ? context.tr(ShellPhrase.notANameAProject)
                      : null,
                ),
              ),
              const SizedBox(height: 16),
              TextField(
                controller: _description,
                minLines: 2,
                maxLines: 5,
                decoration: InputDecoration(
                  labelText: context.tr(CommonPhrase.description),
                  hintText: context.tr(defaultEmptyChatQuestion),
                  helperText: context.tr(projectDescriptionHelp),
                  border: const OutlineInputBorder(),
                  alignLabelWithHint: true,
                ),
              ),
              const SizedBox(height: 8),
              SwitchListTile(
                contentPadding: EdgeInsets.zero,
                title: Text(context.tr(ShellPhrase.teamChatsOmada)),
                subtitle: Text(
                  context.tr(ShellPhrase.severalNamedAgentsTakePartInThis),
                ),
                value: _omada,
                onChanged: (value) => setState(() => _omada = value),
              ),
            ],
          ),
        ),
        Padding(
          padding: const EdgeInsets.fromLTRB(20, 8, 20, 20),
          child: Align(
            alignment: Alignment.centerRight,
            child: FilledButton(
              onPressed: dir == null || _making ? null : _submit,
              child: _making
                  ? const SizedBox.square(
                      dimension: 16,
                      child: CircularProgressIndicator(strokeWidth: 2),
                    )
                  : Text(context.tr(ViewPhrase.create)),
            ),
          ),
        ),
      ],
    );
  }
}
