import "dart:async";

import "package:entoli_core/model/l10n/translation.dart";
import "package:flutter/material.dart";
import "package:flutter/services.dart";
import "package:flutter_riverpod/flutter_riverpod.dart";
import "package:entoli_core/model/log.dart";
import "package:entoli_core/model/models.dart";
import "package:entoli_core/model/project.dart";
import "package:entoli_core/view/edition.dart" show Corners;
import "package:entoli_core/view/translation.dart";
import "package:entoli_core/view/widgets/dialogs.dart" show notify;
import "package:entoli_core/view/widgets/anchor.dart" show Anchor;

import "../../core/l10n/translation.dart";
import "../../providers.dart";
import "package:entoli_core/view/widgets/nav_drawer.dart";
import "../anchor_ids.dart";
import "../widgets/palette_drawer.dart";
import "../widgets/project_folder_field.dart";
import "../widgets/search_field.dart";
import "../widgets/nothing.dart";
import "chat_indicator.dart";
import "../../app/devices/device.dart";
import "../../app/palette.dart";
import "../../app/project_edits.dart";
import "../../app/project_groups.dart";
import "../../app/sidebar/sidebar_provider.dart";
export "../../app/palette.dart";
import "../app_routes.dart";
import "../selection.dart";

/// What picking a row does. Run by whoever opened the palette, with its own
/// context and ref: the palette's are disposed by the time the pick lands.
typedef PaletteAction =
    FutureOr<void> Function(BuildContext context, WidgetRef ref);

