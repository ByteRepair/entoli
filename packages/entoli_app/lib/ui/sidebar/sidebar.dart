import "package:entoli_core/model/l10n/translation.dart";
import "package:flutter/material.dart";
import "package:flutter_riverpod/flutter_riverpod.dart";
import "package:entoli_core/model/models.dart";
import "package:entoli_core/model/project.dart";
import "package:entoli_core/view/translation.dart";

import "../../app/devices/project.dart";
import "../../app/project_groups.dart";
import "../../app/sidebar/sidebar_chat.dart";
import "../../app/sidebar/sidebar_data.dart";
import "../../app/sidebar/sidebar_project.dart";
import "../../core/l10n/translation.dart";
import "../../providers.dart";
import "../anchor_ids.dart";
import "../app_command.dart";
import "../chat_actions.dart";
import "../marketplace/marketplace_page.dart";
import "../project_actions.dart";
import "../selection.dart";
import "../settings/settings_category.dart";
import "../widgets/nothing.dart";
import "../widgets/search_field.dart";
import "package:entoli_core/view/widgets/context_menu_region.dart";
import "package:entoli_core/view/edition.dart" show Corners;
import "package:entoli_tutorial/entoli_tutorial.dart" show TutorialAnchor;
import "package:entoli_core/view/widgets/paper.dart";
import "package:entoli_core/view/widgets/paper_slip.dart";
import "chat_indicator.dart";
import "project_palette.dart";
import "pull_requests.dart";
import "sliding_list.dart";

const sidebarWidth = 300.0;

class Sidebar extends ConsumerStatefulWidget {
  const Sidebar({required this.data, super.key});

  /// The sidebar's data. Its own state stays private; the view only reads it.
  final SidebarData data;

  @override
  ConsumerState<Sidebar> createState() => _SidebarState();
}

class _SidebarState extends ConsumerState<Sidebar> {
  final TextEditingController _search = TextEditingController();

  /// A notifier rather than `setState`: the list is what a keystroke changes,
  /// and the switcher above it has no business rebuilding to answer one. It
  /// holds the text alone, not `_search`'s value, so moving the caret does not
  /// rebuild and regroup the whole list.
  final ValueNotifier<String> _query = ValueNotifier("");

  @override
  void initState() {
    super.initState();
    _search.addListener(() => _query.value = _search.text);
  }

  @override
  void dispose() {
    _search.dispose();
    _query.dispose();
    super.dispose();
  }

  /// The buttons beside the switcher: the pages the project has beside its
  /// chats, which `project_actions.dart` says.
  List<Widget> _projectButtons(
    BuildContext context,
    WidgetRef ref,
    Project project,
    List<Project> everywhere,
  ) => [
    if (project.hasWorkspace)
      TutorialAnchor(
        id: projectWorkspaceAnchor,
        radius: Corners.control,
        child: IconButton(
          icon: const Icon(Icons.folder_outlined),
          tooltip: context.tr.shell.projectWorkspace(
            project: projectName(context.tr, project.name),
          ),
          onPressed: () => openProjectWorkspace(context, ref, project.at),
        ),
      ),
    if (ref.watch(project.hasMemories))
      _ProjectPageButton(
        anchor: projectMemoriesAnchor,
        icon: Icons.psychology_outlined,
        tooltip: context.tr.shell.memories,
        places: everywhere,
        open: openProjectMemories,
      ),
    if (project.hasSettings)
      _ProjectPageButton(
        anchor: projectSettingsButtonAnchor,
        icon: Icons.settings,
        tooltip: context.tr.shell.projectSettings,
        places: everywhere,
        open: openProjectSettings,
      ),
  ];

  @override
  Widget build(BuildContext context) {
    final selected = ref.watch(selectedProjectProvider);
    final project = ref.watch(projectProvider(selected));
    final everywhere = [
      for (final at in ref.watch(shownProjectProvider).places)
        ref.watch(projectProvider(at)),
    ];
    // The list the query was written against has just been replaced, the same
    // reason switching clears the selected chat. Kept, it would answer a
    // project the user has left with "nothing matches".
    ref.listen(selectedProjectProvider, (_, _) => _search.clear());
    final pages = Column(
      mainAxisSize: MainAxisSize.min,
      children: [
        ListTile(
          leading: const Icon(Icons.storefront_outlined),
          title: Text(context.tr.shell.marketplace),
          onTap: () => openMarketplace(context),
        ),
        ListTile(
          leading: const Icon(Icons.settings),
          title: Text(context.tr.common.settings),
          onTap: () => openSettings(context),
        ),
      ],
    );
    // Material, not Scaffold: the shell's Scaffold owns the drawer, and an
    // inner one would shadow it. Clear, so the desk beneath shows.
    return Material(
      type: MaterialType.transparency,
      child: SafeArea(
        child: Column(
          children: [
            Padding(
              padding: const EdgeInsets.all(12),
              child: Row(
                children: [
                  const Expanded(child: _ProjectMenu()),
                  ..._projectButtons(context, ref, project, everywhere),
                ],
              ),
            ),
            Expanded(
              child: _ProjectChatList(
                data: widget.data,
                query: _query,
                search: _search,
              ),
            ),
            // The menu bar holds the app's pages where it is always on screen,
            // which leaves nothing at the bottom.
            if (!menuBarAlwaysShown) ...[const Divider(height: 1), pages],
          ],
        ),
      ),
    );
  }
}

/// A button for a page the shown project has on each of [places]: the page
/// where there is one, else a menu of the devices to open it on.
class _ProjectPageButton extends ConsumerWidget {
  const _ProjectPageButton({
    required this.anchor,
    required this.icon,
    required this.tooltip,
    required this.places,
    required this.open,
  });

  /// The id the button is marked with, for a tutorial to point at it.
  final String anchor;
  final IconData icon;
  final String tooltip;
  final List<Project> places;
  final void Function(BuildContext context, ProjectRef at) open;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final Widget button;
    if (places.length == 1) {
      button = IconButton(
        icon: Icon(icon),
        tooltip: tooltip,
        onPressed: () => open(context, places.single.at),
      );
    } else {
      button = PopupMenuButton<ProjectRef>(
        icon: Icon(icon),
        tooltip: tooltip,
        onSelected: (at) => open(context, at),
        itemBuilder: (context) => [
          for (final place in places)
            PopupMenuItem(
              value: place.at,
              child: Text(
                ref.read(place.device.name) ?? context.tr.devices.thisDevice,
              ),
            ),
        ],
      );
    }
    return TutorialAnchor(id: anchor, radius: Corners.control, child: button);
  }
}

final _noMatch = Phrase((tr) => tr.shell.noChatsTitleMatchesThat);

/// [list] under the search field, whose round button is new chat while the
/// field is empty and clear once it holds anything.
class _Searchable extends ConsumerWidget {
  const _Searchable({required this.search, required this.nothing, this.list});

  final TextEditingController search;
  final Phrase nothing;
  final Widget? list;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    Widget button(bool empty) => empty
        ? IconButton.filled(
            icon: const Icon(Icons.add),
            tooltip: context.tr.shell.newChatLabel,
            visualDensity: VisualDensity.standard,
            onPressed: () => openNewChat(context, ref),
          )
        : IconButton.filledTonal(
            icon: const Icon(Icons.close),
            tooltip: context.tr.shell.clearSearch,
            visualDensity: VisualDensity.standard,
            onPressed: search.clear,
          );
    final list = this.list;
    return Column(
      children: [
        if (list == null)
          Padding(
            padding: SearchField.inset,
            child: Align(alignment: Alignment.centerRight, child: button(true)),
          )
        else
          SearchField(
            controller: search,
            hint: context.tr.shell.searchChats,
            trailing: button,
          ),
        Expanded(child: list ?? Nothing(nothing.said(context.tr))),
      ],
    );
  }
}

/// The chats of the project being shown, read from the sidebar's data.
class _ProjectChatList extends ConsumerWidget {
  const _ProjectChatList({
    required this.data,
    required this.query,
    required this.search,
  });