Future<void> showProjectPalette(BuildContext context, WidgetRef ref) async {
  final action = await openPalette<PaletteAction>(
    context,
    const ProjectPalette(),
  );
  if (action == null || !context.mounted) return;
  // A pick changes what the pane shows, so the pages over it close first.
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

IconData projectGlyph(String? project) =>
    projectIcon(project) ??
    (project == null ? Icons.home_outlined : Icons.folder_outlined);

const remoteGlyph = Icons.devices_outlined;

/// What the new-project page hands back. A blank description is left unset,
/// and the folder is only this machine's.
typedef NewProjectAnswer = ({
  String name,
  String description,
  bool omada,
  String? projectFolder,
});

/// Made on the device the sidebar is showing, which may be a paired one.
PaletteAction createProject(NewProjectAnswer answer, String? device) =>
    (context, ref) async {
      final description = answer.description.trim();
      await ref
          .read(deviceProvider(device))
          .createProject(
            answer.name,
            omada: answer.omada,
            description: description.isEmpty ? null : description,
            projectFolder: answer.projectFolder,
          );
      selectProject(ref, (device: device, project: answer.name));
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
  const _Choice({
    required this.build,
    required this.action,
    this.anchors = const [],
  });

  /// The row, told whether it is the one the arrow keys are on.
  final Widget Function(bool active) build;
  final PaletteAction action;

  /// The ids the row carries, innermost first: a project row's own and then
  /// the one every project row shares, so their whole list is one box.
  final List<String> anchors;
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

  /// Which choice the arrow keys are on, counting choices only.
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
    final projects = ref.watch(projectListingProvider);
    final data = ref.watch(sidebarDataProvider);

    return ListenableBuilder(
      listenable: data,
      builder: (context, _) {
        final chats = data.visible().toList();

        _Choice grouped(ProjectGroup g) {
          final project = data.project(g);
          return _Choice(
            anchors: [projectRowAnchor(g.name), projectsAreaAnchor],
            build: (active) => _Row(
              active: active,
              current: g.holds(selected),
              running: project.chats.any((chat) => chat.meta.running),
              icon: g.deviceName == null ? projectGlyph(g.name) : remoteGlyph,
              label: g.label(context.tr),
              omada: g.omada,
              trailing: _Count(project.count),
            ),
            action: (_, ref) => selectProject(ref, g.home),
          );
        }

        final listing = paletteListing(
          tr: context.tr,
          listing: projects,
          chats: chats,
          query: _query,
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

          for (final g in listing.projects) {
            add(grouped(g), isCurrent: g.holds(selected));
          }
          items.add(const _Rule());
          for (final g in listing.mine) {
            add(grouped(g), isCurrent: g.holds(selected));
          }
          if (listing.devices.isNotEmpty) {
            items.add(_Heading(Phrase((tr) => tr.shell.otherDevices)));
            for (final g in listing.devices) {
              add(grouped(g), isCurrent: g.holds(selected));
            }
          }
        } else {
          final listed = [
            for (final g in listing.projects) grouped(g),
            for (final g in listing.devices) grouped(g),
          ];
          if (listed.isNotEmpty) {
            items
              ..add(_Heading(Phrase((tr) => tr.shell.projects)))
              ..addAll(listed);
          }
        }

        final found = listing.chats;
        if (found.isNotEmpty) {
          if (items.isNotEmpty) items.add(const _Rule());
          for (final chat in found) {
            final at = chat.at;
            items.add(
              _Choice(
                build: (active) => _Row(
                  active: active,
                  current: chat.state.id == selectedChat,
                  running: chat.meta.running,
                  indicator: SidebarChatIndicator(chat.meta),
                  label: chat.state.title.titled(context.tr),
                  trailing: _ProjectTag(projects.groupOf(at).label(context.tr)),
                ),
                action: (context, ref) {
                  ref
                      .read(selectedChatIdProvider.notifier)
                      .reveal(chat.state, at: at);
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
                  ? Nothing(context.tr.shell.nothingMatchesThat)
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
          _Heading(:final text) => ListHeading(text.said(context.tr), top: 12),
          _Rule() => const Divider(indent: 16, endIndent: 16),
          _Choice() => () {
            final i = index++;
            Widget row = InkWell(
              key: i == active ? _activeKey : null,
              onTap: () => _pick(item.action),
              child: item.build(i == active),
            );
            // The row's own corner radius, so a hole over either reads as
            // the row it marks.
            for (final id in item.anchors) {
              row = Anchor(id: id, radius: Corners.sheet, child: row);
            }
            return row;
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
                hint: context.tr.shell.searchProjectsAndChats,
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
          Anchor(
            id: newProjectAnchor,
            radius: Corners.control,
            child: FilledButton.icon(
              icon: const Icon(Icons.add),
              label: Text(context.tr.shell.newProject),
              onPressed: _newProject,
            ),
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
    this.indicator,
    this.icon,
    this.omada = false,
    this.trailing,
  });

  final bool active;

  final bool current;

  final bool running;

  /// The row's leading slot; a plain spinner when absent.
  final Widget? indicator;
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
            child:
                indicator ??
                (running
                    ? const CircularProgressIndicator(strokeWidth: 2)
                    : null),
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

/// Whether the new-project page's name is one a project can be made with, for
/// anything under the page that follows it: the Create button and a guide.
class NewProjectNamed extends InheritedNotifier<ValueNotifier<bool>> {
  const NewProjectNamed({
    super.key,
    required ValueNotifier<bool> named,
    required super.child,
  }) : super(notifier: named);
}

/// The new-project page, over the palette. It pops with true once the project
/// is made — on a paired device, once that device lists it.
class _NewProject extends ConsumerStatefulWidget {
  const _NewProject();

  @override
  ConsumerState<_NewProject> createState() => _NewProjectState();
}

class _NewProjectState extends ConsumerState<_NewProject> {
  final TextEditingController _name = TextEditingController();
  final TextEditingController _description = TextEditingController();
  late bool _omada = ref.read(appSettingsProvider).omadaByDefault;

  /// This machine's, applied once the project exists.
  String? _projectFolder;

  /// Whether this shell reaches a folder on the host, read once: it does not
  /// depend on the name being typed.
  late final bool _offersProjectFolder;

  /// [projectNameFrom]'s answer is the only name that leaves.
  String? get _dir => projectNameFrom(_name.text);

  /// Whether the typed name is one a project can be made with, published to
  /// the page's descendants through [NewProjectNamed].
  final ValueNotifier<bool> _named = ValueNotifier(false);

  @override
  void initState() {
    super.initState();
    _name.addListener(() {
      _named.value = projectNameFrom(_name.text) != null;
      setState(() {});
    });
    _offersProjectFolder = ref.read(shellProvider).projectFolders().offered;
  }

  @override
  void dispose() {
    _named.dispose();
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
        projectFolder: _projectFolder,
      ), ref.read(selectedProjectProvider).device)(context, ref);
      if (mounted) Navigator.of(context).pop(true);
    } catch (e) {
      logFailure("palette", "could not create $dir", e);
      if (!mounted) return;
      setState(() => _making = false);
      notify(context, context.tr.shell.theProjectCouldNotBe);
    }
  }

  @override
  Widget build(BuildContext context) {
    final tr = context.tr;
    final theme = Theme.of(context);
    final dir = _dir;
    final ownDevice = ref.watch(
      selectedProjectProvider.select((s) => s.device == null),
    );
    final offersFolder = ownDevice && _offersProjectFolder;
    // Said only where it differs from what was typed: it is the directory and
    // what the agent sees.
    final renamed = dir != null && dir != _name.text.trim();
    return NewProjectNamed(
      named: _named,
      child: Column(
        children: [
          Padding(
            padding: const EdgeInsets.all(12),
            child: Row(
              children: [
                const BackButton(),
                const SizedBox(width: 4),
                Expanded(
                  child: Text(
                    tr.shell.newProjectLabel,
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
                Anchor(
                  id: newProjectNameAnchor,
                  radius: 4,
                  child: TextField(
                    controller: _name,
                    autofocus: true,
                    textInputAction: TextInputAction.next,
                    decoration: InputDecoration(
                      labelText: tr.common.nameLabel,
                      border: const OutlineInputBorder(),
                      helperText: renamed
                          ? tr.shell.savedAsDir(dir: dir)
                          : null,
                      errorText: _name.text.trim().isNotEmpty && dir == null
                          ? tr.shell.notANameAProject
                          : null,
                    ),
                  ),
                ),
                const SizedBox(height: 16),
                Anchor(
                  id: newProjectDescriptionAnchor,
                  radius: 4,
                  child: TextField(
                    controller: _description,
                    minLines: 2,
                    maxLines: 5,
                    decoration: InputDecoration(
                      labelText: tr.common.description,
                      hintText: defaultEmptyChatQuestion.said(tr),
                      helperText: projectDescriptionHelp.said(tr),
                      border: const OutlineInputBorder(),
                      alignLabelWithHint: true,
                    ),
                  ),
                ),
                const SizedBox(height: 8),
                Anchor(
                  id: newProjectOmadaAnchor,
                  radius: Corners.row,
                  child: SwitchListTile(
                    contentPadding: EdgeInsets.zero,
                    title: Text(tr.shell.teamChatsOmada),
                    subtitle: Text(tr.shell.severalNamedAgentsTakePartInThis),
                    value: _omada,
                    onChanged: (value) => setState(() => _omada = value),
                  ),
                ),
                if (offersFolder) ...[
                  const SizedBox(height: 8),
                  ProjectFolderField(
                    project: dir,
                    folder: _projectFolder,
                    inset: 0,
                    onPick: () => ref
                        .read(projectEditsProvider)
                        .pickProjectFolder(dir, (picked) async {
                          if (mounted) setState(() => _projectFolder = picked);
                        }),
                    onRemove: () async => setState(() => _projectFolder = null),
                  ),
                ],
              ],
            ),
          ),
          Padding(
            padding: const EdgeInsets.fromLTRB(20, 8, 20, 20),
            child: Align(
              alignment: Alignment.centerRight,
              child: Anchor(
                id: newProjectCreateAnchor,
                radius: Corners.control,
                child: FilledButton(
                  onPressed: dir == null || _making ? null : _submit,
                  child: _making
                      ? const SizedBox.square(
                          dimension: 16,
                          child: CircularProgressIndicator(strokeWidth: 2),
                        )
                      : Text(tr.view.create),
                ),
              ),
            ),
          ),
        ],
      ),
    );
  }
}