  final SidebarData data;
  final ValueNotifier<String> query;
  final TextEditingController search;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final group = ref.watch(shownProjectProvider);
    return ListenableBuilder(
      listenable: data,
      builder: (context, _) {
        final project = data.project(group);
        final failed = data.error == null
            ? null
            : Text(context.tr.shell.errorE(e: data.error!));
        if (project.chats.isEmpty) {
          if (failed != null) return Center(child: failed);
          if (!data.ready) {
            return const Center(child: CircularProgressIndicator());
          }
        }
        final list = _Searchable(
          search: search,
          nothing: group.here
              ? Phrase((tr) => tr.shell.noChatsInThisProject)
              : Phrase((tr) => tr.shell.nothingMirroredFromThisDevice),
          list: project.chats.isEmpty
              ? null
              : _ChatList(project: project, query: query),
        );
        if (failed == null) return list;
        return Column(
          children: [
            Padding(padding: const EdgeInsets.all(16), child: failed),
            Expanded(child: list),
          ],
        );
      },
    );
  }
}

/// One row of the sidebar's flat list: a date's heading, or the chats a family
/// holds.
sealed class _ChatEntry {
  const _ChatEntry(this.key);

  /// What the list matches this row by across a reorder.
  final Key key;

  Widget build();
}

class _HeadingEntry extends _ChatEntry {
  _HeadingEntry(this.heading) : super(ValueKey(("heading", heading)));

  final String heading;

  @override
  Widget build() => ListHeading(heading);
}

class _FamilyEntry extends _ChatEntry {
  _FamilyEntry(this.family) : super(ValueKey(("family", family.state.id)));

  final SidebarChat family;

  @override
  Widget build() => _FamilyRows(family: family);
}

/// The chats of the project being shown, filtered by the search field and
/// headed by when they were last touched.
class _ChatList extends ConsumerWidget {
  const _ChatList({required this.project, required this.query});

  final SidebarProject project;
  final ValueNotifier<String> query;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    return ValueListenableBuilder<String>(
      valueListenable: query,
      builder: (context, text, _) {
        final sections = project.sections(
          query: text,
          now: ref.read(clockProvider).now(),
          tr: context.tr,
        );
        if (sections.isEmpty) return Nothing(_noMatch.said(context.tr));
        final entries = [
          for (final section in sections) ...[
            _HeadingEntry(section.heading),
            for (final family in section.chats) _FamilyEntry(family),
          ],
        ];
        // One flat sliver over headings and chats, rather than one per group:
        // a chat that moves to another date's group keeps its element, and so
        // can slide from where it was.
        return CustomScrollView(
          slivers: [
            SlidingList(
              items: [
                for (final entry in entries)
                  SlidingItem(key: entry.key, builder: (_) => entry.build()),
              ],
            ),
          ],
        );
      },
    );
  }
}

/// A chat's row, and where its agent started sub-sessions, theirs inside a
/// card with it, a step in: one piece of work and the pieces it handed off.
/// A hairline rather than a lift, since what is picked inside is the slip.
class _FamilyRows extends StatelessWidget {
  const _FamilyRows({required this.family});

  final SidebarChat family;

  @override
  Widget build(BuildContext context) {
    if (family.sessions.isEmpty) return _ChatTile(chat: family);
    return Padding(
      padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 2),
      child: Paper(
        radius: Corners.card,
        lifted: false,
        outlined: true,
        colour: Colors.transparent,
        child: Padding(
          padding: const EdgeInsets.symmetric(vertical: 2),
          child: Column(
            children: [
              _ChatTile(chat: family),
              for (final session in family.sessions)
                Padding(
                  padding: const EdgeInsets.only(left: 16),
                  child: _ChatTile(chat: session),
                ),
            ],
          ),
        ),
      ),
    );
  }
}

class _ChatTile extends ConsumerWidget {
  const _ChatTile({required this.chat});

  final SidebarChat chat;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    // Its own, so a tap rebuilds the two rows that changed, not the list.
    final selected = ref.watch(
      selectedChatIdProvider.select((id) => id == chat.state.id),
    );
    final meta = chat.meta;
    return Padding(
      padding: const EdgeInsets.symmetric(horizontal: 8),
      child: ContextMenuRegion<AppAction>(
        items: meta.mutable ? _items(context, ref) : null,
        onSelected: (command) => runOnChat(context, ref, chat.state, command),
        child: PaperSlip(
          raised: selected,
          child: ListTile(
            selected: selected,
            contentPadding: const EdgeInsets.only(left: 12, right: 12),
            minLeadingWidth: 16,
            horizontalTitleGap: 8,
            // The slot is there whether or not the chat has anything running,
            // so the title does not move each time one starts or ends.
            leading: SizedBox.square(
              dimension: 16,
              child: SidebarChatIndicator(meta),
            ),
            // The heading above says when, so the row is the title and nothing else.
            title: Text(
              chat.state.title.titled(context.tr),
              overflow: TextOverflow.ellipsis,
            ),
            subtitle: meta.offline
                ? Text(
                    context.tr.shell.offline,
                    style: Theme.of(context).textTheme.bodySmall?.copyWith(
                      color: Theme.of(context).colorScheme.error,
                    ),
                  )
                : null,
            onTap: () => openChat(context, ref, chat.state.id),
            trailing: _badges(context),
          ),
        ),
      ),
    );
  }

  Widget? _badges(BuildContext context) {
    final meta = chat.meta;
    Icon icon(IconData data, {String? label}) => Icon(
      data,
      size: 14,
      semanticLabel: label,
      color: Theme.of(context).colorScheme.onSurfaceVariant,
    );
    final badges = [
      if (meta.hasPullRequests) PullRequestsBadge(meta.pullRequests),
      if (meta.keptOffline)
        Tooltip(
          message: context.tr.shell.keptOffline,
          excludeFromSemantics: true,
          child: icon(Icons.sync, label: context.tr.shell.keptOffline),
        ),
      if (meta.mutable && meta.temporary) icon(Icons.hourglass_empty),
    ];
    return badges.isEmpty
        ? null
        : Row(mainAxisSize: MainAxisSize.min, spacing: 4, children: badges);
  }

  /// The row's menu: the chat's pull requests, then the chat commands, in the
  /// row's own shorter words, less what a mirror cannot have here
  /// ([onPairedChat]).
  List<PopupMenuEntry<AppAction>> _items(
    BuildContext context,
    WidgetRef ref,
  ) => [
    ...PullRequestMenuItem.section(
      chat.meta.pullRequests,
      onOpen: (page) => ref.read(linkOpenerProvider).open(context, page),
    ),
    for (final command in chatCommands)
      if (!chat.meta.remote || onPairedChat(command).isAvailable)
        PopupMenuItem(
          value: command,
          child: Text(switch (command) {
            AppAction.pinChat =>
              chat.meta.pinned ? context.tr.shell.unpin : context.tr.shell.pin,
            AppAction.renameChat => context.tr.common.rename,
            AppAction.moveChat => context.tr.shell.moveToProject,
            AppAction.shareChat => context.tr.view.share,
            _ => context.tr.common.delete,
          }),
        ),
  ];
}

class _ProjectMenu extends ConsumerWidget {
  const _ProjectMenu();

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final theme = Theme.of(context);
    // The group stands still while a mirrored chat changes, which watching
    // the lists behind it would not.
    final group = ref.watch(shownProjectProvider);
    return Tooltip(
      message: context.tr.shell.switchProject,
      child: TutorialAnchor(
        id: projectSwitcherAnchor,
        radius: Corners.control,
        child: InkWell(
          borderRadius: BorderRadius.circular(12),
          onTap: () => showProjectPalette(context, ref),
          child: Padding(
            padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 8),
            child: Row(
              children: [
                Icon(
                  group.deviceName == null
                      ? projectGlyph(group.name)
                      : remoteGlyph,
                  size: 22,
                ),
                const SizedBox(width: 10),
                Expanded(
                  child: Text(
                    group.label(context.tr),
                    overflow: TextOverflow.ellipsis,
                    style: theme.textTheme.titleMedium
                        ?.copyWith(fontWeight: FontWeight.bold)
                        .merge(projectLabelStyle(group.omada)),
                  ),
                ),
                Icon(
                  Icons.unfold_more,
                  size: 20,
                  color: theme.colorScheme.onSurfaceVariant,
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }
}
